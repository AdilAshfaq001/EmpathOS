"""Core building blocks: the Firestore fake itself, encrypted file chunks,
per-owner data keys, the audit log and request authentication."""
import secrets
import time
from types import SimpleNamespace

import pytest
from google.api_core.exceptions import NotFound

from app import audit, crypto, filestore, keys, security
from app.firebase import DELETE_FIELD, SERVER_TIMESTAMP, ArrayUnion, Increment, db, transactional
from tests.fakes import ReadAfterWriteError


# ----------------------------------------------------------------------------- the fake behaves like Firestore
def test_fake_transforms_and_update_semantics(world):
    ref = db().collection("c").document("d")
    with pytest.raises(NotFound):
        ref.update({"x": 1})
    ref.set({"n": 1, "tags": ["a"], "m": {"k": 1, "drop": 2}})
    ref.update({"n": Increment(2), "tags": ArrayUnion(["a", "b"]), "m.drop": DELETE_FIELD, "m.new": 3,
                "at": SERVER_TIMESTAMP})
    d = ref.get().to_dict()
    assert d["n"] == 3 and d["tags"] == ["a", "b"] and d["m"] == {"k": 1, "new": 3} and d["at"] is not None
    ref.set({"m": {"z": 1}}, merge=True)
    assert ref.get().to_dict()["m"] == {"k": 1, "new": 3, "z": 1}
    with pytest.raises(KeyError):
        ref.get().get("missing")
    assert db().collection("c").document("nope").get().get("x") is None


def test_fake_transactions_read_before_write_and_rollback(world):
    ref = db().collection("c").document("t")
    ref.set({"v": 1})

    @transactional
    def bad(tx):
        tx.update(ref, {"v": 2})
        ref.get(transaction=tx)

    with pytest.raises(ReadAfterWriteError):
        bad(db().transaction())
    assert ref.get().get("v") == 1  # nothing applied

    @transactional
    def boom(tx):
        ref.get(transaction=tx)
        tx.update(ref, {"v": 3})
        raise RuntimeError("abort")

    with pytest.raises(RuntimeError):
        boom(db().transaction())
    assert ref.get().get("v") == 1


def test_fake_queries(world):
    col = db().collection("q")
    for i, (s, n) in enumerate([("a", 3), ("b", 1), ("a", 2), ("c", None)]):
        col.document(f"d{i}").set({"s": s, "n": n, "nested": {"k": i}})
    col.document("d9").set({"other": True})
    assert [x.id for x in col.where("s", "==", "a").stream()] == ["d0", "d2"]
    assert [x.id for x in col.where("s", "in", ["b", "c"]).stream()] == ["d1", "d3"]
    assert [x.id for x in col.order_by("n").stream()] == ["d3", "d1", "d2", "d0"] or \
        [x.id for x in col.where("n", ">", 0).order_by("n").stream()] == ["d1", "d2", "d0"]
    assert [x.id for x in col.where("n", ">=", 2).order_by("n", direction="DESCENDING").limit(1).stream()] == ["d0"]
    assert [x.id for x in col.where("nested.k", "==", 2).stream()] == ["d2"]
    assert col.where("s", "==", "a").count().get()[0][0].value == 2
    assert [c.id for c in db().collections()] == ["q"]


# ----------------------------------------------------------------------------- encrypted file chunks
def test_filestore_roundtrip_chunks_and_delete(world):
    parent = db().collection("therapists").document("t1")
    key = crypto.new_data_key()
    data = b"%PDF-1.4\n" + secrets.token_bytes(2_000_000)
    stored = filestore.store(parent, key, data, "degree.pdf", {"kind": "attested_degree"})
    assert stored.mime == "application/pdf" and stored.size == len(data)
    chunks = world.db.dump(f"therapists/t1/files/{stored.id}/chunks/")
    assert len(chunks) == 3 and all(len(c["data"]) <= 900 * 1024 for c in chunks.values())
    meta, back = filestore.load(parent, key, stored.id)
    assert back == data and meta["kind"] == "attested_degree"
    with pytest.raises(crypto.CryptoError):
        filestore.load(parent, crypto.new_data_key(), stored.id)
    filestore.delete(parent, stored.id)
    assert not world.db.dump(f"therapists/t1/files/{stored.id}")


@pytest.mark.parametrize("data,ok", [(b"\x89PNG\r\n\x1a\nxx", True), (b"\xff\xd8\xff\xe0jpeg", True),
                                     (b"%PDF-1.7", True), (b"GIF89a", False), (b"MZ\x90", False), (b"", False)])
def test_filestore_magic_bytes(data, ok):
    if ok:
        assert filestore.validate(data)
    else:
        with pytest.raises(filestore.FileRejected):
            filestore.validate(data)


# ----------------------------------------------------------------------------- data keys
def test_data_key_created_once_and_stored_wrapped(world):
    k1 = keys.get_data_key("owner-1")
    keys.clear_cache()
    k2 = keys.get_data_key("owner-1")
    assert k1 == k2 and len(k1) == 32
    raw = world.db.raw("keys/owner-1")
    assert k1 not in raw["wrapped"] and crypto.unwrap_key(raw["wrapped"], "owner-1") == k1
    assert keys.get_data_key("owner-2") != k1


# ----------------------------------------------------------------------------- audit log
def test_audit_log_entry(world):
    actor = SimpleNamespace(uid="a1", role="admin", name="Admin · Unit")
    audit.log(actor, "Suspended therapist", "therapist", "t1", "Dr. X", reason="why", extra={"n": 1})
    (entry,) = world.db.dump("auditLog/").values()
    assert entry["actorId"] == "a1" and entry["action"] == "Suspended therapist" and entry["at"] and entry["extra"] == {"n": 1}


# ----------------------------------------------------------------------------- request authentication
def test_missing_or_bad_tokens_are_401(world):
    assert world.api.get("/therapists/me/application").status_code == 401
    assert world.api.get("/therapists/me/application", headers={"Authorization": "Bearer nope"}).status_code == 401
    assert world.api.get("/notebooks", headers={"Authorization": "Basic abc"}).status_code == 401


def test_small_clock_difference_with_firebase_is_tolerated(world):
    """Tokens carry Google's issue time. If this server's clock is a little behind, a token used straight away
    looks issued in the future: a few seconds pass, a large gap is still refused."""
    tid, _ = world.therapist()

    def issued_ahead_by(seconds):
        return world.h(world.auth.sign_in(tid, mfa=True, iat=time.time() + seconds))

    assert world.api.get("/notebooks", headers=issued_ahead_by(4)).status_code == 200
    late = security.TOKEN_CLOCK_SKEW_SECONDS + 5
    assert world.api.get("/notebooks", headers=issued_ahead_by(late)).status_code == 401


def test_roles_are_enforced(world):
    uid, utok = world.client()
    tid, ttok = world.therapist()
    assert world.api.get("/admin/cases", headers=world.h(utok)).status_code == 403
    assert world.api.get("/notebooks", headers=world.h(utok)).status_code == 403
    assert world.api.post("/users/me/init", headers=world.h(ttok), json={"displayName": "x"}).status_code == 409
    _, unverified_email = world.therapist("Dr. Unverified", email_verified=False)
    assert world.api.get("/notebooks", headers=world.h(unverified_email)).status_code == 403
    no_role = world.auth.sign_in(world.auth.create_user(email="norole@example.com").uid)
    assert world.api.post("/appointments/x/cancel", headers=world.h(no_role), json={}).status_code == 403


def test_health(world):
    assert world.api.get("/health").json() == {"ok": True}
