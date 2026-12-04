"""M2 admin console: review queue, case review, evidence, decisions with
reasons, suspension and restore, append-only audit log (section 3.14)."""
from datetime import date, timedelta

import pytest

from tests.unit.test_onboarding import HEC, enroll, pdf, png, register

PMDC = {"pmdcNumber": "12345-P", "nameOnPmdc": "Dr. Unit Test", "qualification": "FCPS Psychiatry",
        "institution": "CPSP", "year": 2015}


def submitted(w, profession="clinical_psychologist", email="dr.case@example.com"):
    uid = register(w, email=email, profession=profession)
    _, _, _, mtok, _ = enroll(w, uid)
    kinds = ["cnic_front", "cnic_back", "selfie"] + (["attested_degree"] if profession == "clinical_psychologist"
                                                       else ["qualification_certificate"])
    for k in kinds:
        data = pdf() if k in ("attested_degree", "qualification_certificate") else png()
        r = w.api.post("/therapists/me/credentials/files", headers=w.h(mtok), data={"kind": k},
                       files={"file": ("f", data, "application/octet-stream")})
        assert r.status_code == 201, r.text
    body = {"cnic": "35202-1234567-1", **({"hec": HEC} if profession == "clinical_psychologist" else {"pmdc": PMDC})}
    r = w.api.post("/therapists/me/credentials", headers=w.h(mtok), json=body)
    assert r.status_code == 201, r.text
    return uid, mtok


@pytest.fixture
def admin_tok(world):
    return world.admin("Admin · Unit")[1]


def test_only_admins_with_2fa(world, admin_tok):
    tid, ttok = world.therapist()
    assert world.api.get("/admin/cases", headers=world.h(ttok)).status_code == 403
    aid_, _ = world.admin("No mfa")
    no_mfa = world.auth.sign_in(aid_)
    assert world.api.get("/admin/cases", headers=world.h(no_mfa)).status_code == 403
    assert world.api.get("/admin/cases", headers=world.h(admin_tok)).status_code == 200


def test_case_review_to_verified_with_evidence(world, admin_tok):
    tid, mtok = submitted(world)
    q = world.api.get("/admin/cases?bucket=waiting", headers=world.h(admin_tok)).json()
    row = next(c for c in q["cases"] if c["therapistId"] == tid)
    assert row["documents"] == {"have": 4, "required": 4}
    case = world.api.get(f"/admin/cases/{tid}", headers=world.h(admin_tok)).json()
    assert case["case"]["cnic"] == "35202-1234567-1" and case["status"] == "Under review"
    fid = next(f["id"] for f in case["files"] if f["kind"] == "attested_degree")
    doc = world.api.get(f"/admin/therapists/{tid}/files/{fid}", headers=world.h(admin_tok))
    assert doc.status_code == 200 and doc.content.startswith(b"%PDF")
    decide = lambda body: world.api.post(f"/admin/cases/{tid}/decision", headers=world.h(admin_tok), json=body)
    assert decide({"decision": "Verified", "reason": "   "}).status_code in (400, 422)
    assert decide({"decision": "Verified", "reason": "Matches HEC record"}).status_code == 400  # no evidence yet
    r = world.api.post(f"/admin/cases/{tid}/evidence", headers=world.h(admin_tok),
                       files={"file": ("hec.png", png(), "image/png")})
    assert r.status_code == 201
    assert decide({"decision": "Verified", "reason": "Matches HEC record"}).status_code == 200
    t = world.db.raw(f"therapists/{tid}")
    assert t["verificationStatus"] == "Verified" and t["badge"] == "Degree verified with HEC"
    assert "decisionReason" not in t  # the public doc carries no review notes
    assert decide({"decision": "Rejected", "reason": "second decision"}).status_code == 409
    audit = world.api.get("/admin/audit", headers=world.h(admin_tok)).json()["entries"]
    actions = {e["action"] for e in audit if e["targetId"] == tid}
    assert {"Submitted credentials", "Opened review case", "Viewed document", "Attached evidence",
            "Decision: Verified"} <= actions


def test_needs_more_information_round_trip(world, admin_tok):
    tid, mtok = submitted(world)
    world.api.get(f"/admin/cases/{tid}", headers=world.h(admin_tok))
    r = world.api.post(f"/admin/cases/{tid}/decision", headers=world.h(admin_tok),
                       json={"decision": "Needs more information", "reason": "Selfie is blurry, please retake."})
    assert r.status_code == 200
    app_ = world.api.get("/therapists/me/application", headers=world.h(mtok)).json()
    assert app_["case"]["reason"] == "Selfie is blurry, please retake."
    r = world.api.post("/therapists/me/credentials/files", headers=world.h(mtok), data={"kind": "selfie"},
                       files={"file": ("s.png", png(), "image/png")})
    assert r.status_code == 201
    r = world.api.post("/therapists/me/credentials", headers=world.h(mtok), json={"cnic": "35202-1234567-1", "hec": HEC})
    assert r.status_code == 201
    q = world.api.get("/admin/cases?bucket=waiting", headers=world.h(admin_tok)).json()
    assert any(c["therapistId"] == tid for c in q["cases"])


def test_psychiatrist_needs_license_expiry(world, admin_tok):
    tid, _ = submitted(world, profession="psychiatrist", email="psy@example.com")
    world.api.get(f"/admin/cases/{tid}", headers=world.h(admin_tok))
    world.api.post(f"/admin/cases/{tid}/evidence", headers=world.h(admin_tok), files={"file": ("p.png", png(), "image/png")})
    body = {"decision": "Verified", "reason": "Current on the PMDC register"}
    assert world.api.post(f"/admin/cases/{tid}/decision", headers=world.h(admin_tok), json=body).status_code == 400
    body["licenseExpiry"] = (date.today() + timedelta(days=400)).isoformat()
    assert world.api.post(f"/admin/cases/{tid}/decision", headers=world.h(admin_tok), json=body).status_code == 200
    t = world.db.raw(f"therapists/{tid}")
    assert t["badge"] == "License verified with PMDC" and t["licenseExpiry"]


def test_rejection_keeps_reason_for_therapist(world, admin_tok):
    tid, mtok = submitted(world)
    world.api.get(f"/admin/cases/{tid}", headers=world.h(admin_tok))
    r = world.api.post(f"/admin/cases/{tid}/decision", headers=world.h(admin_tok),
                       json={"decision": "Rejected", "reason": "General psychology degree only."})
    assert r.status_code == 200
    assert world.db.raw(f"therapists/{tid}")["decisionReason"] == "General psychology degree only."


def test_suspension_takes_effect_immediately_and_cancels_bookings(world, admin_tok):
    tid, ttok = world.therapist()
    uid, utok = world.client()
    sid = world.slot(tid, world.now() + timedelta(days=2))
    aid = world.api.post("/appointments", headers=world.h(utok), json={"therapistId": tid, "slotId": sid}).json()["appointmentId"]
    world.db.document("guidance/g1").set({"therapistId": tid, "userId": uid, "status": "active"})
    world.db.document("guidance/g1/rules/r1").set({"active": True, "text": "Avoid: exams"})
    r = world.api.post(f"/admin/therapists/{tid}/suspend", headers=world.h(admin_tok), json={"reason": "Complaint review"})
    assert r.status_code == 200 and r.json()["appointmentsCancelled"] == 1
    assert world.api.get("/therapists/me/application", headers=world.h(ttok)).status_code == 401  # revoked
    fresh = world.auth.sign_in(tid, mfa=True)
    assert world.api.get("/therapists/me/application", headers=world.h(fresh)).status_code == 403  # suspended
    a = world.appt(aid)
    assert a["status"] == "Cancelled" and world.db.raw(f"therapists/{tid}/availability/{sid}")["booked"] is False
    assert world.db.raw(f"therapists/{tid}")["published"] is False
    assert world.db.raw("guidance/g1")["status"] == "ended" and world.db.raw("guidance/g1/rules/r1")["active"] is False
    assert world.notifications(uid, "appointment_cancelled")
    assert world.api.post(f"/admin/therapists/{tid}/suspend", headers=world.h(admin_tok),
                          json={"reason": "again please"}).status_code == 409
    r = world.api.post(f"/admin/therapists/{tid}/restore", headers=world.h(admin_tok), json={"reason": "Cleared"})
    assert r.status_code == 200 and r.json()["status"] == "Verified"
    assert world.api.get("/therapists/me/application", headers=world.h(fresh)).status_code == 200


def test_therapists_list_and_audit_paging(world, admin_tok):
    world.therapist("Dr. Listed")
    world.therapist("Dr. Draft", status="Draft")
    rows = world.api.get("/admin/therapists", headers=world.h(admin_tok)).json()["therapists"]
    assert [r["name"] for r in rows] == ["Dr. Listed"]
    tid, _ = world.therapist("Dr. Audit")
    for i in range(3):
        world.api.post(f"/admin/therapists/{tid}/suspend", headers=world.h(admin_tok), json={"reason": f"reason {i}"})
        world.api.post(f"/admin/therapists/{tid}/restore", headers=world.h(admin_tok), json={"reason": f"reason {i}"})
    page1 = world.api.get("/admin/audit?limit=4", headers=world.h(admin_tok)).json()
    assert len(page1["entries"]) == 4 and page1["next"]
    page2 = world.api.get("/admin/audit", headers=world.h(admin_tok), params={"limit": 4, "before": page1["next"]}).json()
    assert {e["id"] for e in page1["entries"]}.isdisjoint({e["id"] for e in page2["entries"]})
