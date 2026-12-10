from datetime import datetime, timezone

from app.slots import TZ, desired_slots
from app.routers.profile import ScheduleIn, missing_for_publish

import pytest
from pydantic import ValidationError

# Monday 30 Nov 2026, 08:00 in Pakistan
NOW = datetime(2026, 11, 30, 8, 0, tzinfo=TZ).astimezone(timezone.utc)


def sched(**kw):
    base = {"sessionMinutes": 50, "bufferMinutes": 10, "weekly": {"mon": [{"start": "10:00", "end": "13:00"}]}, "timeOff": []}
    base.update(kw)
    return base


def test_range_split_into_sessions_with_buffer():
    s = desired_slots(sched(), NOW, days=1)
    assert sorted(s) == ["20261130-1000", "20261130-1100", "20261130-1200"]
    first = s["20261130-1000"]
    assert first.start == datetime(2026, 11, 30, 5, 0, tzinfo=timezone.utc)  # PKT is UTC+5
    assert (first.end - first.start).total_seconds() == 50 * 60


def test_partial_session_at_end_is_not_created():
    s = desired_slots(sched(weekly={"mon": [{"start": "10:00", "end": "11:40"}]}), NOW, days=1)
    assert sorted(s) == ["20261130-1000"]  # 11:00 + 50 min would end at 11:50


def test_past_slots_skipped_and_weekly_repeats():
    now = datetime(2026, 11, 30, 11, 30, tzinfo=TZ).astimezone(timezone.utc)
    s = desired_slots(sched(), now, days=8)
    assert "20261130-1000" not in s and "20261130-1200" in s
    assert "20261207-1000" in s  # next Monday


def test_time_off_removes_days():
    s = desired_slots(sched(timeOff=[{"from": "2026-12-07", "to": "2026-12-07"}]), NOW, days=14)
    assert not any(k.startswith("20261207") for k in s)
    assert any(k.startswith("20261214") for k in s) is False  # outside 14-day window
    assert any(k.startswith("20261130") for k in s)


def test_schedule_validation():
    with pytest.raises(ValidationError):
        ScheduleIn(weekly={"mon": [{"start": "10:00", "end": "12:00"}, {"start": "11:00", "end": "13:00"}]})
    with pytest.raises(ValidationError):
        ScheduleIn(weekly={"mon": [{"start": "10:00", "end": "10:30"}]})  # shorter than a session
    with pytest.raises(ValidationError):
        ScheduleIn(weekly={"mon": [{"start": "10:07", "end": "12:00"}]})  # not a 5-minute step
    with pytest.raises(ValidationError):
        ScheduleIn(timeOff=[{"from": "2026-12-10", "to": "2026-12-09"}])
    ok = ScheduleIn(weekly={"mon": [{"start": "10:00", "end": "12:00"}, {"start": "12:00", "end": "13:00"}]})
    assert len(ok.weekly["mon"]) == 2


def test_publish_requirements():
    t = {"profile": {"title": "Clinical psychologist", "about": "x" * 40, "specialties": ["Anxiety"],
                     "languages": ["English"]},
         "schedule": sched(weekly={"tue": [{"start": "10:00", "end": "12:00"}]})}
    assert missing_for_publish(t) == ["an answer for gender", "a session fee"]
    t["profile"].update(sessionFee=3000, gender="unspecified")  # prefers not to say
    assert missing_for_publish(t) == []
    assert "weekly availability" in missing_for_publish({"profile": t["profile"], "schedule": {}})


# ---------------------------------------------------------------- hours past midnight
def test_night_hours_run_into_the_next_day():
    # Monday 10:30 PM to 2:00 AM: sessions at 10:30, 11:30 and 12:30 (Tuesday); 1:30 + 50 min would pass 2:00
    s = desired_slots(sched(weekly={"mon": [{"start": "22:30", "end": "02:00"}]}), NOW, days=1)
    assert sorted(s) == ["20261130-2230", "20261130-2330", "20261201-0030"]
    assert s["20261201-0030"].start == datetime(2026, 12, 1, 0, 30, tzinfo=TZ).astimezone(timezone.utc)


def test_night_hours_until_midnight():
    s = desired_slots(sched(weekly={"mon": [{"start": "22:00", "end": "00:00"}]}), NOW, days=1)
    assert sorted(s) == ["20261130-2200", "20261130-2300"]


def test_last_nights_hours_still_count_after_midnight():
    # Sunday night's hours run into Monday; at Monday 00:10 the 00:30 session is still ahead
    now = datetime(2026, 11, 30, 0, 10, tzinfo=TZ).astimezone(timezone.utc)
    s = desired_slots(sched(weekly={"sun": [{"start": "22:30", "end": "02:00"}]}), now, days=1)
    assert sorted(s) == ["20261130-0030"]


def test_time_off_covers_the_night_too():
    weekly = {"mon": [{"start": "22:30", "end": "02:00"}], "sun": [{"start": "22:30", "end": "02:00"}]}
    # Monday off: no Monday night, and Sunday night stops at midnight
    s = desired_slots(sched(weekly=weekly, timeOff=[{"from": "2026-11-30", "to": "2026-11-30"}]), NOW, days=2)
    assert not any(k.startswith("20261130") or k.startswith("20261201-00") for k in s)


def test_night_hours_validation():
    ok = ScheduleIn(weekly={"fri": [{"start": "22:30", "end": "02:00"}], "sat": [{"start": "02:00", "end": "05:00"}]})
    assert ok.weekly["fri"][0].end == "02:00"
    with pytest.raises(ValidationError, match="start and end at the same time"):
        ScheduleIn(weekly={"mon": [{"start": "22:00", "end": "22:00"}]})
    with pytest.raises(ValidationError, match="Friday hours run until 2:00 AM on Saturday"):
        ScheduleIn(weekly={"fri": [{"start": "22:30", "end": "02:00"}], "sat": [{"start": "01:00", "end": "05:00"}]})
    with pytest.raises(ValidationError, match="Sunday hours run until 1:00 AM on Monday"):
        ScheduleIn(weekly={"sun": [{"start": "23:00", "end": "01:00"}], "mon": [{"start": "00:00", "end": "03:00"}]})
    with pytest.raises(ValidationError, match="overlap on Monday"):
        ScheduleIn(weekly={"mon": [{"start": "22:00", "end": "02:00"}, {"start": "23:00", "end": "23:55"}]})
    with pytest.raises(ValidationError, match="50-minute session"):
        ScheduleIn(weekly={"mon": [{"start": "23:40", "end": "00:20"}]})
    with pytest.raises(ValidationError, match="must end before noon"):  # 9 AM to 12 PM, with the start switched to PM
        ScheduleIn(weekly={"tue": [{"start": "21:00", "end": "12:00"}]})
    assert ScheduleIn(weekly={"tue": [{"start": "22:00", "end": "07:00"}]}).weekly["tue"]  # a night shift is fine
