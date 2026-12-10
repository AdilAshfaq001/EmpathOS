"""Weekly availability -> bookable slot documents (design doc v2, sections 3.12, 6).

A therapist's schedule is a weekly pattern of time ranges plus time-off dates.
It is expanded into one document per bookable slot in
therapists/{tid}/availability/{slotId} for a rolling window (28 days).
Times are in Asia/Karachi; slots store UTC timestamps.

A range whose end is earlier than its start runs past midnight: Friday
"22:30" to "02:00" is Friday 10:30 PM until 2:00 AM on Saturday. It belongs to
the day it starts on.

Sync rules: booked slots are never touched; unbooked slots no longer in the
pattern (or inside time off) are deleted; new ones are created.

Slots are publicly readable (the app lists free times), so they never name the
client: a booked slot has `booked: true` and the id of its appointment, which
only the two participants can read.
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import date, datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo

from .firebase import SERVER_TIMESTAMP, db

TZ = ZoneInfo("Asia/Karachi")
WINDOW_DAYS = 28
DAYS = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]


@dataclass(frozen=True)
class Slot:
    id: str
    start: datetime  # UTC
    end: datetime  # UTC


def slot_booked(slot: dict | None) -> bool:
    """Whether a slot document is taken. Slots written before the privacy fix
    kept the client's uid in `bookedBy`; scripts/migrate_slots.py converts
    them, and until then they still count as booked."""
    slot = slot or {}
    return bool(slot.get("booked")) or slot.get("bookedBy") is not None


def span(start: str, end: str) -> tuple[int, int]:
    """A range in minutes from the start of its day; past midnight, the end is
    above 1440. The same start and end give a zero-length span."""
    s = int(start[:2]) * 60 + int(start[3:])
    e = int(end[:2]) * 60 + int(end[3:])
    return s, (e + 1440 if e < s else e)


def clock(minutes: int) -> str:
    """Minutes from midnight (any day) as "2:00 AM"."""
    h, m = divmod(minutes % 1440, 60)
    return f"{(h + 11) % 12 + 1}:{m:02d} {'PM' if h >= 12 else 'AM'}"


def slot_id(local_start: datetime) -> str:
    return local_start.strftime("%Y%m%d-%H%M")


def desired_slots(schedule: dict, now: datetime, days: int = WINDOW_DAYS) -> dict[str, Slot]:
    """Expand a schedule into slots starting after `now`, for `days` days."""
    session = int(schedule["sessionMinutes"])
    step = session + int(schedule.get("bufferMinutes", 0))
    off: set[date] = set()
    for t in schedule.get("timeOff", []):
        d, end = date.fromisoformat(t["from"]), date.fromisoformat(t["to"])
        while d <= end:
            off.add(d)
            d += timedelta(days=1)

    out: dict[str, Slot] = {}
    today = now.astimezone(TZ).date()
    for i in range(-1, days):  # from yesterday: its hours may run past midnight into today
        day = today + timedelta(days=i)
        if day in off:
            continue
        for rng in schedule.get("weekly", {}).get(DAYS[day.weekday()], []):
            s, e = span(rng["start"], rng["end"])
            cur = datetime.combine(day, time(), TZ) + timedelta(minutes=s)
            end = datetime.combine(day, time(), TZ) + timedelta(minutes=e)
            while cur + timedelta(minutes=session) <= end:
                # a session after midnight on a day off isn't offered either
                if cur > now and cur.date() not in off:
                    sid = slot_id(cur)
                    out[sid] = Slot(
                        sid,
                        cur.astimezone(timezone.utc),
                        (cur + timedelta(minutes=session)).astimezone(timezone.utc),
                    )
                cur += timedelta(minutes=step)
    return out


def sync(tid: str, schedule: dict, now: datetime | None = None) -> dict:
    """Make the availability sub-collection match the schedule. Returns counts."""
    now = now or datetime.now(timezone.utc)
    want = desired_slots(schedule, now)
    col = db().collection("therapists").document(tid).collection("availability")

    created = removed = updated = kept_booked = 0
    booked_conflicts: list[str] = []
    ops = []
    existing = {}
    for snap in col.stream():
        existing[snap.id] = snap
    # A changed pattern or session length must not open a time that overlaps a
    # session or an offered time that is already held.
    taken = [(d["start"], d["end"], s.id) for s in existing.values() if slot_booked(d := s.to_dict())]
    want = {i: w for i, w in want.items()
            if not any(i != sid and w.start < end and start < w.end for start, end, sid in taken)}
    for sid, snap in existing.items():
        d = snap.to_dict()
        booked = slot_booked(d)
        if booked:
            kept_booked += 1
            if sid not in want and d["start"] > now:
                booked_conflicts.append(sid)
            continue
        if sid not in want:
            ops.append(("delete", snap.reference, None))
            removed += 1
        elif d.get("end") != want[sid].end:
            ops.append(("update", snap.reference, {"end": want[sid].end}))
            updated += 1
    for sid, s in want.items():
        if sid not in existing:
            ops.append(("set", col.document(sid), {"start": s.start, "end": s.end,
                                                   "booked": False, "createdAt": SERVER_TIMESTAMP}))
            created += 1

    for i in range(0, len(ops), 400):  # Firestore batches hold up to 500 writes
        batch = db().batch()
        for op, ref, data in ops[i : i + 400]:
            if op == "delete":
                batch.delete(ref)
            elif op == "update":
                batch.update(ref, data)
            else:
                batch.set(ref, data)
        batch.commit()

    free = sum(1 for sid in want if sid not in existing or not slot_booked(existing[sid].to_dict()))
    return {"created": created, "removed": removed, "updated": updated, "booked": kept_booked,
            "freeSlots": free, "bookedOutsideSchedule": sorted(booked_conflicts)}
