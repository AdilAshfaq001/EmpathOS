"""M6 therapist notebook (design doc v2, section 3.16): encryption at rest,
owner-only access, autosave, finalize + addenda, follow-ups carried forward,
pinned summary, free pages with versions."""
from datetime import timedelta

import pytest

from app import notebooks as nb


@pytest.fixture
def pair(world):
    tid, ttok = world.therapist()
    uid, utok = world.client("Sara M.")
    return tid, ttok, uid, utok


def _page(w, tok, nid, pid):
    r = w.api.get(f"/notebooks/{nid}/pages/{pid}", headers=w.h(tok))
    assert r.status_code == 200, r.text
    return r.json()


def _save(w, tok, nid, pid, content, **kw):
    return w.api.put(f"/notebooks/{nid}/pages/{pid}", headers=w.h(tok), json={"content": content, **kw})


def _past(w, nid, aid, minutes=60):
    start = w.now() - timedelta(minutes=minutes)
    w.db.document(f"notebooks/{nid}/pages/{aid}").update({"sessionStart": start})
    w.db.document(f"appointments/{aid}").update({"start": start, "end": start + timedelta(minutes=50)})


def test_accept_creates_encrypted_notebook_and_session_page(world, pair):
    tid, ttok, uid, utok = pair
    aid, nid = world.book_and_accept(tid, ttok, utok, world.now() + timedelta(days=1))
    assert nid == f"{tid}_{uid}"
    raw_nb = world.db.raw(f"notebooks/{nid}")
    raw_pg = world.db.raw(f"notebooks/{nid}/pages/{aid}")
    assert raw_nb["therapistId"] == tid and raw_nb["clientDisplayName"] == "Sara M."
    assert isinstance(raw_nb["pinnedSummaryEnc"], bytes) and isinstance(raw_pg["contentEnc"], bytes)
    assert raw_pg["type"] == "session" and raw_pg["sessionNumber"] == 1 and raw_pg["title"].startswith("Session 1 · ")
    assert world.appt(aid)["notebookId"] == nid and world.appt(aid)["sessionNumber"] == 1


def test_saved_page_is_ciphertext_in_firestore(world, pair):
    tid, ttok, uid, utok = pair
    aid, nid = world.book_and_accept(tid, ttok, utok, world.now() + timedelta(days=1))
    secret = "<h3>Subjective</h3><p>Reports panic attacks before exams</p>"
    r = _save(world, ttok, nid, aid, secret, tags=["Anxiety ", "anxiety", "Follow-up needed"])
    assert r.status_code == 200 and r.json()["rev"] == 1
    raw = world.db.raw(f"notebooks/{nid}/pages/{aid}")
    assert b"panic" not in raw["contentEnc"] and "panic" not in repr(world.db.dump("notebooks/"))
    assert raw["tags"] == ["anxiety", "follow-up needed"] and raw["edited"] is True  # tags stay plain for filtering
    page = _page(world, ttok, nid, aid)
    assert page["content"] == secret and page["rev"] == 1
    assert sorted(world.db.raw(f"notebooks/{nid}")["tags"]) == ["anxiety", "follow-up needed"]


def test_only_the_owning_therapist_can_open_it(world, pair):
    tid, ttok, uid, utok = pair
    aid, nid = world.book_and_accept(tid, ttok, utok, world.now() + timedelta(days=1))
    _, other_t = world.therapist("Dr. Other")
    _, admin_tok = world.admin()
    _, unverified = world.therapist("Dr. New", status="Under review")
    assert world.api.get(f"/notebooks/{nid}", headers=world.h(other_t)).status_code == 404
    assert world.api.get(f"/notebooks/{nid}/pages/{aid}", headers=world.h(other_t)).status_code == 404
    assert _save(world, other_t, nid, aid, "x").status_code == 404
    assert world.api.get(f"/notebooks/{nid}", headers=world.h(utok)).status_code == 403
    assert world.api.get(f"/notebooks/{nid}", headers=world.h(admin_tok)).status_code == 403
    assert world.api.get("/notebooks", headers=world.h(unverified)).status_code == 403
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Suspended"})
    assert world.api.get(f"/notebooks/{nid}", headers=world.h(ttok)).status_code == 403


def test_stale_autosave_is_refused(world, pair):
    tid, ttok, uid, utok = pair
    aid, nid = world.book_and_accept(tid, ttok, utok, world.now() + timedelta(days=1))
    assert _save(world, ttok, nid, aid, "<p>one</p>", rev=0).json()["rev"] == 1
    r = _save(world, ttok, nid, aid, "<p>from another tab</p>", rev=0)
    assert r.status_code == 409 and "another window" in r.json()["detail"]
    assert _page(world, ttok, nid, aid)["content"] == "<p>one</p>"


def test_finalize_locks_page_and_addenda_are_dated(world, pair):
    tid, ttok, uid, utok = pair
    aid, nid = world.book_and_accept(tid, ttok, utok, world.now() + timedelta(days=1))
    _save(world, ttok, nid, aid, "<p>Plan: wind-down routine</p>")
    r = world.api.post(f"/notebooks/{nid}/pages/{aid}/finalize", headers=world.h(ttok))
    assert r.status_code == 409 and "started" in r.json()["detail"]  # session hasn't happened yet
    r = world.api.post(f"/notebooks/{nid}/pages/{aid}/addenda", headers=world.h(ttok), json={"text": "early"})
    assert r.status_code == 409
    _past(world, nid, aid)
    assert world.api.post(f"/notebooks/{nid}/pages/{aid}/finalize", headers=world.h(ttok)).status_code == 200
    r = _save(world, ttok, nid, aid, "<p>changed</p>")
    assert r.status_code == 409 and "finalized" in r.json()["detail"]
    r = world.api.post(f"/notebooks/{nid}/pages/{aid}/addenda", headers=world.h(ttok),
                       json={"text": "Mother called to confirm attendance."})
    assert r.status_code == 201
    page = _page(world, ttok, nid, aid)
    assert page["status"] == "finalized" and page["content"] == "<p>Plan: wind-down routine</p>"
    assert page["addenda"][0]["text"] == "Mother called to confirm attendance." and page["addenda"][0]["createdAt"]
    assert page["addendaCount"] == 1
    listed = world.api.get(f"/notebooks/{nid}", headers=world.h(ttok)).json()["pages"]
    assert next(x for x in listed if x["id"] == aid)["addendaCount"] == 1
    add_raw = list(world.db.dump(f"notebooks/{nid}/pages/{aid}/addenda/").values())[0]
    assert isinstance(add_raw["textEnc"], bytes)
    assert world.api.post(f"/notebooks/{nid}/pages/{aid}/finalize", headers=world.h(ttok)).status_code == 409


def test_followups_carry_over_until_ticked(world, pair):
    """AC3: follow-ups left unticked in session 2 appear on session 3's page."""
    tid, ttok, uid, utok = pair
    base = world.now() + timedelta(days=1)
    a1, nid = world.book_and_accept(tid, ttok, utok, base)
    a2, _ = world.book_and_accept(tid, ttok, utok, base + timedelta(days=7))
    a3, _ = world.book_and_accept(tid, ttok, utok, base + timedelta(days=14))
    add = lambda text, page: world.api.post(f"/notebooks/{nid}/followups", headers=world.h(ttok),
                                            json={"text": text, "pageId": page}).json()["id"]
    f_open = add("Ask about the wind-down plan", a2)
    f_done = add("Share sleep diary sheet", a2)
    world.api.patch(f"/notebooks/{nid}/followups/{f_done}", headers=world.h(ttok), json={"done": True, "pageId": a2})
    p3 = _page(world, ttok, nid, a3)
    assert [f["text"] for f in p3["followUps"]["carried"]] == ["Ask about the wind-down plan"]
    assert _page(world, ttok, nid, a1)["followUps"] == {"added": [], "carried": []}  # earlier pages unaffected
    p2 = _page(world, ttok, nid, a2)
    assert sorted(f["text"] for f in p2["followUps"]["added"]) == ["Ask about the wind-down plan", "Share sleep diary sheet"]
    # tick it on session 3: it stays on session 3 (done) and no longer carries further
    world.api.patch(f"/notebooks/{nid}/followups/{f_open}", headers=world.h(ttok), json={"done": True, "pageId": a3})
    p3 = _page(world, ttok, nid, a3)
    assert p3["followUps"]["carried"][0]["done"] is True
    raw = world.db.raw(f"notebooks/{nid}/followUps/{f_open}")
    assert isinstance(raw["textEnc"], bytes) and raw["donePageId"] == a3
    detail = world.api.get(f"/notebooks/{nid}", headers=world.h(ttok)).json()
    assert [f["done"] for f in detail["followUps"]] == [True, True]
    assert world.api.delete(f"/notebooks/{nid}/followups/{f_done}", headers=world.h(ttok)).status_code == 200
    assert len(world.api.get(f"/notebooks/{nid}", headers=world.h(ttok)).json()["followUps"]) == 1


def test_session_numbers_follow_appointment_time(world, pair):
    tid, ttok, uid, utok = pair
    base = world.now() + timedelta(days=1)
    later, nid = world.book_and_accept(tid, ttok, utok, base + timedelta(days=7))
    earlier, _ = world.book_and_accept(tid, ttok, utok, base)
    assert world.db.raw(f"notebooks/{nid}/pages/{earlier}")["sessionNumber"] == 1
    assert world.db.raw(f"notebooks/{nid}/pages/{later}")["sessionNumber"] == 2
    assert world.db.raw(f"notebooks/{nid}/pages/{later}")["title"].startswith("Session 2 · ")
    assert world.appt(later)["sessionNumber"] == 2
    # cancelling the first (unused page) renumbers the rest
    world.api.post(f"/appointments/{earlier}/cancel", headers=world.h(utok), json={})
    assert world.db.raw(f"notebooks/{nid}/pages/{earlier}") is None
    assert world.db.raw(f"notebooks/{nid}/pages/{later}")["sessionNumber"] == 1
    assert world.appt(later)["sessionNumber"] == 1


def test_written_pages_survive_cancellation(world, pair):
    tid, ttok, uid, utok = pair
    base = world.now() + timedelta(days=1)
    written, nid = world.book_and_accept(tid, ttok, utok, base)
    with_fu, _ = world.book_and_accept(tid, ttok, utok, base + timedelta(days=1))
    _save(world, ttok, nid, written, "<p>Prep notes</p>")
    world.api.post(f"/notebooks/{nid}/followups", headers=world.h(ttok), json={"text": "x", "pageId": with_fu})
    for aid in (written, with_fu):
        assert world.api.post(f"/appointments/{aid}/cancel", headers=world.h(utok), json={}).status_code == 200
        assert world.db.raw(f"notebooks/{nid}/pages/{aid}") is not None


def test_pinned_summary_and_its_versions(world, pair):
    tid, ttok, uid, utok = pair
    aid, nid = world.book_and_accept(tid, ttok, utok, world.now() + timedelta(days=1))
    put = lambda text: world.api.put(f"/notebooks/{nid}/summary", headers=world.h(ttok), json={"text": text})
    assert put("Second-year student, exam stress.").status_code == 200
    assert world.api.get(f"/notebooks/{nid}", headers=world.h(ttok)).json()["pinnedSummary"] == "Second-year student, exam stress."
    assert "exam" not in repr(world.db.raw(f"notebooks/{nid}"))
    put("Second-year student, exam stress and poor sleep.")
    versions = list(world.db.dump(f"notebooks/{nid}/summaryVersions/").values())
    assert len(versions) == 1 and isinstance(versions[0]["textEnc"], bytes)
    put("Third edit, same 10 minutes")
    assert len(world.db.dump(f"notebooks/{nid}/summaryVersions/")) == 1  # at most one version per 10 minutes
    hist = world.api.get(f"/notebooks/{nid}/summary/versions", headers=world.h(ttok)).json()["versions"]
    assert [v["text"] for v in hist] == ["Second-year student, exam stress."]
    _, other = world.therapist("Dr. Other")
    assert world.api.get(f"/notebooks/{nid}/summary/versions", headers=world.h(other)).status_code == 404
    assert put("x" * 2001).status_code == 422


def test_free_pages_are_editable_with_history(world, pair):
    tid, ttok, uid, utok = pair
    aid, nid = world.book_and_accept(tid, ttok, utok, world.now() + timedelta(days=1))
    r = world.api.post(f"/notebooks/{nid}/pages", headers=world.h(ttok),
                       json={"title": "Treatment plan", "content": "<p>v1</p>", "tags": ["Plan"]})
    assert r.status_code == 201
    pid = r.json()["id"]
    assert _save(world, ttok, nid, pid, "<p>v2</p>", title="Treatment plan (CBT)").status_code == 200
    versions = world.api.get(f"/notebooks/{nid}/pages/{pid}/versions", headers=world.h(ttok)).json()["versions"]
    assert len(versions) == 1
    v = world.api.get(f"/notebooks/{nid}/pages/{pid}/versions/{versions[0]['id']}", headers=world.h(ttok)).json()
    assert v["content"] == "<p>v1</p>" and v["title"] == "Treatment plan"
    assert world.api.post(f"/notebooks/{nid}/pages/{pid}/finalize", headers=world.h(ttok)).status_code == 409
    page = _page(world, ttok, nid, pid)
    assert page["title"] == "Treatment plan (CBT)" and page["content"] == "<p>v2</p>"
    # session titles are automatic
    assert _save(world, ttok, nid, aid, "<p>x</p>", title="Custom").status_code == 409


def test_list_and_search_text(world, pair):
    tid, ttok, uid, utok = pair
    aid, nid = world.book_and_accept(tid, ttok, utok, world.now() + timedelta(days=1))
    _save(world, ttok, nid, aid, "<h3>Plan</h3><p>Try <strong>box breathing</strong> nightly</p>")
    world.api.put(f"/notebooks/{nid}/summary", headers=world.h(ttok), json={"text": "Exam stress"})
    world.api.post(f"/notebooks/{nid}/followups", headers=world.h(ttok), json={"text": "Check sleep", "pageId": aid})
    rows = world.api.get("/notebooks", headers=world.h(ttok)).json()["notebooks"]
    assert len(rows) == 1 and rows[0]["clientDisplayName"] == "Sara M."
    assert rows[0]["pageCount"] == 1 and rows[0]["openFollowUps"] == 1 and rows[0]["editedPages"] == 1
    entries = world.api.get("/notebooks/search-text", headers=world.h(ttok)).json()["entries"]
    texts = {e["title"]: e["text"] for e in entries}
    assert "box breathing" in texts[next(t for t in texts if t.startswith("Session 1"))]
    assert texts["Pinned summary"] == "Exam stress"
    # another therapist sees nothing of it
    _, other_t = world.therapist("Dr. Other")
    assert world.api.get("/notebooks", headers=world.h(other_t)).json()["notebooks"] == []
    assert world.api.get("/notebooks/search-text", headers=world.h(other_t)).json()["entries"] == []


def test_html_to_text_and_titles():
    assert nb.html_to_text("<h3>Plan</h3><p>A <b>b</b></p><ul><li>x</li><li>y</li></ul>") == "Plan\nA b\nx\ny"
    assert nb.html_to_text("") == ""


def test_followups_for_page_rules():
    pages = {"s1": {"type": "session", "sessionNumber": 1}, "s2": {"type": "session", "sessionNumber": 2},
             "s3": {"type": "session", "sessionNumber": 3}, "free": {"type": "free"}}
    fus = [{"id": "a", "sourcePageId": "s1", "done": False}, {"id": "b", "sourcePageId": "s2", "done": True,
                                                              "donePageId": "s2"},
           {"id": "c", "sourcePageId": "free", "done": False}, {"id": "d", "sourcePageId": "s3", "done": False}]
    v = nb.followups_for_page(pages, fus, "s3")
    assert [f["id"] for f in v["added"]] == ["d"] and [f["id"] for f in v["carried"]] == ["a", "c"]
    v = nb.followups_for_page(pages, fus, "s1")
    assert [f["id"] for f in v["added"]] == ["a"] and [f["id"] for f in v["carried"]] == ["c"]
    assert nb.followups_for_page(pages, fus, "free") == {"added": [fus[2]], "carried": []}
