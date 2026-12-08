"""End-to-end check of M0-M4 against the real Firebase project.

Run from api/ with the venv active:  python scripts/e2e_check.py

Creates throwaway accounts (e2e-*@example.com), runs the full therapist + admin
flow through the FastAPI app, checks security properties, then deletes
everything it created. Run with cwd = api/.
"""
import os
import secrets
import sys
import time
import traceback

sys.path.insert(0, os.getcwd())

import httpx
import pyotp
from fastapi.testclient import TestClient

from app.firebase import db, fb_auth
from app.main import app
from app.security import TOKEN_CLOCK_SKEW_SECONDS

WEB_API_KEY = "AIzaSyD9TX32riLAvqjtQjXrP6cNR0oHK80_VHE"  # public web config (therapist-portal/src/firebase.js)
IDT = "https://identitytoolkit.googleapis.com/v1/accounts"
FS = "https://firestore.googleapis.com/v1/projects/empathos-b9b6e/databases/(default)/documents"

client = TestClient(app)
results = []
created_users = []
created_paths = []


def check(name, cond, detail=""):
    results.append((name, bool(cond), detail))
    print(("PASS " if cond else "FAIL ") + name + (f"  [{detail}]" if detail and not cond else ""))


def pw_signin(email, pw):
    r = httpx.post(f"{IDT}:signInWithPassword?key={WEB_API_KEY}", json={"email": email, "password": pw, "returnSecureToken": True})
    r.raise_for_status()
    return r.json()["idToken"]


def custom_signin(token):
    r = httpx.post(f"{IDT}:signInWithCustomToken?key={WEB_API_KEY}", json={"token": token, "returnSecureToken": True})
    r.raise_for_status()
    return r.json()["idToken"]


def h(tok):
    return {"Authorization": f"Bearer {tok}"}


def fs_get(path, tok):
    return httpx.get(f"{FS}/{path}", headers=h(tok)).status_code


def png(n=2000):
    return b"\x89PNG\r\n\x1a\n" + secrets.token_bytes(n)


def pdf(n=3000):
    return b"%PDF-1.4\n" + secrets.token_bytes(n)


def enroll_mfa(tok, label):
    r = client.post("/auth/mfa/setup", headers=h(tok))
    check(f"{label}: 2FA setup returns otpauth URI", r.status_code == 200 and r.json()["otpauthUri"].startswith("otpauth://"), r.text)
    secret = r.json()["secret"]
    r = client.post("/auth/mfa/enable", headers=h(tok), json={"code": "000000"})
    check(f"{label}: wrong code on enable rejected", r.status_code == 400, r.text)
    code = pyotp.TOTP(secret).now()
    r = client.post("/auth/mfa/enable", headers=h(tok), json={"code": code})
    check(f"{label}: 2FA enable with real code", r.status_code == 200 and len(r.json()["backupCodes"]) == 10, r.text)
    body = r.json()
    mtok = custom_signin(body["customToken"])
    claims = fb_auth().verify_id_token(mtok, clock_skew_seconds=TOKEN_CLOCK_SKEW_SECONDS)
    check(f"{label}: session token carries mfa + role + email_verified",
          claims.get("mfa") is True and claims.get("role") and claims.get("email_verified") is True, str(claims))
    return secret, body["backupCodes"], mtok, code


def main():
    tag = secrets.token_hex(3)
    t_email, t_pw = f"e2e-therapist-{tag}@example.com", "E2e-" + secrets.token_urlsafe(12)
    a_email, a_pw = f"e2e-admin-{tag}@example.com", "E2e-" + secrets.token_urlsafe(12)

    # ---------------- M1: register
    r = client.post("/therapists/register", json={"fullName": "Dr. E2E Test", "email": t_email, "password": t_pw,
                                                   "phone": "+92 300 1234567", "profession": "clinical_psychologist"})
    check("register therapist (201)", r.status_code == 201, r.text)
    tid = r.json()["uid"]
    created_users.append(tid)
    created_paths.extend([f"therapists/{tid}", f"mfa/{tid}", f"keys/{tid}"])
    r = client.post("/therapists/register", json={"fullName": "Dup", "email": t_email, "password": t_pw,
                                                   "phone": "+92 300 1234567", "profession": "psychiatrist"})
    check("duplicate email refused (409)", r.status_code == 409, r.text)
    check("role claim set to therapist", fb_auth().get_user(tid).custom_claims == {"role": "therapist"})
    t = db().collection("therapists").document(tid).get().to_dict()
    check("therapist doc: Draft, unpublished, no phone/email on public doc",
          t["verificationStatus"] == "Draft" and t["published"] is False and "phone" not in str(t) and t_email not in str(t))

    tok = pw_signin(t_email, t_pw)  # proves Email/Password sign-in is enabled
    check("email/password sign-in works", bool(tok))
    r = client.post("/auth/mfa/setup", headers=h(tok))
    check("2FA refused before email verified (403)", r.status_code == 403, r.text)
    fb_auth().update_user(tid, email_verified=True)  # simulate clicking the verification link
    tok = pw_signin(t_email, t_pw)

    r = client.get("/therapists/me/application", headers=h(tok))
    check("therapist API refused without mfa (403)", r.status_code == 403, r.text)

    secret, backup, ttok, used_code = enroll_mfa(tok, "therapist")
    r = client.post("/auth/mfa/verify", headers=h(tok), json={"code": used_code})
    check("replayed TOTP code refused", r.status_code == 400, r.text)
    nxt = pyotp.TOTP(secret).at(time.time() + 30)
    r = client.post("/auth/mfa/verify", headers=h(tok), json={"code": nxt})
    check("fresh TOTP code verifies", r.status_code == 200 and "customToken" in r.json(), r.text)
    r = client.post("/auth/mfa/verify", headers=h(tok), json={"code": backup[0].upper()})
    check("backup code works (case-insensitive)", r.status_code == 200 and r.json().get("backupCodesLeft") == 9, r.text)
    r = client.post("/auth/mfa/verify", headers=h(tok), json={"code": backup[0]})
    check("same backup code refused second time", r.status_code == 400, r.text)

    raw = db().collection("mfa").document(tid).get().to_dict()
    check("TOTP secret stored encrypted (not plaintext)", secret.encode() not in bytes(raw["secretEnc"]) and "secret" not in raw)
    check("backup codes stored as hashes only", all(b not in str(raw["backupCodes"]) for b in backup))

    # ---------------- M1: credentials
    r = client.get("/therapists/me/application", headers=h(ttok))
    check("application loads", r.status_code == 200 and r.json()["verificationStatus"] == "Draft", r.text)
    check("HEC track needs attested_degree + CNIC + selfie",
          set(r.json()["requiredFiles"]) == {"attested_degree", "cnic_back", "cnic_front", "selfie"}, r.text)

    r = client.post("/therapists/me/credentials/files", headers=h(ttok), data={"kind": "selfie"},
                    files={"file": ("x.exe", b"MZ\x90\x00not an image", "image/png")})
    check("non-image disguised as PNG rejected", r.status_code == 400, r.text)
    r = client.post("/therapists/me/credentials/files", headers=h(ttok), data={"kind": "selfie"},
                    files={"file": ("big.png", png(3 * 1024 * 1024 + 10), "image/png")})
    check("file over 3 MB rejected", r.status_code == 400, r.text)

    degree = pdf(1_200_000)  # > 1 chunk to exercise chunking
    uploads = {"cnic_front": png(), "cnic_back": png(), "selfie": png(), "attested_degree": degree}
    ids = {}
    for kind, data in uploads.items():
        r = client.post("/therapists/me/credentials/files", headers=h(ttok), data={"kind": kind},
                        files={"file": (f"{kind}.{'pdf' if data.startswith(b'%PDF') else 'png'}", data, "application/octet-stream")})
        check(f"upload {kind}", r.status_code == 201, r.text)
        ids[kind] = r.json()["id"]
    # replace selfie: old unsubmitted one should be deleted
    old_selfie = ids["selfie"]
    uploads["selfie"] = png()
    r = client.post("/therapists/me/credentials/files", headers=h(ttok), data={"kind": "selfie"},
                    files={"file": ("selfie2.png", uploads["selfie"], "image/png")})
    ids["selfie"] = r.json()["id"]
    check("replacing a draft file deletes the old one",
          not db().document(f"therapists/{tid}/files/{old_selfie}").get().exists)

    fdoc = db().document(f"therapists/{tid}/files/{ids['attested_degree']}")
    chunks = list(fdoc.collection("chunks").stream())
    joined = b"".join(bytes(c.get("data")) for c in chunks)
    check("1.2 MB file split into 2 chunks", len(chunks) == 2, str(len(chunks)))
    check("chunks are ciphertext (no plaintext bytes)", degree[:200] not in joined and b"%PDF" not in joined[:20])

    r = client.post("/therapists/me/credentials", headers=h(ttok), json={"cnic": "35202-0000417-1"})
    check("submit without track fields refused", r.status_code == 400, r.text)
    r = client.post("/therapists/me/credentials", headers=h(ttok), json={"cnic": "3520200004171", "hec": {}})
    check("bad CNIC format refused (422)", r.status_code == 422, r.text)
    hec = {"degree": "MPhil Clinical Psychology", "university": "University of the Punjab", "year": 2017,
           "attestationType": "HEC e-attestation", "hecStampNumber": "HEC-AT-2017-55821"}
    r = client.post("/therapists/me/credentials", headers=h(ttok), json={"cnic": "35202-0000417-1", "hec": hec})
    check("submit credentials", r.status_code == 201, r.text)
    case_id = r.json()["caseId"]
    created_paths.append(f"evidence/{case_id}")
    cdoc = db().document(f"therapists/{tid}/credentials/{case_id}").get().to_dict()
    check("CNIC stored encrypted + masked", cdoc["cnicMasked"] == "35202-***-1" and b"0000417" not in bytes(cdoc["cnicEncrypted"]))
    r = client.post("/therapists/me/credentials/files", headers=h(ttok), data={"kind": "selfie"},
                    files={"file": ("s.png", png(), "image/png")})
    check("uploads locked after submission (409)", r.status_code == 409, r.text)

    # ---------------- M0: Firestore rules (via REST, as the client SDK would)
    check("rules: therapist reads own doc", fs_get(f"therapists/{tid}", ttok) == 200)
    check("rules: therapist reads own private contact", fs_get(f"therapists/{tid}/private/account", ttok) == 200)
    check("rules: mfa secrets unreadable", fs_get(f"mfa/{tid}", ttok) == 403)
    check("rules: data keys unreadable", fs_get(f"keys/{tid}", ttok) == 403)
    check("rules: credentials unreadable by client", fs_get(f"therapists/{tid}/credentials/{case_id}", ttok) == 403)
    check("rules: own doc unreadable without mfa claim", fs_get(f"therapists/{tid}", tok) == 403)
    check("rules: auditLog unreadable by therapist", httpx.get(f"{FS}/auditLog", headers=h(ttok)).status_code == 403)
    r = httpx.patch(f"{FS}/therapists/{tid}?updateMask.fieldPaths=verificationStatus", headers=h(ttok),
                    json={"fields": {"verificationStatus": {"stringValue": "Verified"}}})
    check("rules: therapist cannot self-verify", r.status_code == 403, str(r.status_code))
    r = httpx.patch(f"{FS}/therapists/{tid}?updateMask.fieldPaths=profile.about", headers=h(ttok),
                    json={"fields": {"profile": {"mapValue": {"fields": {"about": {"stringValue": "hi"}}}}}})
    check("rules: client cannot write therapist doc directly (M3: backend only)", r.status_code == 403, str(r.status_code))

    # ---------------- M3 (draft): unverified therapist edits profile and hours
    r = client.put("/therapists/me/profile", headers=h(ttok), json={
        "title": "Clinical psychologist", "yearsExperience": 9, "about": "Too short",
        "specialties": ["Anxiety", "anxiety ", "Sleep"], "gender": "female", "languages": ["English", "Urdu"], "sessionFee": 3000})
    check("M3: draft profile saved before verification", r.status_code == 200, r.text)
    prof = db().document(f"therapists/{tid}").get().to_dict()["profile"]
    check("M3: tags de-duplicated, fullName untouched",
          prof["specialties"] == ["Anxiety", "Sleep"] and prof["fullName"] == "Dr. E2E Test", str(prof))
    r = client.put("/therapists/me/schedule", headers=h(ttok), json={
        "sessionMinutes": 50, "bufferMinutes": 10,
        "weekly": {"mon": [{"start": "10:00", "end": "12:00"}, {"start": "11:00", "end": "13:00"}]}})
    check("M3: overlapping ranges refused (422)", r.status_code == 422, r.text)
    every_day = {d: [{"start": "10:00", "end": "13:00"}] for d in ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]}
    r = client.put("/therapists/me/schedule", headers=h(ttok), json={"sessionMinutes": 50, "bufferMinutes": 10, "weekly": every_day})
    check("M3: schedule saved, ~3 slots/day for 28 days", r.status_code == 200 and 81 <= r.json()["freeSlots"] <= 84, r.text[:300])
    n_slots = r.json()["freeSlots"]
    check("M3: owner can read own slots", httpx.get(f"{FS}/therapists/{tid}/availability?pageSize=5", headers=h(ttok)).status_code == 200)
    check("M3: unverified therapist's slots not public", httpx.get(f"{FS}/therapists/{tid}/availability?pageSize=5").status_code == 403)
    r = client.post("/therapists/me/publish", headers=h(ttok), json={"published": True})
    check("M3: unverified therapist cannot publish (403)", r.status_code == 403, r.text)
    r = httpx.patch(f"{FS}/therapists/{tid}/availability/x", headers=h(ttok),
                    json={"fields": {"booked": {"booleanValue": True}}})
    check("rules: client cannot write slots", r.status_code == 403, str(r.status_code))

    # ---------------- M2: admin
    au = fb_auth().create_user(email=a_email, password=a_pw, display_name="Admin · E2E", email_verified=True)
    fb_auth().set_custom_user_claims(au.uid, {"role": "admin"})
    created_users.append(au.uid)
    created_paths.extend([f"mfa/{au.uid}", f"keys/{au.uid}"])
    atok_pre = pw_signin(a_email, a_pw)
    _, _, atok, _ = enroll_mfa(atok_pre, "admin")

    r = client.get("/admin/cases", headers=h(ttok))
    check("therapist cannot call admin API (403)", r.status_code == 403, r.text)
    r = client.get("/admin/cases", headers=h(atok_pre))
    check("admin API refused without mfa (403)", r.status_code == 403, r.text)
    r = client.get("/admin/cases?bucket=waiting", headers=h(atok))
    check("queue lists the case with 4 of 4 documents",
          r.status_code == 200 and any(c["therapistId"] == tid and c["documents"] == {"have": 4, "required": 4} for c in r.json()["cases"]), r.text)
    r = client.get(f"/admin/cases/{tid}", headers=h(atok))
    check("open case decrypts CNIC, sets Under review",
          r.status_code == 200 and r.json()["case"]["cnic"] == "35202-0000417-1" and r.json()["status"] == "Under review", r.text)
    files = {f["kind"]: f["id"] for f in r.json()["files"]}
    r = client.get(f"/admin/therapists/{tid}/files/{files['attested_degree']}", headers=h(atok))
    check("admin views document: bytes match original after decrypt", r.status_code == 200 and r.content == degree)

    r = client.post(f"/admin/cases/{tid}/decision", headers=h(atok), json={"decision": "Verified", "reason": "  "})
    check("decision without reason refused", r.status_code in (400, 422), r.text)
    r = client.post(f"/admin/cases/{tid}/decision", headers=h(atok), json={"decision": "Verified", "reason": "Matches HEC record"})
    check("verify without evidence refused", r.status_code == 400, r.text)
    r = client.post(f"/admin/cases/{tid}/evidence", headers=h(atok), files={"file": ("hec.png", png(), "image/png")})
    check("attach evidence screenshot", r.status_code == 201, r.text)

    # Needs more info -> therapist resubmits -> verify
    r = client.post(f"/admin/cases/{tid}/decision", headers=h(atok),
                    json={"decision": "Needs more information", "reason": "Selfie is blurry, please retake."})
    check("ask for more info", r.status_code == 200, r.text)
    r = client.get("/therapists/me/application", headers=h(ttok))
    check("therapist sees the reason", r.json()["case"]["reason"] == "Selfie is blurry, please retake.", r.text)
    r = client.post("/therapists/me/credentials/files", headers=h(ttok), data={"kind": "selfie"},
                    files={"file": ("s3.png", png(), "image/png")})
    check("re-upload allowed after Needs more info", r.status_code == 201, r.text)
    check("previous submitted selfie kept (superseded) for audit",
          db().document(f"therapists/{tid}/files/{ids['selfie']}").get().to_dict().get("superseded") is True)
    r = client.post("/therapists/me/credentials", headers=h(ttok), json={"cnic": "35202-0000417-1", "hec": hec})
    check("resubmit", r.status_code == 201, r.text)
    case2 = r.json()["caseId"]
    created_paths.append(f"evidence/{case2}")
    client.get(f"/admin/cases/{tid}", headers=h(atok))
    client.post(f"/admin/cases/{tid}/evidence", headers=h(atok), files={"file": ("hec.png", png(), "image/png")})
    checks = {"nameMatches": True, "degreeMatches": True, "hecChecked": True, "selfieMatches": True}
    r = client.post(f"/admin/cases/{tid}/decision", headers=h(atok),
                    json={"decision": "Verified", "reason": "Matches HEC e-services record", "checks": checks})
    check("verify therapist", r.status_code == 200, r.text)
    t = db().collection("therapists").document(tid).get().to_dict()
    check("therapist Verified with HEC badge, no review notes on doc",
          t["verificationStatus"] == "Verified" and t["badge"] == "Degree verified with HEC" and "decisionReason" not in t, str(t))
    r = client.post(f"/admin/cases/{tid}/decision", headers=h(atok), json={"decision": "Rejected", "reason": "second decision"})
    check("decided case cannot be decided again (409)", r.status_code == 409, r.text)

    # ---------------- M3 (live): publish, time off, booked slots are protected
    r = client.post("/therapists/me/publish", headers=h(ttok), json={"published": True})
    check("M3: incomplete profile cannot publish (400 lists what's missing)",
          r.status_code == 400 and "About" in r.json()["detail"], r.text)
    r = client.put("/therapists/me/profile", headers=h(ttok), json={
        "title": "Clinical psychologist", "yearsExperience": 9,
        "about": "I help students and young adults with stress, anxiety and sleep.",
        "specialties": ["Anxiety", "Sleep"], "gender": "female", "languages": ["English", "Urdu"], "sessionFee": 3000})
    r = client.post("/therapists/me/publish", headers=h(ttok), json={"published": True})
    check("B2: can't publish before agreeing to the booking rules", r.status_code == 400 and "rules" in r.text, r.text)
    r = client.post("/therapists/me/booking-rules", headers=h(ttok))
    check("B2: therapist agrees to the booking rules", r.status_code == 200, r.text)
    r = client.post("/therapists/me/publish", headers=h(ttok), json={"published": True})
    check("M3: verified + complete profile publishes", r.status_code == 200 and r.json()["published"] is True, r.text)
    check("rules: published profile readable by anyone", httpx.get(f"{FS}/therapists/{tid}").status_code == 200)
    check("rules: published therapist's slots readable by anyone",
          httpx.get(f"{FS}/therapists/{tid}/availability?pageSize=5").status_code == 200)

    from datetime import date, datetime, timedelta
    from zoneinfo import ZoneInfo
    pk_today = datetime.now(ZoneInfo("Asia/Karachi")).date()
    off_day = (pk_today + timedelta(days=3)).isoformat()
    r = client.put("/therapists/me/schedule", headers=h(ttok), json={
        "sessionMinutes": 50, "bufferMinutes": 10, "weekly": every_day, "timeOff": [{"from": off_day, "to": off_day}]})
    left_ids = [s.id for s in db().collection(f"therapists/{tid}/availability").stream()]
    check("M3: time off removes that day's slots",
          r.status_code == 200 and r.json()["freeSlots"] == n_slots - 3 and not any(i.startswith(off_day.replace("-", "")) for i in left_ids), r.text[:300])

    r = client.put("/therapists/me/profile", headers=h(ttok), json={
        "title": "Clinical psychologist", "yearsExperience": 10,
        "about": "Updated while live: students, stress, anxiety and sleep, at your pace.",
        "specialties": ["Anxiety", "Sleep", "Stress"], "gender": "female", "languages": ["English", "Urdu"], "sessionFee": 3500})
    pub = httpx.get(f"{FS}/therapists/{tid}").json()["fields"]["profile"]["mapValue"]["fields"]
    check("M3: edits to a live profile are public immediately",
          r.status_code == 200 and r.json()["live"] is True and pub["sessionFee"]["integerValue"] == "3500", r.text)
    r = client.put("/therapists/me/profile", headers=h(ttok), json={
        "title": "Clinical psychologist", "about": "short", "specialties": ["Anxiety"], "gender": "female", "languages": ["English"]})
    check("M3: live profile can't be saved incomplete", r.status_code == 400 and "live" in r.json()["detail"], r.text)
    r = client.put("/therapists/me/schedule", headers=h(ttok), json={"sessionMinutes": 50, "bufferMinutes": 10, "weekly": {}})
    check("M3: live profile can't drop all hours", r.status_code == 400, r.text)

    r = client.post("/therapists/me/publish", headers=h(ttok), json={"published": False})
    check("M3: hide profile", r.status_code == 200, r.text)
    check("rules: hidden profile not public", httpx.get(f"{FS}/therapists/{tid}").status_code == 403)
    booked_id = (pk_today + timedelta(days=2)).strftime("%Y%m%d") + "-1000"
    db().document(f"therapists/{tid}/availability/{booked_id}").update({"booked": True})
    r = client.put("/therapists/me/schedule", headers=h(ttok), json={"sessionMinutes": 50, "bufferMinutes": 10, "weekly": {}})
    left = [s.id for s in db().collection(f"therapists/{tid}/availability").stream()]
    check("M3: clearing hours keeps the booked slot and reports it",
          r.status_code == 200 and left == [booked_id] and r.json()["bookedOutsideSchedule"] == [booked_id], r.text[:300])
    client.put("/therapists/me/schedule", headers=h(ttok), json={"sessionMinutes": 50, "bufferMinutes": 10, "weekly": every_day})
    client.post("/therapists/me/publish", headers=h(ttok), json={"published": True})

    # ---------------- M4: clients, booking, request handling
    from concurrent.futures import ThreadPoolExecutor
    from app import appointments as ap
    from app import booking_rules as rules
    from app.slots import slot_booked

    def new_client(name):
        u = fb_auth().create_user(email=f"e2e-user-{name.lower()}-{tag}@example.com", display_name=name)
        created_users.append(u.uid)
        created_paths.append(f"users/{u.uid}")
        tok = custom_signin(fb_auth().create_custom_token(u.uid).decode())
        r = client.post("/users/me/init", headers=h(tok), json={"displayName": name})
        check(f"M4: {name} init as app user", r.status_code == 200, r.text)
        return u.uid, custom_signin(fb_auth().create_custom_token(u.uid).decode())

    def tick_understand(uid, tok):
        """The app's "I understand" tick, written as the client."""
        return httpx.patch(f"{FS}/users/{uid}/consents/bookingRules", headers=h(tok), json={"fields": {
            "type": {"stringValue": "bookingRules"}, "noticeVersion": {"integerValue": str(rules.VERSION)}}}).status_code

    r = client.post("/users/me/init", headers=h(ttok), json={"displayName": "x"})
    check("M4: therapist account can't become an app user (409)", r.status_code == 409, r.text)
    u1, u1tok = new_client("Sara")
    u2, u2tok = new_client("Bilal")
    check("M4: client claim is role=user", fb_auth().verify_id_token(u1tok, clock_skew_seconds=TOKEN_CLOCK_SKEW_SECONDS).get("role") == "user")

    now_utc = datetime.now(ZoneInfo("UTC"))
    free = [s for s in db().collection(f"therapists/{tid}/availability").where("start", ">=", now_utc + timedelta(hours=2)).order_by("start").stream()
            if not slot_booked(s.to_dict())]
    sA, sB, sC, sD, sE = (s.id for s in free[:5])
    slot = lambda sid: db().document(f"therapists/{tid}/availability/{sid}").get().to_dict()
    appt = lambda aid: db().document(f"appointments/{aid}").get().to_dict()
    book = lambda tok, sid, **kw: client.post("/appointments", headers=h(tok), json={"therapistId": tid, "slotId": sid, **kw})

    r = client.post("/appointments", headers=h(ttok), json={"therapistId": tid, "slotId": sA})
    check("M4: therapists can't book (403)", r.status_code == 403, r.text)
    r = book(u1tok, sA)
    check("B2: client reads how booking works first (428)", r.status_code == 428, r.text)
    check("B2: clients record their own agreement", tick_understand(u1, u1tok) == 200 and tick_understand(u2, u2tok) == 200)
    r = book(u1tok, sA, note="Exam stress")
    check("M4: client books a free slot (201, Pending)", r.status_code == 201 and r.json()["status"] == "Pending", r.text)
    aA = r.json()["appointmentId"]
    created_paths.append(f"appointments/{aA}")
    s = slot(sA)
    a = appt(aA)
    check("M4: slot marked booked by this appointment", s["booked"] is True and s["appointmentId"] == aA, str(s))
    pub = httpx.get(f"{FS}/therapists/{tid}/availability/{sA}")
    check("M4: public slot says booked without naming the client",
          pub.status_code == 200 and u1 not in pub.text and "bookedBy" not in pub.text, pub.text[:300])
    check("M4: appointment has names, time and note",
          a["userDisplayName"] == "Sara" and a["therapistName"] == "Dr. E2E Test" and a["start"] == s["start"] and a["note"] == "Exam stress", str(a))
    r = book(u2tok, sA)
    check("M4: booked slot can't be booked again (409)", r.status_code == 409, r.text)

    db().document(f"therapists/{tid}/availability/{sA}-dup").set({**s, "booked": False, "appointmentId": None})
    r = book(u1tok, f"{sA}-dup")
    check("M4: client can't hold two sessions at the same time (409)", r.status_code == 409 and "already" in r.text, r.text)
    db().document(f"therapists/{tid}/availability/{sA}-dup").delete()

    def race(tok):
        with TestClient(app) as c:
            return c.post("/appointments", headers=h(tok), json={"therapistId": tid, "slotId": sB}).status_code
    with ThreadPoolExecutor(2) as ex:
        codes = sorted(ex.map(race, [u1tok, u2tok]))
    check("M4: two clients racing for one slot: exactly one wins", codes == [201, 409], str(codes))
    bB = [x for x in db().collection("appointments").where("slotId", "==", sB).stream() if x.get("therapistId") == tid]
    created_paths.extend(f"appointments/{x.id}" for x in bB)
    aB, winner = bB[0].id, bB[0].get("userId")

    client.post("/therapists/me/publish", headers=h(ttok), json={"published": False})
    r = book(u2tok, sC)
    check("M4: hidden therapist can't be booked (404)", r.status_code == 404, r.text)
    client.post("/therapists/me/publish", headers=h(ttok), json={"published": True})

    check("rules: therapist reads own appointment", fs_get(f"appointments/{aA}", ttok) == 200)
    check("rules: client reads own appointment", fs_get(f"appointments/{aA}", u1tok) == 200)
    check("rules: other client can't read it", fs_get(f"appointments/{aA}", u2tok) == 403)
    rq = httpx.post(f"{FS}:runQuery", headers=h(ttok), json={"structuredQuery": {
        "from": [{"collectionId": "appointments"}],
        "where": {"fieldFilter": {"field": {"fieldPath": "therapistId"}, "op": "EQUAL", "value": {"stringValue": tid}}}}})
    check("rules: therapist can list own appointments (portal query)",
          rq.status_code == 200 and sum(1 for x in rq.json() if "document" in x) >= 2, rq.text[:200])
    r = httpx.patch(f"{FS}/appointments/{aA}?updateMask.fieldPaths=status", headers=h(u1tok),
                    json={"fields": {"status": {"stringValue": "Confirmed"}}})
    check("rules: client can't write appointment status", r.status_code == 403, r.text[:200])

    r = client.post(f"/appointments/{aA}/accept", headers=h(u1tok))
    check("M4: client can't accept (403)", r.status_code == 403, r.text)
    r = client.post(f"/appointments/{aA}/accept", headers=h(ttok))
    check("B2: accepting waits for payment, with a deadline",
          r.status_code == 200 and r.json()["status"] == "Accepted" and appt(aA)["payBy"] <= appt(aA)["start"], r.text)
    r = client.post(f"/appointments/{aA}/accept", headers=h(ttok))
    check("M4: accept twice (409)", r.status_code == 409, r.text)
    r = client.post(f"/appointments/{aA}/pay", headers=h(u2tok), json={"amount": 3500})
    check("B2: a stranger can't pay for it (404)", r.status_code == 404, r.text)
    r = client.post(f"/appointments/{aA}/pay", headers=h(u1tok), json={"amount": 3500})
    a = appt(aA)
    check("B2: paying books the session", r.status_code == 200 and a["status"] == "Confirmed" and a["money"]["held"] == 3500, r.text)
    nid = a["notebookId"]
    created_paths.append(f"notebooks/{nid}")
    page = db().document(f"notebooks/{nid}/pages/{aA}").get()
    nb = db().document(f"notebooks/{nid}").get().to_dict()
    check("M4: booking creates notebook + encrypted session page",
          page.exists and nb["therapistId"] == tid and nb["clientId"] == u1 and isinstance(page.get("contentEnc"), (bytes, str))
          and page.get("title").startswith("Session 1") and a["sessionNumber"] == 1, str(page.to_dict() if page.exists else None))
    check("rules: notebooks not readable from the client SDK", fs_get(f"notebooks/{nid}", ttok) == 403)
    check("rules: the payment ledger is backend only",
          fs_get(f"payments/{aA}-advance", u1tok) == 403 and fs_get(f"payments/{aA}-advance", ttok) == 403
          and db().document(f"payments/{aA}-advance").get().get("amount") == 3500)
    notes = [x.to_dict() for x in db().collection("notifications").where("recipientId", "==", u1).stream()]
    check("M4: client notified of acceptance", any(n["type"] == "booking_accepted" for n in notes), str(notes))
    tnotes = [x.to_dict() for x in db().collection("notifications").where("recipientId", "==", tid).stream()]
    check("M4: therapist notified of booking request", any(n["type"] == "booking_request" for n in tnotes))

    r = client.post(f"/appointments/{aB}/reject", headers=h(ttok), json={"message": "Fully booked that week"})
    check("M4: therapist rejects with a message", r.status_code == 200 and appt(aB)["rejectMessage"] == "Fully booked that week", r.text)
    check("M4: rejecting frees the slot", slot(sB)["booked"] is False and "appointmentId" not in slot(sB))

    r = client.post(f"/appointments/{aA}/reschedule", headers=h(u1tok), json={"slotId": sC})
    a = appt(aA)
    if a["start"] - now_utc > timedelta(hours=2, minutes=5):
        check("B2: a reschedule request keeps the original and holds the new time",
              r.status_code == 200 and a["status"] == "Confirmed" and a["slotId"] == sA and slot(sA)["booked"] and slot(sC)["booked"], r.text)
        r = client.post(f"/appointments/{aA}/offer", headers=h(ttok), json={"slotIds": [sD, sE], "note": "Later?"})
        check("B2: therapist offers other times", r.status_code == 200 and slot(sC)["booked"] is False and slot(sD)["booked"]
              and slot(sE)["booked"], r.text)
        r = client.post(f"/appointments/{aA}/pick", headers=h(u1tok), json={"slotId": sD})
        a = appt(aA)
        check("B2: the picked time replaces the original; the payment carries over",
              r.status_code == 200 and a["slotId"] == sD and a["start"] == slot(sD)["start"] and a["money"]["held"] == 3500
              and [slot(x)["booked"] for x in (sA, sC, sD, sE)] == [False, False, True, False], r.text)
        check("B2: its notebook page moved along",
              db().document(f"notebooks/{nid}/pages/{aA}").get().get("sessionStart") == a["start"])
    r = client.get(f"/appointments/{aA}/options", headers=h(ttok))
    check("B2: therapist sees what cancelling costs first", r.status_code == 200 and r.json()["cancel"]["weight"] in (0.25, 0.5, 1), r.text)
    weight = r.json()["cancel"]["weight"]
    r = client.post(f"/appointments/{aA}/cancel", headers=h(ttok), json={"reason": "Unwell", "expect": weight})
    a = appt(aA)
    check("M4: therapist cancels a booked session: full refund, counted",
          r.status_code == 200 and a["status"] == "Cancelled" and a["cancelledBy"] == "therapist"
          and a["money"]["refund"] == 3500 and a["broken"][0]["weight"] == weight, r.text)
    check("M4: cancel frees the slot", slot(a["slotId"])["booked"] is False)
    r = client.get("/therapists/me/reliability", headers=h(ttok))
    check("B2: reliability shows it, no badge before 10 sessions",
          r.status_code == 200 and r.json()["band"] == "new" and r.json()["broken"] == weight, r.text)
    r = client.get("/therapists/free-around", headers=h(u1tok), params={"at": a["start"].isoformat(), "exclude": tid})
    check("B2: other therapists free around that time", r.status_code == 200 and isinstance(r.json()["therapists"], list)
          and all(x["therapistId"] != tid for x in r.json()["therapists"]), r.text[:300])
    r = client.post(f"/appointments/{aA}/cancel", headers=h(u1tok), json={})
    check("M4: can't cancel twice (409)", r.status_code == 409, r.text)
    r = client.post(f"/appointments/{aA}/cancel", headers=h(u2tok), json={})
    check("M4: stranger can't cancel (404)", r.status_code == 404, r.text)

    # the ticker, with appointments placed directly
    def seed(minutes_from_now, status, slot_id=None):
        start = datetime.now(ZoneInfo("UTC")) + timedelta(minutes=minutes_from_now)
        ref = db().collection("appointments").document()
        ref.set({"userId": u2, "userDisplayName": "Bilal", "therapistId": tid, "therapistName": "Dr. E2E Test",
                 "slotId": slot_id or f"e2e-{ref.id}", "start": start, "end": start + timedelta(minutes=50),
                 "status": status, "note": "", "fee": 3500, "replyBy": start})
        created_paths.append(f"appointments/{ref.id}")
        return ref.id
    soon = seed(5, "Confirmed")
    db().document(f"therapists/{tid}/availability/{sD}").update({"booked": True})
    stale = seed(-1, "Pending", slot_id=sD)
    db().document(f"therapists/{tid}/availability/{sD}").update({"appointmentId": stale})
    later = seed(120, "Confirmed")
    ap.tick()
    check("M4: ticker opens the join window (Confirmed -> Ready)", appt(soon)["status"] == "Ready" and appt(later)["status"] == "Confirmed")
    check("M4: ticker expires unanswered requests and frees the slot",
          appt(stale)["status"] == "Cancelled" and appt(stale)["cancelledBy"] == "system" and slot(sD)["booked"] is False)

    r = book(u1tok, sA)
    aS = r.json().get("appointmentId")
    created_paths.append(f"appointments/{aS}")

    r = client.get("/admin/therapists", headers=h(atok))
    check("therapists list shows verified therapist", any(x["therapistId"] == tid for x in r.json()["therapists"]), r.text)

    # suspension: immediate effect
    r = client.post(f"/admin/therapists/{tid}/suspend", headers=h(atok), json={"reason": "E2E suspension test"})
    check("suspend therapist", r.status_code == 200, r.text)
    r = client.get("/therapists/me/application", headers=h(ttok))
    check("suspended therapist's next API call fails", r.status_code in (401, 403), r.text)
    check("suspended profile hidden from public", httpx.get(f"{FS}/therapists/{tid}").status_code == 403)
    check("M4: suspension cancels upcoming appointments and frees their slots",
          appt(aS)["status"] == "Cancelled" and slot(sA)["booked"] is False, str(appt(aS)))
    r = client.post(f"/admin/therapists/{tid}/restore", headers=h(atok), json={"reason": "E2E restore test"})
    check("restore therapist", r.status_code == 200 and r.json()["status"] == "Verified", r.text)

    r = client.get("/admin/audit", headers=h(atok))
    actions = [e["action"] for e in r.json()["entries"] if e["targetId"] == tid]
    want = {"Submitted credentials", "Published profile", "Hid profile", "Opened review case", "Viewed document", "Attached evidence",
            "Decision: Needs more information", "Decision: Verified", "Suspended therapist", "Restored therapist"}
    check("audit log has every action", want <= set(actions), str(sorted(set(actions))))
    check("rules: admin (mfa) can read auditLog directly",
          httpx.get(f"{FS}/auditLog?pageSize=1", headers=h(atok)).status_code == 200)


def cleanup():
    print("\n-- cleanup")
    for uid in created_users:
        try:
            fb_auth().delete_user(uid)
        except Exception as e:
            print("  user", uid, e)
    for p in created_paths:
        db().recursive_delete(db().document(p))
    for col in ("auditLog", "notifications"):
        for field in ("targetId", "recipientId"):
            for uid in created_users:
                for s in db().collection(col).where(field, "==", uid).stream():
                    s.reference.delete()
    for uid in created_users:
        for s in db().collection("auditLog").where("actorId", "==", uid).stream():
            s.reference.delete()
    for s in db().collection("appointments").where("therapistName", "==", "Dr. E2E Test").stream():
        s.reference.delete()
    for uid in created_users:
        for s in db().collection("notebooks").where("therapistId", "==", uid).stream():
            db().recursive_delete(s.reference)
    for s in db().collection("therapists").where("profile.fullName", "==", "Dr. E2E Test").stream():
        db().recursive_delete(s.reference)
    for uid in created_users:
        for s in db().collection("payments").where("therapistId", "==", uid).stream():
            s.reference.delete()
        for s in db().collection("identities").where("therapistIds", "array_contains", uid).stream():
            if set(s.get("therapistIds")) <= set(created_users):
                s.reference.delete()
    left = [c.id for c in db().collections()]
    print("  collections left:", left, "| users left:", len(fb_auth().list_users().users))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        traceback.print_exc()
        results.append(("script crashed", False, ""))
    finally:
        cleanup()
    failed = [r for r in results if not r[1]]
    print(f"\n{len(results) - len(failed)}/{len(results)} checks passed")
    sys.exit(1 if failed else 0)
