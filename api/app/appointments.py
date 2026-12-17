"""Appointment statuses, video attendance and the ticker (design doc v2, sections
3.12, 3.16, 7.2; booking policy V2).

Pending -> Offered | Accepted -> Confirmed (paid) -> Ready (join window) ->
In progress -> Completed; or Rejected, Cancelled, No-show. How an appointment
moves up to and out of Confirmed is in booking.py. All sessions are video.
"""
from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

from . import video
from .firebase import SERVER_TIMESTAMP, db, transactional

log = logging.getLogger("empathos.appointments")

TZ = ZoneInfo("Asia/Karachi")

PENDING = "Pending"
OFFERED = "Offered"
ACCEPTED = "Accepted"
CONFIRMED = "Confirmed"
REJECTED = "Rejected"
READY = "Ready"
IN_PROGRESS = "In progress"
COMPLETED = "Completed"
NO_SHOW = "No-show"
CANCELLED = "Cancelled"

ACTIVE = (PENDING, OFFERED, ACCEPTED, CONFIRMED, READY, IN_PROGRESS)
NOT_BOOKED = (PENDING, OFFERED, ACCEPTED, REJECTED, CANCELLED)
SIDES = video.SIDES

DEFAULT_CONFIG = {"joinWindowMin": 10, "graceMin": 15}


def config() -> dict:
    snap = db().collection("config").document("app").get()
    return {**DEFAULT_CONFIG, **(snap.to_dict() if snap.exists else {})}


def anytime(a: dict) -> bool:
    """A booking marked for a demo (scripts/demo_anytime.py, nothing in the API can set it):
    both can join whenever they like, it never becomes a no-show or closes by itself, and
    the therapist can end it at any moment."""
    return bool(a.get("joinAnytime"))


def now() -> datetime:
    return datetime.now(timezone.utc)


def notify(recipient: str, type_: str, payload: dict, batch=None) -> None:
    data = {"recipientId": recipient, "type": type_, "payload": payload, "createdAt": SERVER_TIMESTAMP, "readAt": None}
    ref = db().collection("notifications").document()
    (batch.set(ref, data) if batch else ref.set(data))


def slot_ref(tid: str, slot_id: str):
    return db().collection("therapists").document(tid).collection("availability").document(slot_id)


def local_label(dt: datetime) -> str:
    """'Thu 3 Dec · 5:00 PM' in Pakistan time."""
    d = dt.astimezone(TZ)
    return f"{d:%a} {d.day} {d:%b} · {d.strftime('%I:%M %p').lstrip('0')}"


def local_time(dt: datetime) -> str:
    """'5:15 PM' in Pakistan time."""
    return dt.astimezone(TZ).strftime("%I:%M %p").lstrip("0")


# ---------------------------------------------------------------- video attendance (section 3.15)
def side_uid(a: dict, side: str) -> str:
    return a["userId"] if side == "user" else a["therapistId"]


def apply_attendance(aid: str, joins=(), leaves=(), room_closed: bool = False, source: str = "poll",
                     event_id: str | None = None, at: datetime | None = None) -> dict | None:
    """Record joins/leaves/room closure from LiveKit (webhook or poll) and move
    the status: both sides have joined -> In progress. Idempotent per event id."""
    at = at or now()
    ref = db().collection("appointments").document(aid)
    ev_ref = ref.collection("events").document(event_id) if event_id else None
    notes = []

    @transactional
    def run(tx):
        snap = ref.get(transaction=tx)
        seen = ev_ref.get(transaction=tx).exists if ev_ref else False
        if not snap.exists or seen:
            return snap.to_dict() if snap.exists else None
        a = snap.to_dict()
        if a["status"] in NOT_BOOKED:
            return a
        before = {s: bool((a.get("presence") or {}).get(s)) for s in SIDES}
        presence = dict(before)
        upd, events = {}, []
        for s in joins:
            if not presence[s]:
                events.append({"type": "join", "who": s})
                upd[f"{s}LeftAt"] = None
            presence[s] = True
            if not a.get(f"{s}JoinedAt"):
                upd[f"{s}JoinedAt"] = at
        for s in leaves:
            if presence[s]:
                events.append({"type": "leave", "who": s})
                upd[f"{s}LeftAt"] = at
            presence[s] = False
        if room_closed:
            upd.update({f"{s}LeftAt": at for s in SIDES if presence[s]})
            presence = {s: False for s in SIDES}
            events.append({"type": "room_closed", "who": "system"})
            if a["status"] == IN_PROGRESS and not a.get("roomClosedAt"):
                upd["roomClosedAt"] = at
                notes.append(a)
        both = all(a.get(f"{s}JoinedAt") or f"{s}JoinedAt" in upd for s in SIDES)
        if both and a["status"] in (CONFIRMED, READY):
            upd.update({"status": IN_PROGRESS, "startedAt": at})
        if all(presence.values()) and not a.get("togetherAt"):
            upd["togetherAt"] = at  # both in the call for the first time (booking_rules.running)
        if upd or presence != before:
            tx.update(ref, {**upd, "presence": presence, "updatedAt": SERVER_TIMESTAMP})
        for i, e in enumerate(events):
            r = ev_ref if (ev_ref is not None and i == 0) else ref.collection("events").document()
            tx.set(r, {**e, "at": at, "source": source})
        return {**a, **upd, "presence": presence}

    result = run(db().transaction())
    for a in notes:  # room closed after 30 empty minutes while the session was open
        notify(a["therapistId"], "session_room_closed", {"appointmentId": aid, "client": a.get("userDisplayName")})
    return result


def sync_presence(aid: str) -> dict | None:
    """Poll LiveKit for who is in the room (works without a public webhook URL).
    Raises video.VideoUnavailable if LiveKit can't be reached."""
    snap = db().collection("appointments").document(aid).get()
    a = snap.to_dict() if snap.exists else None
    if not a or a["status"] not in (READY, IN_PROGRESS):
        return a
    idents = video.present_identities(aid)
    presence = a.get("presence") or {}
    if idents is None:  # no room: never opened, or closed after being empty
        if a["status"] == IN_PROGRESS and a.get("roomName") and not a.get("roomClosedAt"):
            return apply_attendance(aid, room_closed=True)
        gone = [s for s in SIDES if presence.get(s)]
        return apply_attendance(aid, leaves=gone) if gone else a
    expected = {video.identity(s, side_uid(a, s)) for s in SIDES}
    for ident in sorted(idents - expected):  # only the two people in the appointment
        _remove(aid, ident)
    here = {s for s in SIDES if video.identity(s, side_uid(a, s)) in idents}
    joins = [s for s in SIDES if s in here and not presence.get(s)]
    leaves = [s for s in SIDES if s not in here and presence.get(s)]
    return apply_attendance(aid, joins=joins, leaves=leaves) if joins or leaves else a


def _remove(aid: str, ident: str) -> None:
    try:
        video.remove_participant(aid, ident)
    except Exception:  # best effort: the next poll tries again
        pass


def handle_webhook(event) -> str:
    """A verified LiveKit webhook event (participant_joined/left, room_finished)."""
    aid = video.aid_from_room(event.room.name)
    if not aid:
        return "ignored"
    if event.event in ("participant_joined", "participant_left"):
        side, uid = video.parse_identity(event.participant.identity)
        snap = db().collection("appointments").document(aid).get()
        if side is None or not snap.exists or side_uid(snap.to_dict(), side) != uid:
            if event.event == "participant_joined" and snap.exists:
                _remove(aid, event.participant.identity)  # not one of this appointment's two people
                return "removed"
            return "ignored"
        joined = event.event == "participant_joined"
        apply_attendance(aid, joins=[side] if joined else [], leaves=[] if joined else [side],
                         source="webhook", event_id=event.id or None)
        return event.event
    if event.event == "room_finished":
        apply_attendance(aid, room_closed=True, source="webhook", event_id=event.id or None)
        return event.event
    return "ignored"


def _no_show(ref, at: datetime, known: bool = True) -> str | None:
    """15 minutes after the start, a session that never had both people becomes a
    No-show, recording who didn't come and settling the fee (policy sections 4 and 7).
    `known` is False when our own server was down, so attendance can't be judged."""
    from . import booking, reliability

    @transactional
    def run(tx):
        a = ref.get(transaction=tx).to_dict()
        if a["status"] != READY:
            return None
        u, t = bool(a.get("userJoinedAt")), bool(a.get("therapistJoinedAt"))
        if u and t:
            tx.update(ref, {"status": IN_PROGRESS, "startedAt": at, "updatedAt": SERVER_TIMESTAMP})
            return None
        by = "unknown" if not known else "both" if not (u or t) else ("user" if t else "therapist")
        tx.update(ref, {"status": NO_SHOW, "noShowBy": by, "noShowAt": at,
                        **booking.no_show_fields(tx, ref.id, a, by, at), "updatedAt": SERVER_TIMESTAMP})
        return by

    by = run(db().transaction())
    if by:
        a = ref.get().to_dict()
        money = a.get("money") or {}
        for who, amount in (("userId", money.get("refund", 0)), ("therapistId", money.get("payout", 0))):
            notify(a[who], "appointment_no_show", {"appointmentId": ref.id, "noShowBy": by, "amount": amount,
                                                   "client": a.get("userDisplayName"),
                                                   "when": local_label(a["start"])})
        reliability.refresh(a["therapistId"], at)
    return by


def _move(ref, frm: tuple, data: dict) -> bool:
    """Change an appointment only if its status is still one of `frm`."""
    @transactional
    def run(tx):
        snap = ref.get(transaction=tx)
        if not snap.exists or snap.get("status") not in frm:
            return False
        tx.update(ref, {**data, "updatedAt": SERVER_TIMESTAMP})
        return True

    return run(db().transaction())


# ---------------------------------------------------------------- ticker
OUTAGE = timedelta(minutes=5)
ATTENDANCE_WAIT = timedelta(minutes=60)


def _heartbeat(at: datetime) -> tuple[datetime, datetime] | None:
    """Note that the ticker is running, and return the last time it wasn't (a gap of
    more than 5 minutes), so a session during our own outage isn't held against anyone."""
    ref = db().collection("config").document("heartbeat")
    snap = ref.get()
    d = (snap.to_dict() or {}) if snap.exists else {}
    if d.get("at") and at - d["at"] > OUTAGE:
        d["downFrom"], d["downTo"] = d["at"], at
    ref.set({**d, "at": at})
    return (d["downFrom"], d["downTo"]) if d.get("downFrom") else None


def outage_during(start: datetime, end: datetime) -> bool:
    """Was our own server down (the ticker stopped) at some point between these times?"""
    snap = db().collection("config").document("heartbeat").get()
    d = (snap.to_dict() or {}) if snap.exists else {}
    return bool(d.get("downFrom") and d["downFrom"] < end and d["downTo"] > start)


def tick(at: datetime | None = None) -> dict:
    """Runs every minute (APScheduler, section 7.2).
    * Booking deadlines that have passed are applied (booking.py).
    * Confirmed -> Ready when the join window opens (10 minutes before).
    * Sessions still waiting on the old after-session question about an early end are
      settled with the therapist paid in full (that question no longer exists).
    * Open video sessions: attendance is synced from LiveKit; 15 minutes after
      the start a session without both people becomes a No-show.
    * A session nobody ended closes by itself 15 minutes after its booked end
      (booking_rules.AUTO_END_AFTER): status Completed, the room closed. If the therapist
      walked out early while the client stayed, it closes at the planned end instead,
      with the missed time refunded (booking.walked_out)."""
    from . import booking

    at = at or now()
    cfg = config()
    out = {"due": 0, "ready": 0, "synced": 0, "noShow": 0}
    window, grace = timedelta(minutes=cfg["joinWindowMin"]), timedelta(minutes=cfg["graceMin"])
    down = _heartbeat(at)
    for snap in db().collection("appointments").where("status", "in", list(ACTIVE)).stream():
        try:
            _tick_one(booking, snap, at, window, grace, down, out)
        except Exception:  # one bad appointment must not stop the others
            log.exception("ticker failed for appointment %s", snap.id)
    for snap in db().collection("appointments").where("earlyEnd.state", "==", "asked").stream():
        try:
            out["due"] += booking.bring_up_to_date(snap.id, at)
        except Exception:
            log.exception("ticker failed for appointment %s", snap.id)
    return out


def _tick_one(booking, snap, at, window, grace, down, out) -> None:
    a, ref = snap.to_dict(), snap.reference
    if not a.get("start"):
        return
    if booking.is_due(a, at) and booking.bring_up_to_date(snap.id, at):
        out["due"] += 1
        a = ref.get().to_dict()
    start = a["start"]
    if a["status"] == CONFIRMED and start - window <= at:
        out["ready"] += _move(ref, (CONFIRMED,), {"status": READY, "readyAt": at})
    elif a["status"] in (READY, IN_PROGRESS):
        seen = True
        if video.configured() and a.get("roomName"):
            try:
                sync_presence(snap.id)
                out["synced"] += 1
            except video.VideoUnavailable:
                seen = False
        if a["status"] == READY and start + grace <= at and not anytime(a):
            if not seen and at < start + ATTENDANCE_WAIT:
                return  # LiveKit can't be reached: try again before judging anyone
            missed = down is not None and down[0] < start + grace and down[1] > start - window
            if _no_show(ref, at, known=seen and not missed):
                out["noShow"] += 1


def send_reminders(at: datetime | None = None) -> int:
    """Every 5 minutes: in-app reminders to both sides about 24 hours and 15
    minutes before a confirmed session (push and email come with the app)."""
    at = at or now()
    sent = 0
    q = db().collection("appointments").where("status", "in", [CONFIRMED, READY])
    for snap in q.stream():
        a = snap.to_dict()
        left = a["start"] - at
        done = a.get("reminders") or {}
        kind = None
        if timedelta(0) < left <= timedelta(minutes=15) and not done.get("soon"):
            kind = "soon"
        elif timedelta(hours=2) < left <= timedelta(hours=24) and not done.get("day"):
            kind = "day"
        if not kind:
            continue
        snap.reference.update({f"reminders.{kind}": at})
        payload = {"appointmentId": snap.id, "when": local_label(a["start"]), "kind": kind}
        notify(a["userId"], "appointment_reminder", {**payload, "with": a.get("therapistName")})
        notify(a["therapistId"], "appointment_reminder", {**payload, "with": a.get("userDisplayName")})
        sent += 1
    return sent
