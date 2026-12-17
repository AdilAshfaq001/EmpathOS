"""M5-M7 against the real project and LiveKit Cloud.

One story, in order: Sara books a session that starts in a minute and a half,
the therapist accepts, both join a real LiveKit room with camera and microphone
(synthetic tracks), attendance comes from LiveKit, the therapist writes
encrypted notes during the call and ends it, the room closes, Sara rates it.
Then: finalize and addenda, follow-ups carried to the next session, signed
webhooks, the no-show clock, journals shared and revoked under the Firestore
rules, templates, another therapist walled off, and suspension.

Shortcuts, each standing in for something outside the backend:
* the bookable time is written directly (a schedule only makes whole-hour slots);
* the webhook and no-show appointments are written directly (they test what
  LiveKit and the clock do, not booking);
* journal topics are written with the Admin SDK (the AI pipeline does that);
* the second therapist is marked Verified directly (review is covered in test_01).
"""
from __future__ import annotations

import base64
import hashlib
import secrets
import time
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import jwt
import pytest
from google.protobuf.json_format import MessageToJson
from livekit import api as lk
from livekit import rtc

from app import appointments as ap
from app import security, video
from app.config import get_settings
from app.firebase import db
from scripts.live import Peer, Rest, reshare, revoke, share, share_id

pytestmark = [
    pytest.mark.system,
    pytest.mark.skipif(not video.configured(), reason="LiveKit isn't configured in api/.env"),
]

LEAD = timedelta(seconds=90)  # the live session starts this long after booking
SOAP = ("<h3>Subjective</h3><p>Exam stress; sleeping 5 hours a night.</p>"
        "<h3>Plan</h3><ul><li><p>Wind-down routine</p></li></ul>")


def wait_until(pred, timeout=25.0, every=0.5):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        v = pred()
        if v:
            return v
        time.sleep(every)
    return pred()


@pytest.fixture(scope="module")
def S(live):
    """Shared state for the story: accounts, then ids as the steps create them."""
    admin = live.admin()
    t = live.therapist("Dr. Sys Therapist", "therapist")
    live.verify(t, admin)
    other = live.therapist("Dr. Sys Other", "other")  # stays Draft until the walled-off test
    s = SimpleNamespace(live=live, api=live.api, admin=admin, t=t, other=other,
                        sara=live.client("Sara"), bilal=live.client("Bilal"), peers=[])
    yield s
    for p in s.peers:
        p.close()


def need(s, *names):
    missing = [n for n in names if not hasattr(s, n)]
    if missing:
        pytest.skip(f"an earlier step didn't finish ({', '.join(missing)})")


# ============================================================================ M5: video sessions
def test_m5_join_checks_and_room_tokens(S):
    api, t, sara = S.api, S.t, S.sara
    start = (datetime.now(timezone.utc) + LEAD).replace(microsecond=0)
    sid = S.live.slot(t, start)
    r = api.post("/appointments", headers=sara.h, json={"therapistId": t.uid, "slotId": sid, "note": "Exam stress"})
    assert r.status_code == 201, r.text
    aid = r.json()["appointmentId"]
    booked = S.live.accept_and_pay(aid, t, sara)
    assert booked["sessionNumber"] == 1, booked
    S.aid, S.start, S.nid = aid, start, booked["notebookId"]

    r = api.post(f"/notebooks/{S.nid}/pages/{aid}/finalize", headers=t.h)
    assert r.status_code == 409 and "once the session has started" in r.text, r.text

    # only the two people in the appointment can join
    assert api.post(f"/appointments/{aid}/join", headers=S.bilal.h).status_code == 404
    assert api.post(f"/appointments/{aid}/join", headers=S.other.h).status_code == 404
    assert api.post(f"/appointments/{aid}/join", headers=S.admin.h).status_code == 403

    r = api.post(f"/appointments/{aid}/join", headers=sara.h)
    assert r.status_code == 200, r.text
    j = r.json()
    assert j["status"] == "Ready" and j["room"] == f"appt-{aid}" and j["side"] == "user"
    assert j["identity"] == f"user-{sara.uid}" and j["otherIdentity"] == f"therapist-{t.uid}"
    assert j["otherName"] == "Dr. Sys Therapist" and j["url"].startswith("wss://")
    s = get_settings()
    claims = jwt.decode(j["token"], s.livekit_api_secret, algorithms=["HS256"], issuer=s.livekit_api_key)
    assert claims["sub"] == f"user-{sara.uid}"
    assert claims["video"]["room"] == f"appt-{aid}" and claims["video"]["roomJoin"] is True
    assert not claims["video"].get("roomAdmin") and not claims["video"].get("roomCreate")
    assert claims["exp"] - time.time() <= video.TOKEN_TTL.total_seconds() + 5  # short-lived
    assert s.livekit_api_secret not in r.text
    S.sara_join = j

    r = api.post(f"/appointments/{aid}/join", headers=t.h)
    assert r.status_code == 200 and r.json()["side"] == "therapist", r.text
    S.t_join = r.json()
    assert S.live.appt(aid)["roomName"] == f"appt-{aid}"


def test_m5_live_call_attendance_comes_from_livekit(S):
    need(S, "sara_join", "t_join")
    api, aid = S.api, S.aid
    pt, ps = Peer("therapist"), Peer("sara")
    S.peers += [pt, ps]
    pt.connect(S.t_join["url"], S.t_join["token"])
    ps.connect(S.sara_join["url"], S.sara_join["token"])
    sara_id, t_id = S.sara_join["identity"], S.t_join["identity"]
    assert pt.wait_for(lambda: pt.remote().get(sara_id) == {"camera", "microphone"}), pt.remote()
    assert ps.wait_for(lambda: ps.remote().get(t_id) == {"camera", "microphone"}), ps.remote()

    def presence():
        r = api.post(f"/appointments/{aid}/presence", headers=S.t.h)
        assert r.status_code == 200, r.text
        return r.json()

    # A two-person room. Only the backend can mint tokens, and only for these two,
    # but LiveKit Cloud doesn't enforce max_participants, so attendance checks
    # remove anyone else who gets in (here: a token minted with the secret).
    intruder = Peer("intruder")
    S.peers.append(intruder)
    intruder.connect(S.t_join["url"], video.join_token(aid, "user", "intruder", "Intruder"), tracks=False)
    p = wait_until(lambda: (x := presence())["status"] == "In progress" and x)
    assert p and p["presence"] == {"user": True, "therapist": True}, p
    assert intruder.disconnected.wait(20), "intruder still in the room"
    assert intruder.disconnect_reason == rtc.DisconnectReason.PARTICIPANT_REMOVED
    assert wait_until(lambda: video.present_identities(aid) == {sara_id, t_id}), video.present_identities(aid)
    assert "user-intruder" not in pt.remote()
    a = S.live.appt(aid)
    assert a["userJoinedAt"] and a["therapistJoinedAt"] and a["startedAt"]
    kinds = [(e.get("type"), e.get("who")) for e in
             (x.to_dict() for x in db().collection(f"appointments/{aid}/events").stream())]
    assert ("join", "user") in kinds and ("join", "therapist") in kinds

    # Sara's connection drops: the session keeps running; she can come back
    ps.disconnect()
    p = wait_until(lambda: (x := presence())["presence"].get("user") is False and x)
    assert p and p["status"] == "In progress" and p["presence"]["therapist"] is True, p
    r = api.post(f"/appointments/{aid}/join", headers=S.sara.h)
    assert r.status_code == 200 and r.json()["status"] == "In progress", r.text
    back = Peer("sara-again")
    S.peers.append(back)
    back.connect(r.json()["url"], r.json()["token"])
    assert pt.wait_for(lambda: sara_id in pt.remote())
    p = wait_until(lambda: (x := presence())["presence"].get("user") is True and x)
    assert p, "rejoin not seen"
    S.call = SimpleNamespace(therapist=pt, sara=back)


def test_m6_notes_during_the_call_are_encrypted(S):
    need(S, "nid")
    api, t, nid, aid = S.api, S.t, S.nid, S.aid
    r = api.get("/notebooks", headers=t.h)
    row = next(n for n in r.json()["notebooks"] if n["id"] == nid)
    assert row["clientDisplayName"] == "Sara" and row["pageCount"] == 1 and row["sessionPages"] == 1

    r = api.get(f"/notebooks/{nid}", headers=t.h)
    assert r.status_code == 200 and r.json()["clientId"] == S.sara.uid
    page = r.json()["pages"][0]
    assert page["id"] == aid and page["type"] == "session" and page["sessionNumber"] == 1
    assert page["title"].startswith("Session 1")

    r = api.get(f"/notebooks/{nid}/pages/{aid}", headers=t.h)
    assert r.status_code == 200 and r.json()["content"] == "" and r.json()["rev"] == 0

    r = api.put(f"/notebooks/{nid}/pages/{aid}", headers=t.h,
                json={"content": SOAP, "rev": 0, "tags": ["Sleep", " anxiety "], "template": "SOAP"})
    assert r.status_code == 200 and r.json()["rev"] == 1, r.text
    r = api.get(f"/notebooks/{nid}/pages/{aid}", headers=t.h)
    assert r.json()["content"] == SOAP and r.json()["tags"] == ["sleep", "anxiety"] and r.json()["edited"] is True

    r = api.put(f"/notebooks/{nid}/pages/{aid}", headers=t.h, json={"content": "<p>old tab</p>", "rev": 0})
    assert r.status_code == 409 and "another window" in r.text
    r = api.put(f"/notebooks/{nid}/pages/{aid}", headers=t.h, json={"content": SOAP, "rev": 1, "title": "Mine"})
    assert r.status_code == 409 and "set automatically" in r.text

    raw = db().document(f"notebooks/{nid}/pages/{aid}").get().to_dict()
    assert b"Exam stress" not in bytes(raw["contentEnc"]) and raw.get("keyVersion")
    assert "content" not in raw and "text" not in raw

    # nobody reads notebooks from the client SDK, not even their owner
    assert t.rest.get(f"notebooks/{nid}").status_code == 403
    assert t.rest.get(f"notebooks/{nid}/pages/{aid}").status_code == 403
    assert S.sara.rest.get(f"notebooks/{nid}/pages/{aid}").status_code == 403
    assert api.get("/notebooks", headers=S.other.h).status_code == 403  # not verified
    assert api.get("/notebooks", headers=S.sara.h).status_code == 403

    # free pages keep earlier versions
    r = api.post(f"/notebooks/{nid}/pages", headers=t.h,
                 json={"title": "Background", "content": "<p>Lives with mother.</p>", "tags": ["family"]})
    assert r.status_code == 201, r.text
    S.free = r.json()["id"]
    r = api.put(f"/notebooks/{nid}/pages/{S.free}", headers=t.h,
                json={"content": "<p>Lives with mother and sister.</p>", "rev": 0, "title": "Family background"})
    assert r.status_code == 200, r.text
    vs = api.get(f"/notebooks/{nid}/pages/{S.free}/versions", headers=t.h).json()["versions"]
    assert len(vs) == 1 and vs[0]["title"] == "Background"
    v = api.get(f"/notebooks/{nid}/pages/{S.free}/versions/{vs[0]['id']}", headers=t.h).json()
    assert v["content"] == "<p>Lives with mother.</p>"

    # pinned summary, with its history
    assert api.put(f"/notebooks/{nid}/summary", headers=t.h, json={"text": "Second-year student, exam stress."}).status_code == 200
    assert api.put(f"/notebooks/{nid}/summary", headers=t.h,
                   json={"text": "Second-year student, exam stress, sleeps 5 hours."}).status_code == 200
    assert api.get(f"/notebooks/{nid}", headers=t.h).json()["pinnedSummary"] == "Second-year student, exam stress, sleeps 5 hours."
    vs = api.get(f"/notebooks/{nid}/summary/versions", headers=t.h).json()["versions"]
    assert [x["text"] for x in vs] == ["Second-year student, exam stress."]

    r = api.post(f"/notebooks/{nid}/followups", headers=t.h, json={"text": "Ask about the sleep diary", "pageId": aid})
    assert r.status_code == 201, r.text
    S.fid = r.json()["id"]

    entries = api.get("/notebooks/search-text", headers=t.h).json()["entries"]
    mine = [e for e in entries if e["notebookId"] == nid]
    assert any(e["pageId"] == aid and "sleeping 5 hours" in e["text"] and "<" not in e["text"] for e in mine)
    assert any(e["pageId"] is None and e["title"] == "Pinned summary" for e in mine)


def test_m5_therapist_ends_the_session_and_the_room_closes(S):
    need(S, "call")
    api, aid = S.api, S.aid
    assert api.post(f"/appointments/{aid}/end", headers=S.sara.h).status_code == 403
    # the first 15 minutes are the no-show period: nobody can end it yet
    r = api.post(f"/appointments/{aid}/end", headers=S.t.h)
    assert r.status_code == 409 and "first 15 minutes" in r.text, r.text
    # as if the session had started 20 minutes ago: ending early now asks Sara, who is in the call
    now = datetime.now(timezone.utc)
    db().document(f"appointments/{aid}").update({"start": now - timedelta(minutes=20), "end": now + timedelta(minutes=30)})
    r = api.post(f"/appointments/{aid}/end", headers=S.t.h)
    assert r.status_code == 200 and r.json()["status"] == "asked", r.text
    a = S.live.appt(aid)
    assert a["status"] == "In progress" and a["endRequest"]["state"] == "asked", a  # on until she says yes
    assert api.post(f"/appointments/{aid}/end-answer", headers=S.t.h, json={"agreed": True}).status_code == 403
    r = api.post(f"/appointments/{aid}/end-answer", headers=S.sara.h, json={"agreed": True})
    assert r.status_code == 200 and r.json() == {"state": "agreed", "status": "Completed"}, r.text
    for peer in (S.call.therapist, S.call.sara):
        assert peer.disconnected.wait(20), f"{peer.label} still connected"
        assert peer.disconnect_reason == rtc.DisconnectReason.ROOM_DELETED
    assert video.present_identities(aid) is None
    a = S.live.appt(aid)
    assert a["status"] == "Completed" and a["endedBy"] == "therapist" and a["presence"] == {"user": False, "therapist": False}
    assert a["earlyEnd"]["state"] == "agreed" and a["money"]["payout"] == a["fee"], a  # paid in full, nothing to claim later

    for who in (S.sara, S.t):
        r = api.post(f"/appointments/{aid}/join", headers=who.h)
        assert r.status_code == 409 and "ended" in r.text, r.text
    assert api.post(f"/appointments/{aid}/presence", headers=S.sara.h).json()["status"] == "Completed"
    assert api.post(f"/appointments/{aid}/end", headers=S.t.h).status_code == 409
    assert any(n["type"] == "session_ended" for n in S.live.notes_for(S.sara.uid))


    assert api.post(f"/appointments/{aid}/rating", headers=S.t.h, json={"stars": 5}).status_code == 403
    assert api.post(f"/appointments/{aid}/rating", headers=S.sara.h, json={"stars": 6}).status_code == 422
    r = api.post(f"/appointments/{aid}/rating", headers=S.sara.h, json={"stars": 5, "text": "Calm and patient."})
    assert r.status_code == 200, r.text
    assert api.post(f"/appointments/{aid}/rating", headers=S.sara.h, json={"stars": 4}).status_code == 409

    # the notebook stays open after the call
    r = api.put(f"/notebooks/{S.nid}/pages/{aid}", headers=S.t.h, json={"content": SOAP + "<p>After the call.</p>", "rev": 1})
    assert r.status_code == 200 and r.json()["rev"] == 2, r.text
    S.ended = True


# ============================================================================ M6: finalize, addenda, follow-ups
def test_m6_finalize_addenda_and_follow_ups_carry_over(S):
    need(S, "nid", "fid")
    api, t, nid, aid = S.api, S.t, S.nid, S.aid
    left = (S.start - datetime.now(timezone.utc)).total_seconds()
    if left > 0:
        time.sleep(left + 1)  # session pages are finalized once the session has started

    r = api.post(f"/notebooks/{nid}/pages/{aid}/finalize", headers=t.h)
    assert r.status_code == 200, r.text
    assert api.post(f"/notebooks/{nid}/pages/{aid}/finalize", headers=t.h).status_code == 409
    r = api.put(f"/notebooks/{nid}/pages/{aid}", headers=t.h, json={"content": "<p>sneaky edit</p>"})
    assert r.status_code == 409 and "Add an addendum" in r.text
    r = api.post(f"/notebooks/{nid}/pages/{aid}/addenda", headers=t.h, json={"text": "Mother called to confirm attendance."})
    assert r.status_code == 201, r.text
    pg = api.get(f"/notebooks/{nid}/pages/{aid}", headers=t.h).json()
    assert pg["status"] == "finalized" and pg["addendaCount"] == 1
    assert [x["text"] for x in pg["addenda"]] == ["Mother called to confirm attendance."]
    assert "After the call." in pg["content"]  # the locked text is kept as it was
    assert api.post(f"/notebooks/{nid}/pages/{S.free}/finalize", headers=t.h).status_code == 409
    assert api.post(f"/notebooks/{nid}/pages/{S.free}/addenda", headers=t.h, json={"text": "x"}).status_code == 409

    # session 2: the open follow-up from session 1 is carried onto its page
    sid = S.live.slot(t, (datetime.now(timezone.utc) + timedelta(days=3)).replace(minute=7, second=0, microsecond=0))
    r = api.post("/appointments", headers=S.sara.h, json={"therapistId": t.uid, "slotId": sid})
    assert r.status_code == 201, r.text
    S.aid2 = r.json()["appointmentId"]
    booked = S.live.accept_and_pay(S.aid2, t, S.sara)
    assert booked["sessionNumber"] == 2 and booked["notebookId"] == nid, booked

    p2 = api.get(f"/notebooks/{nid}/pages/{S.aid2}", headers=t.h).json()
    assert p2["sessionNumber"] == 2
    assert [f["text"] for f in p2["followUps"]["carried"]] == ["Ask about the sleep diary"]
    assert p2["followUps"]["added"] == []

    r = api.patch(f"/notebooks/{nid}/followups/{S.fid}", headers=t.h, json={"done": True, "pageId": S.aid2})
    assert r.status_code == 200, r.text
    p1 = api.get(f"/notebooks/{nid}/pages/{aid}", headers=t.h).json()
    assert [(f["text"], f["done"], f["donePageId"]) for f in p1["followUps"]["added"]] == \
        [("Ask about the sleep diary", True, S.aid2)]
    p2 = api.get(f"/notebooks/{nid}/pages/{S.aid2}", headers=t.h).json()
    assert [f["done"] for f in p2["followUps"]["carried"]] == [True]  # ticked here, so still shown here

    r = api.post(f"/notebooks/{nid}/followups", headers=t.h, json={"text": "Temporary", "pageId": S.aid2})
    fid2 = r.json()["id"]
    assert api.delete(f"/notebooks/{nid}/followups/{fid2}", headers=t.h).status_code == 200
    assert api.delete(f"/notebooks/{nid}/followups/{fid2}", headers=t.h).status_code == 404
    raw = db().document(f"notebooks/{nid}/followUps/{S.fid}").get().to_dict()
    assert b"sleep diary" not in bytes(raw["textEnc"])

    row = next(n for n in api.get("/notebooks", headers=t.h).json()["notebooks"] if n["id"] == nid)
    assert row["pageCount"] == 3 and row["openFollowUps"] == 0 and set(row["tags"]) >= {"sleep", "anxiety", "family"}


# ============================================================================ M5: webhooks and the clock
def _signed(event, secret=None):
    s = get_settings()
    body = MessageToJson(event)
    digest = base64.b64encode(hashlib.sha256(body.encode()).digest()).decode()
    return body, lk.AccessToken(s.livekit_api_key, secret or s.livekit_api_secret).with_sha256(digest).to_jwt()


def _event(kind, aid, identity=None, eid=None):
    ev = lk.WebhookEvent(event=kind, id=eid or f"EV_sys_{secrets.token_hex(4)}", room=lk.Room(name=video.room_name(aid)))
    if identity:
        ev.participant.CopyFrom(lk.ParticipantInfo(identity=identity))
    return ev


def test_m5_signed_webhooks_drive_attendance(S):
    api, live = S.api, S.live
    aid = live.seed_appointment(S.t, S.sara)

    def post(ev, secret=None):
        body, token = _signed(ev, secret)
        return api.post("/webhooks/livekit", content=body, headers={"Authorization": token})

    first = _event("participant_joined", aid, f"user-{S.sara.uid}")
    r = post(first)
    assert r.status_code == 200 and r.json()["handled"] == "participant_joined", r.text
    assert post(_event("participant_joined", aid, f"therapist-{S.t.uid}")).status_code == 200
    a = live.appt(aid)
    assert a["status"] == "In progress" and a["presence"] == {"user": True, "therapist": True}
    n_events = len(list(db().collection(f"appointments/{aid}/events").stream()))
    assert post(first).status_code == 200  # LiveKit retries: same event id, no change
    assert len(list(db().collection(f"appointments/{aid}/events").stream())) == n_events

    r = post(_event("participant_left", aid, f"user-{S.sara.uid}"), secret="not-the-secret-" + "x" * 30)
    assert r.status_code == 401
    r = post(_event("participant_joined", aid, f"user-{S.bilal.uid}"))
    assert r.json()["handled"] == "removed"  # not this appointment's client: taken out, not counted
    assert live.appt(aid)["presence"] == {"user": True, "therapist": True}
    assert post(_event("participant_left", aid, f"user-{S.sara.uid}")).status_code == 200
    assert live.appt(aid)["presence"]["user"] is False

    assert post(_event("room_finished", aid)).json()["handled"] == "room_finished"
    a = live.appt(aid)
    assert a["roomClosedAt"] and a["status"] == "In progress"  # never ended because of time or an empty room
    assert any(n["type"] == "session_room_closed" and n["payload"]["appointmentId"] == aid
               for n in live.notes_for(S.t.uid))


def test_m5_no_show_recorded_by_the_clock(S):
    live = S.live
    at = datetime.now(timezone.utc)
    aid = live.seed_appointment(S.t, S.bilal, start=at - timedelta(minutes=20),
                                therapistJoinedAt=at - timedelta(minutes=19))
    early = live.seed_appointment(S.t, S.bilal, start=at - timedelta(minutes=5), status="Ready")
    # No backend ran before this test, which the ticker would rightly call an outage (nobody
    # is blamed). Say it was up, and put the real record back afterwards.
    beat = db().collection("config").document("heartbeat")
    before = beat.get().to_dict()
    beat.set({"at": at})
    try:
        ap.tick()
    finally:
        beat.set(before) if before else beat.delete()
    a = live.appt(aid)
    assert a["status"] == "No-show" and a["noShowBy"] == "user", a
    assert live.appt(early)["status"] == "Ready"  # still inside the 15-minute grace period
    for uid in (S.bilal.uid, S.t.uid):
        assert any(n["type"] == "appointment_no_show" and n["payload"]["appointmentId"] == aid
                   for n in live.notes_for(uid))


# ============================================================================ M7: shared records
def test_m7_journals_and_shares_follow_the_rules(S):
    sara, bilal, t = S.sara, S.bilal, S.t
    jid = "j" + secrets.token_hex(6)
    jpath = f"users/{sara.uid}/journals/{jid}"
    r = sara.rest.create(jpath, {"title": "After the mock exam", "text": "I thought it would go worse. Slept badly."},
                         server_time=["createdAt"])
    assert r.status_code == 200, r.text
    S.jid = jid
    assert sara.rest.create(f"users/{sara.uid}/journals/long", {"text": "x" * 20001}).status_code == 403
    assert bilal.rest.get(jpath).status_code == 403
    assert t.rest.get(jpath).status_code == 403  # therapists read shared items only through the backend
    spoken = f"users/{sara.uid}/journals/v{secrets.token_hex(4)}"  # a spoken entry: text heard on the phone
    r = sara.rest.create(spoken, {"text": "Went for a walk.", "source": "voice", "clientId": spoken.rsplit("/", 1)[1]},
                         server_time=["createdAt"])
    assert r.status_code == 200, r.text
    assert sara.rest.update(spoken, {"source": "text"}).status_code == 403  # the source never changes
    assert sara.rest.delete(spoken).status_code == 200
    refused = {  # section 3.9: the app writes text (typed or spoken); only the backend writes topics
        "audio": {"text": "x", "source": "audio"},
        "an unknown field": {"text": "x", "mood": "sad"},
        "topics from the app": {"text": "x", "topics": {"stressors": ["Me"], "events": [], "version": 1}},
        "a finished analysis from the app": {"text": "x", "analysisStatus": "done"},
        "a clientId that isn't the id": {"text": "x", "clientId": "other"},
        "a version that isn't a number": {"text": "x", "version": "2"},
    }
    for why, data in refused.items():
        r = sara.rest.create(f"users/{sara.uid}/journals/bad{secrets.token_hex(3)}", data)
        assert r.status_code == 403, f"journal with {why} was allowed"
    for why, data in {"topics": {"topics": {"stressors": ["Me"], "events": [], "version": 1}},
                      "createdAt": {"createdAt": datetime(2026, 1, 1, tzinfo=timezone.utc)},
                      "a done status": {"analysisStatus": "done"}}.items():
        assert sara.rest.update(jpath, data).status_code == 403, f"the app changed {why}"
    r = sara.rest.update(jpath, {"text": "I thought it would go worse. Slept badly.", "version": 1,
                                 "analysisStatus": "pending"}, server_time=["editedAt"])
    assert r.status_code == 200, r.text  # an edit asks for fresh topics
    db().document(jpath).update({"topics": {"stressors": ["Exams", "Sleep"], "events": ["Mock exam"], "version": 1},
                                 "analysisStatus": "done"})  # what the backend's Gemini step writes

    W = Rest.write
    sh = share_id(sara.uid, t.uid, "journal", jid)
    good = {"userId": sara.uid, "therapistId": t.uid, "itemType": "journal", "itemRef": jid, "revokedAt": None}
    bad = {
        "a journal that doesn't exist": (share_id(sara.uid, t.uid, "journal", "nope"), {**good, "itemRef": "nope"}, ["sharedAt"]),
        "an id that doesn't match": (f"{t.uid}_{sara.uid}_journal_{jid}", good, ["sharedAt"]),
        "someone else's name on it": (share_id(bilal.uid, t.uid, "journal", jid), {**good, "userId": bilal.uid}, ["sharedAt"]),
        "an extra field": (sh, {**good, "note": "hi"}, ["sharedAt"]),
        "a back-dated time": (sh, {**good, "sharedAt": datetime(2026, 1, 1, tzinfo=timezone.utc)}, []),
        "an unverified therapist": (share_id(sara.uid, S.other.uid, "journal", jid), {**good, "therapistId": S.other.uid}, ["sharedAt"]),
        "a category with an item": (share_id(sara.uid, t.uid, "trends", jid), {**good, "itemType": "trends"}, ["sharedAt"]),
        "an unknown kind": (share_id(sara.uid, t.uid, "voice", "all"), {**good, "itemType": "voice", "itemRef": "all"}, ["sharedAt"]),
    }
    for why, (doc_id, data, st) in bad.items():
        r = sara.rest.commit(W(f"shares/{doc_id}", data, server_time=st, exists=False))
        assert r.status_code == 403, f"share with {why} was allowed: {r.text[:200]}"
    r = t.rest.commit(W(f"shares/{sh}", good, server_time=["sharedAt"], exists=False))
    assert r.status_code == 403  # only the client shares

    assert share(sara.rest, sara.uid, t.uid, "journal", jid).status_code == 200
    assert share(sara.rest, sara.uid, t.uid, "trends").status_code == 200
    assert sara.rest.get(f"shares/{sh}").status_code == 200
    assert t.rest.get(f"shares/{sh}").status_code == 200
    assert bilal.rest.get(f"shares/{sh}").status_code == 403
    assert S.other.rest.get(f"shares/{sh}").status_code == 403
    r = sara.rest.update(f"shares/{sh}", {"therapistId": S.other.uid})
    assert r.status_code == 403  # a share can't be moved to someone else
    assert sara.rest.delete(f"shares/{sh}").status_code == 403  # revoked, never deleted (audit)


def test_m7_therapist_sees_only_what_is_shared(S):
    need(S, "jid", "ended")
    api, t, sara = S.api, S.t, S.sara
    rows = api.get("/clients", headers=t.h).json()["clients"]
    row = next(c for c in rows if c["uid"] == sara.uid)
    assert row["displayName"] == "Sara" and row["sessions"] == 1
    assert row["shared"] == {"journals": 1, "newJournals": 1, "insightCards": False, "trends": True}
    assert row["ratings"] == {"count": 1, "average": 5.0} and row["notebookId"] == S.nid
    assert all(c["uid"] != S.bilal.uid or c["sessions"] == 0 for c in rows)

    r = api.get(f"/clients/{sara.uid}", headers=t.h)
    assert r.status_code == 200, r.text
    d = r.json()
    assert [(j["id"], j["title"]) for j in d["journals"]] == [(S.jid, "After the mock exam")]
    assert d["categories"] == ["trends"] and d["notebookId"] == S.nid
    assert d["pinnedSummary"]["text"] == "Second-year student, exam stress, sleeps 5 hours."
    assert any(x["id"] == S.aid and x["status"] == "Completed" and x["rating"] == 5 for x in d["sessionsList"])
    assert "@example.com" not in r.text, "client contact details must never reach the therapist"

    r = api.get(f"/clients/{sara.uid}/journals/{S.jid}", headers=t.h)
    assert r.status_code == 200, r.text
    j = r.json()
    assert j["text"].startswith("I thought it would go worse")
    assert sorted(j["insights"]["stressors"]) == ["Exams", "Sleep"] and j["insights"]["events"] == ["Mock exam"]

    recent = api.get("/clients/shares/recent", headers=t.h).json()["shares"]
    kinds = {(x["clientUid"], x["itemType"], x["title"]) for x in recent}
    assert (sara.uid, "journal", "After the mock exam") in kinds and (sara.uid, "trends", None) in kinds

    assert api.get(f"/clients/{sara.uid}", headers=S.sara.h).status_code == 403
    assert api.get(f"/clients/{sara.uid}/journals/{S.jid}", headers=S.other.h).status_code == 403  # unverified


def test_m7_revoke_reshare_and_delete(S):
    need(S, "jid")
    api, t, sara, jid = S.api, S.t, S.sara, S.jid
    sh = share_id(sara.uid, t.uid, "journal", jid)
    assert revoke(sara.rest, sara.uid, t.uid, "journal", jid).status_code == 200
    assert t.rest.get(f"shares/{sh}").status_code == 403
    assert api.get(f"/clients/{sara.uid}/journals/{jid}", headers=t.h).status_code == 404
    assert api.get(f"/clients/{sara.uid}", headers=t.h).json()["journals"] == []
    assert all(x["itemType"] != "journal" for x in api.get("/clients/shares/recent", headers=t.h).json()["shares"])
    assert revoke(sara.rest, sara.uid, t.uid, "journal", jid).status_code == 403  # already revoked

    assert reshare(sara.rest, sara.uid, t.uid, "journal", jid).status_code == 200
    assert api.get(f"/clients/{sara.uid}/journals/{jid}", headers=t.h).status_code == 200
    raw = sara.rest.fields(f"shares/{sh}")
    assert raw["revokedAt"] is None and raw["sharedAt"]

    assert sara.rest.delete(f"users/{sara.uid}/journals/{jid}").status_code == 200
    assert api.get(f"/clients/{sara.uid}/journals/{jid}", headers=t.h).status_code == 404
    assert api.get(f"/clients/{sara.uid}", headers=t.h).json()["journals"] == []


# ============================================================================ M6: templates (W10)
def test_m6_templates_are_the_therapists_own(S):
    t = S.t
    base = f"therapists/{t.uid}/templates"
    sections = [{"heading": "Presenting concern", "hint": "In their own words"}, {"heading": "Goals", "hint": ""}]
    W = Rest.write
    r = t.rest.commit(W(f"{base}/intake", {"name": "Intake", "sections": sections}, server_time=["updatedAt"]))
    assert r.status_code == 200, r.text
    listed = t.rest.get(base)  # the portal lists them with onSnapshot
    assert listed.status_code == 200 and any(d["name"].endswith("/intake") for d in listed.json()["documents"])
    rejected = {
        "an extra field": {"name": "X", "sections": sections, "clientId": S.sara.uid},
        "no name": {"name": "", "sections": sections},
        "a long name": {"name": "x" * 61, "sections": sections},
        "13 sections": {"name": "Big", "sections": [{"heading": f"S{i}", "hint": ""} for i in range(13)]},
    }
    for why, data in rejected.items():
        assert t.rest.commit(W(f"{base}/bad", data, server_time=["updatedAt"])).status_code == 403, why
    assert S.sara.rest.commit(W(f"{base}/x", {"name": "X", "sections": []})).status_code == 403
    assert S.other.rest.get(f"{base}/intake").status_code == 403
    assert Rest(t.pre_tok).get(f"{base}/intake").status_code == 403  # 2FA not done
    r = t.rest.commit(W(f"{base}/intake", {"name": "Intake v2", "sections": sections[:1]}, server_time=["updatedAt"]))
    assert r.status_code == 200
    assert t.rest.fields(f"{base}/intake")["name"] == "Intake v2"
    assert t.rest.delete(f"{base}/intake").status_code == 200


# ============================================================================ isolation and suspension
def test_another_verified_therapist_is_walled_off(S):
    need(S, "nid", "aid2")
    api, o, nid = S.api, S.other, S.nid
    db().document(f"therapists/{o.uid}").update({"verificationStatus": "Verified"})
    security.forget(o.uid)  # written straight to Firestore; a real approval goes through /admin, which does this
    assert api.get("/notebooks", headers=o.h).json()["notebooks"] == []
    assert api.get(f"/notebooks/{nid}", headers=o.h).status_code == 404
    assert api.get(f"/notebooks/{nid}/pages/{S.aid}", headers=o.h).status_code == 404
    assert api.put(f"/notebooks/{nid}/summary", headers=o.h, json={"text": "mine now"}).status_code == 404
    assert api.post(f"/notebooks/{nid}/followups", headers=o.h, json={"text": "x"}).status_code == 404
    assert api.get(f"/clients/{S.sara.uid}", headers=o.h).status_code == 404
    assert api.post(f"/appointments/{S.aid2}/join", headers=o.h).status_code == 404
    assert api.post(f"/appointments/{S.aid2}/accept", headers=o.h).status_code == 404
    assert S.other.rest.get(f"appointments/{S.aid2}").status_code == 403
    assert S.other.rest.get(f"therapists/{S.t.uid}/templates/x").status_code == 403
    assert "Second-year" not in str(api.get("/notebooks/search-text", headers=o.h).json())


def test_suspension_blocks_notes_calls_and_new_shares(S):
    need(S, "aid2")
    api, t = S.api, S.t
    r = api.post(f"/admin/therapists/{t.uid}/suspend", headers=S.admin.h, json={"reason": "System test suspension"})
    assert r.status_code == 200, r.text
    assert api.get("/notebooks", headers=t.h).status_code in (401, 403)
    assert api.get("/clients", headers=t.h).status_code in (401, 403)
    assert api.post(f"/appointments/{S.aid2}/join", headers=S.sara.h).status_code in (409, 403)
    assert S.live.appt(S.aid2)["status"] == "Cancelled"
    assert share(S.sara.rest, S.sara.uid, t.uid, "insightCards").status_code == 403  # not Verified any more
    r = api.post(f"/admin/therapists/{t.uid}/restore", headers=S.admin.h, json={"reason": "System test restore"})
    assert r.status_code == 200 and r.json()["status"] == "Verified", r.text
    assert api.get("/notebooks", headers=t.h).status_code == 401  # signed out everywhere; must sign in again
