import base64
import os

import pyotp
import pytest

os.environ.setdefault("MASTER_KEY", base64.b64encode(os.urandom(32)).decode())

from app import crypto, mfa  # noqa: E402
from app.routers.therapists import CNIC_RE, mask_cnic  # noqa: E402


def test_encrypt_roundtrip_and_context_binding():
    key = crypto.new_data_key()
    blob = crypto.encrypt(key, b"session notes", "notebooks/a/pages/1")
    assert b"session notes" not in blob
    assert crypto.decrypt(key, blob, "notebooks/a/pages/1") == b"session notes"
    with pytest.raises(crypto.CryptoError):
        crypto.decrypt(key, blob, "notebooks/b/pages/1")  # moved ciphertext fails


def test_wrap_unwrap_bound_to_owner():
    dk = crypto.new_data_key()
    wrapped = crypto.wrap_key(dk, "t1")
    assert crypto.unwrap_key(wrapped, "t1") == dk
    with pytest.raises(crypto.CryptoError):
        crypto.unwrap_key(wrapped, "t2")


def test_totp_accepts_current_and_rejects_replay():
    secret = mfa.new_secret()
    now = 1_800_000_000.0
    code = pyotp.TOTP(secret).at(now)
    step = mfa.match_totp(secret, code, last_step=-1, now=now)
    assert step == int(now // 30)
    assert mfa.match_totp(secret, code, last_step=step, now=now) is None  # replay
    assert mfa.match_totp(secret, "000000" if code != "000000" else "111111", -1, now) is None


def test_totp_drift_window():
    secret = mfa.new_secret()
    now = 1_800_000_000.0
    assert mfa.match_totp(secret, pyotp.TOTP(secret).at(now - 30), -1, now) is not None
    assert mfa.match_totp(secret, pyotp.TOTP(secret).at(now - 90), -1, now) is None


def test_backup_codes_unique_and_hash_normalised():
    codes = mfa.new_backup_codes()
    assert len(set(codes)) == 10
    assert mfa.hash_code("u", codes[0]) == mfa.hash_code("u", codes[0].upper().replace("-", " "))
    assert mfa.hash_code("u", codes[0]) != mfa.hash_code("v", codes[0])


def test_cnic_format_and_mask():
    assert CNIC_RE.match("35202-1234567-1")
    assert not CNIC_RE.match("3520212345671")
    assert mask_cnic("35202-1234567-1") == "35202-***-1"
