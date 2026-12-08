"""Session payments in demo mode (policy sections 3, 4 and 10).

No real money moves. Advances, refunds and therapist payouts are recorded in
`payments/{appointmentId}-{kind}` (backend only). The ids are fixed, and each
record is written in the same transaction as the booking change that caused it,
so nothing is ever recorded twice. Both sides see the totals as `money` on the
appointment.
"""
from __future__ import annotations

from datetime import datetime

from . import booking_rules as rules
from .firebase import db

METHOD = "easypaisa_demo"


def _record(tx, aid: str, a: dict, kind: str, amount: int, at: datetime, **extra) -> None:
    tx.set(db().collection("payments").document(f"{aid}-{kind}"), {
        "appointmentId": aid, "userId": a["userId"], "therapistId": a["therapistId"],
        "kind": kind, "amount": amount, "method": METHOD, "demo": True, "at": at, **extra,
    })


def take_advance(tx, aid: str, a: dict, at: datetime) -> dict:
    """Hold the session fee. Returns the fields to set on the appointment."""
    _record(tx, aid, a, "advance", a["fee"], at)
    return {"paidAt": at, "money": {"paid": a["fee"], "refund": 0, "payout": 0, "held": a["fee"]}}


def settle(tx, aid: str, a: dict, refund_percent: int, at: datetime) -> dict:
    """Split the held fee, once. Returns the fields to set on the appointment
    (nothing if it was never paid, or is already settled)."""
    if not a.get("paidAt") or a.get("settledAt"):
        return {}
    refund, payout = rules.split(a["fee"], refund_percent)
    money = {"paid": a["fee"], "refund": refund, "payout": payout, "held": 0, "refundPercent": refund_percent}
    if refund:
        money["refundBy"] = rules.working_days_after(at)
        _record(tx, aid, a, "refund", refund, at, dueBy=money["refundBy"], percent=refund_percent)
    if payout:
        _record(tx, aid, a, "payout", payout, at)
    return {"money": money, "settledAt": at}
