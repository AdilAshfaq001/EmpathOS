"""M0-M4 against the real project: registration, 2FA, credentials, admin review,
profile and hours, booking and request handling, suspension, and the
Firestore rules that guard each step (scripts/e2e_check.py, run as a test)."""
import pytest

from scripts import e2e_check

pytestmark = pytest.mark.system


def test_onboarding_review_profile_and_booking_journey():
    e2e_check.results.clear()
    try:
        e2e_check.main()
    finally:
        e2e_check.cleanup()
    failed = [f"{name}  [{detail}]" if detail else name for name, ok, detail in e2e_check.results if not ok]
    assert len(e2e_check.results) >= 130, f"only {len(e2e_check.results)} checks ran"
    assert not failed, "failed checks:\n" + "\n".join(failed)
