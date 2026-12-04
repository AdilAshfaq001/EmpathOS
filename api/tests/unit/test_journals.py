"""Journal topics (design doc v2, section 3.9): Gemini finds stressors and life
events in a client's entry. These tests use a fake extractor; the live check is
in tests/system/test_05_journal_on_device.py."""
from datetime import timedelta

import pytest

from app import topics


class FakeGemini:
    def __init__(self, result=None):
        self.result = result or {"stressors": ["Exams", "sleep."], "events": ["Mock exam"]}
        self.calls = []
        self.fail = None  # an exception to raise
        self.on_call = None  # runs during the call (to edit the entry meanwhile)

    def extract(self, title, text):
        self.calls.append((title, text))
        if self.on_call:
            self.on_call()
        if self.fail:
            raise self.fail
        return self.result


@pytest.fixture
def gem():
    g = FakeGemini()
    topics.set_backend(g)
    return g


def _entry(w, uid, jid="j1", text="Mock exam today. Slept 4 hours.", status="pending", version=1, **extra):
    w.db.document(f"users/{uid}/journals/{jid}").set({
        "title": "After the mock exam", "text": text, "source": "text", "clientId": jid,
        "createdAt": w.now() - timedelta(hours=1), "editedAt": None, "version": version,
        "analysisStatus": status, **extra})


def _consent(w, uid, granted=True):
    w.db.document(f"users/{uid}/consents/journal").set(
        {"type": "journal", "granted": granted, "grantedAt": w.now(), "revokedAt": None, "noticeVersion": 1})


def _client(w, name="Sara M.", consent=True):
    uid, tok = w.client(name)
    if consent:
        _consent(w, uid)
    return uid, tok


def test_pending_entry_gets_clean_topics(world, gem):
    uid, tok = _client(world)
    _entry(world, uid)
    r = world.api.post("/journals/j1/analyze", headers=world.h(tok))
    assert r.status_code == 200, r.text
    assert r.json() == {"status": "done", "topics": {"stressors": ["Exams", "Sleep"], "events": ["Mock exam"]}}
    d = world.db.raw(f"users/{uid}/journals/j1")
    assert d["analysisStatus"] == "done" and d["topics"]["version"] == 1 and d["topics"]["at"]
    assert gem.calls == [("After the mock exam", "Mock exam today. Slept 4 hours.")]
    # done entries aren't sent again
    assert world.api.post("/journals/j1/analyze", headers=world.h(tok)).json()["status"] == "done"
    assert len(gem.calls) == 1


def test_only_your_own_entries(world, gem):
    uid, _ = _client(world)
    _, other = _client(world, "Bob")
    _entry(world, uid)
    assert world.api.post("/journals/j1/analyze", headers=world.h(other)).status_code == 404
    assert world.api.post("/journals/nope/analyze", headers=world.h(other)).status_code == 404
    tid, ttok = world.therapist()
    assert world.api.post("/journals/j1/analyze", headers=world.h(ttok)).status_code == 403
    assert gem.calls == []


def test_no_journal_consent_means_no_gemini(world, gem):
    uid, tok = _client(world, consent=False)
    _entry(world, uid)
    assert world.api.post("/journals/j1/analyze", headers=world.h(tok)).json()["status"] == "skipped"
    assert gem.calls == [] and world.db.raw(f"users/{uid}/journals/j1")["analysisStatus"] == "skipped"


def test_without_a_key_entries_wait(world):
    uid, tok = _client(world)
    _entry(world, uid)
    r = world.api.post("/journals/j1/analyze", headers=world.h(tok)).json()
    assert r["status"] == "pending" and r["reason"] == "unavailable"
    assert world.db.raw(f"users/{uid}/journals/j1")["analysisStatus"] == "pending"
    assert topics.sweep() == 0


def test_an_edit_during_analysis_wins(world, gem):
    uid, tok = _client(world)
    _entry(world, uid)
    gem.on_call = lambda: world.db.document(f"users/{uid}/journals/j1").update(
        {"text": "Rewritten.", "version": 2, "analysisStatus": "pending"})
    assert world.api.post("/journals/j1/analyze", headers=world.h(tok)).json()["status"] == "pending"
    d = world.db.raw(f"users/{uid}/journals/j1")
    assert "topics" not in d and d["version"] == 2
    gem.on_call = None
    gem.result = {"stressors": [], "events": ["Rewrite"]}
    assert world.api.post("/journals/j1/analyze", headers=world.h(tok)).json()["topics"] == \
        {"stressors": [], "events": ["Rewrite"]}
    assert world.db.raw(f"users/{uid}/journals/j1")["topics"]["version"] == 2


def test_edited_entry_keeps_old_topics_marked_with_their_version(world, gem):
    uid, tok = _client(world)
    _entry(world, uid, status="pending", version=2,
           topics={"stressors": ["Exams"], "events": [], "version": 1})
    assert topics.current_topics(world.db.raw(f"users/{uid}/journals/j1")) == {"stressors": [], "events": []}
    gem.fail = topics.TopicsBusy("busy")
    r = world.api.post("/journals/j1/analyze", headers=world.h(tok)).json()
    assert r["reason"] == "busy"
    d = world.db.raw(f"users/{uid}/journals/j1")
    assert d["topics"]["version"] == 1 and d["analysisStatus"] == "pending" and not d.get("analysisAttempts")


def test_bad_answers_give_up_after_three_tries(world, gem):
    uid, tok = _client(world)
    _entry(world, uid)
    gem.fail = topics.TopicsError("no JSON")
    for n in (1, 2):
        assert world.api.post("/journals/j1/analyze", headers=world.h(tok)).json()["status"] == "pending"
        assert world.db.raw(f"users/{uid}/journals/j1")["analysisAttempts"] == n
    assert world.api.post("/journals/j1/analyze", headers=world.h(tok)).json()["status"] == "failed"
    # editing the entry (the app sets pending again) gives it a fresh try
    world.db.document(f"users/{uid}/journals/j1").update({"version": 2, "analysisStatus": "pending"})
    gem.fail = None
    assert world.api.post("/journals/j1/analyze", headers=world.h(tok)).json()["status"] == "done"
    assert world.db.raw(f"users/{uid}/journals/j1")["analysisAttempts"] == 0


def test_sweep_picks_up_pending_entries_of_everyone(world, gem):
    a, _ = _client(world)
    b, _ = _client(world, "Bob")
    _entry(world, a, "j1")
    _entry(world, a, "j2", status="done")
    _entry(world, b, "j9")
    world.db.document(f"users/{a}/journals/j1/other/x").set({"analysisStatus": "pending"})  # not a journal
    assert topics.sweep() == 2
    assert world.db.raw(f"users/{a}/journals/j1")["analysisStatus"] == "done"
    assert world.db.raw(f"users/{b}/journals/j9")["analysisStatus"] == "done"
    assert len(gem.calls) == 2


def test_sweep_takes_a_batch_and_stops_when_gemini_is_busy(world, gem, monkeypatch):
    uid, _ = _client(world)
    for i in range(5):
        _entry(world, uid, f"j{i}")
    monkeypatch.setattr(topics, "SWEEP_BATCH", 3)
    assert topics.sweep() == 3
    gem.fail = topics.TopicsBusy("busy")
    calls = len(gem.calls)
    assert topics.sweep() == 0 and len(gem.calls) == calls + 1  # one try, then wait for the next run


@pytest.mark.parametrize("raw,clean", [
    (["  exams. ", "Exams", "sleep"], ["Exams", "Sleep"]),
    (["Exam anxiety", "Depression", "Self-harm", "Sleep deprivation", "Money"], ["Money"]),
    (["x" * 41, "", None, 3, "Rent due Friday"], ["Rent due Friday"]),
    ([f"Topic {i}" for i in range(9)], [f"Topic {i}" for i in range(5)]),
])
def test_cleaning(raw, clean):
    assert topics.clean(raw) == clean
