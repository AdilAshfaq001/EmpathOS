"""Booking and appointment actions (booking policy V2; design doc v2, section 3.15).

Clients (Android app) request, pick, pay, reschedule and cancel. Therapists accept,
offer other times, decline, reschedule and cancel. The rules are in booking.py and
booking_rules.py; every status change goes through here, and Firestore rules give
both sides read-only access to their own appointments.
"""
from __future__ import annotations

import secrets
from datetime import timedelta
from functools import wraps

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field, field_validator

from .. import appointments as ap
from .. import booking, reliability, video
from .. import booking_rules as rules
from ..firebase import SERVER_TIMESTAMP, db, transactional
from ..protect import DocId
from ..security import VERIFIED, Principal, app_user, participant, therapist, verified_therapist
from .therapists import not_bookable

router = APIRouter(prefix="/appointments", tags=["appointments"])


class Conflict(Exception):
    def __init__(self, msg):
        self.msg = msg


def _aref(aid: str):
    return db().collection("appointments").document(aid)


def _load(aid: str) -> dict:
    snap = _aref(aid).get()
    if not snap.exists:
        raise HTTPException(404, "Appointment not found.")
    return snap.to_dict()


def _side(a: dict, p: Principal) -> str:
    side = "user" if p.role == "user" else "therapist"
    if ap.side_uid(a, side) != p.uid:
        raise HTTPException(404, "Appointment not found.")
    return side


def _own(aid: str, p: Principal) -> dict:
    """The appointment, if it belongs to this person."""
    a = _load(aid)
    _side(a, p)
    return a


def refusals(fn):
    """What the booking rules refuse becomes a 409 with their message."""
    @wraps(fn)
    def call(*args, **kwargs):
        try:
            return fn(*args, **kwargs)
        except booking.Refused as e:
            raise HTTPException(409, str(e))
    return call


# ---------------------------------------------------------------- client: request, pick, pay
class BookIn(BaseModel):
    therapistId: DocId
    slotId: DocId
    note: str = Field("", max_length=rules.NOTE_MAX)


@router.post("", status_code=201)
@refusals
def book(body: BookIn, p: Principal = Depends(app_user)):
    snap = db().collection("therapists").document(body.therapistId).get()
    t = snap.to_dict() if snap.exists else None
    why = not_bookable(t, ap.now())
    if why:
        raise HTTPException(404, why)
    # Policy section 9: the client ticks "I understand" before their first request.
    agreed = db().collection("users").document(p.uid).collection("consents").document("bookingRules").get()
    if not agreed.exists or (agreed.to_dict() or {}).get("noticeVersion") != rules.VERSION:
        raise HTTPException(428, "Please read how booking works first. You may need to update the app.")
    aid = booking.request(p.uid, p.name, body.therapistId, t, body.slotId, body.note.strip())
    return {"appointmentId": aid, "status": ap.PENDING}


class SlotIn(BaseModel):
    slotId: DocId


@router.post("/{aid}/pick")
@refusals
def pick(aid: str, body: SlotIn, p: Principal = Depends(app_user)):
    _own(aid, p)
    return booking.pick(aid, body.slotId)


@router.post("/{aid}/decline-offer")
@refusals
def decline_offer(aid: str, p: Principal = Depends(app_user)):
    _own(aid, p)
    return booking.decline_offer(aid)


class PayIn(BaseModel):
    amount: int  # what the pay screen showed


@router.post("/{aid}/pay")
@refusals
def pay(aid: str, body: PayIn, p: Principal = Depends(app_user)):
    """Demo payment: no real money moves (policy section 10)."""
    _own(aid, p)
    return booking.pay(aid, body.amount)


class MoveIn(SlotIn):
    expect: int | None = None  # the refund rate shown: the most they can get back after the move


@router.post("/{aid}/reschedule")
@refusals
def reschedule(aid: str, body: MoveIn, p: Principal = Depends(app_user)):
    """The client asks for another time; the booking stays until the therapist agrees."""
    _own(aid, p)
    return booking.ask_move(aid, body.slotId, body.expect)


# ---------------------------------------------------------------- either side
@router.get("/{aid}/options")
def options(aid: str, p: Principal = Depends(participant)):
    """What cancelling or rescheduling would do right now, to show before acting."""
    return booking.options(aid, _side(_load(aid), p))


class CancelIn(BaseModel):
    reason: str = Field("", max_length=rules.NOTE_MAX)
    # The outcome the person was shown: rupees back (client) or broken sessions
    # (therapist). If it isn't that any more, nothing happens.
    expect: float | None = None


@router.post("/{aid}/cancel")
@refusals
def cancel(aid: str, body: CancelIn, p: Principal = Depends(participant)):
    side = _side(_load(aid), p)
    return booking.cancel(aid, side, body.reason.strip(), body.expect)


@router.post("/{aid}/withdraw")
@refusals
def withdraw(aid: str, p: Principal = Depends(participant)):
    return booking.withdraw(aid, _side(_load(aid), p))


# ---------------------------------------------------------------- therapist: answer, reschedule
@router.post("/{aid}/accept")
@refusals
def accept(aid: str, p: Principal = Depends(verified_therapist)):
    _own(aid, p)
    return booking.accept(aid)


class RejectIn(BaseModel):
    message: str = Field("", max_length=rules.NOTE_MAX)


@router.post("/{aid}/reject")
@refusals
def reject(aid: str, body: RejectIn, p: Principal = Depends(therapist)):
    _own(aid, p)
    return booking.reject(aid, body.message.strip())


class OfferIn(BaseModel):
    slotIds: list[DocId] = Field(min_length=1, max_length=rules.MAX_OFFERED)
    note: str = Field("", max_length=rules.NOTE_MAX)
    expect: float | None = None  # propose only: what it counts as if the client declines

    @field_validator("slotIds")
    @classmethod
    def _unique(cls, v: list[str]) -> list[str]:
        if len(set(v)) != len(v):
            raise ValueError("Choose different times.")
        return v


@router.post("/{aid}/offer")
@refusals
def offer(aid: str, body: OfferIn, p: Principal = Depends(verified_therapist)):
    """Answer a request or a client's reschedule request with up to 3 other times."""
    _own(aid, p)
    return booking.offer(aid, body.slotIds, body.note.strip())


@router.post("/{aid}/propose")
@refusals
def propose(aid: str, body: OfferIn, p: Principal = Depends(verified_therapist)):
    """The therapist needs to reschedule a booked session: offer up to 3 new times."""
    _own(aid, p)
    return booking.propose_move(aid, body.slotIds, body.note.strip(), body.expect)


# ---------------------------------------------------------------- video sessions (section 3.15)
_ENDED = {
    ap.COMPLETED: "This session has ended.",
    ap.NO_SHOW: "This session was recorded as a no-show.",
    ap.CANCELLED: "This appointment was cancelled.",
    ap.REJECTED: "This request was declined.",
    ap.PENDING: "This session isn't booked yet.",
    ap.OFFERED: "This session isn't booked yet.",
    ap.ACCEPTED: "This session isn't paid for yet.",
}


def _presence_view(aid: str, a: dict) -> dict:
    return {"appointmentId": aid, "status": a["status"], "presence": a.get("presence") or {},
            "userJoinedAt": a.get("userJoinedAt"), "therapistJoinedAt": a.get("therapistJoinedAt"),
            "roomClosedAt": a.get("roomClosedAt"), "end": a["end"]}


@router.post("/{aid}/join")
def join(aid: str, p: Principal = Depends(participant)):
    """Checks every rule in section 3.15 step 4, then opens the room (max 2
    people) and returns a short-lived token for that room only."""
    a = _load(aid)
    side = _side(a, p)
    if side == "therapist":
        t = p.therapist
    else:
        t = db().collection("therapists").document(a["therapistId"]).get().to_dict() or {}
    if t.get("verificationStatus") != VERIFIED:
        raise HTTPException(403 if side == "therapist" else 409, "This therapist can't hold sessions right now.")
    if a["status"] not in (ap.CONFIRMED, ap.READY, ap.IN_PROGRESS):
        raise HTTPException(409, _ENDED.get(a["status"], "This session can't be joined."))
    window = ap.config()["joinWindowMin"]
    opens = a["start"] - timedelta(minutes=window)
    if a["status"] != ap.IN_PROGRESS and ap.now() < opens and not ap.anytime(a):
        raise HTTPException(409, f"You can join from {ap.local_label(opens).split(' · ')[1]}, "
                                 f"{window} minutes before the start.")
    if not video.configured():
        raise HTTPException(503, "Video isn't set up on this server.")
    try:
        video.ensure_room(aid)
    except video.VideoUnavailable as e:
        raise HTTPException(503, str(e))

    @transactional
    def run(tx):
        cur = _aref(aid).get(transaction=tx).to_dict()
        if cur["status"] not in (ap.CONFIRMED, ap.READY, ap.IN_PROGRESS):
            raise Conflict(_ENDED.get(cur["status"], "This session can't be joined."))
        upd = {"roomName": video.room_name(aid), "updatedAt": SERVER_TIMESTAMP}
        if cur["status"] == ap.CONFIRMED:
            upd.update({"status": ap.READY, "readyAt": SERVER_TIMESTAMP})
        tx.update(_aref(aid), upd)
        return upd.get("status", cur["status"])

    try:
        status = run(db().transaction())
    except Conflict as c:
        raise HTTPException(409, c.msg)
    name = p.name or ("Client" if side == "user" else "Therapist")
    other = "therapist" if side == "user" else "user"
    return {
        "url": video.server_url(),
        "token": video.join_token(aid, side, p.uid, name),
        "room": video.room_name(aid),
        "identity": video.identity(side, p.uid),
        "side": side,
        "otherIdentity": video.identity(other, ap.side_uid(a, other)),
        "otherName": a.get("therapistName") if side == "user" else a.get("userDisplayName"),
        "status": status,
        "start": a["start"],
        "end": a["end"],
        "expiresInSec": int(video.TOKEN_TTL.total_seconds()),
    }


@router.post("/{aid}/presence")
def presence(aid: str, p: Principal = Depends(participant)):
    """Who is in the room, read from LiveKit (never from the clients)."""
    a = _load(aid)
    _side(a, p)
    if a["status"] in (ap.READY, ap.IN_PROGRESS) and video.configured():
        try:
            a = ap.sync_presence(aid) or a
        except video.VideoUnavailable:
            pass
    return _presence_view(aid, a)


@router.post("/{aid}/end")
def end(aid: str, p: Principal = Depends(verified_therapist)):
    """Only the therapist ends a session: status Completed, the room is closed and its
    tokens stop working. The notebook stays open. Ending more than 5 minutes early needs
    the client's yes in the call, or the client gone for 5 minutes (booking.end_check);
    then this returns {"status": "asked", "until"} and the client answers in the app."""
    a = _own(aid, p)
    known = True
    if a["status"] in (ap.READY, ap.IN_PROGRESS) and video.configured():
        try:
            ap.sync_presence(aid)  # who is in the call comes from LiveKit, never from the apps
        except video.VideoUnavailable:
            known = False
    grace = timedelta(minutes=ap.config()["graceMin"])

    @transactional
    def run(tx):
        cur = _aref(aid).get(transaction=tx).to_dict()
        if cur["status"] == ap.READY:
            raise Conflict("Your client hasn't joined yet. If they don't come, the session is recorded "
                           "as a no-show 15 minutes after the start time.")
        if cur["status"] != ap.IN_PROGRESS:
            raise Conflict(_ENDED.get(cur["status"], "This session isn't running."))
        at = ap.now()
        kind, how = booking.end_check(cur, at, grace, known)
        if kind == "ask":
            r = cur.get("endRequest") or {}
            if not (r.get("state") == "asked" and at <= r["until"]):
                r = {"state": "asked", "at": at, "until": at + rules.END_ASK_ANSWER}
                tx.update(_aref(aid), {"endRequest": r, "updatedAt": SERVER_TIMESTAMP})
                tx.set(_aref(aid).collection("events").document(),
                       {"type": "end_asked", "who": "therapist", "at": at, "source": "api"})
            return cur, "asked", r
        fields = booking.finish_fields(tx, aid, cur, at, how)
        tx.update(_aref(aid), {"status": ap.COMPLETED, "endedAt": SERVER_TIMESTAMP, "endedBy": "therapist",
                               "presence": {s: False for s in ap.SIDES}, **fields, "updatedAt": SERVER_TIMESTAMP})
        tx.set(_aref(aid).collection("events").document(),
               {"type": "ended", "who": "therapist", "at": at, "source": "api"})
        return cur, "ended", (fields.get("earlyEnd") or {}).get("minutes")

    try:
        cur, kind, extra = run(db().transaction())
    except Conflict as c:
        raise HTTPException(409, c.msg)
    except booking.Refused as e:
        raise HTTPException(409, str(e))
    if kind == "asked":
        return {"status": "asked", "until": extra["until"]}
    closed = True
    if video.configured():
        try:
            video.close_room(aid)
        except Exception:  # the status is already Completed, which blocks new joins
            closed = False
    ap.notify(cur["userId"], "session_ended", {"appointmentId": aid, "therapist": cur.get("therapistName"),
                                               "when": ap.local_label(cur["start"]), "early": None})
    reliability.refresh(cur["therapistId"], ap.now())
    return {"status": ap.COMPLETED, "roomClosed": closed, "early": extra}


class EndAnswerIn(BaseModel):
    agreed: bool


@router.post("/{aid}/end-answer")
@refusals
def end_answer(aid: str, body: EndAnswerIn, p: Principal = Depends(app_user)):
    """The client, in the call: is it okay for the therapist to end the session now?"""
    if _load(aid)["userId"] != p.uid:
        raise HTTPException(404, "Appointment not found.")
    return booking.answer_end(aid, body.agreed)


# ---------------------------------------------------------------- reviews
class RatingIn(BaseModel):
    stars: int = Field(ge=1, le=5)
    text: str = Field("", max_length=500)


@router.post("/{aid}/rating")
def rate(aid: str, body: RatingIn, p: Principal = Depends(app_user)):
    """After a completed session the client can leave one review: stars and, if they
    like, a few words. It shows on the therapist's public profile without a name.
    The public copy carries nothing that leads back to the client or the session,
    and only the month. The words are kept nowhere else."""
    if _load(aid)["userId"] != p.uid:
        raise HTTPException(404, "Appointment not found.")
    text = body.text.strip()

    @transactional
    def run(tx):
        a = _aref(aid).get(transaction=tx).to_dict()
        tref = db().collection("therapists").document(a["therapistId"])
        t = tref.get(transaction=tx).to_dict() or {}
        if a["status"] != ap.COMPLETED:
            raise Conflict("You can rate a session once it has been completed.")
        if a.get("rating") is not None:
            raise Conflict("You've already rated this session.")
        r = t.get("reviews") or {}
        stars = list(r.get("stars") or [0] * 5)  # how many 1-star ... 5-star reviews
        stars[body.stars - 1] += 1
        count = sum(stars)
        average = round(sum((i + 1) * n for i, n in enumerate(stars)) / count, 1)
        tx.update(_aref(aid), {"rating": body.stars, "ratedAt": SERVER_TIMESTAMP})
        tx.update(tref, {"reviews": {"stars": stars, "count": count, "average": average}, "rating": average})
        tx.set(tref.collection("reviews").document(secrets.token_hex(10)),
               {"stars": body.stars, "text": text, "month": ap.now().astimezone(ap.TZ).strftime("%Y-%m")})

    try:
        run(db().transaction())
    except Conflict as c:
        raise HTTPException(409, c.msg)
    return {"rating": body.stars}
