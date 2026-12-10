"""M5 video sessions: join rules, attendance from LiveKit, ending, no-shows,
signed webhooks (design doc v2, section 3.15)."""
import base64
import hashlib
import json
from datetime import timedelta

import pytest
from google.protobuf.json_format import MessageToJson
from livekit import api as lk

from app import appointments as ap
from app import video
from app.config import get_settings


def _setup(w, minutes_from_now=5, status="Confirmed"):
    tid, ttok = w.therapist()
    uid, utok = w.client()
    aid = w.appointment(tid, uid, w.now() + timedelta(minutes=minutes_from_now), status=status)
    return tid, ttok, uid, utok, aid


def _join(w, tok, aid):
    return w.api.post(f"/appointments/{aid}/join", headers=w.h(tok))


# ----------------------------------------------------------------------------- join checks
def test_join_returns_token_for_this_room_only(world):
    tid, ttok, uid, utok, aid = _setup(world)
    r = _join(world, ttok, aid)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["room"] == f"appt-{aid}" and body["identity"] == f"therapist-{tid}"
    assert body["otherIdentity"] == f"user-{uid}" and body["otherName"] == "Sara M."
    s = get_settings()
    claims = lk.TokenVerifier(s.livekit_api_key, s.livekit_api_secret).verify(body["token"])
    assert claims.identity == f"therapist-{tid}"
    assert claims.video.room == f"appt-{aid}" and claims.video.room_join is True
    assert not claims.video.room_create and not claims.video.room_admin
    assert f"appt-{aid}" in world.lk.rooms  # room opened (max 2 people)
    a = world.appt(aid)
    assert a["status"] == "Ready" and a["roomName"] == f"appt-{aid}"
    assert body["expiresInSec"] <= 15 * 60


def test_client_can_join_too(world):
    tid, ttok, uid, utok, aid = _setup(world)
    r = _join(world, utok, aid)
    assert r.status_code == 200 and r.json()["identity"] == f"user-{uid}" and r.json()["otherName"] == "Dr. Ayesha Khan"


def test_third_account_is_refused(world):
    tid, ttok, uid, utok, aid = _setup(world)
    _, other_tok = world.client("Someone else")
    _, other_t = world.therapist("Dr. Other")
    assert _join(world, other_tok, aid).status_code == 404
    assert _join(world, other_t, aid).status_code == 404


def test_too_early_is_refused(world):
    tid, ttok, uid, utok, aid = _setup(world, minutes_from_now=30)
    r = _join(world, utok, aid)
    assert r.status_code == 409 and "join from" in r.json()["detail"]
    assert not world.lk.rooms


@pytest.mark.parametrize("status", ["Pending", "Offered", "Accepted"])
def test_not_booked_yet_is_refused(world, status):
    tid, ttok, uid, utok, aid = _setup(world, status=status)
    assert _join(world, utok, aid).status_code == 409 and _join(world, ttok, aid).status_code == 409


def test_join_refused_when_therapist_no_longer_verified(world):
    tid, ttok, uid, utok, aid = _setup(world)
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Expired"})
    assert _join(world, utok, aid).status_code == 409
    assert _join(world, ttok, aid).status_code == 403


def test_suspended_therapist_cannot_join(world):
    tid, ttok, uid, utok, aid = _setup(world)
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Suspended"})
    assert _join(world, ttok, aid).status_code == 403


def test_join_without_livekit_config_is_503(world, monkeypatch):
    tid, ttok, uid, utok, aid = _setup(world)
    monkeypatch.setenv("LIVEKIT_URL", "")
    get_settings.cache_clear()
    assert _join(world, ttok, aid).status_code == 503


def test_join_when_livekit_unreachable_is_503(world):
    tid, ttok, uid, utok, aid = _setup(world)
    world.lk.fail = True
    r = _join(world, ttok, aid)
    assert r.status_code == 503 and "video service" in r.json()["detail"]


# ----------------------------------------------------------------------------- attendance and status
def test_waiting_room_then_in_progress_when_both_joined(world):
    tid, ttok, uid, utok, aid = _setup(world)
    _join(world, ttok, aid)
    world.lk.connect(aid, f"therapist-{tid}")
    r = world.api.post(f"/appointments/{aid}/presence", headers=world.h(ttok))
    assert r.json()["status"] == "Ready" and r.json()["presence"] == {"user": False, "therapist": True}
    _join(world, utok, aid)
    world.lk.connect(aid, f"user-{uid}")
    r = world.api.post(f"/appointments/{aid}/presence", headers=world.h(utok))
    assert r.json()["status"] == "In progress" and r.json()["presence"] == {"user": True, "therapist": True}
    a = world.appt(aid)
    assert a["userJoinedAt"] and a["therapistJoinedAt"] and a["startedAt"]
    events = [d["type"] for p, d in world.db.dump(f"appointments/{aid}/events/").items()]
    assert sorted(events) == ["join", "join"]


def test_unknown_identity_in_room_is_removed_and_not_counted(world):
    tid, ttok, uid, utok, aid = _setup(world)
    _join(world, ttok, aid)
    world.lk.connect(aid, "user-someone-else")
    world.lk.connect(aid, f"therapist-{tid}")
    r = world.api.post(f"/appointments/{aid}/presence", headers=world.h(ttok))
    assert r.json()["presence"] == {"user": False, "therapist": True}
    assert world.appt(aid)["userJoinedAt"] is None
    assert world.lk.removed == [(video.room_name(aid), "user-someone-else")]
    assert world.lk.participants(video.room_name(aid)) == [f"therapist-{tid}"]


def test_client_leaving_does_not_end_session_and_rejoin_is_allowed(world):
    tid, ttok, uid, utok, aid = _setup(world)
    _join(world, ttok, aid)
    _join(world, utok, aid)
    world.lk.connect(aid, f"therapist-{tid}")
    world.lk.connect(aid, f"user-{uid}")
    world.api.post(f"/appointments/{aid}/presence", headers=world.h(ttok))
    world.lk.disconnect(aid, f"user-{uid}")
    r = world.api.post(f"/appointments/{aid}/presence", headers=world.h(ttok))
    assert r.json()["status"] == "In progress" and r.json()["presence"]["user"] is False
    # still allowed to rejoin, even past the slot's end
    world.db.document(f"appointments/{aid}").update({"start": world.now() - timedelta(hours=2),
                                                     "end": world.now() - timedelta(hours=1)})
    assert _join(world, utok, aid).status_code == 200


def test_only_therapist_ends_and_room_closes(world):
    tid, ttok, uid, utok, aid = _setup(world, minutes_from_now=-47)  # in its last minutes: End works straight away
    _join(world, ttok, aid)
    _join(world, utok, aid)
    world.lk.connect(aid, f"therapist-{tid}")
    world.lk.connect(aid, f"user-{uid}")
    assert world.api.post(f"/appointments/{aid}/end", headers=world.h(utok)).status_code == 403
    r = world.api.post(f"/appointments/{aid}/end", headers=world.h(ttok))
    assert r.status_code == 200 and (r.json()["status"], r.json()["roomClosed"]) == ("Completed", True)
    a = world.appt(aid)
    assert a["status"] == "Completed" and a["endedBy"] == "therapist" and a["endedAt"]
    assert f"appt-{aid}" not in world.lk.rooms
    assert world.notifications(uid, "session_ended")
    # after the end, nobody can join again
    assert _join(world, utok, aid).status_code == 409
    assert _join(world, ttok, aid).status_code == 409
    assert world.api.post(f"/appointments/{aid}/end", headers=world.h(ttok)).status_code == 409


def test_end_refused_before_client_joined(world):
    tid, ttok, uid, utok, aid = _setup(world)
    _join(world, ttok, aid)
    world.lk.connect(aid, f"therapist-{tid}")
    r = world.api.post(f"/appointments/{aid}/end", headers=world.h(ttok))
    assert r.status_code == 409 and "hasn't joined" in r.json()["detail"]


def test_rating_once_after_completion(world):
    tid, ttok, uid, utok, aid = _setup(world)
    r = world.api.post(f"/appointments/{aid}/rating", headers=world.h(utok), json={"stars": 5})
    assert r.status_code == 409  # not completed yet
    world.db.document(f"appointments/{aid}").update({"status": "Completed"})
    assert world.api.post(f"/appointments/{aid}/rating", headers=world.h(utok), json={"stars": 6}).status_code == 422
    assert world.api.post(f"/appointments/{aid}/rating", headers=world.h(ttok), json={"stars": 4}).status_code == 403
    assert world.api.post(f"/appointments/{aid}/rating", headers=world.h(utok), json={"stars": 4}).status_code == 200
    assert world.api.post(f"/appointments/{aid}/rating", headers=world.h(utok), json={"stars": 3}).status_code == 409
    assert world.appt(aid)["rating"] == 4


# ----------------------------------------------------------------------------- ticker
def test_ticker_marks_no_show_by_who_was_missing(world):
    tid, _ = world.therapist()
    uid, _ = world.client()
    start = world.now() - timedelta(minutes=16)
    only_t = world.appointment(tid, uid, start, status="Ready", therapistJoinedAt=start, roomName="x")
    only_u = world.appointment(tid, uid, start, status="Ready", userJoinedAt=start)
    nobody = world.appointment(tid, uid, start, status="Ready")
    too_soon = world.appointment(tid, uid, world.now() - timedelta(minutes=5), status="Ready")
    out = ap.tick()
    assert out["noShow"] == 3
    assert world.appt(only_t)["noShowBy"] == "user"
    assert world.appt(only_u)["noShowBy"] == "therapist"
    assert world.appt(nobody)["noShowBy"] == "both"
    assert world.appt(too_soon)["status"] == "Ready"
    assert world.notifications(uid, "appointment_no_show")


def test_ticker_syncs_attendance_before_deciding_no_show(world):
    tid, ttok, uid, utok, aid = _setup(world)
    _join(world, ttok, aid)
    world.lk.connect(aid, f"therapist-{tid}")
    world.lk.connect(aid, f"user-{uid}")
    world.db.document(f"appointments/{aid}").update({"start": world.now() - timedelta(minutes=20)})
    ap.tick()  # no webhooks arrived, but both are in the room: not a no-show
    assert world.appt(aid)["status"] == "In progress"


def test_ticker_lets_a_call_overrun_15_minutes_then_ends_it(world):
    tid, ttok, uid, utok, aid = _setup(world)
    _join(world, ttok, aid)
    world.lk.connect(aid, f"therapist-{tid}")
    world.lk.connect(aid, f"user-{uid}")
    world.api.post(f"/appointments/{aid}/presence", headers=world.h(ttok))
    world.db.document(f"appointments/{aid}").update({"start": world.now() - timedelta(minutes=64),
                                                     "end": world.now() - timedelta(minutes=14)})
    ap.tick()
    assert world.appt(aid)["status"] == "In progress"
    assert f"appt-{aid}" in world.lk.rooms
    world.db.document(f"appointments/{aid}").update({"end": world.now() - timedelta(minutes=15)})
    ap.tick()
    assert (world.appt(aid)["status"], world.appt(aid)["endedBy"]) == ("Completed", "system")
    assert f"appt-{aid}" not in world.lk.rooms


def test_room_closed_after_empty_period_asks_therapist_to_mark_completed(world):
    tid, ttok, uid, utok, aid = _setup(world, minutes_from_now=-47)  # in its last minutes: End works straight away
    _join(world, ttok, aid)
    world.lk.connect(aid, f"therapist-{tid}")
    world.lk.connect(aid, f"user-{uid}")
    world.api.post(f"/appointments/{aid}/presence", headers=world.h(ttok))
    world.lk.rooms.pop(f"appt-{aid}")  # LiveKit closed it after 30 empty minutes
    ap.tick()
    a = world.appt(aid)
    assert a["status"] == "In progress" and a["roomClosedAt"] and a["presence"] == {"user": False, "therapist": True} or \
        a["presence"] == {"user": False, "therapist": False}
    assert world.notifications(tid, "session_room_closed")
    r = world.api.post(f"/appointments/{aid}/end", headers=world.h(ttok))  # therapist marks it completed
    assert r.status_code == 200 and r.json()["roomClosed"] is True


def test_ticker_confirmed_to_ready_only_if_still_confirmed(world):
    tid, _ = world.therapist()
    uid, _ = world.client()
    aid = world.appointment(tid, uid, world.now() + timedelta(minutes=5))
    cancelled = world.appointment(tid, uid, world.now() + timedelta(minutes=5), status="Cancelled")
    ap.tick()
    assert world.appt(aid)["status"] == "Ready"
    assert world.appt(cancelled)["status"] == "Cancelled"


def test_reminders_sent_once_to_both_sides(world):
    tid, _ = world.therapist()
    uid, _ = world.client()
    soon = world.appointment(tid, uid, world.now() + timedelta(minutes=12))
    day = world.appointment(tid, uid, world.now() + timedelta(hours=20))
    world.appointment(tid, uid, world.now() + timedelta(hours=30))
    world.appointment(tid, uid, world.now() + timedelta(minutes=12), status="Pending")
    assert ap.send_reminders() == 2
    assert ap.send_reminders() == 0
    kinds = sorted(n["payload"]["kind"] for n in world.notifications(uid, "appointment_reminder"))
    assert kinds == ["day", "soon"]
    assert len(world.notifications(tid, "appointment_reminder")) == 2
    assert world.appt(soon)["reminders"]["soon"] and world.appt(day)["reminders"]["day"]


# ----------------------------------------------------------------------------- webhooks
def _signed(event: lk.WebhookEvent, secret=None):
    s = get_settings()
    body = MessageToJson(event)
    digest = base64.b64encode(hashlib.sha256(body.encode()).digest()).decode()
    token = lk.AccessToken(s.livekit_api_key, secret or s.livekit_api_secret).with_sha256(digest).to_jwt()
    return body, token


def _event(kind, aid, identity=None, eid="EV_1"):
    ev = lk.WebhookEvent(event=kind, id=eid, room=lk.Room(name=video.room_name(aid)))
    if identity:
        ev.participant.CopyFrom(lk.ParticipantInfo(identity=identity))
    return ev


def test_signed_webhooks_drive_attendance(world):
    tid, ttok, uid, utok, aid = _setup(world)
    _join(world, ttok, aid)
    for i, ident in enumerate([f"therapist-{tid}", f"user-{uid}"]):
        body, tok = _signed(_event("participant_joined", aid, ident, eid=f"EV_J{i}"))
        r = world.api.post("/webhooks/livekit", content=body, headers={"Authorization": tok,
                                                                          "Content-Type": "application/webhook+json"})
        assert r.status_code == 200 and r.json()["handled"] == "participant_joined", r.text
    a = world.appt(aid)
    assert a["status"] == "In progress" and a["presence"] == {"user": True, "therapist": True}
    # the same event delivered twice is recorded once
    body, tok = _signed(_event("participant_left", aid, f"user-{uid}", eid="EV_L1"))
    world.api.post("/webhooks/livekit", content=body, headers={"Authorization": tok})
    world.api.post("/webhooks/livekit", content=body, headers={"Authorization": tok})
    leaves = [d for p, d in world.db.dump(f"appointments/{aid}/events/").items() if d["type"] == "leave"]
    assert len(leaves) == 1 and leaves[0]["source"] == "webhook"
    assert world.appt(aid)["presence"]["user"] is False


def test_webhook_with_bad_signature_is_rejected(world):
    tid, ttok, uid, utok, aid = _setup(world)
    body, tok = _signed(_event("participant_joined", aid, f"user-{uid}"), secret="not-the-secret-" + "y" * 30)
    r = world.api.post("/webhooks/livekit", content=body, headers={"Authorization": tok})
    assert r.status_code == 401
    body, tok = _signed(_event("participant_joined", aid, f"user-{uid}"))
    tampered = body.replace(f"user-{uid}", f"therapist-{tid}")
    assert world.api.post("/webhooks/livekit", content=tampered, headers={"Authorization": tok}).status_code == 401
    assert world.appt(aid)["userJoinedAt"] is None


def test_webhook_for_wrong_person_or_room_is_ignored(world):
    tid, ttok, uid, utok, aid = _setup(world)
    body, tok = _signed(_event("participant_joined", aid, "user-intruder"))
    assert world.api.post("/webhooks/livekit", content=body, headers={"Authorization": tok}).json()["handled"] == "removed"
    assert world.lk.removed == [(video.room_name(aid), "user-intruder")]
    assert world.appt(aid)["userJoinedAt"] is None
    body, tok = _signed(_event("participant_left", aid, "user-intruder", eid="EV_2"))
    assert world.api.post("/webhooks/livekit", content=body, headers={"Authorization": tok}).json()["handled"] == "ignored"
    ev = lk.WebhookEvent(event="room_started", id="EV_X", room=lk.Room(name="other-room"))
    body, tok = _signed(ev)
    assert world.api.post("/webhooks/livekit", content=body, headers={"Authorization": tok}).json()["handled"] == "ignored"


def test_room_finished_webhook_after_end_changes_nothing(world):
    tid, ttok, uid, utok, aid = _setup(world, minutes_from_now=-47)  # in its last minutes: End works straight away
    _join(world, ttok, aid)
    world.lk.connect(aid, f"therapist-{tid}")
    world.lk.connect(aid, f"user-{uid}")
    world.api.post(f"/appointments/{aid}/end", headers=world.h(ttok))
    body, tok = _signed(_event("room_finished", aid, eid="EV_F"))
    assert world.api.post("/webhooks/livekit", content=body, headers={"Authorization": tok}).status_code == 200
    assert world.appt(aid)["status"] == "Completed"


def test_identity_helpers():
    assert video.parse_identity("user-abc") == ("user", "abc")
    assert video.parse_identity("therapist-x-y") == ("therapist", "x-y")
    assert video.parse_identity("admin-1") == (None, None)
    assert video.aid_from_room("appt-123") == "123" and video.aid_from_room("lobby") is None
    payload = json.loads(base64.urlsafe_b64decode(video.join_token("a1", "user", "u1", "Sara").split(".")[1] + "=="))
    assert payload["sub"] == "user-u1" and payload["video"]["room"] == "appt-a1"


@pytest.mark.parametrize("status", ["Completed", "No-show", "Cancelled", "Rejected"])
def test_closed_statuses_cannot_join(world, status):
    tid, ttok, uid, utok, aid = _setup(world, status=status)
    assert _join(world, utok, aid).status_code == 409
