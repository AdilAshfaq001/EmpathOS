"""Firebase Admin SDK initialisation (one app per process).

`db()` and `fb_auth()` are the only ways the app reaches Firestore and Firebase
Auth. Unit tests swap both for in-memory fakes with `use_test_backends()`, so
they never touch the real project.
"""
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache, wraps

import firebase_admin
from firebase_admin import auth, credentials, firestore
from google.cloud.firestore_v1 import transactional as _transactional

from .config import get_settings

_test_db = None
_test_auth = None


@lru_cache
def get_app() -> firebase_admin.App:
    s = get_settings()
    path = s.credentials_path
    if not path.exists():
        raise RuntimeError(
            f"Firebase service account not found at {path}. Download it from "
            "Firebase console > Project settings > Service accounts and set "
            "FIREBASE_CREDENTIALS in api/.env."
        )
    cred = credentials.Certificate(str(path))
    return firebase_admin.initialize_app(cred, {"projectId": s.firebase_project_id})


def db():
    if _test_db is not None:
        return _test_db
    return firestore.client(get_app())


def fb_auth():
    if _test_auth is not None:
        return _test_auth
    get_app()
    return auth


def use_test_backends(fake_db, fake_auth) -> None:
    """Route every db()/fb_auth() call to in-memory fakes (tests only)."""
    global _test_db, _test_auth
    _test_db, _test_auth = fake_db, fake_auth


def transactional(fn):
    """Like google.cloud.firestore_v1.transactional, but also runs against the
    test fake (which serialises transactions and enforces reads-before-writes)."""
    real = _transactional(fn)

    @wraps(fn)
    def call(tx, *args, **kwargs):
        if getattr(tx, "is_fake", False):
            return tx.run(fn, *args, **kwargs)
        return real(tx, *args, **kwargs)

    return call


SERVER_TIMESTAMP = firestore.SERVER_TIMESTAMP
DELETE_FIELD = firestore.DELETE_FIELD
Increment = firestore.Increment
ArrayUnion = firestore.ArrayUnion
ArrayRemove = firestore.ArrayRemove


_readers = ThreadPoolExecutor(max_workers=32, thread_name_prefix="firestore-read")


def together(read, items) -> list:
    """[read(x) for x in items], with the reads at the same time: one round trip to
    Firestore instead of one for each. `read` must not call this itself."""
    return list(_readers.map(read, items))
