"""Encrypted files as Firestore chunks (design doc v2, section 6, "Outside Firestore").

Layout:   {parent}/files/{fileId}            metadata (no content)
          {parent}/files/{fileId}/chunks/{n} {data: bytes}  (<= 900 KB each)
The whole file is encrypted once, then the ciphertext is split into chunks.
"""
from __future__ import annotations

import uuid
from dataclasses import dataclass

from google.cloud.firestore_v1 import DocumentReference

from . import crypto
from .config import get_settings
from .firebase import SERVER_TIMESTAMP, db

ALLOWED_MIME = {
    "application/pdf": b"%PDF",
    "image/jpeg": b"\xff\xd8\xff",
    "image/png": b"\x89PNG",
}


class FileRejected(ValueError):
    pass


@dataclass
class StoredFile:
    id: str
    name: str
    mime: str
    size: int


def sniff_mime(data: bytes) -> str:
    for mime, magic in ALLOWED_MIME.items():
        if data.startswith(magic):
            return mime
    raise FileRejected("Only PDF, JPG or PNG files are accepted.")


def validate(data: bytes) -> str:
    s = get_settings()
    if not data:
        raise FileRejected("The file is empty.")
    if len(data) > s.max_upload_bytes:
        raise FileRejected(f"Files must be {s.max_upload_bytes // (1024 * 1024)} MB or smaller.")
    return sniff_mime(data)


def _context(file_ref: DocumentReference) -> str:
    return f"file:{file_ref.path}"


def store(parent: DocumentReference, key: bytes, data: bytes, name: str, meta: dict) -> StoredFile:
    mime = validate(data)
    s = get_settings()
    file_ref = parent.collection("files").document(uuid.uuid4().hex)
    blob = crypto.encrypt(key, data, _context(file_ref))
    chunks = [blob[i : i + s.chunk_bytes] for i in range(0, len(blob), s.chunk_bytes)]

    batch = db().batch()
    for n, part in enumerate(chunks):
        batch.set(file_ref.collection("chunks").document(f"{n:04d}"), {"data": part})
    batch.set(
        file_ref,
        {
            **meta,
            "name": name[:120],
            "mime": mime,
            "size": len(data),
            "chunkCount": len(chunks),
            "keyVersion": crypto.KEY_VERSION,
            "createdAt": SERVER_TIMESTAMP,
        },
    )
    batch.commit()
    return StoredFile(id=file_ref.id, name=name, mime=mime, size=len(data))


def load(parent: DocumentReference, key: bytes, file_id: str) -> tuple[dict, bytes]:
    file_ref = parent.collection("files").document(file_id)
    snap = file_ref.get()
    if not snap.exists:
        raise FileNotFoundError(file_id)
    meta = snap.to_dict()
    parts = [c.get("data") for c in file_ref.collection("chunks").order_by("__name__").stream()]
    if len(parts) != meta.get("chunkCount"):
        raise crypto.CryptoError("file is incomplete")
    return meta, crypto.decrypt(key, b"".join(bytes(p) for p in parts), _context(file_ref))


def delete(parent: DocumentReference, file_id: str) -> None:
    file_ref = parent.collection("files").document(file_id)
    batch = db().batch()
    for c in file_ref.collection("chunks").stream():
        batch.delete(c.reference)
    batch.delete(file_ref)
    batch.commit()
