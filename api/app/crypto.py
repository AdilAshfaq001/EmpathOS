"""Envelope encryption (design doc v2, sections 3.16, 7.3, D26).

Each owner (therapist) has a random 256-bit data key. The data key is stored in
Firestore only in wrapped form: encrypted with the backend MASTER_KEY, which
lives in server settings and never in Firestore, the apps or Git.

Ciphertext format: 12-byte nonce || AES-256-GCM ciphertext+tag.
Every encryption is bound to a context string (AAD), for example the document
path, so ciphertext cannot be moved to another document and still decrypt.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import os

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from .config import get_settings

NONCE_BYTES = 12
KEY_VERSION = 1


class CryptoError(Exception):
    pass


def _master_key() -> bytes:
    raw = get_settings().master_key
    if not raw:
        raise CryptoError("MASTER_KEY is not set in api/.env")
    key = base64.b64decode(raw)
    if len(key) != 32:
        raise CryptoError("MASTER_KEY must be 32 bytes, base64-encoded")
    return key


def encrypt(key: bytes, plaintext: bytes, context: str) -> bytes:
    nonce = os.urandom(NONCE_BYTES)
    return nonce + AESGCM(key).encrypt(nonce, plaintext, context.encode())


def decrypt(key: bytes, blob: bytes, context: str) -> bytes:
    if len(blob) < NONCE_BYTES + 16:
        raise CryptoError("ciphertext too short")
    try:
        return AESGCM(key).decrypt(blob[:NONCE_BYTES], blob[NONCE_BYTES:], context.encode())
    except Exception as exc:  # InvalidTag
        raise CryptoError("decryption failed") from exc


def new_data_key() -> bytes:
    return AESGCM.generate_key(bit_length=256)


def wrap_key(data_key: bytes, owner_id: str) -> bytes:
    return encrypt(_master_key(), data_key, f"datakey:{owner_id}")


def unwrap_key(wrapped: bytes, owner_id: str) -> bytes:
    return decrypt(_master_key(), wrapped, f"datakey:{owner_id}")


def encrypt_text(key: bytes, text: str, context: str) -> bytes:
    return encrypt(key, text.encode("utf-8"), context)


def decrypt_text(key: bytes, blob: bytes, context: str) -> str:
    return decrypt(key, blob, context).decode("utf-8")


def fingerprint(value: str, purpose: str) -> str:
    """A keyed one-way fingerprint, to tell whether two accounts gave the same value
    (for example a CNIC) without storing it. Useless without the MASTER_KEY."""
    key = hmac.new(_master_key(), f"fingerprint:{purpose}".encode(), hashlib.sha256).digest()
    digits = "".join(c for c in value if c.isalnum())
    return hmac.new(key, digits.encode(), hashlib.sha256).hexdigest()
