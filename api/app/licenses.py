"""PMDC registrations run out (SDS Module 12 FE-5; files/DEVIATIONS.md).

Only psychiatrists have an expiry date (`licenseExpiry`, set when an admin verifies
them): psychologists are verified by their degree, which doesn't run out.

The therapist is reminded 30, 7 and 1 days before. Once the date has passed, their
profile is hidden and new bookings stop; sessions already booked go ahead and those
clients are told. The account itself stays Verified, so the therapist keeps their
workspace and can hold the booked sessions. They send the renewed certificate from
Account and security, and an admin approves it with the new date.

`licenseExpired` and `renewalWaiting` are on the (public) therapist document. The
renewal itself, with any reason from the reviewer, is in private/renewal, which only
the therapist can read.
"""
from __future__ import annotations

import logging
from datetime import date, datetime, timedelta, timezone

from . import appointments as ap
from . import booking
from .firebase import DELETE_FIELD, SERVER_TIMESTAMP, db
from .security import VERIFIED

log = logging.getLogger("empathos")

REMIND_DAYS = (30, 7, 1)
RENEW_FROM_DAYS = 60  # how early a renewed certificate can be sent

WAITING, APPROVED, DECLINED = "Waiting", "Approved", "Declined"


def day_label(d: date) -> str:
    return f"{d.day} {d:%b %Y}"


def days_left(t: dict, at: datetime) -> int | None:
    """Days until the registration runs out; 0 is its last valid day, below 0 it has
    run out. None if there is no date. Counted in Pakistan time."""
    exp = t.get("licenseExpiry")
    return None if not exp else (exp.date() - at.astimezone(ap.TZ).date()).days


def expired(t: dict, at: datetime) -> bool:
    left = days_left(t, at)
    return left is not None and left < 0


def renewal_ref(tid: str):
    return db().collection("therapists").document(tid).collection("private").document("renewal")


def check_all(at: datetime | None = None) -> dict:
    """Runs every hour (main.py), and once when the server starts."""
    at = at or ap.now()
    out = {"reminded": 0, "expired": 0}
    soon = at + timedelta(days=max(REMIND_DAYS) + 2)
    for snap in db().collection("therapists").where("licenseExpiry", "<=", soon).stream():
        t = snap.to_dict()
        if t.get("verificationStatus") != VERIFIED:
            continue
        try:
            if expired(t, at):
                out["expired"] += _expire(snap.id, t, at)
            else:
                out["reminded"] += _remind(snap.id, t, at)
        except Exception:  # one bad record must not stop the others
            log.exception("licence check failed for therapist %s", snap.id)
    return out


def _remind(tid: str, t: dict, at: datetime) -> int:
    left, exp = days_left(t, at), t["licenseExpiry"].date()
    r = t.get("licenseReminded") or {}
    sent = r.get("days", []) if r.get("for") == exp.isoformat() else []
    due = [d for d in REMIND_DAYS if left <= d and d not in sent]
    if not due:
        return 0
    # one message, also when the server was off and several are due
    db().collection("therapists").document(tid).update(
        {"licenseReminded": {"for": exp.isoformat(), "days": sorted({*sent, *due}, reverse=True)}})
    if t.get("renewalWaiting"):
        return 0  # they've done their part
    ap.notify(tid, "license_expiring", {"days": left, "on": day_label(exp)})
    return 1


def _expire(tid: str, t: dict, at: datetime) -> int:
    if t.get("licenseExpired"):
        return 0
    exp = t["licenseExpiry"].date()
    db().collection("therapists").document(tid).update(
        {"licenseExpired": True, "hiddenByExpiry": bool(t.get("published")), "published": False,
         "updatedAt": SERVER_TIMESTAMP})
    booking.close_open_requests(tid, at)
    ap.notify(tid, "license_expired", {"on": day_label(exp), "waiting": bool(t.get("renewalWaiting"))})
    for snap in db().collection("appointments").where("therapistId", "==", tid).stream():
        a = snap.to_dict()
        if a["status"] in booking.BOOKED and a["start"] > at:
            ap.notify(a["userId"], "therapist_license", {
                "appointmentId": snap.id, "when": ap.local_label(a["start"]), "therapist": a.get("therapistName")})
    log.info("licence expired for therapist %s", tid)
    return 1


# ---------------------------------------------------------------- renewing
def renewal_block(t: dict, at: datetime) -> str | None:
    """Why this therapist can't send a renewed registration now, or None."""
    left = days_left(t, at)
    if t.get("verificationStatus") != VERIFIED or left is None:
        return "Only a verified PMDC registration can be renewed here."
    if t.get("renewalWaiting"):
        return "Your renewal is already with the review team."
    if left > RENEW_FROM_DAYS:
        return f"You can send a renewal from {RENEW_FROM_DAYS} days before your registration expires."
    return None


def submit(tid: str, file: dict) -> None:
    batch = db().batch()
    batch.set(renewal_ref(tid), {"status": WAITING, "fileId": file["id"], "fileName": file["name"],
                                 "submittedAt": SERVER_TIMESTAMP, "decidedAt": None, "reason": ""})
    batch.update(db().collection("therapists").document(tid),
                 {"renewalWaiting": True, "updatedAt": SERVER_TIMESTAMP})
    batch.commit()


def approve(tid: str, t: dict, until: date) -> dict:
    """The new date counts, and a profile that was hidden by the expiry is shown again."""
    back = bool(t.get("hiddenByExpiry"))
    upd = {"licenseExpiry": datetime.combine(until, datetime.min.time(), tzinfo=timezone.utc),
           "licenseExpired": False, "renewalWaiting": False, "hiddenByExpiry": DELETE_FIELD,
           "licenseReminded": DELETE_FIELD, "updatedAt": SERVER_TIMESTAMP}
    if back:
        upd["published"] = True
    batch = db().batch()
    batch.update(db().collection("therapists").document(tid), upd)
    batch.update(renewal_ref(tid), {"status": APPROVED, "decidedAt": SERVER_TIMESTAMP, "reason": ""})
    batch.commit()
    ap.notify(tid, "license_renewed", {"on": day_label(until), "live": back or bool(t.get("published"))})
    return {"status": APPROVED, "published": back or bool(t.get("published"))}


def decline(tid: str, reason: str) -> dict:
    batch = db().batch()
    batch.update(db().collection("therapists").document(tid), {"renewalWaiting": False, "updatedAt": SERVER_TIMESTAMP})
    batch.update(renewal_ref(tid), {"status": DECLINED, "decidedAt": SERVER_TIMESTAMP, "reason": reason})
    batch.commit()
    ap.notify(tid, "license_declined", {"reason": reason})
    return {"status": DECLINED}
