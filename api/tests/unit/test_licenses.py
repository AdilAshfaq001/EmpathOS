"""PMDC registrations running out: reminders, hiding the profile, telling booked
clients, and renewing (app/licenses.py)."""
from datetime import datetime, time, timedelta, timezone

import pytest

from app import appointments as ap
from app import licenses
from tests.unit.test_admin import PMDC
from tests.unit.test_onboarding import pdf

D = timedelta(days=1)


def midnight(d):
    return datetime.combine(d, time(), tzinfo=timezone.utc)


@pytest.fixture
def psy(world, clock):
    """A live psychiatrist; `left(n)` sets how many days their registration has."""
    clock.at = clock.at.replace(hour=7)  # noon in Pakistan: both calendars show the same day
    tid, tok = world.therapist("Dr. Omar Siddiqui", profession="psychiatrist")
    ref = world.db.document(f"therapists/{tid}")
    ref.update({"currentCaseId": "c1"})
    world.db.document(f"therapists/{tid}/credentials/c1").set({"track": "PMDC", "fields": PMDC})

    def left(n):
        ref.update({"licenseExpiry": midnight(clock.at.astimezone(ap.TZ).date() + n * D)})

    def send(data=None):
        return world.api.post("/therapists/me/renewal", headers=world.h(tok),
                              files={"file": ("pmdc.pdf", data or pdf(), "application/pdf")})

    return type("Psy", (), {"tid": tid, "tok": tok, "left": staticmethod(left), "send": staticmethod(send),
                            "doc": staticmethod(lambda: world.db.raw(f"therapists/{tid}"))})


def test_reminders_at_30_7_and_1_days_once_each(world, clock, psy):
    psy.left(31)
    assert licenses.check_all(clock.at)["reminded"] == 0
    for _ in range(31):  # every day until the last one, which is still valid
        clock.go(days=1)
        licenses.check_all(clock.at)
        licenses.check_all(clock.at)
    assert sorted(n["payload"]["days"] for n in world.notifications(psy.tid, "license_expiring")) == [1, 7, 30]
    assert psy.doc()["published"] and not psy.doc().get("licenseExpired")


def test_a_server_that_was_off_sends_one_reminder(world, clock, psy):
    psy.left(5)
    licenses.check_all(clock.at)
    assert [n["payload"]["days"] for n in world.notifications(psy.tid, "license_expiring")] == [5]


def test_expiry_hides_stops_bookings_and_keeps_booked_sessions(world, clock, psy):
    uid, utok = world.client()
    booked, _ = world.book(psy.tid, psy.tok, utok, clock.at + 5 * D)
    asked, _ = world.request(psy.tid, utok, clock.at + 6 * D)
    psy.left(-1)
    # The booking check doesn't wait for the hourly job.
    sid = world.slot(psy.tid, clock.at + 7 * D)
    assert world.post(utok, "/appointments", therapistId=psy.tid, slotId=sid).status_code in (404, 409)
    assert licenses.check_all(clock.at)["expired"] == 1 and licenses.check_all(clock.at)["expired"] == 0
    t = psy.doc()
    assert (t["published"], t["licenseExpired"], t["verificationStatus"]) == (False, True, "Verified")
    assert world.appt(booked)["status"] == "Confirmed" and world.appt(asked)["status"] == "Cancelled"
    assert [n["payload"]["appointmentId"] for n in world.notifications(uid, "therapist_license")] == [booked]
    assert len(world.notifications(psy.tid, "license_expired")) == 1
    r = world.api.post("/therapists/me/publish", headers=world.h(psy.tok), json={"published": True})
    assert r.status_code == 403 and "expired" in r.json()["detail"]


def test_psychologists_never_expire(world, clock):
    tid, _ = world.therapist()
    licenses.check_all(clock.at)
    assert world.db.raw(f"therapists/{tid}")["published"] and not world.notifications(tid)


def test_renewing_brings_the_profile_back(world, clock, psy):
    _, admin = world.admin()
    h = world.h(admin)
    psy.left(-1)
    licenses.check_all(clock.at)
    assert psy.send().status_code == 201
    assert psy.send().status_code == 409  # already with the team
    assert world.api.get("/admin/cases", headers=h).json()["counts"]["renewals"] == 1
    [row] = world.api.get("/admin/renewals", headers=h).json()["renewals"]
    assert row["therapistId"] == psy.tid and row["expired"] is True
    one = world.api.get(f"/admin/renewals/{psy.tid}", headers=h).json()
    assert one["fields"]["pmdcNumber"] == PMDC["pmdcNumber"]
    doc = world.api.get(f"/admin/therapists/{psy.tid}/files/{one['file']['id']}", headers=h)
    assert doc.content.startswith(b"%PDF")

    def decide(**body):
        return world.api.post(f"/admin/renewals/{psy.tid}/decision", headers=h, json={"reason": "On the register", **body})

    new = (clock.at + 700 * D).date()
    assert decide(approve=True, licenseExpiry=new.isoformat()).status_code == 400  # not checked
    assert decide(approve=True, registerChecked=True, licenseExpiry=clock.at.date().isoformat()).status_code == 400
    assert decide(approve=True, registerChecked=True, licenseExpiry=new.isoformat()).json() == {
        "status": "Approved", "published": True}
    t = psy.doc()
    assert t["published"] and not t["licenseExpired"] and t["licenseExpiry"] == midnight(new)
    assert "hiddenByExpiry" not in t
    assert world.notifications(psy.tid, "license_renewed")[0]["payload"]["live"] is True
    assert decide(approve=False).status_code == 409
    assert licenses.check_all(clock.at) == {"reminded": 0, "expired": 0}


def test_a_declined_renewal_says_why_privately_and_can_be_sent_again(world, clock, psy):
    _, admin = world.admin()
    psy.left(10)
    assert psy.send(b"not a pdf").status_code == 400
    assert psy.send().status_code == 201
    r = world.api.post(f"/admin/renewals/{psy.tid}/decision", headers=world.h(admin),
                       json={"approve": False, "reason": "This is last year's certificate"})
    assert r.json() == {"status": "Declined"}
    assert world.db.raw(f"therapists/{psy.tid}/private/renewal")["reason"] == "This is last year's certificate"
    assert "last year" not in str(psy.doc())  # the therapist document is public
    assert world.notifications(psy.tid, "license_declined")[0]["payload"]["reason"] == "This is last year's certificate"
    assert psy.send().status_code == 201


def test_who_can_renew(world, clock, psy):
    psy.left(100)
    assert "60 days" in psy.send().json()["detail"]
    _, other = world.therapist()  # a psychologist
    r = world.api.post("/therapists/me/renewal", headers=world.h(other), files={"file": ("a.pdf", pdf(), "application/pdf")})
    assert r.status_code == 409
    assert world.api.get("/admin/renewals", headers=world.h(psy.tok)).status_code == 403
