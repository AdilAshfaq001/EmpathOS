"""The booking, cancellation and rescheduling policy (Version 2) as plain functions.

Every deadline, refund percentage, broken-session weight and score band lives here
and nowhere else. Nothing in this file reads the clock or the database: callers
pass the times in. Section numbers refer to the policy in files/booking/.
"""
from __future__ import annotations

from datetime import datetime, timedelta

VERSION = 2  # what clients and therapists agree to; raise it when the rules change

MIN, HOUR, DAY = timedelta(minutes=1), timedelta(hours=1), timedelta(days=1)

REPLY_TIME = 24 * HOUR  # section 1: the therapist's answer
PAY_TIME = 12 * HOUR
PAY_BEFORE_START = 1 * HOUR
PAY_AT_LEAST = 30 * MIN
MAX_OFFERED = 3  # section 2
NOTE_MAX = 200
FULL_REFUND_BEFORE = 24 * HOUR  # section 4
NO_REFUND_FROM = 2 * HOUR
MOVE_REPLY_TIME = 12 * HOUR  # section 5
MOVE_CUTOFF = 2 * HOUR
LOCK_TIME = 2 * HOUR
EARLY = 3 * DAY  # sections 6 and 7
NO_SHOW_WEIGHT = 2.0
EARLY_END = 5 * MIN  # ending this close to the planned end is normal
END_ASK_ANSWER = 1 * MIN  # ending early with the client in the call: they have this long to say yes
END_ASK_AGAIN = 2 * MIN  # after a no (or no answer), the therapist can ask again this much later
CLIENT_GONE = 5 * MIN  # the client counts as gone after this long out of the call
SCORE_DAYS = 90  # section 8
MIN_SESSIONS = 10
SUSPEND_BROKEN = 3.0
SUSPEND_DAYS = (30, 90, 365)  # then permanent
REFUND_WORKING_DAYS = 5  # section 3
AUTO_END_AFTER = 15 * MIN  # nobody pressed End: the session ends by itself this long after the booked end

FOREVER = datetime.fromisoformat("9999-01-01T00:00:00+00:00")


# ---------------------------------------------------------------- deadlines
def reply_by(asked: datetime, start: datetime) -> datetime:
    """Section 1: 24 hrs to answer a request, or before it starts."""
    return min(asked + REPLY_TIME, start)


def pay_by(accepted: datetime, start: datetime) -> datetime:
    """Section 1: 12 hrs, or 1 hr before the session if sooner; at least 30 min,
    never past the start."""
    return min(max(min(accepted + PAY_TIME, start - PAY_BEFORE_START), accepted + PAY_AT_LEAST), start)


def grace_until(paid: datetime, start: datetime) -> datetime | None:
    """Section 4: the full-refund window after paying for a session that is close."""
    left = start - paid
    if left > FULL_REFUND_BEFORE:
        return None
    if left >= NO_REFUND_FROM:
        return paid + HOUR
    return min(paid + 15 * MIN, start)


def move_reply_by(asked: datetime, start: datetime, wanted: datetime) -> datetime:
    """Section 5: 12 hrs to answer a reschedule request, or 2 hrs before the session.
    A request for a time that passes first has nothing left to accept."""
    return min(asked + MOVE_REPLY_TIME, start - MOVE_CUTOFF, wanted)


def can_move(at: datetime, start: datetime) -> bool:
    return start - at > MOVE_CUTOFF


def lock_until(ended: datetime, start: datetime) -> datetime:
    return min(ended + LOCK_TIME, start)


# ---------------------------------------------------------------- refunds
def refund_percent(a: dict, at: datetime) -> tuple[int, str]:
    """What the client gets back if they cancel `a` at `at`, and why (section 4).
    The best of: the normal rate, the short-notice window, the rate locked when they
    asked to reschedule (section 5), and a full refund while the therapist is the
    one asking to move the session (section 6). After the client's own reschedule was
    accepted, never more than the rate when they asked (`refundCap`, section 5)."""
    left = a["start"] - at
    if left > FULL_REFUND_BEFORE:
        best = (100, "over_24h")
    elif left >= NO_REFUND_FROM:
        best = (50, "24h_to_2h")
    else:
        best = (0, "under_2h")
    if a.get("graceUntil") and at < a["graceUntil"] and best[0] < 100:
        best = (100, "grace")
    change, lock = a.get("change") or {}, a.get("lockedRefund") or {}
    if change.get("by") == "user" and change.get("percent", 0) > best[0]:
        best = (change["percent"], "locked")
    if lock and at < lock["until"] and lock["percent"] > best[0]:
        best = (lock["percent"], "locked")
    cap = a.get("refundCap")
    if cap is not None and best[0] > cap:
        best = (cap, "capped")
    if change.get("by") == "therapist" and best[0] < 100:
        best = (100, "therapist_asked")
    return best


def split(fee: int, percent: int) -> tuple[int, int]:
    """(back to the client, to the therapist) in whole rupees. An odd rupee goes
    to the client."""
    refund = -(-fee * percent // 100)
    return refund, fee - refund


def refund_timeline(a: dict, at: datetime) -> list[dict]:
    """How the refund changes from now until the session ("Why this amount?")."""
    start = a["start"]
    lock = a.get("lockedRefund") or {}
    cuts = {a.get("graceUntil"), start - FULL_REFUND_BEFORE, start - NO_REFUND_FROM + timedelta(microseconds=1),
            lock.get("until")}
    points = [at, *sorted(c for c in cuts if c and at < c < start), start]
    out: list[dict] = []
    for frm, to in zip(points, points[1:]):
        p = refund_percent(a, frm)[0]
        if out and out[-1]["percent"] == p:
            out[-1]["until"] = to
        else:
            out.append({"from": frm, "until": to, "percent": p})
    return out


def working_days_after(at: datetime, days: int = REFUND_WORKING_DAYS) -> datetime:
    while days:
        at += DAY
        days -= at.weekday() < 5
    return at


# ---------------------------------------------------------------- early starts
def running(a: dict) -> tuple[datetime, datetime]:
    """When the session really runs, as (start, planned end). The room opens before the
    booked time; if both were in the call by then, the session started at that moment and
    its full length ends that much sooner. Otherwise it's the booked time: a late start
    doesn't push the end back. Used for ending a session and walking out. No-shows,
    reminders, cancelling and the automatic end keep the booked time."""
    start, end, both = a["start"], a["end"], a.get("togetherAt")
    return (both, both + (end - start)) if both and both < start else (start, end)


# ---------------------------------------------------------------- broken sessions
def cancel_weight(at: datetime, start: datetime) -> float:
    """Section 7; also a reschedule the client declined (section 6)."""
    left = start - at
    return 0.25 if left > EARLY else 0.5 if left >= DAY else 1.0


def moved_weight(at: datetime, start: datetime) -> float:
    """Section 6: the client accepted the therapist's new time."""
    return 0.5 if start - at < DAY else 0.0


def early_end(start: datetime, end: datetime, stopped: datetime) -> dict | None:
    """Stopping more than 5 minutes before the planned end (not in the policy; DEVIATIONS.md).
    The therapist can only end early when the client agrees in the call, or has left it.
    If the therapist walks out instead, this is what it costs: the share of the fee for
    the missed time goes back to the client, and it counts as half a broken session, or a
    whole one when more than half of the session was missed."""
    if end - stopped <= EARLY_END:
        return None
    missed = min(end - stopped, end - start)
    return {"minutes": round(missed / MIN), "percent": -(-missed * 100 // (end - start)),
            "weight": 1.0 if missed * 2 > end - start else 0.5}


# ---------------------------------------------------------------- reliability score
def score(sessions: int, broken: float) -> float | None:
    """Section 8: the share that wasn't broken, or None before 10 sessions."""
    if sessions < MIN_SESSIONS:
        return None
    return max(0.0, round((sessions - broken) / sessions * 100, 1))


def band(sessions: int, broken: float) -> str:
    """new (no badge) | green | orange | red (warning) | suspend."""
    s = score(sessions, broken)
    if s is None:
        return "new"
    if s >= 98:
        return "green"
    if s >= 95:
        return "orange"
    return "suspend" if s < 90 and broken >= SUSPEND_BROKEN else "red"


def suspension_until(nth: int, at: datetime) -> datetime:
    """The nth suspension (1-based) starting at `at`; the fourth is permanent."""
    return at + timedelta(days=SUSPEND_DAYS[nth - 1]) if nth <= len(SUSPEND_DAYS) else FOREVER
