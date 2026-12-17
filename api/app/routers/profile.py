"""Therapist public profile, weekly availability and publishing (design doc v2,
sections 3.12, 3.14; mockup M12).

All writes go through here (Firestore rules deny client writes to therapists/*).
Unverified therapists may edit a draft profile and availability; only Verified
therapists with a complete profile can publish.
"""
from __future__ import annotations

import re
from datetime import date, timedelta
from typing import Literal

from fastapi import APIRouter, Depends, File, HTTPException, UploadFile
from pydantic import BaseModel, Field, field_validator, model_validator

from .. import appointments as ap
from .. import audit, licenses, reliability, slots
from .. import booking_rules as rules
from ..firebase import DELETE_FIELD, SERVER_TIMESTAMP, db
from ..security import VERIFIED, Principal, therapist

router = APIRouter(prefix="/therapists/me", tags=["profile"])

HM = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")


def _clean_tags(v: list[str], max_items: int) -> list[str]:
    out, seen = [], set()
    for t in v:
        t = " ".join(t.split())[:30]
        if t and t.lower() not in seen:
            seen.add(t.lower())
            out.append(t)
    if len(out) > max_items:
        raise ValueError(f"Choose at most {max_items}.")
    return out


# ---------------------------------------------------------------- profile
class ProfileIn(BaseModel):
    title: str = Field(min_length=3, max_length=60)
    gender: Literal["", "female", "male", "unspecified"] = ""  # unspecified: prefers not to say
    yearsExperience: int | None = Field(None, ge=0, le=60)
    about: str = Field("", max_length=800)
    specialties: list[str] = []
    languages: list[str] = []
    sessionFee: int | None = Field(None, ge=1, le=100000)
    city: str = Field("", max_length=60)

    @field_validator("specialties")
    @classmethod
    def _spec(cls, v):
        return _clean_tags(v, 8)

    @field_validator("languages")
    @classmethod
    def _lang(cls, v):
        return _clean_tags(v, 6)

    @field_validator("title", "about", "city")
    @classmethod
    def _strip(cls, v: str) -> str:
        return v.strip()


@router.put("/profile")
def save_profile(body: ProfileIn, p: Principal = Depends(therapist)):
    ref = db().collection("therapists").document(p.uid)
    new = body.model_dump()
    _guard_live(p, profile={**p.therapist.get("profile", {}), **new})
    # fullName is not editable here: it must match the verified credentials.
    # Published profiles update live; profile text needs no re-review (section 3.14:
    # only credential changes send a therapist back to review).
    ref.update({**{f"profile.{k}": v for k, v in new.items()}, "updatedAt": SERVER_TIMESTAMP})
    return {"ok": True, "live": bool(p.therapist.get("published"))}


def _guard_live(p: Principal, profile: dict | None = None, schedule: dict | None = None) -> None:
    """A published profile must stay complete. To pause, hide the profile or add time off."""
    t = p.therapist
    if not t.get("published"):
        return
    after = {**t, "profile": profile or t.get("profile", {}), "schedule": schedule or t.get("schedule")}
    # Only what this change takes away: a question added later doesn't block other edits.
    missing = [m for m in missing_for_publish(after) if m not in missing_for_publish(t)]
    if missing:
        raise HTTPException(
            400,
            "Your profile is live, so it still needs " + ", ".join(missing)
            + ". To stop taking bookings, hide your profile or add time off instead.",
        )


# ---------------------------------------------------------------- schedule
class Range(BaseModel):
    start: str
    end: str

    @field_validator("start", "end")
    @classmethod
    def _hm(cls, v: str) -> str:
        if not HM.match(v) or int(v[3:]) % 5:
            raise ValueError("Use times like 09:00 or 17:30, in 5-minute steps.")
        return v


class TimeOff(BaseModel):
    from_: date = Field(alias="from")
    to: date

    @model_validator(mode="after")
    def _order(self):
        if self.to < self.from_:
            raise ValueError("Time off must end on or after the day it starts.")
        return self


class ScheduleIn(BaseModel):
    sessionMinutes: Literal[30, 45, 50, 60, 90] = 50
    bufferMinutes: Literal[0, 5, 10, 15, 30] = 10
    weekly: dict[Literal["mon", "tue", "wed", "thu", "fri", "sat", "sun"], list[Range]] = {}
    timeOff: list[TimeOff] = []

    @model_validator(mode="after")
    def _check(self):
        name = dict(zip(slots.DAYS, ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]))
        # An end earlier than the start runs past midnight into the next day (slots.span).
        spans = {d: sorted(slots.span(r.start, r.end) for r in self.weekly.get(d, [])) for d in slots.DAYS}
        for day, ranges in self.weekly.items():
            if len(ranges) > 6:
                raise ValueError(f"At most 6 time ranges per day ({day}).")
            for s, e in spans[day]:
                if s == e:
                    raise ValueError(f"A range can't start and end at the same time ({name[day]} {slots.clock(s)}).")
                if e >= 1440 + 12 * 60:  # most likely AM and PM mixed up
                    raise ValueError(f"Hours that run past midnight must end before noon ({name[day]} "
                                     f"{slots.clock(s)} to {slots.clock(e)} the next day). Check AM and PM.")
                if e - s < self.sessionMinutes:
                    raise ValueError(f"Each range must fit at least one {self.sessionMinutes}-minute session "
                                     f"({name[day]} {slots.clock(s)} to {slots.clock(e)}).")
            for (s1, e1), (s2, e2) in zip(spans[day], spans[day][1:]):
                if s2 < e1:
                    raise ValueError(f"Time ranges overlap on {name[day]} ({slots.clock(s1)}–{slots.clock(e1)} "
                                     f"and {slots.clock(s2)}–{slots.clock(e2)}).")
        # Hours that run past midnight must not overlap the next day's (Sunday runs into Monday).
        for i, day in enumerate(slots.DAYS):
            prev = slots.DAYS[i - 1]
            carry = max((e - 1440 for _, e in spans[prev] if e > 1440), default=0)
            if carry and spans[day] and spans[day][0][0] < carry:
                raise ValueError(f"The {name[prev]} hours run until {slots.clock(carry)} on {name[day]}, "
                                 f"so the {name[day]} hours can't start before then.")
        if len(self.timeOff) > 20:
            raise ValueError("At most 20 time-off periods.")
        return self


@router.put("/schedule")
def save_schedule(body: ScheduleIn, p: Principal = Depends(therapist)):
    today = date.today()
    schedule = {
        "sessionMinutes": body.sessionMinutes,
        "bufferMinutes": body.bufferMinutes,
        "weekly": {d: [r.model_dump() for r in body.weekly.get(d, [])] for d in slots.DAYS},
        # past time off is dropped
        "timeOff": [{"from": t.from_.isoformat(), "to": t.to.isoformat()} for t in body.timeOff if t.to >= today],
    }
    has_ranges = any(schedule["weekly"][d] for d in slots.DAYS)
    _guard_live(p, schedule=schedule)
    db().collection("therapists").document(p.uid).update(
        {"schedule": schedule, "hasSchedule": has_ranges, "updatedAt": SERVER_TIMESTAMP}
    )
    result = slots.sync(p.uid, schedule)
    return {"schedule": schedule, **result, "windowDays": slots.WINDOW_DAYS}


# ---------------------------------------------------------------- publish
class PublishIn(BaseModel):
    published: bool


def missing_for_publish(t: dict) -> list[str]:
    prof, sched = t.get("profile", {}), t.get("schedule") or {}
    missing = []
    if len(prof.get("title", "")) < 3:
        missing.append("a title")
    if not prof.get("gender"):
        missing.append("an answer for gender")
    if len(prof.get("about", "")) < 40:
        missing.append("an About section of at least 40 characters")
    if not prof.get("specialties"):
        missing.append("at least one specialty")
    if not prof.get("languages"):
        missing.append("at least one language")
    if not prof.get("sessionFee"):
        missing.append("a session fee")
    if not any(sched.get("weekly", {}).get(d) for d in slots.DAYS):
        missing.append("weekly availability")
    return missing


def agreed_to_rules(t: dict) -> bool:
    return (t.get("bookingRules") or {}).get("version") == rules.VERSION


@router.post("/booking-rules")
def agree_to_rules(p: Principal = Depends(therapist)):
    """Booking policy V2, section 9: therapists agree to the reply deadlines, the
    reliability score, warnings and suspension before their profile goes live."""
    db().collection("therapists").document(p.uid).update(
        {"bookingRules": {"version": rules.VERSION, "agreedAt": SERVER_TIMESTAMP}, "updatedAt": SERVER_TIMESTAMP})
    audit.log(p, f"Agreed to booking rules v{rules.VERSION}", "therapist", p.uid, p.name)
    return {"version": rules.VERSION}


@router.get("/reliability")
def my_reliability(p: Principal = Depends(therapist)):
    return reliability.overview(p.uid, p.therapist, ap.now())


@router.post("/publish")
def publish(body: PublishIn, p: Principal = Depends(therapist)):
    t = p.therapist
    if body.published:
        if t.get("verificationStatus") != VERIFIED:
            raise HTTPException(403, "You can publish your profile once you're verified.")
        if licenses.expired(t, ap.now()):
            raise HTTPException(403, "Your PMDC registration has expired. Send the renewed one from Account and security; "
                                     "your profile can be shown again once it's approved.")
        missing = missing_for_publish(t)
        if missing:
            raise HTTPException(400, "Before publishing, add " + ", ".join(missing) + ".")
        if not agreed_to_rules(t):
            raise HTTPException(400, "Before publishing, read and agree to the booking rules.")
    if bool(t.get("published")) == body.published:
        return {"published": body.published}
    db().collection("therapists").document(p.uid).update(
        {"published": body.published, "publishedAt": SERVER_TIMESTAMP if body.published else None,
         "updatedAt": SERVER_TIMESTAMP}
    )
    audit.log(p, "Published profile" if body.published else "Hid profile", "therapist", p.uid, p.name)
    return {"published": body.published}


# ---------------------------------------------------------------- photo
# One small picture of the therapist, shown to clients in discovery, on the
# profile, on their sessions and in the call. The portal crops it square and
# re-saves it at 512 px (which also drops any location data), so what arrives
# is small. It is public exactly when the profile is: the rules let anyone read
# therapists/{tid}/public/photo only while the profile is Verified and published.
PHOTO_MAX_BYTES = 300 * 1024
PHOTO_MIN_SIDE, PHOTO_MAX_SIDE = 128, 1024


def image_size(data: bytes) -> tuple[str, int, int]:
    """(mime, width, height) of a JPEG or PNG, read from its header."""
    if data.startswith(b"\x89PNG\r\n\x1a\n") and len(data) >= 24 and data[12:16] == b"IHDR":
        return "image/png", int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big")
    if data.startswith(b"\xff\xd8"):
        i = 2
        while i + 9 < len(data):
            if data[i] != 0xFF:
                break
            marker = data[i + 1]
            if marker == 0xFF:  # fill byte
                i += 1
                continue
            length = int.from_bytes(data[i + 2:i + 4], "big")
            # SOF0-SOF15 carry the size (C4, C8 and CC are other tables)
            if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
                h = int.from_bytes(data[i + 5:i + 7], "big")
                w = int.from_bytes(data[i + 7:i + 9], "big")
                return "image/jpeg", w, h
            i += 2 + length
    raise HTTPException(400, "Choose a JPG or PNG picture.")


def _photo_ref(uid: str):
    return db().collection("therapists").document(uid).collection("public").document("photo")


@router.post("/photo")
async def save_photo(file: UploadFile = File(...), p: Principal = Depends(therapist)):
    data = await file.read(PHOTO_MAX_BYTES + 1)
    if not data:
        raise HTTPException(400, "The picture is empty.")
    if len(data) > PHOTO_MAX_BYTES:
        raise HTTPException(400, "The picture is too large. Choose one under 300 KB.")
    mime, w, h = image_size(data)
    if min(w, h) < PHOTO_MIN_SIDE:
        raise HTTPException(400, "The picture is too small. Choose one at least 128 pixels wide.")
    if max(w, h) > PHOTO_MAX_SIDE:
        raise HTTPException(400, "The picture is too large. Choose one at most 1024 pixels wide.")
    # Counts on after a removal too: apps that still hold the old photo only
    # download a new one when its version is higher.
    version = int(p.therapist.get("photoVersion") or p.therapist.get("lastPhotoVersion") or 0) + 1
    _photo_ref(p.uid).set({"data": data, "mime": mime, "version": version, "updatedAt": SERVER_TIMESTAMP})
    db().collection("therapists").document(p.uid).update({"photoVersion": version, "updatedAt": SERVER_TIMESTAMP})
    audit.log(p, "Changed profile photo", "therapist", p.uid, p.name)
    return {"photoVersion": version}


@router.delete("/photo")
def remove_photo(p: Principal = Depends(therapist)):
    last = int(p.therapist.get("photoVersion") or p.therapist.get("lastPhotoVersion") or 0)
    _photo_ref(p.uid).delete()
    db().collection("therapists").document(p.uid).update(
        {"photoVersion": DELETE_FIELD, "lastPhotoVersion": last, "updatedAt": SERVER_TIMESTAMP})
    audit.log(p, "Removed profile photo", "therapist", p.uid, p.name)
    return {"photoVersion": None}


# ---------------------------------------------------------------- daily job
def extend_all_slots() -> int:
    """Roll every active schedule's 28-day window forward (APScheduler, daily)."""
    n = 0
    for snap in db().collection("therapists").where("hasSchedule", "==", True).stream():
        t = snap.to_dict()
        if t.get("verificationStatus") in ("Suspended", "Rejected", "Expired"):
            continue
        sched = dict(t["schedule"])
        sched["timeOff"] = [x for x in sched.get("timeOff", []) if date.fromisoformat(x["to"]) >= date.today() - timedelta(days=1)]
        slots.sync(snap.id, sched)
        n += 1
    return n
