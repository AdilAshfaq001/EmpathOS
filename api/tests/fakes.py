"""In-memory stand-ins for Firestore and Firebase Auth, for offline unit tests.

They cover the part of the google-cloud-firestore / firebase_admin.auth API the
backend uses, with the behaviour that matters for correctness:

* transactions are serialised (one at a time) and must do every read before
  any write, as on real Firestore;
* update() on a missing document raises NotFound;
* SERVER_TIMESTAMP, DELETE_FIELD, Increment, ArrayUnion and ArrayRemove work;
* queries support ==, !=, <, <=, >, >=, in, not-in, array_contains, order_by,
  limit and count(); documents missing a filtered or ordered field are skipped.

ID tokens are opaque strings issued by FakeAuth.sign_in(); verify_id_token()
returns their claims, honouring revocation like the real check_revoked=True and
rejecting tokens issued in the future beyond clock_skew_seconds.
"""
from __future__ import annotations

import copy
import secrets
import threading
import time
from datetime import datetime, timezone

from google.api_core.exceptions import NotFound
from google.cloud.firestore_v1 import DELETE_FIELD, SERVER_TIMESTAMP
from google.cloud.firestore_v1.transforms import ArrayRemove, ArrayUnion, Increment

_MISSING = object()


def _now():
    return datetime.now(timezone.utc)


def _auto_id():
    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
    return "".join(secrets.choice(alphabet) for _ in range(20))


def _order_key(v):
    """Firestore's cross-type order: null < bool < number < timestamp < string < bytes < array < map."""
    if v is None:
        return (0, 0)
    if isinstance(v, bool):
        return (1, v)
    if isinstance(v, (int, float)):
        return (2, v)
    if isinstance(v, datetime):
        return (3, v)
    if isinstance(v, str):
        return (4, v)
    if isinstance(v, bytes):
        return (5, v)
    if isinstance(v, list):
        return (6, [_order_key(x) for x in v])
    return (7, sorted((k, _order_key(x)) for k, x in v.items()) if isinstance(v, dict) else str(v))


def _lookup(data: dict, field: str):
    cur = data
    for part in field.split("."):
        if not isinstance(cur, dict) or part not in cur:
            return _MISSING
        cur = cur[part]
    return cur


def _resolve(value, old=_MISSING):
    """Apply write transforms (server timestamp, increment, array ops)."""
    if value is SERVER_TIMESTAMP:
        return _now()
    if isinstance(value, Increment):
        base = old if isinstance(old, (int, float)) and old is not _MISSING else 0
        return base + value.value
    if isinstance(value, ArrayUnion):
        base = list(old) if isinstance(old, list) else []
        return base + [v for v in value.values if v not in base]
    if isinstance(value, ArrayRemove):
        base = list(old) if isinstance(old, list) else []
        return [v for v in base if v not in value.values]
    if isinstance(value, dict):
        return {k: _resolve(v, _lookup(old, k) if isinstance(old, dict) else _MISSING)
                for k, v in value.items() if v is not DELETE_FIELD}
    if isinstance(value, list):
        return [_resolve(v) for v in value]
    return copy.deepcopy(value)


def _set_path(data: dict, field: str, value):
    parts = field.split(".")
    cur = data
    for part in parts[:-1]:
        if not isinstance(cur.get(part), dict):
            cur[part] = {}
        cur = cur[part]
    if value is DELETE_FIELD:
        cur.pop(parts[-1], None)
    else:
        cur[parts[-1]] = _resolve(value, cur.get(parts[-1], _MISSING))


def _merge(dst: dict, src: dict):
    for k, v in src.items():
        if v is DELETE_FIELD:
            dst.pop(k, None)
        elif isinstance(v, dict) and isinstance(dst.get(k), dict):
            _merge(dst[k], v)
        else:
            dst[k] = _resolve(v, dst.get(k, _MISSING))


# ----------------------------------------------------------------------------- snapshots
class FakeSnapshot:
    def __init__(self, ref: "FakeDocumentRef", data: dict | None):
        self.reference = ref
        self.id = ref.id
        self._data = copy.deepcopy(data) if data is not None else None

    @property
    def exists(self) -> bool:
        return self._data is not None

    def to_dict(self):
        return copy.deepcopy(self._data) if self._data is not None else None

    def get(self, field: str):
        if self._data is None:
            return None
        v = _lookup(self._data, field)
        if v is _MISSING:
            raise KeyError(field)
        return copy.deepcopy(v)


# ----------------------------------------------------------------------------- references
class FakeDocumentRef:
    def __init__(self, store: "FakeFirestore", path: str):
        self._store = store
        self.path = path
        self.id = path.rsplit("/", 1)[-1]

    def __eq__(self, other):
        return isinstance(other, FakeDocumentRef) and other.path == self.path

    def __hash__(self):
        return hash(self.path)

    @property
    def parent(self):
        return FakeCollectionRef(self._store, self.path.rsplit("/", 1)[0])

    def collection(self, name: str) -> "FakeCollectionRef":
        return FakeCollectionRef(self._store, f"{self.path}/{name}")

    def collections(self):
        return self._store._child_collections(self.path)

    def get(self, field_paths=None, transaction=None):
        if transaction is not None:
            transaction._note_read()
        with self._store._lock:
            return FakeSnapshot(self, self._store._docs.get(self.path))

    def set(self, data: dict, merge: bool = False):
        self._store._write(("set", self, data, merge))

    def create(self, data: dict):
        self._store._write(("create", self, data, False))

    def update(self, data: dict):
        self._store._write(("update", self, data, False))

    def delete(self):
        self._store._write(("delete", self, None, False))


class FakeQuery:
    def __init__(self, store, path, filters=None, orders=None, limit_n=None, group=None):
        self._store = store
        self._path = path
        self._filters = filters or []
        self._orders = orders or []
        self._limit = limit_n
        self._fields = None  # select(): only these come back
        self._group = group  # a collection-group query: every collection with this id

    def _clone(self, **kw):
        q = FakeQuery(self._store, self._path, list(self._filters), list(self._orders), self._limit, self._group)
        q._fields = self._fields
        for k, v in kw.items():
            setattr(q, k, v)
        return q

    def where(self, field=None, op=None, value=None, *, filter=None):
        if filter is not None:
            field, op, value = filter.field_path, filter.op_string, filter.value
        return self._clone(_filters=self._filters + [(field, op, value)])

    def order_by(self, field, direction="ASCENDING"):
        return self._clone(_orders=self._orders + [(field, str(direction).upper())])

    def limit(self, n):
        return self._clone(_limit=n)

    def select(self, fields):
        return self._clone(_fields=set(fields))

    @staticmethod
    def _match(data, doc_id, field, op, value):
        actual = doc_id if field == "__name__" else _lookup(data, field)
        if actual is _MISSING:
            return False
        try:
            if op == "==":
                return actual == value
            if op == "!=":
                return actual != value and actual is not None
            if op == "<":
                return actual is not None and actual < value
            if op == "<=":
                return actual is not None and actual <= value
            if op == ">":
                return actual is not None and actual > value
            if op == ">=":
                return actual is not None and actual >= value
            if op == "in":
                return actual in value
            if op == "not-in":
                return actual not in value and actual is not None
            if op == "array_contains":
                return isinstance(actual, list) and value in actual
            if op == "array_contains_any":
                return isinstance(actual, list) and any(v in actual for v in value)
        except TypeError:
            return False
        raise ValueError(f"unsupported operator {op}")

    def _results(self):
        prefix = self._path + "/"
        depth = self._path.count("/") + 1
        with self._store._lock:
            if self._group:
                rows = [(p, copy.deepcopy(d)) for p, d in self._store._docs.items()
                        if p.count("/") % 2 == 1 and p.split("/")[-2] == self._group]
            else:
                rows = [(p, copy.deepcopy(d)) for p, d in self._store._docs.items()
                        if p.startswith(prefix) and p.count("/") == depth]
        rows = [(p, d) for p, d in rows
                if all(self._match(d, p.rsplit("/", 1)[-1], f, o, v) for f, o, v in self._filters)]
        for field, direction in reversed(self._orders or [("__name__", "ASCENDING")]):
            if field != "__name__":
                rows = [(p, d) for p, d in rows if _lookup(d, field) is not _MISSING]
            key = (lambda r: r[0]) if field == "__name__" else (lambda r, f=field: _order_key(_lookup(r[1], f)))
            rows.sort(key=key, reverse=direction.startswith("DESC"))
        if self._limit is not None:
            rows = rows[: self._limit]
        return [FakeSnapshot(FakeDocumentRef(self._store, p), d) for p, d in rows]

    def stream(self, transaction=None):
        if transaction is not None:
            transaction._note_read()
        rows = self._results()
        if self._fields is not None:
            rows = [FakeSnapshot(s.reference, {k: v for k, v in s.to_dict().items() if k in self._fields}) for s in rows]
        return iter(rows)

    def get(self, transaction=None):
        return list(self.stream(transaction))

    def count(self):
        q = self

        class _Agg:
            def __init__(self, value):
                self.value = value

        class _Count:
            def get(self_inner, transaction=None):
                return [[_Agg(len(q._results()))]]

        return _Count()


class FakeCollectionRef(FakeQuery):
    def __init__(self, store, path):
        super().__init__(store, path)
        self.id = path.rsplit("/", 1)[-1]

    def document(self, doc_id: str | None = None) -> FakeDocumentRef:
        return FakeDocumentRef(self._store, f"{self._path}/{doc_id or _auto_id()}")

    def add(self, data: dict):
        ref = self.document()
        ref.set(data)
        return None, ref

    def list_documents(self):
        seen = set()
        prefix = self._path + "/"
        with self._store._lock:
            for p in self._store._docs:
                if p.startswith(prefix):
                    seen.add(p[len(prefix):].split("/", 1)[0])
        return [self.document(i) for i in sorted(seen)]


# ----------------------------------------------------------------------------- writes
class FakeBatch:
    def __init__(self, store):
        self._store = store
        self._ops = []

    def set(self, ref, data, merge=False):
        self._ops.append(("set", ref, data, merge))

    def create(self, ref, data):
        self._ops.append(("create", ref, data, False))

    def update(self, ref, data):
        self._ops.append(("update", ref, data, False))

    def delete(self, ref):
        self._ops.append(("delete", ref, None, False))

    def commit(self):
        self._store._apply(self._ops)
        self._ops = []


class ReadAfterWriteError(Exception):
    pass


class FakeTransaction(FakeBatch):
    is_fake = True

    def __init__(self, store):
        super().__init__(store)
        self._wrote = False

    def _note_read(self):
        if self._ops:
            raise ReadAfterWriteError("Firestore transactions must do all reads before any write.")

    def get(self, ref_or_query):
        if isinstance(ref_or_query, FakeDocumentRef):
            return ref_or_query.get(transaction=self)
        return ref_or_query.stream(transaction=self)

    def run(self, fn, *args, **kwargs):
        with self._store._lock:  # serialise: concurrent transactions run one at a time
            self._ops = []
            result = fn(self, *args, **kwargs)
            self._store._apply(self._ops)
            self._ops = []
            return result


class FakeFirestore:
    def __init__(self):
        self._docs: dict[str, dict] = {}
        self._lock = threading.RLock()

    # -- API
    def collection(self, name: str) -> FakeCollectionRef:
        return FakeCollectionRef(self, name)

    def document(self, path: str) -> FakeDocumentRef:
        return FakeDocumentRef(self, path)

    def collection_group(self, name: str) -> FakeQuery:
        return FakeQuery(self, name, group=name)

    def batch(self) -> FakeBatch:
        return FakeBatch(self)

    def transaction(self, **_kw) -> FakeTransaction:
        return FakeTransaction(self)

    def collections(self):
        return self._child_collections("")

    def recursive_delete(self, ref):
        path = ref.path if hasattr(ref, "path") else ref._path
        with self._lock:
            for p in [p for p in self._docs if p == path or p.startswith(path + "/")]:
                del self._docs[p]

    # -- helpers for tests
    def dump(self, prefix: str = "") -> dict:
        with self._lock:
            return {p: copy.deepcopy(d) for p, d in self._docs.items() if p.startswith(prefix)}

    def raw(self, path: str):
        return copy.deepcopy(self._docs.get(path))

    # -- internals
    def _child_collections(self, parent: str):
        prefix = parent + "/" if parent else ""
        names = set()
        with self._lock:
            for p in self._docs:
                if p.startswith(prefix):
                    rest = p[len(prefix):]
                    if rest.count("/") >= 1:
                        names.add(rest.split("/", 1)[0])
        return [FakeCollectionRef(self, prefix + n) for n in sorted(names)]

    def _write(self, op):
        self._apply([op])

    def _apply(self, ops):
        with self._lock:
            staged = copy.deepcopy(self._docs)
            for kind, ref, data, merge in ops:
                cur = staged.get(ref.path)
                if kind == "delete":
                    staged.pop(ref.path, None)
                elif kind == "create":
                    if cur is not None:
                        raise ValueError(f"Document already exists: {ref.path}")
                    staged[ref.path] = _resolve(data)
                elif kind == "set":
                    if merge and cur is not None:
                        new = copy.deepcopy(cur)
                        _merge(new, data)
                        staged[ref.path] = new
                    else:
                        staged[ref.path] = _resolve(data)
                elif kind == "update":
                    if cur is None:
                        raise NotFound(f"No document to update: {ref.path}")
                    new = copy.deepcopy(cur)
                    for field, value in data.items():
                        _set_path(new, field, value)
                    staged[ref.path] = new
            self._docs = staged


# ----------------------------------------------------------------------------- auth
class _AuthError(Exception):
    pass


class FakeUserRecord:
    def __init__(self, uid, email=None, display_name=None, email_verified=False, password=None, phone_number=None):
        self.uid = uid
        self.email = email
        self.display_name = display_name
        self.email_verified = email_verified
        self.phone_number = phone_number
        self.disabled = False
        self.custom_claims = None
        self._password = password
        self.tokens_valid_after_timestamp = 0


class _ListUsersPage:
    def __init__(self, users):
        self.users = users

    def iterate_all(self):
        return iter(self.users)


class FakeAuth:
    class UserNotFoundError(_AuthError):
        pass

    class EmailAlreadyExistsError(_AuthError):
        pass

    class RevokedIdTokenError(_AuthError):
        pass

    class InvalidIdTokenError(_AuthError):
        pass

    def __init__(self):
        self.users: dict[str, FakeUserRecord] = {}
        self._tokens: dict[str, dict] = {}
        self._custom: dict[str, tuple[str, dict]] = {}

    # -- user management
    def create_user(self, email=None, password=None, display_name=None, email_verified=False, phone_number=None, uid=None, **_):
        if email and any(u.email == email for u in self.users.values()):
            raise self.EmailAlreadyExistsError(email)
        uid = uid or _auto_id()[:28]
        u = FakeUserRecord(uid, email, display_name, email_verified, password, phone_number)
        self.users[uid] = u
        return u

    def get_user(self, uid):
        if uid not in self.users:
            raise self.UserNotFoundError(uid)
        return self.users[uid]

    def get_user_by_email(self, email):
        for u in self.users.values():
            if u.email == email:
                return u
        raise self.UserNotFoundError(email)

    def update_user(self, uid, **kw):
        u = self.get_user(uid)
        for k, v in kw.items():
            if k == "password":
                u._password = v
            else:
                setattr(u, k, v)
        return u

    def delete_user(self, uid):
        self.get_user(uid)
        del self.users[uid]

    def set_custom_user_claims(self, uid, claims):
        self.get_user(uid).custom_claims = dict(claims) if claims else None

    def list_users(self):
        return _ListUsersPage(list(self.users.values()))

    def revoke_refresh_tokens(self, uid):
        self.get_user(uid).tokens_valid_after_timestamp = time.time() + 0.001
        time.sleep(0.002)

    # -- tokens
    def create_custom_token(self, uid, developer_claims=None):
        ct = "custom-" + secrets.token_hex(8)
        self._custom[ct] = (uid, dict(developer_claims or {}))
        return ct.encode()

    def sign_in(self, uid, **extra) -> str:
        """Mint an ID token the way the client SDK would after signing in."""
        u = self.get_user(uid)
        now = time.time()
        claims = {"uid": uid, "sub": uid, "email": u.email, "email_verified": u.email_verified,
                  "name": u.display_name, "auth_time": int(now), "iat": now, **(u.custom_claims or {}), **extra}
        tok = "idt-" + secrets.token_hex(12)
        self._tokens[tok] = claims
        return tok

    def sign_in_with_custom_token(self, custom_token) -> str:
        ct = custom_token.decode() if isinstance(custom_token, bytes) else custom_token
        uid, dev = self._custom.pop(ct)
        return self.sign_in(uid, **dev)

    def verify_id_token(self, token, check_revoked=False, app=None, clock_skew_seconds=0):
        if not 0 <= clock_skew_seconds <= 60:  # as firebase_admin
            raise ValueError(f"Illegal clock_skew_seconds value: {clock_skew_seconds}. Must be between 0 and 60.")
        claims = self._tokens.get(token)
        if claims is None:
            raise self.InvalidIdTokenError("unknown token")
        # Like google-auth: whole seconds, and a token issued after "now" fails beyond the tolerance.
        if int(time.time()) < int(claims["iat"]) - clock_skew_seconds:
            raise self.InvalidIdTokenError("Token used too early")
        if claims["uid"] not in self.users:
            raise self.UserNotFoundError(claims["uid"])
        u = self.users[claims["uid"]]
        if check_revoked and claims["iat"] < u.tokens_valid_after_timestamp:
            raise self.RevokedIdTokenError("revoked")
        return dict(claims)
