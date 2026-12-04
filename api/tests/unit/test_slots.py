from datetime import datetime, timezone

from app.slots import TZ, desired_slots
from app.routers.profile import ScheduleIn, missing_for_publish

import pytest
from pydantic import ValidationError

# Monday 30 Nov 2026, 08:00 in Pakistan
NOW = datetime(2026, 11, 30, 8, 0, tzinfo=TZ).astimezone(timezone.utc)


def sched(**kw):
    base = {"sessionMinutes": 50, "bufferMinutes": 10, "weekly": {"mon": [{"start": "10:00", "end": "13:00", "mode": "online"}]}, "timeOff": []}
    base.update(kw)
    return base


def test_range_split_into_sessions_with_buffer():
    s = desired_slots(sched(), NOW, days=1)
    assert sorted(s) == ["20261130-1000", "20261130-1100", "20261130-1200"]
    first = s["20261130-1000"]
    assert first.start == datetime(2026, 11, 30, 5, 0, tzinfo=timezone.utc)  # PKT is UTC+5
    assert (first.end - first.start).total_seconds() == 50 * 60


def test_partial_session_at_end_is_not_created():
    s = desired_slots(sched(weekly={"mon": [{"start": "10:00", "end": "11:40", "mode": "online"}]}), NOW, days=1)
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
    t = {"profile": {"title": "Clinical psychologist", "about": "x" * 40, "specialties": ["Anxiety"], "languages": ["English"]},
         "schedule": sched(weekly={"tue": [{"start": "10:00", "end": "12:00", "mode": "in_person"}]})}
    assert missing_for_publish(t) == ["a city and clinic address for in-person sessions"]
    t["profile"].update(city="Lahore", clinicAddress="12 Main Blvd")
    assert missing_for_publish(t) == []
    assert "weekly availability" in missing_for_publish({"profile": t["profile"], "schedule": {}})
