"""Booking and appointment actions (design doc v2, sections 3.12, 7.1).

Users (Android app) book, reschedule and cancel. Therapists accept, reject,
cancel, and close in-person sessions. Every status change goes through here;
Firestore rules give clients read-only access to their own appointments.
"""
from __future__ import annotations

from datetime import timedelta
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from .. import appointments as ap
from .. import video
from ..firebase import SERVER_TIMESTAMP, db, transactional
from ..security import VERIFIED, Principal, app_user, participant, therapist, verified_therapist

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


def _resolve_mode(slot_mode: str, wanted: str | None) -> str:
    if slot_mode == "both":
        if wanted not in ("online", "in_person"):
            raise HTTPException(400, "Choose video or in person for this time.")
        return wanted
    if wanted and wanted != slot_mode:
        raise HTTPException(400, "This time is only available as " + ("video." if slot_mode == "online" else "in person."))
    return slot_mode


def _check_user_free(uid: str, start, end, ignore: str | None = None) -> None:
    for s in db().collection("appointments").where("userId", "==", uid).stream():
        a = s.to_dict()
        if s.id != ignore and a["status"] in ap.ACTIVE and a["start"] < end and start < a["end"]:
            raise HTTPException(409, "You already have a session at that time.")


def _bookable_therapist(tid: str) -> dict:
    snap = db().collection("therapists").document(tid).get()
    t = snap.to_dict() if snap.exists else None
    if not t or t.get("verificationStatus") != VERIFIED or not t.get("published"):
        raise HTTPException(404, "This therapist isn't taking bookings.")
    return t


# ---------------------------------------------------------------- user: book
class BookIn(BaseModel):
    therapistId: str
    slotId: str
    mode: Literal["online", "in_person"] | None = None
    note: str = Field("", max_length=300)


@router.post("", status_code=201)
def book(body: BookIn, p: Principal = Depends(app_user)):
    t = _bookable_therapist(body.therapistId)
    sref = ap.slot_ref(body.therapistId, body.slotId)
    pre = sref.get()
    if not pre.exists:
        raise HTTPException(404, "That time is no longer available.")
    s = pre.to_dict()
    mode = _resolve_mode(s["mode"], body.mode)
    _check_user_free(p.uid, s["start"], s["end"])
    aref = db().collection("appointments").document()

    @transactional
    def run(tx):
        slot = sref.get(transaction=tx)
        if not slot.exists or ap.slot_booked(slot.to_dict()):
            raise Conflict("Someone just booked that time. Please pick another.")
        if slot.get("start") <= ap.now():
            raise Conflict("That time has already started.")
        # Slots are public: mark them taken without saying who took them.
        tx.update(sref, {"booked": True, "appointmentId": aref.id})
        tx.set(aref, {
            "userId": p.uid, "userDisplayName": p.name or "Client",
            "therapistId": body.therapistId, "therapistName": t["profile"].get("fullName", ""),
            "slotId": body.slotId, "start": slot.get("start"), "end": slot.get("end"),
            "mode": mode, "status": ap.PENDING, "note": body.note.strip(),
            "roomName": None, "userJoinedAt": None, "therapistJoinedAt": None,
            "endedAt": None, "endedBy": None, "rating": None,
            "createdAt": SERVER_TIMESTAMP, "updatedAt": SERVER_TIMESTAMP,
        })

    try:
        run(db().transaction())
    except Conflict as c:
        raise HTTPException(409, c.msg)
    ap.notify(body.therapistId, "booking_request", {"appointmentId": aref.id, "when": ap.local_label(s["start"]),
                                                    "client": p.name})
    return {"appointmentId": aref.id, "status": ap.PENDING}


class RescheduleIn(BaseModel):
    slotId: str
    mode: Literal["online", "in_person"] | None = None


@router.post("/{aid}/reschedule")
def reschedule(aid: str, body: RescheduleIn, p: Principal = Depends(app_user)):
    a = _load(aid)
    if a["userId"] != p.uid:
        raise HTTPException(404, "Appointment not found.")
    if a["status"] not in ap.UPCOMING or a["start"] <= ap.now():
        raise HTTPException(409, "This appointment can't be changed any more.")
    if body.slotId == a["slotId"]:
        raise HTTPException(400, "Pick a different time.")
    _bookable_therapist(a["therapistId"])
    new_ref = ap.slot_ref(a["therapistId"], body.slotId)
    pre = new_ref.get()
    if not pre.exists:
        raise HTTPException(404, "That time is no longer available.")
    mode = _resolve_mode(pre.get("mode"), body.mode)
    _check_user_free(p.uid, pre.get("start"), pre.get("end"), ignore=aid)
    was_confirmed = a["status"] in (ap.CONFIRMED, ap.READY)

    @transactional
    def run(tx):
        cur = _aref(aid).get(transaction=tx)
        slot = new_ref.get(transaction=tx)
        old = ap.read_slot(a, tx)
        if cur.get("status") not in ap.UPCOMING:
            raise Conflict("This appointment can't be changed any more.")
        if not slot.exists or ap.slot_booked(slot.to_dict()) or slot.get("start") <= ap.now():
            raise Conflict("Someone just booked that time. Please pick another.")
        tx.update(new_ref, {"booked": True, "appointmentId": aid})
        ap.free_slot(a, aid, old, tx)
        tx.update(_aref(aid), {"slotId": body.slotId, "start": slot.get("start"), "end": slot.get("end"),
                               "mode": mode, "status": ap.PENDING, "rescheduledFrom": a["start"],
                               "updatedAt": SERVER_TIMESTAMP})

    try:
        run(db().transaction())
    except Conflict as c:
        raise HTTPException(409, c.msg)
    if was_confirmed:
        ap.drop_unused_session_page(aid, a)
    ap.notify(a["therapistId"], "booking_rescheduled", {"appointmentId": aid, "when": ap.local_label(pre.get("start")),
                                                         "client": a.get("userDisplayName")})
    return {"status": ap.PENDING}


# ---------------------------------------------------------------- either side: cancel
class CancelIn(BaseModel):
    reason: str = Field("", max_length=300)


@router.post("/{aid}/cancel")
def cancel(aid: str, body: CancelIn, p: Principal = Depends(participant)):
    a = _load(aid)
    side = "user" if p.role == "user" else "therapist"
    if a["userId" if side == "user" else "therapistId"] != p.uid:
        raise HTTPException(404, "Appointment not found.")

    @transactional
    def run(tx):
        cur = _aref(aid).get(transaction=tx).to_dict()
        slot = ap.read_slot(cur, tx)
        if cur["status"] not in ap.UPCOMING or cur["start"] <= ap.now():
            raise Conflict("This appointment can't be cancelled any more.")
        ap.free_slot(cur, aid, slot, tx)
        tx.update(_aref(aid), {"status": ap.CANCELLED, "cancelledBy": side, "cancelReason": body.reason.strip(),
                               "cancelledAt": SERVER_TIMESTAMP, "updatedAt": SERVER_TIMESTAMP})
        return cur

    try:
        cur = run(db().transaction())
    except Conflict as c:
        raise HTTPException(409, c.msg)
    if cur["status"] in (ap.CONFIRMED, ap.READY):
        ap.drop_unused_session_page(aid, cur)
    other = cur["therapistId"] if side == "user" else cur["userId"]
    ap.notify(other, "appointment_cancelled", {"appointmentId": aid, "by": side, "when": ap.local_label(cur["start"]),
                                               "reason": body.reason.strip()})
    return {"status": ap.CANCELLED}


# ---------------------------------------------------------------- therapist: accept / reject
def _own(aid: str, p: Principal) -> dict:
    a = _load(aid)
    if a["therapistId"] != p.uid:
        raise HTTPException(404, "Appointment not found.")
    return a


@router.post("/{aid}/accept")
def accept(aid: str, p: Principal = Depends(verified_therapist)):
    _own(aid, p)

    @transactional
    def run(tx):
        cur = _aref(aid).get(transaction=tx).to_dict()
        if cur["status"] != ap.PENDING:
            raise Conflict("This request was already answered or withdrawn.")
        if cur["start"] <= ap.now():
            raise Conflict("This request's time has passed.")
        tx.update(_aref(aid), {"status": ap.CONFIRMED, "confirmedAt": SERVER_TIMESTAMP, "updatedAt": SERVER_TIMESTAMP})
        return cur

    try:
        a = run(db().transaction())
    except Conflict as c:
        raise HTTPException(409, c.msg)
    nid, n = ap.ensure_session_page(aid, a)  # section 7.2: notebook created on accept
    _aref(aid).update({"notebookId": nid, "sessionNumber": n})
    ap.notify(a["userId"], "booking_accepted", {"appointmentId": aid, "when": ap.local_label(a["start"]),
                                                "therapist": a.get("therapistName")})
    return {"status": ap.CONFIRMED, "notebookId": nid, "sessionNumber": n}


class RejectIn(BaseModel):
    message: str = Field("", max_length=300)


@router.post("/{aid}/reject")
def reject(aid: str, body: RejectIn, p: Principal = Depends(therapist)):
    _own(aid, p)

    @transactional
    def run(tx):
        cur = _aref(aid).get(transaction=tx).to_dict()
        slot = ap.read_slot(cur, tx)
        if cur["status"] != ap.PENDING:
            raise Conflict("This request was already answered or withdrawn.")
        ap.free_slot(cur, aid, slot, tx)
        tx.update(_aref(aid), {"status": ap.REJECTED, "rejectMessage": body.message.strip(),
                               "rejectedAt": SERVER_TIMESTAMP, "updatedAt": SERVER_TIMESTAMP})
        return cur

    try:
        a = run(db().transaction())
    except Conflict as c:
        raise HTTPException(409, c.msg)
    ap.notify(a["userId"], "booking_rejected", {"appointmentId": aid, "when": ap.local_label(a["start"]),
                                                "message": body.message.strip()})
    return {"status": ap.REJECTED}


# ---------------------------------------------------------------- therapist: close in-person sessions
@router.post("/{aid}/complete")
def complete(aid: str, p: Principal = Depends(verified_therapist)):
    """In-person sessions are marked completed by hand (section 3.12).
    Online sessions are completed with End session in the video room."""
    a = _own(aid, p)
    if a["mode"] != "in_person":
        raise HTTPException(400, "Online sessions end from the session room.")
    if a["start"] > ap.now() or not ap._move(_aref(aid), (ap.CONFIRMED,), {
            "status": ap.COMPLETED, "endedAt": SERVER_TIMESTAMP, "endedBy": "therapist"}):
        raise HTTPException(409, "You can mark this session completed once it has started.")
    return {"status": ap.COMPLETED}


@router.post("/{aid}/no-show")
def no_show(aid: str, p: Principal = Depends(verified_therapist)):
    a = _own(aid, p)
    grace = timedelta(minutes=ap.config()["graceMin"])
    if a["mode"] != "in_person":
        raise HTTPException(400, "No-shows for online sessions are recorded automatically.")
    if a["start"] + grace > ap.now() or not ap._move(_aref(aid), (ap.CONFIRMED,), {
            "status": ap.NO_SHOW, "noShowBy": "user", "noShowAt": SERVER_TIMESTAMP}):
        raise HTTPException(409, f"You can mark a no-show {grace.seconds // 60} minutes after the start time.")
    return {"status": ap.NO_SHOW}


# ---------------------------------------------------------------- video sessions (section 3.15)
_ENDED = {
    ap.COMPLETED: "This session has ended.",
    ap.NO_SHOW: "This session was recorded as a no-show.",
    ap.CANCELLED: "This appointment was cancelled.",
    ap.REJECTED: "This request was declined.",
    ap.PENDING: "This appointment isn't confirmed yet.",
}


def _side(a: dict, p: Principal) -> str:
    side = "user" if p.role == "user" else "therapist"
    if ap.side_uid(a, side) != p.uid:
        raise HTTPException(404, "Appointment not found.")
    return side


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
    if a["mode"] != "online":
        raise HTTPException(400, "This is an in-person session, so there's no video call.")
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
    if a["status"] != ap.IN_PROGRESS and ap.now() < opens:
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
    if a["mode"] == "online" and a["status"] in (ap.READY, ap.IN_PROGRESS) and video.configured():
        try:
            a = ap.sync_presence(aid) or a
        except video.VideoUnavailable:
            pass
    return _presence_view(aid, a)


@router.post("/{aid}/end")
def end(aid: str, p: Principal = Depends(verified_therapist)):
    """Only the therapist ends a session: status Completed, the room is closed
    and its tokens stop working. The notebook stays open."""
    a = _own(aid, p)
    if a["mode"] != "online":
        raise HTTPException(400, "Mark in-person sessions completed from Appointments.")
    if a["status"] in (ap.READY, ap.IN_PROGRESS) and video.configured():
        try:
            ap.sync_presence(aid)
        except video.VideoUnavailable:
            pass

    @transactional
    def run(tx):
        cur = _aref(aid).get(transaction=tx).to_dict()
        if cur["status"] == ap.READY:
            raise Conflict("Your client hasn't joined yet. If they don't come, the session is recorded "
                           "as a no-show 15 minutes after the start time.")
        if cur["status"] != ap.IN_PROGRESS:
            raise Conflict(_ENDED.get(cur["status"], "This session isn't running."))
        tx.update(_aref(aid), {"status": ap.COMPLETED, "endedAt": SERVER_TIMESTAMP, "endedBy": "therapist",
                               "presence": {s: False for s in ap.SIDES}, "updatedAt": SERVER_TIMESTAMP})
        tx.set(_aref(aid).collection("events").document(),
               {"type": "ended", "who": "therapist", "at": ap.now(), "source": "api"})
        return cur

    try:
        cur = run(db().transaction())
    except Conflict as c:
        raise HTTPException(409, c.msg)
    closed = True
    if video.configured():
        try:
            video.close_room(aid)
        except Exception:  # the status is already Completed, which blocks new joins
            closed = False
    ap.notify(cur["userId"], "session_ended", {"appointmentId": aid, "therapist": cur.get("therapistName"),
                                               "when": ap.local_label(cur["start"])})
    return {"status": ap.COMPLETED, "roomClosed": closed}


class RatingIn(BaseModel):
    stars: int = Field(ge=1, le=5)


@router.post("/{aid}/rating")
def rate(aid: str, body: RatingIn, p: Principal = Depends(app_user)):
    """After a completed session the client can rate it once (section 3.15)."""
    a = _load(aid)
    if a["userId"] != p.uid:
        raise HTTPException(404, "Appointment not found.")
    if a["status"] != ap.COMPLETED:
        raise HTTPException(409, "You can rate a session once it has been completed.")
    if a.get("rating") is not None:
        raise HTTPException(409, "You've already rated this session.")
    _aref(aid).update({"rating": body.stars, "ratedAt": SERVER_TIMESTAMP})
    return {"rating": body.stars}
