"""M3 profile and availability, M4 booking and appointment actions
(sections 3.12, 3.14), on the in-memory backends."""
import threading
from datetime import timedelta

import pytest

from app import appointments as ap
from app.firebase import DELETE_FIELD
from app.routers import profile

EVERY_DAY = {d: [{"start": "10:00", "end": "13:00", "mode": "online"}] for d in
             ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]}
GOOD_PROFILE = {"title": "Clinical psychologist", "yearsExperience": 9,
                "about": "I help students and young adults with stress, anxiety and sleep.",
                "specialties": ["Anxiety", "anxiety ", "Sleep"], "languages": ["English", "Urdu"], "sessionFee": 3000}


def _schedule(w, tok, weekly=EVERY_DAY, **kw):
    return w.api.put("/therapists/me/schedule", headers=w.h(tok),
                     json={"sessionMinutes": 50, "bufferMinutes": 10, "weekly": weekly, **kw})


# ----------------------------------------------------------------------------- M3
def test_profile_schedule_publish_flow(world):
    tid, tok = world.therapist(status="Under review", published=False)
    world.db.document(f"therapists/{tid}").update({"profile": {"fullName": "Dr. Ayesha Khan"}})
    assert world.api.put("/therapists/me/profile", headers=world.h(tok), json=GOOD_PROFILE).status_code == 200
    prof = world.db.raw(f"therapists/{tid}")["profile"]
    assert prof["specialties"] == ["Anxiety", "Sleep"] and prof["fullName"] == "Dr. Ayesha Khan"
    r = _schedule(world, tok)
    assert r.status_code == 200 and 81 <= r.json()["freeSlots"] <= 84
    assert world.api.post("/therapists/me/publish", headers=world.h(tok), json={"published": True}).status_code == 403
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Verified"})
    r = world.api.post("/therapists/me/publish", headers=world.h(tok), json={"published": True})
    assert r.status_code == 200 and r.json()["published"] is True


def test_overlapping_ranges_and_bad_times_rejected(world):
    tid, tok = world.therapist()
    assert _schedule(world, tok, {"mon": [{"start": "10:00", "end": "12:00"}, {"start": "11:00", "end": "13:00"}]}).status_code == 422
    assert _schedule(world, tok, {"mon": [{"start": "25:00", "end": "26:00"}]}).status_code == 422


def test_live_profile_cannot_become_incomplete(world):
    tid, tok = world.therapist()
    world.api.put("/therapists/me/profile", headers=world.h(tok), json=GOOD_PROFILE)
    _schedule(world, tok)
    world.api.post("/therapists/me/publish", headers=world.h(tok), json={"published": True})
    r = world.api.put("/therapists/me/profile", headers=world.h(tok),
                      json={"title": "Clinical psychologist", "about": "short", "specialties": ["x"], "languages": ["y"]})
    assert r.status_code == 400 and "live" in r.json()["detail"]
    assert _schedule(world, tok, {}).status_code == 400


def test_booked_slots_survive_schedule_changes(world):
    tid, tok = world.therapist(published=False)
    world.api.put("/therapists/me/profile", headers=world.h(tok), json=GOOD_PROFILE)
    _schedule(world, tok)
    slots = sorted(world.db.dump(f"therapists/{tid}/availability/"))
    booked = slots[5].rsplit("/", 1)[1]
    world.db.document(f"therapists/{tid}/availability/{booked}").update({"booked": True})
    r = _schedule(world, tok, {})
    left = [p.rsplit("/", 1)[1] for p in world.db.dump(f"therapists/{tid}/availability/")]
    assert r.status_code == 200 and left == [booked] and r.json()["bookedOutsideSchedule"] == [booked]


def test_daily_extension_job(world):
    tid, tok = world.therapist()
    _schedule(world, tok)
    before = len(world.db.dump(f"therapists/{tid}/availability/"))
    for p in list(world.db.dump(f"therapists/{tid}/availability/"))[-5:]:
        world.db.document(p).delete()
    assert profile.extend_all_slots() >= 1
    assert len(world.db.dump(f"therapists/{tid}/availability/")) == before


# ----------------------------------------------------------------------------- M4
@pytest.fixture
def booking(world):
    tid, ttok = world.therapist()
    uid, utok = world.client("Sara M.")
    start = world.now() + timedelta(days=1)
    sid = world.slot(tid, start)
    return tid, ttok, uid, utok, sid, start


def _book(w, tok, tid, sid, **kw):
    return w.api.post("/appointments", headers=w.h(tok), json={"therapistId": tid, "slotId": sid, **kw})


def test_user_init_sets_role_once(world):
    u = world.auth.create_user(email="new@example.com")
    tok = world.auth.sign_in(u.uid)
    assert world.api.post("/users/me/init", headers=world.h(tok), json={"displayName": "New"}).status_code == 200
    assert world.auth.get_user(u.uid).custom_claims == {"role": "user"}
    assert world.db.raw(f"users/{u.uid}")["displayName"] == "New"
    tid, ttok = world.therapist()
    assert world.api.post("/users/me/init", headers=world.h(ttok), json={"displayName": "x"}).status_code == 409


def test_booking_rules(world, booking):
    tid, ttok, uid, utok, sid, start = booking
    assert _book(world, ttok, tid, sid).status_code == 403  # therapists don't book
    assert _book(world, utok, tid, sid, mode="in_person").status_code == 400  # online-only slot
    r = _book(world, utok, tid, sid, note="Exam stress")
    assert r.status_code == 201 and r.json()["status"] == "Pending"
    aid = r.json()["appointmentId"]
    slot = world.db.raw(f"therapists/{tid}/availability/{sid}")
    assert slot["booked"] is True and slot["appointmentId"] == aid
    a = world.appt(aid)
    assert a["userDisplayName"] == "Sara M." and a["therapistName"] == "Dr. Ayesha Khan" and a["note"] == "Exam stress"
    other, otok = world.client("Bilal")
    assert _book(world, otok, tid, sid).status_code == 409
    dup = world.slot(tid, start + timedelta(minutes=10))
    assert _book(world, utok, tid, dup).status_code == 409  # overlaps her own session
    assert world.notifications(tid, "booking_request")


def test_both_slot_needs_mode_and_hidden_therapist_not_bookable(world, booking):
    tid, ttok, uid, utok, sid, start = booking
    both = world.slot(tid, start + timedelta(hours=3), mode="both")
    assert _book(world, utok, tid, both).status_code == 400
    assert _book(world, utok, tid, both, mode="in_person").status_code == 201
    world.db.document(f"therapists/{tid}").update({"published": False})
    later = world.slot(tid, start + timedelta(days=2))
    assert _book(world, utok, tid, later).status_code == 404


def test_same_slot_race_exactly_one_wins(world, booking):
    tid, ttok, uid, utok, sid, start = booking
    tokens = [utok] + [world.client(f"Racer {i}")[1] for i in range(5)]
    codes = []
    barrier = threading.Barrier(len(tokens))

    def go(tok):
        barrier.wait()
        codes.append(_book(world, tok, tid, sid).status_code)

    threads = [threading.Thread(target=go, args=(t,)) for t in tokens]
    [t.start() for t in threads]
    [t.join() for t in threads]
    assert sorted(codes) == [201] + [409] * 5


def test_accept_reject_cancel_reschedule(world, booking):
    tid, ttok, uid, utok, sid, start = booking
    aid = _book(world, utok, tid, sid).json()["appointmentId"]
    assert world.api.post(f"/appointments/{aid}/accept", headers=world.h(utok)).status_code == 403
    r = world.api.post(f"/appointments/{aid}/accept", headers=world.h(ttok))
    assert r.status_code == 200 and r.json()["sessionNumber"] == 1
    assert world.api.post(f"/appointments/{aid}/accept", headers=world.h(ttok)).status_code == 409
    assert world.notifications(uid, "booking_accepted")
    new_sid = world.slot(tid, start + timedelta(days=1))
    r = world.api.post(f"/appointments/{aid}/reschedule", headers=world.h(utok), json={"slotId": new_sid})
    assert r.status_code == 200 and world.appt(aid)["status"] == "Pending"
    assert world.db.raw(f"therapists/{tid}/availability/{sid}")["booked"] is False
    assert world.db.raw(f"therapists/{tid}/availability/{new_sid}")["booked"] is True
    r = world.api.post(f"/appointments/{aid}/reject", headers=world.h(ttok), json={"message": "Fully booked"})
    assert r.status_code == 200 and world.appt(aid)["rejectMessage"] == "Fully booked"
    assert world.db.raw(f"therapists/{tid}/availability/{new_sid}")["booked"] is False
    aid2 = _book(world, utok, tid, sid).json()["appointmentId"]
    world.api.post(f"/appointments/{aid2}/accept", headers=world.h(ttok))
    _, stranger = world.client("Stranger")
    assert world.api.post(f"/appointments/{aid2}/cancel", headers=world.h(stranger), json={}).status_code == 404
    r = world.api.post(f"/appointments/{aid2}/cancel", headers=world.h(ttok), json={"reason": "Unwell"})
    assert r.status_code == 200 and world.appt(aid2)["cancelledBy"] == "therapist"
    assert world.api.post(f"/appointments/{aid2}/cancel", headers=world.h(utok), json={}).status_code == 409
    assert world.notifications(uid, "appointment_cancelled")


def test_unverified_therapist_cannot_accept(world, booking):
    tid, ttok, uid, utok, sid, start = booking
    aid = _book(world, utok, tid, sid).json()["appointmentId"]
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Expired"})
    assert world.api.post(f"/appointments/{aid}/accept", headers=world.h(ttok)).status_code == 403


def test_in_person_close_out(world):
    tid, ttok = world.therapist()
    uid, _ = world.client()
    past = world.appointment(tid, uid, world.now() - timedelta(minutes=20), mode="in_person")
    recent = world.appointment(tid, uid, world.now() - timedelta(minutes=5), mode="in_person")
    future = world.appointment(tid, uid, world.now() + timedelta(minutes=30), mode="in_person")
    online = world.appointment(tid, uid, world.now() - timedelta(minutes=20), status="Ready")
    assert world.api.post(f"/appointments/{past}/complete", headers=world.h(ttok)).status_code == 200
    assert world.api.post(f"/appointments/{recent}/no-show", headers=world.h(ttok)).status_code == 409
    assert world.api.post(f"/appointments/{future}/complete", headers=world.h(ttok)).status_code == 409
    assert world.api.post(f"/appointments/{online}/complete", headers=world.h(ttok)).status_code == 400
    late = world.appointment(tid, uid, world.now() - timedelta(minutes=20), mode="in_person")
    assert world.api.post(f"/appointments/{late}/no-show", headers=world.h(ttok)).status_code == 200
    assert world.appt(late)["status"] == "No-show"


def test_unanswered_request_expires_at_start(world, booking):
    tid, ttok, uid, utok, sid, start = booking
    aid = _book(world, utok, tid, sid).json()["appointmentId"]
    world.db.document(f"appointments/{aid}").update({"start": world.now() - timedelta(minutes=1)})
    out = ap.tick()
    assert out["expired"] == 1
    a = world.appt(aid)
    assert a["status"] == "Cancelled" and a["cancelledBy"] == "system"
    assert world.db.raw(f"therapists/{tid}/availability/{sid}")["booked"] is False
    assert world.notifications(uid, "appointment_expired")


# ----------------------------------------------------------------------------- slot privacy
def test_public_slots_never_name_the_client(world, booking):
    """Slots are publicly readable, so booking, rescheduling, rejecting and
    cancelling may only ever mark them booked, never say who booked them."""
    tid, ttok, uid, utok, sid, start = booking
    aid = _book(world, utok, tid, sid).json()["appointmentId"]
    world.api.post(f"/appointments/{aid}/accept", headers=world.h(ttok))
    new_sid = world.slot(tid, start + timedelta(days=1))
    assert world.api.post(f"/appointments/{aid}/reschedule", headers=world.h(utok),
                          json={"slotId": new_sid}).status_code == 200
    third = world.slot(tid, start + timedelta(days=2))
    aid2 = _book(world, utok, tid, third).json()["appointmentId"]
    world.api.post(f"/appointments/{aid2}/cancel", headers=world.h(utok), json={})
    world.api.post(f"/appointments/{aid}/reject", headers=world.h(ttok), json={})
    aid3 = _book(world, utok, tid, sid).json()["appointmentId"]
    slots = world.db.dump(f"therapists/{tid}/availability/")
    assert slots and all("bookedBy" not in d and uid not in str(d) for d in slots.values()), slots
    assert slots[f"therapists/{tid}/availability/{sid}"]["booked"] is True
    assert slots[f"therapists/{tid}/availability/{sid}"]["appointmentId"] == aid3
    assert slots[f"therapists/{tid}/availability/{new_sid}"]["booked"] is False


def test_slots_from_before_the_privacy_fix_still_count_as_booked(world, booking):
    tid, ttok, uid, utok, sid, start = booking
    old = world.slot(tid, start + timedelta(days=3))
    path = f"therapists/{tid}/availability/{old}"
    world.db.document(path).set({**world.db.raw(path), "bookedBy": "u-old", "appointmentId": "a-old"})
    world.db.document(path).update({"booked": DELETE_FIELD})
    assert _book(world, utok, tid, old).status_code == 409
    ap.free_slot({"therapistId": tid, "slotId": old}, "a-old")
    freed = world.db.raw(path)
    assert freed["booked"] is False and "bookedBy" not in freed and "appointmentId" not in freed


def test_migration_converts_old_slots_once(world, booking):
    from scripts import migrate_slots

    tid, ttok, uid, utok, sid, start = booking
    a = world.slot(tid, start + timedelta(days=4))
    b = world.slot(tid, start + timedelta(days=5))
    pa, pb, ps = (f"therapists/{tid}/availability/{x}" for x in (a, b, sid))
    world.db.document(pa).set({"start": start, "end": start, "mode": "online", "bookedBy": uid, "appointmentId": "x"})
    world.db.document(pb).set({"start": start, "end": start, "mode": "online", "bookedBy": None})
    world.db.document(ps).update({"booked": DELETE_FIELD})  # very old: neither field
    dry = migrate_slots.migrate()
    assert dry["toChange"] == 3 and "bookedBy" in world.db.raw(pa)  # dry run writes nothing
    r = migrate_slots.migrate(apply=True)
    assert r["changed"] == 3 and r["booked"] == 1 and r["free"] == 2
    assert world.db.raw(pa) == {"start": start, "end": start, "mode": "online", "booked": True, "appointmentId": "x"}
    assert world.db.raw(pb)["booked"] is False and "bookedBy" not in world.db.raw(pb)
    assert world.db.raw(ps)["booked"] is False
    assert migrate_slots.migrate(apply=True)["changed"] == 0
