"""Booking, offers, payment, cancelling and rescheduling (booking policy, Version 2).

One appointment document moves through:

  Pending (requested) -> Offered (the therapist suggested up to 3 other times)
                      -> Accepted (agreed, waiting for payment)
                      -> Confirmed (paid: booked) -> Ready -> In progress -> Completed

A booked session can carry one open change (`change`): the client asked to move it,
or the therapist did. The session stays where it is until both sides agree.

Every action first applies any deadline that has passed (`bring_up_to_date`), so a
late ticker can't be used to act after a deadline. Each step is one transaction
over the appointment, its slots and the payment records. A slot held for a request,
an offer or a booking has `booked: true` and the appointment's id.
"""
from __future__ import annotations

from datetime import datetime, timedelta

from . import appointments as ap
from . import booking_rules as rules
from . import payments, reliability, video
from .firebase import DELETE_FIELD, SERVER_TIMESTAMP, db, transactional
from .notebooks import drop_unused_session_page, ensure_session_page, move_session_page
from .slots import slot_booked

BOOKED = (ap.CONFIRMED, ap.READY)


class Refused(Exception):
    """The action isn't possible (any more). The message is shown to the person."""


def ref(aid: str):
    return db().collection("appointments").document(aid)


def held_ids(a: dict) -> list[str]:
    """Every slot this appointment is holding."""
    ids = []
    if a["status"] == ap.OFFERED:
        ids += [s["slotId"] for s in (a.get("offer") or {}).get("slots", [])]
    elif a["status"] in ap.ACTIVE:
        ids.append(a["slotId"])
    ids += [s["slotId"] for s in (a.get("change") or {}).get("slots", [])]
    return list(dict.fromkeys(ids))


class Slots:
    """The slot documents one transaction needs, all read before any write."""

    def __init__(self, tx, aid: str, a: dict, extra=()):
        self.tx, self.aid = tx, aid
        self.snaps = {i: ap.slot_ref(a["therapistId"], i).get(transaction=tx)
                      for i in dict.fromkeys([*held_ids(a), *extra])}

    def _mine(self, snap) -> bool:
        return snap.exists and slot_booked(snap.to_dict()) and snap.to_dict().get("appointmentId") == self.aid

    def take(self, slot_id: str, at: datetime) -> dict:
        snap = self.snaps[slot_id]
        if not snap.exists:
            raise Refused("That time is no longer available.")
        d, mine = snap.to_dict(), self._mine(snap)
        if slot_booked(d) and not mine:
            raise Refused("Someone just booked that time. Please pick another.")
        if d["start"] <= at:
            raise Refused("That time has already started.")
        if not mine:
            # Slots are public: mark them taken without saying who took them.
            self.tx.update(snap.reference, {"booked": True, "appointmentId": self.aid})
        return {"slotId": slot_id, "start": d["start"], "end": d["end"]}

    def keep_only(self, *ids: str) -> None:
        """Free every slot this appointment holds except these."""
        for i, snap in self.snaps.items():
            if i not in ids and self._mine(snap):
                self.tx.update(snap.reference, {"booked": False, "appointmentId": DELETE_FIELD})


class After:
    """What has to happen once the transaction has committed."""

    def __init__(self, a: dict, aid: str):
        self.a, self.aid = a, aid
        self.notes: list[tuple[str, str, dict]] = []
        self.drop_page = False
        self.moved_to: datetime | None = None
        self.score = False
        self.close_room = False

    def tell(self, who: str, kind: str, **payload) -> "After":
        uid = self.a["userId" if who == "user" else "therapistId"]
        name = {"therapist": self.a.get("therapistName")} if who == "user" else {"client": self.a.get("userDisplayName")}
        self.notes.append((uid, kind, {"appointmentId": self.aid, "when": ap.local_label(self.a["start"]),
                                       **name, **payload}))
        return self

    def run(self, at: datetime) -> None:
        if self.drop_page:
            drop_unused_session_page(self.aid, self.a)
        if self.moved_to:
            move_session_page(self.aid, self.a, self.moved_to)
        if self.close_room and self.a.get("roomName") and video.configured():
            try:
                video.close_room(self.aid)
            except Exception:  # best effort: the status already blocks new joins
                pass
        for uid, kind, payload in self.notes:
            ap.notify(uid, kind, payload)
        if self.score:
            reliability.refresh(self.a["therapistId"], at)


# ---------------------------------------------------------------- shared steps
CLEARED = {"offer": None, "change": None, "lockedRefund": None, "endRequest": None, "moveRejectMessage": None}


def _close(tx, aid, a, slots: Slots, reason: str, by: str, at: datetime, percent: int | None = None,
           status: str | None = None, **extra) -> dict:
    """End the appointment. `percent` is what the client gets back if they had paid."""
    slots.keep_only()
    upd = {"status": status or ap.CANCELLED, "closedReason": reason, "cancelledBy": by, "cancelledAt": at,
           **CLEARED, **extra, "updatedAt": SERVER_TIMESTAMP}
    if percent is not None:
        upd.update(payments.settle(tx, aid, a, percent, at))
    tx.update(ref(aid), upd)
    return upd


def _end_change(tx, aid, a, slots: Slots, ended: datetime | None, message: str = "") -> None:
    """The original booking stays. `ended` starts the client's 2 hrs at the locked
    rate, when the therapist's side ended the client's request (section 5). `message`:
    why the therapist declined it, shown on the client's appointment page."""""
    slots.keep_only(a["slotId"])
    lock = None
    if ended and a["change"]["by"] == "user":
        lock = {"percent": a["change"]["percent"], "until": rules.lock_until(ended, a["start"])}
    elif a["change"]["by"] == "therapist":
        lock = a.get("lockedRefund")  # a window from an earlier request of the client's keeps running
    tx.update(ref(aid), {"change": None, "lockedRefund": lock, "moveRejectMessage": message or None,
                         "updatedAt": SERVER_TIMESTAMP})


def _move_session(tx, aid, a, slots: Slots, slot_id: str, at: datetime) -> dict:
    """Both sides agreed: same booking, new time, the payment carries over."""
    s = slots.take(slot_id, at)
    slots.keep_only(slot_id)
    ch = a["change"]
    by = ch["by"]
    upd = {**s, **CLEARED, "status": ap.CONFIRMED, "previousStart": a["start"], "movedBy": by, "movedAt": at,
           "graceUntil": None, f"{by}Rescheduled": True, "reminders": DELETE_FIELD, "readyAt": None,
           # someone may have been waiting in the old session's room
           "userJoinedAt": None, "therapistJoinedAt": None, "togetherAt": None, "presence": {}, "roomName": None,
           "updatedAt": SERVER_TIMESTAMP}
    if by == "user" and ch["percent"] < 100:
        upd["refundCap"] = ch["percent"]  # moving it late doesn't bring back a full refund (section 5)
    if by == "therapist" and ch["weightMoved"]:
        upd["broken"] = [*(a.get("broken") or []),
                         reliability.broken_item("moved", ch["weightMoved"], at, ch["at"], a["start"])]
    tx.update(ref(aid), upd)
    return s


def _asked_by_client(a: dict) -> bool:
    """A client's reschedule request is waiting for the therapist's answer."""
    ch = a.get("change") or {}
    return a["status"] in BOOKED and ch.get("by") == "user" and ch.get("state") == "asked"


def _times_offered(a: dict) -> bool:
    """New times for a booked session are waiting for the client's answer."""
    return a["status"] in BOOKED and (a.get("change") or {}).get("state") == "offered"


# ---------------------------------------------------------------- deadlines
def is_due(a: dict, at: datetime) -> bool:
    """Whether a deadline of this appointment has passed and isn't applied yet."""
    st, ch = a["status"], a.get("change")
    if st == ap.PENDING:
        return at >= a.get("replyBy", a["start"])
    if st == ap.OFFERED:
        return any(s["start"] <= at for s in a["offer"]["slots"])
    if st == ap.ACCEPTED:
        return at >= a["payBy"]
    if st in BOOKED and ch:
        if ch["state"] == "asked":
            return at >= ch["replyBy"]
        return at >= a["start"] or any(s["start"] <= at for s in ch["slots"])
    if st == ap.IN_PROGRESS:
        if ap.anytime(a):  # a demo booking stays open until the therapist ends it
            return bool(ch)
        return bool(ch) or at >= a["end"] + rules.AUTO_END_AFTER or (
            at >= rules.running(a)[1] and walked_out(a, at) is not None)
    if st == ap.COMPLETED:  # still waiting on the old after-session question: settle it now
        return _old_question_open(a)
    return False


def _apply_due(tx, aid: str, a: dict, at: datetime) -> After:
    out, st, ch = After(a, aid), a["status"], a.get("change")
    slots = Slots(tx, aid, a)
    if st == ap.PENDING:
        _close(tx, aid, a, slots, "no_answer", "system", at)
        return out.tell("user", "appointment_expired").tell("therapist", "request_expired")
    if st == ap.ACCEPTED:
        _close(tx, aid, a, slots, "unpaid", "system", at)
        return out.tell("user", "payment_expired").tell("therapist", "payment_expired")
    if st == ap.OFFERED:
        left = [s for s in a["offer"]["slots"] if s["start"] > at]
        if left:  # section 2: slots drop off once their time passes
            slots.keep_only(*[s["slotId"] for s in left])
            tx.update(ref(aid), {"offer.slots": left, "updatedAt": SERVER_TIMESTAMP})
            return out
        _close(tx, aid, a, slots, "offer_ended", "system", at)
        return out.tell("user", "offer_ended", change=False).tell("therapist", "offer_ended", change=False)
    if st == ap.COMPLETED:  # the old after-session question (removed): the therapist is paid in full
        tx.update(ref(aid), {**payments.settle(tx, aid, a, 0, at), "earlyEnd.state": "settled",
                             "updatedAt": SERVER_TIMESTAMP})
        out.score = True
        return out.tell("therapist", "payout_released", amount=a["fee"])
    if st == ap.IN_PROGRESS and not ch:
        left = walked_out(a, at)
        if left:  # the therapist walked out early and the client stayed: it ended when they left
            fields, ended = walk_out_fields(tx, aid, a, left, at), left
        else:  # nobody pressed End: it ends 15 min after the booked end
            fields, ended = finish_fields(tx, aid, a, at), min(at, a["end"] + rules.AUTO_END_AFTER)
        early = fields.get("earlyEnd")
        tx.update(ref(aid), {"status": ap.COMPLETED, "endedAt": ended, "endedBy": "system",
                             "presence": {s: False for s in ap.SIDES}, **fields, "updatedAt": SERVER_TIMESTAMP})
        tx.set(ref(aid).collection("events").document(), {"type": "ended", "who": "system", "at": at, "source": "ticker"})
        out.close_room, out.score = True, True
        if early and early.get("state") == "walked_out":
            out.tell("user", "session_ended", early=early["minutes"], refund=fields["money"]["refund"])
            out.tell("therapist", "walked_out", minutes=early["minutes"], amount=fields["money"]["payout"],
                     weight=early["weight"])
            return out
        out.tell("user", "session_ended", early=None)
        if fields.get("money", {}).get("payout") and not a.get("settledAt"):
            out.tell("therapist", "payout_released", amount=a["fee"])
        return out
    if ch["state"] == "asked":
        # counted from the deadline, not from when we noticed it
        _end_change(tx, aid, a, slots, ch["replyBy"])
        return out.tell("user", "move_rejected", timeout=True, percent=ch["percent"])
    left = [s for s in ch["slots"] if s["start"] > at]
    if left and at < a["start"] and st in BOOKED:
        slots.keep_only(a["slotId"], *[s["slotId"] for s in left])
        tx.update(ref(aid), {"change.slots": left, "updatedAt": SERVER_TIMESTAMP})
        return out
    over = min(a["start"], max(s["start"] for s in ch["slots"]))
    _end_change(tx, aid, a, slots, over)
    return out.tell("user", "offer_ended", change=True).tell("therapist", "offer_ended", change=True)


def bring_up_to_date(aid: str, at: datetime) -> bool:
    """Apply the deadline that has passed, if any. True if something changed."""
    @transactional
    def run(tx):
        snap = ref(aid).get(transaction=tx)
        a = snap.to_dict() if snap.exists else None
        return _apply_due(tx, aid, a, at) if a and is_due(a, at) else None

    after = run(db().transaction())
    if after is None:
        return False
    after.run(at)
    return True


def _act(aid: str, fn) -> dict:
    """Run one action: `fn(tx, a, at) -> (After, result)`."""
    at = ap.now()
    bring_up_to_date(aid, at)

    @transactional
    def run(tx):
        return fn(tx, ref(aid).get(transaction=tx).to_dict(), at)

    after, result = run(db().transaction())
    after.run(at)
    return result


def check_user_free(uid: str, start, end, ignore: str | None = None) -> None:
    for s in db().collection("appointments").where("userId", "==", uid).stream():
        a = s.to_dict()
        if s.id != ignore and a["status"] in ap.ACTIVE and a["status"] != ap.OFFERED \
                and a["start"] < end and start < a["end"]:
            raise Refused("You already have a session or request at that time.")


# ---------------------------------------------------------------- 1. request, answer, pay
def request(uid: str, name: str, tid: str, t: dict, slot_id: str, note: str) -> str:
    at = ap.now()
    pre = ap.slot_ref(tid, slot_id).get()
    if not pre.exists:
        raise Refused("That time is no longer available.")
    check_user_free(uid, pre.get("start"), pre.get("end"))
    aref = db().collection("appointments").document()
    base = {"userId": uid, "userDisplayName": name or "Client", "therapistId": tid,
            "therapistName": t["profile"].get("fullName", ""), "slotId": slot_id, "status": ap.PENDING,
            "note": note, "fee": t["profile"]["sessionFee"], **CLEARED, "graceUntil": None,
            "userRescheduled": False, "therapistRescheduled": False, "broken": [],
            "roomName": None, "userJoinedAt": None, "therapistJoinedAt": None, "endedAt": None, "endedBy": None,
            "rating": None, "createdAt": at, "updatedAt": SERVER_TIMESTAMP}

    @transactional
    def run(tx):
        s = Slots(tx, aref.id, base).take(slot_id, at)
        new = {**base, **s, "replyBy": rules.reply_by(at, s["start"])}
        tx.set(aref, new)
        return new

    new = run(db().transaction())
    After(new, aref.id).tell("therapist", "booking_request", replyBy=ap.local_label(new["replyBy"])).run(at)
    return aref.id


def accept(aid: str) -> dict:
    """The therapist accepts a request (then the client pays) or a client's new time."""
    def step(tx, a, at):
        out = After(a, aid)
        if _asked_by_client(a):
            s = _move_session(tx, aid, a, Slots(tx, aid, a), a["change"]["slots"][0]["slotId"], at)
            out.moved_to = s["start"]
            return out.tell("user", "move_accepted", when=ap.local_label(s["start"])), {"status": ap.CONFIRMED}
        if a["status"] != ap.PENDING:
            raise Refused("This request was already answered or withdrawn.")
        due = rules.pay_by(at, a["start"])
        tx.update(ref(aid), {"status": ap.ACCEPTED, "acceptedAt": at, "payBy": due, "updatedAt": SERVER_TIMESTAMP})
        return out.tell("user", "booking_accepted", payBy=ap.local_label(due)), {"status": ap.ACCEPTED, "payBy": due}

    return _act(aid, step)


def reject(aid: str, message: str) -> dict:
    def step(tx, a, at):
        out, slots = After(a, aid), Slots(tx, aid, a)
        if _asked_by_client(a):
            _end_change(tx, aid, a, slots, at, message)
            return out.tell("user", "move_rejected", timeout=False, percent=a["change"]["percent"], message=message), \
                {"status": a["status"]}
        if a["status"] != ap.PENDING:
            raise Refused("This request was already answered or withdrawn.")
        _close(tx, aid, a, slots, "declined", "therapist", at, status=ap.REJECTED, rejectMessage=message)
        return out.tell("user", "booking_rejected", message=message), {"status": ap.REJECTED}

    return _act(aid, step)


def _take_offered(slots: Slots, slot_ids: list[str], at: datetime) -> list[dict]:
    return sorted((slots.take(i, at) for i in slot_ids), key=lambda s: s["start"])


def offer(aid: str, slot_ids: list[str], note: str) -> dict:
    """Answer a request, or a client's reschedule request, with other times (section 2)."""
    def step(tx, a, at):
        out, ch, moving = After(a, aid), a.get("change"), _asked_by_client(a)
        if not moving and a["status"] != ap.PENDING:
            raise Refused("This request was already answered or withdrawn.")
        if a["slotId"] in slot_ids or (moving and ch["slots"][0]["slotId"] in slot_ids):
            raise Refused("Offer other times than the ones already in this request.")
        slots = Slots(tx, aid, a, slot_ids)
        picks = _take_offered(slots, slot_ids, at)
        slots.keep_only(*slot_ids, *([a["slotId"]] if moving else []))
        if moving:
            tx.update(ref(aid), {"change": {**ch, "state": "offered", "slots": picks, "note": note, "offeredAt": at},
                                 "updatedAt": SERVER_TIMESTAMP})
        else:
            tx.update(ref(aid), {"status": ap.OFFERED, "offer": {"slots": picks, "note": note, "at": at},
                                 "updatedAt": SERVER_TIMESTAMP})
        return out.tell("user", "move_offer" if moving else "booking_offer", count=len(picks), message=note), \
            {"status": a["status"] if moving else ap.OFFERED}

    return _act(aid, step)


def pay(aid: str, amount: int) -> dict:
    """The demo payment. The session is booked from here (section 1)."""
    def step(tx, a, at):
        if a["status"] in BOOKED and a.get("paidAt"):
            return After(a, aid), {"status": a["status"], "paid": a["fee"]}  # a repeated tap
        if a["status"] != ap.ACCEPTED:
            raise Refused("The time to pay has passed, so this time was released. Nothing was charged."
                          if a.get("closedReason") == "unpaid" else "This session isn't waiting for payment.")
        if amount != a["fee"]:
            raise Refused(f"The fee for this session is Rs {a['fee']:,}.")
        tx.update(ref(aid), {"status": ap.CONFIRMED, "confirmedAt": at, "graceUntil": rules.grace_until(at, a["start"]),
                             **payments.take_advance(tx, aid, a, at), "updatedAt": SERVER_TIMESTAMP})
        return After(a, aid).tell("therapist", "booking_paid", amount=a["fee"]), \
            {"status": ap.CONFIRMED, "paid": a["fee"]}

    result = _act(aid, step)
    a = ref(aid).get().to_dict()
    if not a.get("notebookId"):
        nid, n = ensure_session_page(aid, a)  # the notebook starts with the first booked session
        ref(aid).update({"notebookId": nid, "sessionNumber": n})
    return result


# ---------------------------------------------------------------- 2. answering offers
def pick(aid: str, slot_id: str) -> dict:
    """The client picks one of the offered times."""
    a0 = ref(aid).get().to_dict()
    for s in (a0.get("offer") or {}).get("slots", []) + (a0.get("change") or {}).get("slots", []):
        if s["slotId"] == slot_id:
            check_user_free(a0["userId"], s["start"], s["end"], ignore=aid)

    def step(tx, a, at):
        out, moving = After(a, aid), _times_offered(a)
        choices = a["change"]["slots"] if moving else a["offer"]["slots"] if a["status"] == ap.OFFERED else []
        if slot_id not in [s["slotId"] for s in choices]:
            raise Refused("That time is no longer on offer.")
        slots = Slots(tx, aid, a)
        if moving:
            s = _move_session(tx, aid, a, slots, slot_id, at)
            out.moved_to, out.close_room, out.score = s["start"], True, a["change"]["by"] == "therapist"
            return out.tell("therapist", "move_picked", when=ap.local_label(s["start"])), {"status": ap.CONFIRMED}
        s = slots.take(slot_id, at)
        slots.keep_only(slot_id)
        due = rules.pay_by(at, s["start"])
        tx.update(ref(aid), {**s, "status": ap.ACCEPTED, "offer": None, "acceptedAt": at, "payBy": due,
                             "updatedAt": SERVER_TIMESTAMP})
        return out.tell("therapist", "offer_picked", when=ap.local_label(s["start"])), \
            {"status": ap.ACCEPTED, "payBy": due}

    return _act(aid, step)


def decline_offer(aid: str) -> dict:
    """None of the offered times work. For the therapist's own reschedule this
    cancels the session with a full refund (section 6)."""
    def step(tx, a, at):
        out, slots = After(a, aid), Slots(tx, aid, a)
        if a["status"] == ap.OFFERED:
            _close(tx, aid, a, slots, "none_fit", "user", at)
            return out.tell("therapist", "offer_declined", change=False), {"status": ap.CANCELLED}
        if not _times_offered(a):
            raise Refused("These times are no longer on offer.")
        if a["change"]["by"] == "user":  # the client keeps the original time
            _end_change(tx, aid, a, slots, None)
            return out.tell("therapist", "offer_declined", change=True), {"status": a["status"]}
        return _declined_move(tx, aid, a, slots, at, out)

    return _act(aid, step)


def _declined_move(tx, aid, a, slots, at, out: After):
    ch = a["change"]
    item = reliability.broken_item("move_declined", ch["weightDeclined"], at, ch["at"], a["start"])
    upd = _close(tx, aid, a, slots, "move_declined", "therapist", at, percent=100,
                 broken=[*(a.get("broken") or []), item])
    out.drop_page = out.score = out.close_room = True
    return out.tell("therapist", "move_declined", weight=item["weight"]), \
        {"status": ap.CANCELLED, "refund": (upd.get("money") or {}).get("refund", 0)}


def withdraw(aid: str, side: str) -> dict:
    """Take back a request, an offer or an acceptance. Never costs anything."""
    def step(tx, a, at):
        out, slots, st = After(a, aid), Slots(tx, aid, a), a["status"]
        if side == "user":
            if st in (ap.PENDING, ap.ACCEPTED):
                _close(tx, aid, a, slots, "withdrawn", "user", at)
                return out.tell("therapist", "request_withdrawn"), {"status": ap.CANCELLED}
            if _asked_by_client(a):
                _end_change(tx, aid, a, slots, None)
                return out.tell("therapist", "move_withdrawn"), {"status": st}
        else:
            if st in (ap.OFFERED, ap.ACCEPTED):
                reason = "offer_withdrawn" if st == ap.OFFERED else "acceptance_withdrawn"
                _close(tx, aid, a, slots, reason, "therapist", at)
                return out.tell("user", reason), {"status": ap.CANCELLED}
            if _times_offered(a):
                _end_change(tx, aid, a, slots, at)
                return out.tell("user", "move_offer_withdrawn", by=a["change"]["by"],
                                percent=a["change"].get("percent")), {"status": st}
        raise Refused("There's nothing left to withdraw. It was already answered.")

    return _act(aid, step)


# ---------------------------------------------------------------- 3. changing a booked session
def move_block(a: dict, side: str, at: datetime) -> str | None:
    """Why this side can't ask to reschedule now, or None if they can."""
    if a["status"] not in BOOKED or a["start"] <= at:
        return "Only a booked session that hasn't started can be rescheduled."
    if a.get("change"):
        return "There's already an open reschedule request for this session."
    if a.get(f"{side}Rescheduled"):
        return "You've already rescheduled this session once. You can keep it or cancel it."
    if side == "user" and not rules.can_move(at, a["start"]):
        return "It's less than 2 hours to the session, so it can't be rescheduled."
    return None


def _expect(shown, actual, msg: str) -> None:
    """The person agreed to an exact outcome; don't act if it isn't that any more."""
    if shown is not None and shown != actual:
        raise Refused(msg)


SCORE_CHANGED = "The effect on your score has changed, because the session is closer now. Please check it again."


def ask_move(aid: str, slot_id: str, expect: int | None = None) -> dict:
    """The client asks for a new time (section 5). The booking stays until the
    therapist agrees. `expect` is the refund rate they were shown: it becomes the
    most they can get back after the move."""
    a0 = ref(aid).get().to_dict()
    pre = ap.slot_ref(a0["therapistId"], slot_id).get()
    if not pre.exists:
        raise Refused("That time is no longer available.")
    check_user_free(a0["userId"], pre.get("start"), pre.get("end"), ignore=aid)

    def step(tx, a, at):
        why = move_block(a, "user", at)
        if why:
            raise Refused(why)
        if slot_id == a["slotId"]:
            raise Refused("Pick a different time.")
        percent, _ = rules.refund_percent(a, at)
        _expect(expect, percent, "Your session is closer now, so your refund has changed. Please check it again.")
        s = Slots(tx, aid, a, [slot_id]).take(slot_id, at)
        ch = {"by": "user", "state": "asked", "at": at, "slots": [s], "note": "",
              "replyBy": rules.move_reply_by(at, a["start"], s["start"]), "percent": percent}
        tx.update(ref(aid), {"change": ch, "lockedRefund": None, "updatedAt": SERVER_TIMESTAMP})
        return After(a, aid).tell("therapist", "move_requested", to=ap.local_label(s["start"]),
                                  replyBy=ap.local_label(ch["replyBy"])), \
            {"status": a["status"], "replyBy": ch["replyBy"], "lockedPercent": ch["percent"]}

    return _act(aid, step)


def propose_move(aid: str, slot_ids: list[str], note: str, expect: float | None) -> dict:
    """The therapist needs to move a booked session (section 6)."""
    def step(tx, a, at):
        why = move_block(a, "therapist", at)
        if why:
            raise Refused(why)
        if a["slotId"] in slot_ids:
            raise Refused("Offer other times than the current one.")
        declined = rules.cancel_weight(at, a["start"])
        _expect(expect, declined, SCORE_CHANGED)
        picks = _take_offered(Slots(tx, aid, a, slot_ids), slot_ids, at)
        tx.update(ref(aid), {"change": {"by": "therapist", "state": "offered", "at": at, "slots": picks, "note": note,
                                        "weightMoved": rules.moved_weight(at, a["start"]), "weightDeclined": declined},
                             "updatedAt": SERVER_TIMESTAMP})
        return After(a, aid).tell("user", "therapist_move", count=len(picks), message=note), {"status": a["status"]}

    return _act(aid, step)


def cancel(aid: str, side: str, reason: str, expect: float | None) -> dict:
    """Cancel a booked session. The client's refund depends on the timing (section 4);
    a therapist's cancellation is always a full refund and counts (section 7)."""
    def step(tx, a, at):
        if a["status"] not in BOOKED or a["start"] <= at:
            raise Refused("This session can't be cancelled any more.")
        out, slots = After(a, aid), Slots(tx, aid, a)
        out.drop_page = out.score = out.close_room = True
        if side == "user":
            percent, _ = rules.refund_percent(a, at)
            refund, payout = rules.split(a["fee"], percent)
            _expect(expect, refund, f"The amount has changed: you'd now get Rs {refund:,} back. Please check it again.")
            if (a.get("change") or {}).get("by") == "therapist":
                return _declined_move(tx, aid, a, slots, at, out)
            _close(tx, aid, a, slots, "cancelled", "user", at, percent=percent, cancelReason=reason)
            return out.tell("therapist", "appointment_cancelled", by="user", reason=reason, amount=payout), \
                {"status": ap.CANCELLED, "refund": refund}
        weight = rules.cancel_weight(at, a["start"])
        _expect(expect, weight, SCORE_CHANGED)
        _close(tx, aid, a, slots, "cancelled", "therapist", at, percent=100, cancelReason=reason,
               broken=[*(a.get("broken") or []), reliability.broken_item("cancelled", weight, at, at, a["start"])])
        return out.tell("user", "appointment_cancelled", by="therapist", reason=reason, amount=a["fee"]), \
            {"status": ap.CANCELLED, "weight": weight}

    return _act(aid, step)


# ---------------------------------------------------------------- 4. how it ended
# Ending early (not in the policy; DEVIATIONS.md, Booking). Nobody can end in the first
# minutes, while a missing person can still become a no-show. After that the therapist can
# end early only if the client, in the call, says yes, or once the client has been out of
# the call for 5 minutes. Walking out instead costs the therapist (walked_out).
END_ANSWER_SLACK = timedelta(seconds=15)  # an answer sent just before the time ran out still counts


def end_check(a: dict, at: datetime, grace: timedelta, known: bool = True) -> tuple[str, str | None]:
    """The therapist pressed End on a running session. Returns ("end", how) when it can end
    now (how: None, "agreed" or "client_left"), or ("ask", None) when the client in the call
    must say yes first. Raises Refused, saying when it becomes possible, otherwise.
    `known`: whether we could just check with the video service who is in the call."""
    start, end = rules.running(a)
    if ap.anytime(a) or not rules.early_end(start, end, at):
        return "end", None  # the last 5 minutes, or past the planned end
    if at < start + grace:
        raise Refused(f"Sessions can't be ended in the first {round(grace / rules.MIN)} minutes. "
                      f"You can end this one from {ap.local_time(start + grace)}.")
    if not known:
        raise Refused("We can't check who is in the call right now. Try again in a moment.")
    client = a.get("userDisplayName") or "Your client"
    if (a.get("presence") or {}).get("user"):
        r = a.get("endRequest") or {}
        if r.get("state") == "asked" and at <= r["until"]:
            return "ask", None  # already asked: still waiting for the answer
        if r.get("state") in ("asked", "declined"):
            again = (r.get("answeredAt") or r["until"]) + rules.END_ASK_AGAIN
            if at < again:
                said = "would like to continue" if r["state"] == "declined" else "didn't answer"
                raise Refused(f"{client} {said}. You can ask again at {ap.local_time(again)}.")
        return "ask", None
    gone = a.get("userLeftAt") or at
    if at - gone >= rules.CLIENT_GONE:
        return "end", "client_left"
    raise Refused(f"{client} left the call at {ap.local_time(gone)}. If they don't come back, you can end "
                  f"the session from {ap.local_time(gone + rules.CLIENT_GONE)}.")


def finish_fields(tx, aid: str, a: dict, at: datetime, how: str | None = None) -> dict:
    """The session took place: the advance goes to the therapist (section 3). An early end
    the client agreed to, or one after they had left, is noted but costs nothing."""
    upd = {**payments.settle(tx, aid, a, 0, at), **CLEARED}
    early = rules.early_end(*rules.running(a), at)
    if how and early:
        upd["earlyEnd"] = {"minutes": early["minutes"], "state": how, "at": at}
    return upd


def walked_out(a: dict, at: datetime) -> datetime | None:
    """When the therapist walked out: they left the call more than 5 minutes before the
    planned end, didn't come back, and the client stayed at least 5 minutes after that.
    None otherwise (including when the client had left first)."""
    here, left = a.get("presence") or {}, a.get("therapistLeftAt")
    start, end = rules.running(a)
    if here.get("therapist") or not left or not rules.early_end(start, end, left):
        return None
    client_left = a.get("userLeftAt")
    if here.get("user"):
        stayed = min(at, end) - left
    elif client_left and client_left > left:
        stayed = client_left - left
    else:
        return None
    return left if stayed >= rules.CLIENT_GONE else None


def walk_out_fields(tx, aid: str, a: dict, left: datetime, at: datetime) -> dict:
    """The client gets back the share of the fee for the missed time, and it counts against
    the therapist. If our own server was down meanwhile, we can't be sure: nothing is taken."""
    start, end = rules.running(a)
    if ap.outage_during(left, end):
        return finish_fields(tx, aid, a, at)
    e = rules.early_end(start, end, left)
    upd = {**payments.settle(tx, aid, a, e["percent"], at), **CLEARED,
           "earlyEnd": {**e, "state": "walked_out", "at": left, "refund": rules.split(a["fee"], e["percent"])[0]}}
    if a.get("paidAt"):
        upd["broken"] = [*(a.get("broken") or []), reliability.broken_item("ended_early", e["weight"], at, left, a["start"])]
    return upd


def answer_end(aid: str, agreed: bool) -> dict:
    """The client, in the call, answers the therapist's wish to end early."""
    def step(tx, a, at):
        r = a.get("endRequest") or {}
        if a["status"] != ap.IN_PROGRESS:
            raise Refused("This session has already ended.")
        if r.get("state") != "asked" or at > r["until"] + END_ANSWER_SLACK:
            raise Refused("This question has closed, so the session goes on.")
        out = After(a, aid)
        if not agreed:
            tx.update(ref(aid), {"endRequest": {**r, "state": "declined", "answeredAt": at}, "updatedAt": SERVER_TIMESTAMP})
            return out, {"state": "declined"}
        fields = finish_fields(tx, aid, a, at, "agreed")
        tx.update(ref(aid), {"status": ap.COMPLETED, "endedAt": at, "endedBy": "therapist",
                             "presence": {s: False for s in ap.SIDES}, **fields,
                             "endRequest": {**r, "state": "agreed", "answeredAt": at}, "updatedAt": SERVER_TIMESTAMP})
        tx.set(ref(aid).collection("events").document(), {"type": "ended", "who": "user", "at": at, "source": "api"})
        out.close_room = out.score = True
        out.tell("user", "session_ended", early=None)  # as any other end: "How did it go?"
        return out, {"state": "agreed", "status": ap.COMPLETED}

    return _act(aid, step)


def _old_question_open(a: dict) -> bool:
    return (a.get("earlyEnd") or {}).get("state") == "asked"


def no_show_fields(tx, aid: str, a: dict, by: str, at: datetime) -> dict:
    """by: user | therapist | both | unknown (our server was down). Nobody coming,
    or us not knowing, is a full refund that doesn't count against anyone."""
    upd = {**payments.settle(tx, aid, a, 0 if by == "user" else 100, at), **CLEARED}
    if by == "therapist" and a.get("paidAt"):
        upd["broken"] = [*(a.get("broken") or []),
                         reliability.broken_item("no_show", rules.NO_SHOW_WEIGHT, at, a["start"], a["start"])]
    if by in ("both", "unknown"):
        upd["uncounted"] = True
    return upd


def close_open_requests(tid: str, at: datetime) -> int:
    """A suspension started: unanswered requests and offers on new bookings close.
    Accepted ones can still be paid, and booked sessions go ahead."""
    return _close_all(tid, at, (ap.PENDING, ap.OFFERED), "not_taking_bookings")


def close_for_admin(tid: str, at: datetime) -> int:
    """An admin suspended the account: everything open ends, with full refunds."""
    return _close_all(tid, at, (ap.PENDING, ap.OFFERED, ap.ACCEPTED, *BOOKED), "therapist_unavailable",
                      percent=100, uncounted=True, cancelReason="The therapist is no longer available on EmpathOS.")


def _close_all(tid: str, at: datetime, statuses: tuple, reason: str, percent: int | None = None, **extra) -> int:
    def close(aid: str) -> After | None:
        @transactional
        def run(tx):
            a = ref(aid).get(transaction=tx).to_dict()
            if a["status"] not in statuses:
                return None
            _close(tx, aid, a, Slots(tx, aid, a), reason, "system", at, percent=percent, **extra)
            out = After(a, aid)
            out.drop_page = out.close_room = a["status"] in BOOKED
            return out.tell("user", "appointment_cancelled", by="system", amount=a["fee"] if a.get("paidAt") else 0)

        return run(db().transaction())

    n = 0
    for snap in db().collection("appointments").where("therapistId", "==", tid).stream():
        after = close(snap.id) if snap.to_dict().get("status") in statuses else None
        if after:
            after.run(at)
            n += 1
    return n


# ---------------------------------------------------------------- what would happen
def options(aid: str, side: str) -> dict:
    """The exact outcome of cancelling or rescheduling now (section 9), so it can be
    shown before the person decides."""
    at = ap.now()
    bring_up_to_date(aid, at)
    a = ref(aid).get().to_dict()
    open_ = a["status"] in BOOKED and a["start"] > at
    blocked = move_block(a, side, at)
    out = {"now": at, "status": a["status"], "canCancel": open_, "canReschedule": blocked is None,
           "rescheduleBlocked": blocked}
    if not open_:
        return out
    fee = a["fee"]
    if side == "user":
        percent, why = rules.refund_percent(a, at)
        refund, payout = rules.split(fee, percent)
        return {**out, "fee": fee, "refund": refund, "payout": payout, "percent": percent, "why": why,
                "timeline": [{**s, "refund": rules.split(fee, s["percent"])[0]} for s in rules.refund_timeline(a, at)]}
    t = db().collection("therapists").document(a["therapistId"]).get().to_dict() or {}
    m = reliability.measure(a["therapistId"], reliability.suspensions(a["therapistId"], t), at)
    cancel_w, moved_w = rules.cancel_weight(at, a["start"]), rules.moved_weight(at, a["start"])
    return {**out, "fee": fee, "score": m["score"], "band": m["band"],
            "cancel": {"weight": cancel_w, **reliability.after(m, aid, cancel_w)},
            "moved": {"weight": moved_w, **reliability.after(m, aid, moved_w)}}
