"""Speed: timing on every response, reads that reuse a recent sign-in check, and
the client page sending its newest shared entries in full."""
from datetime import timedelta

import pytest

from app import security
from app.config import get_settings
from tests.unit.test_clients import _journal, _share


@pytest.fixture
def remembered(monkeypatch):
    monkeypatch.setattr(get_settings(), "auth_cache_seconds", 60)
    security.forget()
    yield
    security.forget()


def test_every_response_says_how_long_it_took(world):
    tid, tok = world.therapist()
    r = world.api.get("/therapists/me/reliability", headers=world.h(tok))
    timing = r.headers["Server-Timing"]
    assert timing.startswith("auth;dur=") and "app;dur=" in timing and "total;dur=" in timing
    assert r.headers["Timing-Allow-Origin"] == "*"
    assert "auth;" not in world.api.get("/health").headers["Server-Timing"]  # no sign-in there


def test_reads_reuse_a_recent_check_and_a_change_checks_afresh(world, remembered):
    tid, tok = world.therapist()
    read = lambda: world.api.get("/therapists/me/reliability", headers=world.h(tok)).status_code
    assert read() == 200
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Suspended"})
    assert read() == 200  # within the minute, a read uses the check it already made
    # a change always checks afresh, and forgets the remembered check
    r = world.api.post("/therapists/me/publish", headers=world.h(tok), json={"published": False})
    assert r.status_code == 403
    assert read() == 403


def test_a_remembered_check_lasts_a_minute(world, remembered, monkeypatch):
    tid, tok = world.therapist()
    now = [1_000_000.0]
    monkeypatch.setattr(security, "_clock", lambda: now[0])
    world.api.get("/therapists/me/reliability", headers=world.h(tok))
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Suspended"})
    now[0] += 59
    assert world.api.get("/therapists/me/reliability", headers=world.h(tok)).status_code == 200
    now[0] += 2
    assert world.api.get("/therapists/me/reliability", headers=world.h(tok)).status_code == 403


def test_an_admin_change_forgets_everyone(world, remembered):
    tid, tok = world.therapist()
    world.api.get("/therapists/me/reliability", headers=world.h(tok))
    assert security._checked
    _, atok = world.admin()
    world.api.post("/admin/therapists/nobody/suspend", headers=world.h(atok), json={"reason": "a test reason"})
    assert not security._checked


def test_the_client_page_sends_the_newest_shared_entries_in_full(world):
    tid, ttok = world.therapist()
    uid, utok = world.client("Sara M.")
    world.book(tid, ttok, utok, world.now() + timedelta(days=2))
    for i in range(7):
        _journal(world, uid, f"j{i}", f"Entry number {i}, written on day {i}.", f"Day {i}", days_ago=i)
        _share(world, uid, tid, "journal", f"j{i}")
    _journal(world, uid, "private", "Never shared.", "Private")
    d = world.api.get(f"/clients/{uid}", headers=world.h(ttok)).json()
    assert len(d["journals"]) == 7
    assert [e["id"] for e in d["entries"]] == ["j0", "j1", "j2", "j3", "j4"]  # the newest five
    one = world.api.get(f"/clients/{uid}/journals/j0", headers=world.h(ttok)).json()
    assert d["entries"][0] == one  # exactly what opening it returns
    assert "Never shared." not in repr(d)
