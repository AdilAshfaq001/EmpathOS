"""Journal topics (design doc v2, section 3.9): Gemini finds stressors and life
events in a client's entry. These tests use a fake extractor; the live check is
in tests/system/test_05_journal_on_device.py."""
import base64
from datetime import timedelta

import pytest

from app import topics


class FakeGemini:
    def __init__(self, result=None):
        self.result = result or {"stressors": ["Exams", "sleep."], "events": ["Mock exam"]}
        self.calls = []
        self.fail = None  # an exception to raise
        self.on_call = None  # runs during the call (to edit the entry meanwhile)

        self.photos = []  # photos passed with each call
        self.prompt_result = ["What did the walk feel like", "Who was there?"]
        self.helped_result = {"note": "Walks with Hira seemed to help.", "entryIds": ["j1"]}
        self.helped_calls = []

    def extract(self, title, text, photos=()):
        self.calls.append((title, text))
        self.photos.append(list(photos))
        if self.on_call:
            self.on_call()
        if self.fail:
            raise self.fail
        return self.result

    def prompts(self, title, text, photos=()):
        self.calls.append((title, text))
        self.photos.append(list(photos))
        if self.fail:
            raise self.fail
        return self.prompt_result

    def helped(self, entries):
        self.helped_calls.append(entries)
        if self.fail:
            raise self.fail
        return self.helped_result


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


# ----------------------------------------------------------------------------- photos, prompts, helped
def _prompts_consent(w, uid):
    w.db.document(f"users/{uid}/consents/journalPrompts").set(
        {"type": "journalPrompts", "granted": True, "grantedAt": w.now(), "revokedAt": None, "noticeVersion": 1})


def test_topics_read_the_entrys_photos(world, gem):
    uid, tok = _client(world)
    _entry(world, uid, photos=[{"id": "p1", "w": 10, "h": 10}, {"id": "gone"}])
    world.db.document(f"users/{uid}/journals/j1/photos/p1").set({"data": b"JPEG-jpeg", "createdAt": world.now()})
    r = world.api.post("/journals/j1/analyze", headers=world.h(tok))
    assert r.status_code == 200 and r.json()["status"] == "done"
    assert gem.photos == [[b"JPEG-jpeg"]]


def test_prompts_need_both_notices(world, gem):
    uid, tok = _client(world)
    r = world.api.post("/journals/prompts", json={"text": "Went for a walk."}, headers=world.h(tok))
    assert r.status_code == 403
    _prompts_consent(world, uid)
    r = world.api.post("/journals/prompts", json={"text": "Went for a walk."}, headers=world.h(tok))
    assert r.status_code == 200, r.text
    assert r.json() == {"prompts": ["What did the walk feel like?", "Who was there?"]}
    assert world.db.dump(f"users/{uid}/journals") == {}  # nothing is stored


def test_prompts_for_an_empty_entry_skip_gemini(world, gem):
    uid, tok = _client(world)
    _prompts_consent(world, uid)
    r = world.api.post("/journals/prompts", json={"title": " ", "text": ""}, headers=world.h(tok))
    assert r.json() == {"prompts": []} and gem.calls == []


def test_prompts_send_photos_and_drop_clinical_words(world, gem):
    uid, tok = _client(world)
    _prompts_consent(world, uid)
    gem.prompt_result = ["Is this anxiety?", "What was in the photo?", "What was in the photo?", "x" * 200]
    photo = base64.b64encode(b"JPEG-img").decode()
    r = world.api.post("/journals/prompts", json={"photos": [photo]}, headers=world.h(tok))
    assert r.json() == {"prompts": ["What was in the photo?"]}
    assert gem.photos == [[b"JPEG-img"]]
    r = world.api.post("/journals/prompts", json={"photos": ["not base64!"]}, headers=world.h(tok))
    assert r.status_code == 422


def test_prompts_busy_is_503(world, gem):
    uid, tok = _client(world)
    _prompts_consent(world, uid)
    gem.fail = topics.TopicsBusy("busy")
    r = world.api.post("/journals/prompts", json={"text": "Long day."}, headers=world.h(tok))
    assert r.status_code == 503


def _week(w):
    from datetime import datetime, timezone
    now = w.now()
    start = datetime(now.year, now.month, now.day, tzinfo=timezone.utc) - timedelta(days=now.weekday())
    return start, start + timedelta(days=7)


def test_helped_note_is_cached_until_the_week_changes(world, gem):
    uid, tok = _client(world)
    start, end = _week(world)
    _entry(world, uid, "j1")
    world.db.document(f"users/{uid}/journals/j1").update({"createdAt": start + timedelta(hours=10)})
    _entry(world, uid, "old")
    world.db.document(f"users/{uid}/journals/old").update({"createdAt": start - timedelta(days=3)})
    body = {"start": start.isoformat(), "end": end.isoformat()}
    r = world.api.post("/journals/insights/helped", json=body, headers=world.h(tok))
    assert r.status_code == 200, r.text
    assert r.json() == {"note": "Walks with Hira seemed to help.", "entryIds": ["j1"]}
    assert [e["id"] for e in gem.helped_calls[0]] == ["j1"]
    world.api.post("/journals/insights/helped", json=body, headers=world.h(tok))
    assert len(gem.helped_calls) == 1  # cached
    world.db.document(f"users/{uid}/journals/j1").update({"version": 2})
    world.api.post("/journals/insights/helped", json=body, headers=world.h(tok))
    assert len(gem.helped_calls) == 2  # the entry changed


def test_helped_note_drops_unknown_ids_and_clinical_words(world, gem):
    uid, tok = _client(world)
    start, end = _week(world)
    _entry(world, uid, "j1")
    world.db.document(f"users/{uid}/journals/j1").update({"createdAt": start + timedelta(hours=10)})
    gem.helped_result = {"note": "Your anxiety eased.", "entryIds": ["j1"]}
    body = {"start": start.isoformat(), "end": end.isoformat()}
    assert world.api.post("/journals/insights/helped", json=body, headers=world.h(tok)).json() ==         {"note": None, "entryIds": []}
    world.db.document(f"users/{uid}/journals/j1").update({"version": 3})
    gem.helped_result = {"note": "Cooking helped.", "entryIds": ["someone-else"]}
    assert world.api.post("/journals/insights/helped", json=body, headers=world.h(tok)).json() ==         {"note": None, "entryIds": []}


def test_helped_note_wants_one_week(world, gem):
    uid, tok = _client(world)
    start, _ = _week(world)
    body = {"start": start.isoformat(), "end": (start + timedelta(days=30)).isoformat()}
    assert world.api.post("/journals/insights/helped", json=body, headers=world.h(tok)).status_code == 422
