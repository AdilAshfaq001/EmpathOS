"""M3 profile and availability, M4 booking and appointment actions
(sections 3.12, 3.14), on the in-memory backends."""
import threading
from datetime import datetime, timedelta, timezone

import pytest

from app.firebase import DELETE_FIELD
from app.routers import profile

EVERY_DAY = {d: [{"start": "10:00", "end": "13:00"}] for d in
             ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]}
GOOD_PROFILE = {"title": "Clinical psychologist", "yearsExperience": 9,
                "about": "I help students and young adults with stress, anxiety and sleep.",
                "specialties": ["Anxiety", "anxiety ", "Sleep"], "gender": "female", "languages": ["English", "Urdu"], "sessionFee": 3000}


def _schedule(w, tok, weekly=EVERY_DAY, **kw):
    return w.api.put("/therapists/me/schedule", headers=w.h(tok),
                     json={"sessionMinutes": 50, "bufferMinutes": 10, "weekly": weekly, **kw})


# ----------------------------------------------------------------------------- M3
def test_profile_schedule_publish_flow(world):
    tid, tok = world.therapist(status="Under review", published=False)
    world.db.document(f"therapists/{tid}").update({"profile": {"fullName": "Dr. Ayesha Khan"}, "bookingRules": DELETE_FIELD})
    assert world.api.put("/therapists/me/profile", headers=world.h(tok), json=GOOD_PROFILE).status_code == 200
    prof = world.db.raw(f"therapists/{tid}")["profile"]
    assert prof["specialties"] == ["Anxiety", "Sleep"] and prof["fullName"] == "Dr. Ayesha Khan"
    r = _schedule(world, tok)
    assert r.status_code == 200 and 81 <= r.json()["freeSlots"] <= 84
    assert world.api.post("/therapists/me/publish", headers=world.h(tok), json={"published": True}).status_code == 403
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Verified"})
    r = world.post(tok, "/therapists/me/publish", published=True)
    assert r.status_code == 400 and "booking rules" in r.json()["detail"]
    world.ok(tok, "/therapists/me/booking-rules")
    assert world.ok(tok, "/therapists/me/publish", published=True)["published"] is True
    world.db.document(f"therapists/{tid}").update({"published": False, "profile.sessionFee": None})
    r = world.post(tok, "/therapists/me/publish", published=True)
    assert r.status_code == 400 and "a session fee" in r.json()["detail"]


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
                      json={"title": "Clinical psychologist", "about": "short", "specialties": ["x"], "gender": "female", "languages": ["y"]})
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


def test_a_live_profile_from_before_the_gender_question_can_still_be_edited(world):
    tid, tok = world.therapist()
    _schedule(world, tok)
    world.db.document(f"therapists/{tid}").update({"profile.gender": DELETE_FIELD})
    assert _schedule(world, tok).status_code == 200
    put = lambda **kw: world.api.put("/therapists/me/profile", headers=world.h(tok), json={**GOOD_PROFILE, **kw})
    assert put(gender="male").status_code == 200 and world.db.raw(f"therapists/{tid}")["profile"]["gender"] == "male"
    assert "gender" in put(gender="").json()["detail"]  # once answered it stays answered
    assert put(gender="x").status_code == 422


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


@pytest.mark.parametrize("change", [
    {"published": False}, {"verificationStatus": "Expired"}, {"profile.sessionFee": None},
    {"bookingRules": DELETE_FIELD}, {"bookingsPausedUntil": datetime(2999, 1, 1, tzinfo=timezone.utc)}])
def test_who_can_take_requests(world, booking, change):
    tid, ttok, uid, utok, sid, start = booking
    world.db.document(f"therapists/{tid}").update(change)
    r = _book(world, utok, tid, sid)
    assert r.status_code == 404 and "taking" in r.json()["detail"]


def test_client_reads_the_rules_before_the_first_request(world, booking):
    tid, ttok, uid, utok, sid, start = booking
    world.db.document(f"users/{uid}/consents/bookingRules").delete()
    assert _book(world, utok, tid, sid).status_code == 428
    assert world.slot_doc(tid, sid)["booked"] is False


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


def test_unverified_therapist_cannot_accept(world, booking):
    tid, ttok, uid, utok, sid, start = booking
    aid = _book(world, utok, tid, sid).json()["appointmentId"]
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Expired"})
    assert world.api.post(f"/appointments/{aid}/accept", headers=world.h(ttok)).status_code == 403


# ----------------------------------------------------------------------------- slot privacy
def test_public_slots_never_name_the_client(world, booking):
    """Slots are publicly readable, so every step may only mark them booked, never
    say who booked them."""
    tid, ttok, uid, utok, sid, start = booking
    aid = _book(world, utok, tid, sid).json()["appointmentId"]
    others = [world.slot(tid, start + timedelta(days=d)) for d in (1, 2)]
    world.ok(ttok, f"/appointments/{aid}/offer", slotIds=others, note="Evening?")
    world.ok(utok, f"/appointments/{aid}/pick", slotId=others[0])
    world.ok(utok, f"/appointments/{aid}/pay", amount=3000)
    world.ok(utok, f"/appointments/{aid}/reschedule", slotId=others[1])
    slots = world.db.dump(f"therapists/{tid}/availability/")
    assert all(set(d) <= {"start", "end", "booked", "appointmentId"} and uid not in str(d) for d in slots.values())


def test_a_new_session_length_never_overlaps_a_held_time(world):
    tid, tok = world.therapist()
    _schedule(world, tok)
    path = sorted(world.db.dump(f"therapists/{tid}/availability/"))[10]  # some 50-minute slot
    world.db.document(path).update({"booked": True, "appointmentId": "a1"})
    held = world.db.raw(path)
    r = world.api.put("/therapists/me/schedule", headers=world.h(tok),
                      json={"sessionMinutes": 30, "bufferMinutes": 0, "weekly": EVERY_DAY})
    assert r.status_code == 200
    clash = [p for p, d in world.db.dump(f"therapists/{tid}/availability/").items()
             if p != path and d["start"] < held["end"] and held["start"] < d["end"]]
    assert clash == [] and world.db.raw(path) == held


def test_migration_converts_old_slots_once(world, booking):
    from scripts import migrate_slots

    tid, ttok, uid, utok, sid, start = booking
    a = world.slot(tid, start + timedelta(days=4))
    b = world.slot(tid, start + timedelta(days=5))
    pa, pb, ps = (f"therapists/{tid}/availability/{x}" for x in (a, b, sid))
    world.db.document(pa).set({"start": start, "end": start, "bookedBy": uid, "appointmentId": "x"})
    world.db.document(pb).set({"start": start, "end": start, "bookedBy": None})
    world.db.document(ps).update({"booked": DELETE_FIELD})  # very old: neither field
    dry = migrate_slots.migrate()
    assert dry["toChange"] == 3 and "bookedBy" in world.db.raw(pa)  # dry run writes nothing
    r = migrate_slots.migrate(apply=True)
    assert r["changed"] == 3 and r["booked"] == 1 and r["free"] == 2
    assert world.db.raw(pa) == {"start": start, "end": start, "booked": True, "appointmentId": "x"}
    assert world.db.raw(pb)["booked"] is False and "bookedBy" not in world.db.raw(pb)
    assert world.db.raw(ps)["booked"] is False
    assert migrate_slots.migrate(apply=True)["changed"] == 0


# ----------------------------------------------------------------------------- photo
def _png(w, h, pad=0):
    import struct, zlib
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", b"\x00" * pad) + chunk(b"IEND", b"")


def _jpeg(w, h):
    app0 = b"\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
    sof = b"\xff\xc0\x00\x11\x08" + h.to_bytes(2, "big") + w.to_bytes(2, "big") + b"\x03" + b"\x01\x22\x00\x02\x11\x01\x03\x11\x01"
    return b"\xff\xd8" + app0 + sof + b"\xff\xd9"


def _upload(w, tok, data, name="me.jpg"):
    return w.api.post("/therapists/me/photo", headers=w.h(tok), files={"file": (name, data, "image/jpeg")})


def test_reads_the_size_of_jpeg_and_png():
    assert profile.image_size(_jpeg(512, 400)) == ("image/jpeg", 512, 400)
    assert profile.image_size(_png(300, 512)) == ("image/png", 300, 512)


def test_photo_upload_change_and_remove(world):
    tid, tok = world.therapist()
    r = _upload(world, tok, _jpeg(512, 512))
    assert r.status_code == 200 and r.json() == {"photoVersion": 1}
    doc = world.db.raw(f"therapists/{tid}/public/photo")
    assert doc["mime"] == "image/jpeg" and doc["version"] == 1 and doc["data"] == _jpeg(512, 512)
    assert world.db.raw(f"therapists/{tid}")["photoVersion"] == 1
    # A new picture replaces it, and the version moves on so the app fetches it again.
    assert _upload(world, tok, _png(512, 512), "me.png").json() == {"photoVersion": 2}
    assert world.db.raw(f"therapists/{tid}/public/photo")["mime"] == "image/png"
    r = world.api.delete("/therapists/me/photo", headers=world.h(tok))
    assert r.status_code == 200 and r.json() == {"photoVersion": None}
    assert world.db.raw(f"therapists/{tid}/public/photo") is None
    assert "photoVersion" not in world.db.raw(f"therapists/{tid}")
    # Removing twice changes nothing, and a photo added later gets a higher version,
    # not 1 again: otherwise an open app would keep showing the removed one.
    assert world.api.delete("/therapists/me/photo", headers=world.h(tok)).status_code == 200
    assert _upload(world, tok, _jpeg(512, 512)).json() == {"photoVersion": 3}
    assert world.db.raw(f"therapists/{tid}")["photoVersion"] == 3


@pytest.mark.parametrize("data, says", [
    (b"", "empty"),
    (b"%PDF-1.7 not a picture" * 10, "JPG or PNG"),
    (b"GIF89a" + b"\x00" * 100, "JPG or PNG"),
    (_jpeg(100, 512), "too small"),
    (_png(2000, 1500), "at most 1024"),
    (_png(512, 512, pad=310 * 1024), "under 300 KB"),
], ids=["empty", "pdf", "gif", "small", "wide", "heavy"])
def test_photo_rejects_wrong_files(world, data, says):
    tid, tok = world.therapist()
    r = _upload(world, tok, data)
    assert r.status_code == 400 and says in r.json()["detail"]
    assert world.db.raw(f"therapists/{tid}/public/photo") is None


def test_only_therapists_set_a_photo(world):
    _, ctok = world.client()
    assert _upload(world, ctok, _jpeg(512, 512)).status_code == 403
