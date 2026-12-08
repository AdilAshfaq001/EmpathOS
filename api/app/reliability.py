"""Therapist reliability score and suspension (policy sections 6 to 8).

What broke a session is kept on the appointment itself (`broken`: what, weight,
when), written in the same transaction as the change. The score is worked out
from the therapist's appointments and copied to their public profile.

A suspension is tied to the therapist's CNIC, not the account: it's stored in
`identities/{fingerprint}` (backend only) and stops new bookings on every account
with that CNIC. It is separate from an admin suspension (verificationStatus):
the therapist can still sign in, and booked sessions still go ahead.
"""
from __future__ import annotations

import logging
from datetime import datetime, timedelta

from . import booking_rules as rules
from . import crypto
from .firebase import ArrayUnion, db, together, transactional

log = logging.getLogger("empathos.reliability")


def broken_item(what: str, weight: float, at: datetime, asked: datetime, start: datetime) -> dict:
    """what: cancelled | move_declined | moved | no_show | ended_early. `asked` is when the
    therapist acted (it decides the weight), `start` the session it was about."""
    return {"what": what, "weight": weight, "at": at, "asked": asked, "start": start}


# ---------------------------------------------------------------- identity (CNIC)
def _identity_ref(tid: str, t: dict):
    key = None
    if t.get("currentCaseId"):
        case = (db().collection("therapists").document(tid).collection("credentials")
                .document(t["currentCaseId"]).get())
        key = (case.to_dict() or {}).get("cnicHash") if case.exists else None
    return db().collection("identities").document(key or f"account-{tid}")


def link_identity(tid: str, cnic: str) -> str:
    """Remember that this account belongs to this CNIC. Returns the fingerprint."""
    key = crypto.fingerprint(cnic, "cnic")
    db().collection("identities").document(key).set({"therapistIds": ArrayUnion([tid])}, merge=True)
    return key


def suspensions(tid: str, t: dict) -> list[dict]:
    snap = _identity_ref(tid, t).get()
    return (snap.to_dict() or {}).get("suspensions", []) if snap.exists else []


def inherit(tid: str) -> None:
    """A new account with a known CNIC takes over a suspension that is still running."""
    ref = db().collection("therapists").document(tid)
    past = suspensions(tid, ref.get().to_dict() or {})
    if past:
        ref.update({"bookingsPausedUntil": past[-1]["until"]})


def paused(t: dict, at: datetime) -> bool:
    until = t.get("bookingsPausedUntil")
    return bool(until and at < until)


# ---------------------------------------------------------------- the score
def _cleared_before(past: list[dict], at: datetime) -> datetime | None:
    """Broken sessions up to the start of a finished suspension no longer count."""
    ended = [s["from"] for s in past if s["until"] <= at]
    return max(ended) if ended else None


def _appointments(tid: str) -> list:
    return list(db().collection("appointments").where("therapistId", "==", tid)
                .select(["paidAt", "settledAt", "uncounted", "broken", "userDisplayName"]).stream())


def measure(tid: str, past: list[dict], at: datetime, rows: list | None = None) -> dict:
    """Sessions and broken sessions in the last 90 days, with what counted."""
    since, cleared = at - timedelta(days=rules.SCORE_DAYS), _cleared_before(past, at)
    counted, items = set(), []
    for s in _appointments(tid) if rows is None else rows:
        a = s.to_dict()
        if not a.get("paidAt"):
            continue
        recent = [b for b in a.get("broken") or [] if b["at"] >= since]
        if recent or (a.get("settledAt") and a["settledAt"] >= since and not a.get("uncounted")):
            counted.add(s.id)
        for b in recent:
            if cleared is None or b["at"] > cleared:
                items.append({**b, "appointmentId": s.id, "client": a.get("userDisplayName") or "Client",
                              "leavesAt": b["at"] + timedelta(days=rules.SCORE_DAYS)})
    broken = sum(i["weight"] for i in items)
    return {"sessions": len(counted), "broken": broken, "score": rules.score(len(counted), broken),
            "band": rules.band(len(counted), broken), "items": sorted(items, key=lambda i: i["at"], reverse=True),
            "ids": counted}


def after(m: dict, aid: str, weight: float) -> dict:
    """The score if this booking were broken with this weight."""
    n, b = len(m["ids"] | {aid}) if weight else m["sessions"], m["broken"] + weight
    return {"score": rules.score(n, b), "band": rules.band(n, b)}


def refresh(tid: str, at: datetime) -> dict:
    """Recalculate, update the public profile, and warn or suspend if needed."""
    from . import appointments as ap  # notify(); appointments imports this module's users
    tref = db().collection("therapists").document(tid)
    snap = tref.get()
    if not snap.exists:
        return {}
    t = snap.to_dict()
    ident = _identity_ref(tid, t)
    isnap = ident.get()
    past = (isnap.to_dict() or {}).get("suspensions", []) if isnap.exists else []
    m = measure(tid, past, at)
    before = (t.get("reliability") or {}).get("band", "new")
    shown = "red" if m["band"] == "suspend" else m["band"]
    tref.update({"reliability": {"sessions": m["sessions"], "broken": m["broken"], "score": m["score"],
                                 "band": shown, "updatedAt": at}})
    running = past and past[-1]["until"] > at
    if m["band"] == "suspend" and not running:
        _suspend(tid, ident, m, at)
    elif shown == "red" and before != "red" and not running:
        ap.notify(tid, "reliability_warning", {"score": m["score"]})
    return m


def _suspend(tid: str, ident, m: dict, at: datetime) -> None:
    from . import appointments as ap
    from . import booking

    @transactional
    def run(tx):
        snap = ident.get(transaction=tx)
        d = (snap.to_dict() or {}) if snap.exists else {}
        past = d.get("suspensions", [])
        if past and past[-1]["until"] > at:
            return None  # another request got here first
        nth = len(past) + 1
        entry = {"nth": nth, "from": at, "until": rules.suspension_until(nth, at), "score": m["score"],
                 "broken": m["broken"], "therapistId": tid}
        ids = sorted(set(d.get("therapistIds", [])) | {tid})
        tx.set(ident, {**d, "therapistIds": ids, "suspensions": [*past, entry]})
        return entry, ids

    done = run(db().transaction())
    if not done:
        return
    entry, ids = done
    log.info("reliability suspension %s for %s account(s)", entry["nth"], len(ids))
    for other in ids:
        ref = db().collection("therapists").document(other)
        if not ref.get().exists:
            continue
        ref.update({"bookingsPausedUntil": entry["until"]})
        booking.close_open_requests(other, at)
        ap.notify(other, "reliability_suspended", {
            "nth": entry["nth"], "permanent": entry["until"] == rules.FOREVER,
            "until": None if entry["until"] == rules.FOREVER else ap.local_label(entry["until"])})


def refresh_all(at: datetime | None = None) -> int:
    """Daily: sessions leave the 90-day window and suspensions end."""
    from . import appointments as ap
    at, n = at or ap.now(), 0
    for snap in db().collection("therapists").where("verificationStatus", "==", "Verified").stream():
        refresh(snap.id, at)
        n += 1
    return n


def overview(tid: str, t: dict, at: datetime) -> dict:
    """The therapist's own view (portal, Reliability)."""
    past, rows = together(lambda read: read(), (lambda: suspensions(tid, t), lambda: _appointments(tid)))
    m = measure(tid, past, at, rows)
    m.pop("ids")
    current = past[-1] if past and past[-1]["until"] > at else None
    show = lambda s: {k: s[k] for k in ("nth", "from", "score", "broken")} | {
        "until": None if s["until"] == rules.FOREVER else s["until"], "permanent": s["until"] == rules.FOREVER}
    return {**m, "band": "red" if m["band"] == "suspend" else m["band"], "minSessions": rules.MIN_SESSIONS,
            "days": rules.SCORE_DAYS, "suspension": show(current) if current else None,
            "pastSuspensions": [show(s) for s in past if s is not current]}
