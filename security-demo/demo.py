"""The three made-up users for the security demo, and the fake "evil" website.

    reset    make the users, or put everything back as it was (run between examiners)
    code     show Dr. Demo's portal sign-in and the current 6-digit code
    evil     serve the evil website on http://127.0.0.1:8666 (this laptop only)
    remove   delete the three users and all their data from Firebase

Use the .bat files next to this one. Only ids starting with "secdemo" are ever touched.
"""
from __future__ import annotations

import functools
import http.server
import os
import secrets
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
API = HERE.parent / "api"
ENV = HERE / "Attacks" / ".env"  # git ignores it; Bruno reads it
EVIL_PORT = 8666

SARA, EVE, DOCTOR = "secdemo-sara", "secdemo-eve", "secdemo-doctor"
PEOPLE = {SARA: ("Sara (demo)", "user"), EVE: ("Eve (attacker, demo)", "user"), DOCTOR: ("Dr. Demo", "therapist")}
EMAIL = {SARA: "secdemo-sara@example.com", EVE: "secdemo-eve@example.com", DOCTOR: "secdemo-doctor@example.com"}
SARAS_BOOKING, EVES_BOOKING = "secdemo-booking-sara", "secdemo-booking-eve"
JOURNAL = "secdemo-journal"
FEE = 3000


def backend():
    """The project's own code, so the data is exactly what the app would store."""
    os.chdir(API)
    sys.path.insert(0, str(API))
    from app import crypto, keys, mfa
    from app import booking_rules as rules
    from app.firebase import db, fb_auth
    return db(), fb_auth(), crypto, keys, mfa, rules


def saved() -> dict:
    if not ENV.exists():
        return {}
    return dict(line.split("=", 1) for line in ENV.read_text(encoding="utf-8").splitlines() if "=" in line)


def reset() -> None:
    db, auth, crypto, keys, mfa, rules = backend()
    old = saved()
    env = {
        "DEMO_PASSWORD": old.get("DEMO_PASSWORD") or "Demo-" + secrets.token_urlsafe(9),
        "DOCTOR_2FA_SECRET": old.get("DOCTOR_2FA_SECRET") or mfa.new_secret(),
        "SARAS_BOOKING": SARAS_BOOKING, "EVES_BOOKING": EVES_BOOKING, "JOURNAL": JOURNAL,
        "SARA_ID": SARA, "EVE_ID": EVE, "DOCTOR_ID": DOCTOR,
    }
    for uid, (name, role) in PEOPLE.items():
        details = {"email": EMAIL[uid], "password": env["DEMO_PASSWORD"], "display_name": name, "email_verified": True}
        try:
            auth.update_user(uid, **details)
        except auth.UserNotFoundError:
            auth.create_user(uid=uid, **details)
        auth.set_custom_user_claims(uid, {"role": role})

    now = datetime.now(timezone.utc)
    for uid in (SARA, EVE):
        db.document(f"users/{uid}").set({"displayName": PEOPLE[uid][0], "role": "user", "createdAt": now})
    # Verified, but never published: clients don't see Dr. Demo in the app.
    db.document(f"therapists/{DOCTOR}").set({
        "profile": {"fullName": PEOPLE[DOCTOR][0], "title": "Security demo account", "sessionFee": FEE},
        "profession": "clinical_psychologist", "verificationStatus": "Verified", "published": False,
        "createdAt": now, "updatedAt": now})
    db.document(f"therapists/{DOCTOR}/private/account").set({"email": EMAIL[DOCTOR], "phone": ""})

    # Two-step sign-in is on, nothing is locked, no wrong tries yet
    key = keys.get_data_key(DOCTOR)
    db.document(f"mfa/{DOCTOR}").set({
        "secretEnc": crypto.encrypt_text(key, env["DOCTOR_2FA_SECRET"], f"mfa:{DOCTOR}"), "pendingSecretEnc": None,
        "enrolled": True, "enrolledAt": now, "lastStep": -1, "failures": 0, "lockedUntil": None, "backupCodes": []})

    start = (now + timedelta(days=30)).replace(minute=0, second=0, microsecond=0)
    common = {"therapistId": DOCTOR, "therapistName": PEOPLE[DOCTOR][0], "fee": FEE, "note": "", "acceptedAt": now,
              "replyBy": start, "payBy": start, "roomName": None, "userJoinedAt": None, "therapistJoinedAt": None,
              "endedAt": None, "endedBy": None, "rating": None, "createdAt": now, "updatedAt": now}
    db.document(f"appointments/{SARAS_BOOKING}").set({
        **common, "userId": SARA, "userDisplayName": PEOPLE[SARA][0], "status": "Confirmed", "slotId": "secdemo-1",
        "start": start, "end": start + timedelta(minutes=50), "confirmedAt": now, "paidAt": now,
        "money": {"paid": FEE, "refund": 0, "payout": 0, "held": FEE}})
    later = start + timedelta(days=1)
    db.document(f"appointments/{EVES_BOOKING}").set({
        **common, "userId": EVE, "userDisplayName": PEOPLE[EVE][0], "status": "Accepted", "slotId": "secdemo-2",
        "start": later, "end": later + timedelta(minutes=50)})

    for uid, title, text in ((SARA, "Private", "Only Sara should ever be able to read this."),
                             (EVE, "My day", "An ordinary entry, shared with Dr. Demo.")):
        db.document(f"users/{uid}/journals/{JOURNAL}").set({
            "title": title, "text": text, "body": None, "source": "text", "clientId": JOURNAL, "createdAt": now,
            "editedAt": None, "version": 1, "analysisStatus": "skipped", "bookmarked": False, "photos": []})
    db.document(f"shares/{EVE}_{DOCTOR}_journal_{JOURNAL}").set({
        "userId": EVE, "therapistId": DOCTOR, "itemType": "journal", "itemRef": JOURNAL, "sharedAt": now, "revokedAt": None})

    ENV.write_text("".join(f"{k}={v}\n" for k, v in env.items()), encoding="utf-8")
    print("Ready: Sara, Eve and Dr. Demo are set up, and nothing is locked.")


def code() -> None:
    import pyotp

    env = saved()
    if not env:
        sys.exit("Run START.bat first.")
    print(f"Portal:    http://localhost:5173\nEmail:     {EMAIL[DOCTOR]}\nPassword:  {env['DEMO_PASSWORD']}\n")
    print("6-digit code (a new one every 30 seconds; close this window when done):")
    totp = pyotp.TOTP(env["DOCTOR_2FA_SECRET"])
    while True:
        left = 30 - int(time.time()) % 30
        print(f"\r   {totp.now()}   ({left:2d} s left) ", end="", flush=True)
        time.sleep(1)


def evil() -> None:
    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def end_headers(self):
            self.send_header("Cache-Control", "no-store")
            super().end_headers()

    site = functools.partial(Quiet, directory=str(HERE / "evil-website"))
    print(f"The evil website is at http://127.0.0.1:{EVIL_PORT} (this laptop only). Close this window to stop it.")
    http.server.ThreadingHTTPServer(("127.0.0.1", EVIL_PORT), site).serve_forever()


def remove() -> None:
    db, auth, *_ = backend()
    for field in ("userId", "therapistId"):
        for uid in PEOPLE:
            for col in ("appointments", "shares", "notebooks", "payments"):
                for d in db.collection(col).where(field, "==", uid).stream():
                    db.recursive_delete(d.reference)
    for uid in PEOPLE:
        for d in db.collection("notifications").where("recipientId", "==", uid).stream():
            d.reference.delete()
        for path in (f"users/{uid}", f"therapists/{uid}", f"mfa/{uid}", f"keys/{uid}"):
            db.recursive_delete(db.document(path))
        try:
            auth.delete_user(uid)
        except auth.UserNotFoundError:
            pass
    ENV.unlink(missing_ok=True)
    print("Removed the three demo users and their data.")


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else ""
    actions = {"reset": reset, "code": code, "evil": evil, "remove": remove}
    if what not in actions:
        sys.exit(__doc__)
    try:
        actions[what]()
    except KeyboardInterrupt:
        pass
