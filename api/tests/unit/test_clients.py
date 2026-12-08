"""M7 shared records (design doc v2, section 3.13): a therapist sees only what
a client actively shares with them; revoked or deleted items disappear."""
from datetime import timedelta

import pytest

from app.routers.clients import share_id


def _journal(w, uid, jid, text, title=None, days_ago=1):
    w.db.document(f"users/{uid}/journals/{jid}").set({
        "text": text, "title": title, "source": "text", "createdAt": w.now() - timedelta(days=days_ago),
        "editedAt": None, "clientId": jid, "analysisStatus": "none"})


def _share(w, uid, tid, item_type, ref="all", days_ago=0, revoked=False):
    sid = share_id(uid, tid, item_type, ref)
    w.db.document(f"shares/{sid}").set({"userId": uid, "therapistId": tid, "itemType": item_type, "itemRef": ref,
                                        "sharedAt": w.now() - timedelta(days=days_ago),
                                        "revokedAt": w.now() if revoked else None})
    return sid


@pytest.fixture
def setup(world):
    tid, ttok = world.therapist()
    uid, utok = world.client("Sara M.")
    aid, nid = world.book(tid, ttok, utok, world.now() + timedelta(days=2))
    _journal(world, uid, "j1", "I thought it would go worse than it did. Still tired.", "After the mock exam")
    _journal(world, uid, "j2", "Ammi called and I pretended everything was fine.", "Missing home", days_ago=9)
    _journal(world, uid, "j3", "Private entry I never shared.", "Private")
    _share(world, uid, tid, "journal", "j1")
    _share(world, uid, tid, "journal", "j2", days_ago=8)
    return tid, ttok, uid, utok, aid, nid


def test_client_list_shows_accepted_clients_with_share_counts(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    pending_uid, pending_tok = world.client("Only requested")
    world.appointment(tid, pending_uid, world.now() + timedelta(days=3), status="Pending")
    sharer_uid, _ = world.client("Shared first")
    _share(world, sharer_uid, tid, "trends")
    rows = {r["displayName"]: r for r in world.api.get("/clients", headers=world.h(ttok)).json()["clients"]}
    assert set(rows) == {"Sara M.", "Shared first"}
    sara = rows["Sara M."]
    assert sara["shared"]["journals"] == 2 and sara["shared"]["newJournals"] == 1
    assert sara["nextSession"] and sara["sessions"] == 0 and sara["notebookId"] == nid
    assert rows["Shared first"]["shared"]["trends"] is True and rows["Shared first"]["notebookId"] is None
    assert "email" not in repr(rows) and "@example.com" not in repr(rows)


def test_detail_lists_only_active_shared_entries(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    world.api.put(f"/notebooks/{nid}/summary", headers=world.h(ttok), json={"text": "Exam stress, poor sleep."})
    d = world.api.get(f"/clients/{uid}", headers=world.h(ttok)).json()
    assert [j["id"] for j in d["journals"]] == ["j1", "j2"]
    assert d["journals"][0]["title"] == "After the mock exam" and "worse" in d["journals"][0]["excerpt"]
    assert d["pinnedSummary"]["text"] == "Exam stress, poor sleep."
    assert d["sessionsList"][0]["id"] == aid and d["categories"] == []


def test_shared_entry_readable_unshared_not(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    world.db.document(f"users/{uid}/journals/j1").update(
        {"topics": {"stressors": ["Exams"], "events": ["Mock exam"], "version": 1}, "analysisStatus": "done"})
    r = world.api.get(f"/clients/{uid}/journals/j1", headers=world.h(ttok))
    assert r.status_code == 200 and r.json()["text"].startswith("I thought")
    assert r.json()["insights"] == {"stressors": ["Exams"], "events": ["Mock exam"]}
    # after an edit the old topics no longer describe the text: the therapist sees none until re-analysed
    world.db.document(f"users/{uid}/journals/j1").update({"version": 2, "analysisStatus": "pending"})
    assert world.api.get(f"/clients/{uid}/journals/j1", headers=world.h(ttok)).json()["insights"] ==         {"stressors": [], "events": []}
    assert world.api.get(f"/clients/{uid}/journals/j3", headers=world.h(ttok)).status_code == 404


def test_shared_entry_has_its_formatting_and_photos(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    body = '{"v":1,"b":[{"k":"p","r":[["Bold",1,null]]}]}'
    world.db.document(f"users/{uid}/journals/j1").update(
        {"body": body, "photos": [{"id": "p1", "thumb": b"t", "w": 400, "h": 300}]})
    world.db.document(f"users/{uid}/journals/j1/photos/p1").set({"data": b"JPEG-full", "createdAt": world.now()})
    world.db.document(f"users/{uid}/journals/j3/photos/p9").set({"data": b"private", "createdAt": world.now()})
    j = world.api.get(f"/clients/{uid}/journals/j1", headers=world.h(ttok)).json()
    assert j["body"] == body and j["photos"] == [{"id": "p1", "w": 400, "h": 300}]
    r = world.api.get(f"/clients/{uid}/journals/j1/photos/p1", headers=world.h(ttok))
    assert r.status_code == 200 and r.content == b"JPEG-full" and r.headers["content-type"] == "image/jpeg"
    assert world.api.get(f"/clients/{uid}/journals/j1/photos/p9", headers=world.h(ttok)).status_code == 404
    assert world.api.get(f"/clients/{uid}/journals/j3/photos/p9", headers=world.h(ttok)).status_code == 404
    world.db.document(f"shares/{share_id(uid, tid, 'journal', 'j1')}").update({"revokedAt": world.now()})
    assert world.api.get(f"/clients/{uid}/journals/j1/photos/p1", headers=world.h(ttok)).status_code == 404
    other_tid, other_tok = world.therapist("Dr. Other")
    assert world.api.get(f"/clients/{uid}/journals/j1/photos/p1", headers=world.h(other_tok)).status_code == 404


def test_revoked_and_deleted_items_disappear_everywhere(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    world.db.document(f"shares/{share_id(uid, tid, 'journal', 'j1')}").update({"revokedAt": world.now()})
    world.db.document(f"users/{uid}/journals/j2").delete()
    assert world.api.get(f"/clients/{uid}/journals/j1", headers=world.h(ttok)).status_code == 404
    assert world.api.get(f"/clients/{uid}/journals/j2", headers=world.h(ttok)).status_code == 404
    d = world.api.get(f"/clients/{uid}", headers=world.h(ttok)).json()
    assert d["journals"] == []
    recent = world.api.get("/clients/shares/recent?days=30", headers=world.h(ttok)).json()["shares"]
    assert recent == []
    # the notebook is the therapist's own record and is not affected
    assert world.api.get(f"/notebooks/{nid}", headers=world.h(ttok)).status_code == 200


def test_share_is_for_one_therapist_and_one_client(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    other_tid, other_tok = world.therapist("Dr. Other")
    assert world.api.get(f"/clients/{uid}/journals/j1", headers=world.h(other_tok)).status_code == 404
    assert world.api.get(f"/clients/{uid}", headers=world.h(other_tok)).status_code == 404
    # a share of j1 by Sara can't be used to read another client's j1
    bob, _ = world.client("Bob")
    _journal(world, bob, "j1", "Bob's own entry")
    assert world.api.get(f"/clients/{bob}/journals/j1", headers=world.h(ttok)).status_code == 404


def test_recent_shares_for_dashboard(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    _share(world, uid, tid, "insightCards")
    rows = world.api.get("/clients/shares/recent", headers=world.h(ttok)).json()["shares"]
    assert [(r["itemType"], r["title"]) for r in rows] == [("insightCards", None), ("journal", "After the mock exam")]
    assert all(r["clientName"] == "Sara M." for r in rows)


def test_access_needs_a_verified_therapist(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    assert world.api.get("/clients", headers=world.h(utok)).status_code == 403
    _, admin_tok = world.admin()
    assert world.api.get(f"/clients/{uid}/journals/j1", headers=world.h(admin_tok)).status_code == 403
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Suspended"})
    assert world.api.get(f"/clients/{uid}/journals/j1", headers=world.h(ttok)).status_code == 403
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Needs more information"})
    assert world.api.get("/clients", headers=world.h(ttok)).status_code == 403


def test_untitled_entries_get_a_title_from_text(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    _journal(world, uid, "j4", "one two three four five six seven eight")
    _share(world, uid, tid, "journal", "j4")
    r = world.api.get(f"/clients/{uid}/journals/j4", headers=world.h(ttok)).json()
    assert r["title"] == "one two three four five six…"


def test_a_revoked_sign_in_or_a_suspension_still_stops_every_read(world, setup):
    """The sign-in check and the account are read at the same time; both must pass."""
    tid, ttok, uid, utok, aid, nid = setup
    paths = ("/clients", f"/clients/{uid}", f"/notebooks/{nid}", f"/notebooks/{nid}/pages/{aid}", "/therapists/me/reliability")
    codes = lambda: {world.api.get(x, headers=world.h(ttok)).status_code for x in paths}
    assert codes() == {200}
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Suspended"})
    assert codes() == {403}
    world.db.document(f"therapists/{tid}").update({"verificationStatus": "Verified"})
    world.auth.users[tid].tokens_valid_after_timestamp = world.now().timestamp() + 60
    assert codes() == {401}


def test_detail_has_only_this_therapists_sessions_with_the_client(world, setup):
    tid, ttok, uid, utok, aid, nid = setup
    other, otok = world.therapist()
    world.book(other, otok, utok, world.now() + timedelta(days=4))
    d = world.api.get(f"/clients/{uid}", headers=world.h(ttok)).json()
    assert [s["id"] for s in d["sessionsList"]] == [aid]
    assert world.api.get(f"/notebooks/{nid}", headers=world.h(otok)).status_code == 404
    assert world.api.get(f"/notebooks/{nid}/pages/{aid}", headers=world.h(otok)).status_code == 404
