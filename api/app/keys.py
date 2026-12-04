"""Per-owner data keys, stored wrapped in keys/{ownerId} (backend-only collection)."""
import threading

from . import crypto
from .firebase import SERVER_TIMESTAMP, db, transactional

_cache: dict[str, bytes] = {}
_lock = threading.Lock()


def clear_cache() -> None:
    with _lock:
        _cache.clear()


def get_data_key(owner_id: str) -> bytes:
    """Return the owner's data key, creating it on first use (race-safe).
    Unwrapped keys are kept in process memory only (never written anywhere)."""
    with _lock:
        if owner_id in _cache:
            return _cache[owner_id]
    ref = db().collection("keys").document(owner_id)

    @transactional
    def ensure(tx):
        snap = ref.get(transaction=tx)
        if snap.exists:
            return snap.get("wrapped")
        wrapped = crypto.wrap_key(crypto.new_data_key(), owner_id)
        tx.set(ref, {"wrapped": wrapped, "keyVersion": crypto.KEY_VERSION, "createdAt": SERVER_TIMESTAMP})
        return wrapped

    key = crypto.unwrap_key(bytes(ensure(db().transaction())), owner_id)
    with _lock:
        _cache[owner_id] = key
    return key
