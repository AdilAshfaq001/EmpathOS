"""The one-off switch to booking policy V2, and the demo helper that makes time pass."""
import json
from datetime import timedelta
from types import SimpleNamespace

import pytest

from app import crypto
from app.keys import get_data_key
from scripts import sim_client, switch_to_booking_v2 as switch


def _old_world(world):
    """Data as it was before the policy."""
    tid, ttok = world.therapist()
    uid, utok = world.client()
    aid, nid = world.book(tid, ttok, utok, world.now() + timedelta(days=1))
    lone_uid, lone = world.client("Only sessions")
    aid2, nid2 = world.book(tid, ttok, lone, world.now() + timedelta(days=2))
    r = world.api.post(f"/notebooks/{nid}/pages", headers=world.h(ttok), json={"title": "History"})
    assert r.status_code == 201, r.text
    free = r.json()["id"]
    fus = [world.ok(ttok, f"/notebooks/{nid}/followups", text="x", pageId=p)["id"] for p in (aid, free)]
    cred = world.db.document(f"therapists/{tid}/credentials/c1")
    cred.set({"cnicEncrypted": crypto.encrypt_text(get_data_key(tid), "35202-1234567-1", f"cnic:{cred.path}")})
    world.db.document(f"therapists/{tid}").update({
        "profile.clinicAddress": "12 Main Boulevard",
        "schedule": {"sessionMinutes": 50, "weekly": {"mon": [{"start": "10:00", "end": "12:00", "mode": "in_person"}]}}})
    for p in world.db.dump(f"therapists/{tid}/availability/"):
        world.db.document(p).update({"mode": "both"})
    world.db.document(f"users/{uid}/journals/j1").set({"text": "kept"})
    world.db.document("shares/s1").set({"userId": uid, "therapistId": tid, "itemType": "journal"})
    world.db.document("notifications/verification").set({"recipientId": tid, "type": "verification", "payload": {}})
    return tid, uid, aid, nid, aid2, nid2, free, fus


def test_switch_deletes_sessions_and_keeps_the_rest(world, tmp_path):
    tid, uid, aid, nid, aid2, nid2, free, fus = _old_world(world)
    before = world.db.dump()
    delete, change, n = switch.plan()
    assert world.db.dump() == before  # planning writes nothing
    assert n["appointments"] == 2 and n["session note pages"] == 2 and n["empty notebooks"] == 1
    path = switch.backup(tmp_path, delete, change)
    switch.apply(delete, change)
    after = world.db.dump()
    assert not [p for p in after if p.startswith("appointments/")]
    assert [p for p in after if p.startswith(f"notebooks/{nid2}")] == []
    assert f"notebooks/{nid}/pages/{aid}" not in after and f"notebooks/{nid}/pages/{free}" in after
    assert [p.rsplit("/", 1)[1] for p in after if "/followUps/" in p] == [fus[1]]
    assert all(set(d) == {"start", "end", "booked"} and d["booked"] is False
               for p, d in after.items() if "/availability/" in p)
    t = after[f"therapists/{tid}"]
    assert "clinicAddress" not in t["profile"] and t["schedule"]["weekly"]["mon"] == [{"start": "10:00", "end": "12:00"}]
    key = after[f"therapists/{tid}/credentials/c1"]["cnicHash"]
    assert after[f"identities/{key}"]["therapistIds"] == [tid]
    assert {f"users/{uid}", f"users/{uid}/journals/j1", "shares/s1", "notifications/verification"} <= set(after)
    saved = json.loads(path.read_text(encoding="utf-8"))
    assert set(before) - set(after) == set(saved["deleted"])  # everything gone is in the backup
    delete, change, _ = switch.plan()
    assert delete == [] and change == []  # a second run has nothing to do


def test_backup_never_goes_into_the_repository(world):
    with pytest.raises(SystemExit):
        switch.backup(switch.REPO / "api" / "backup", [], [])


def test_pass_time_moves_one_booking_and_its_slots(world):
    tid, ttok = world.therapist()
    uid, utok = world.client()
    aid, _ = world.request(tid, utok, (world.now() + timedelta(days=3)).replace(second=0, microsecond=0))
    start = world.appt(aid)["start"]
    sim_client.cmd_pass_time(SimpleNamespace(appointment=aid, hours=10))
    a = world.appt(aid)
    assert a["start"] == start - timedelta(hours=10) and a["status"] == "Pending"
    held = [d for d in world.db.dump(f"therapists/{tid}/availability/").values() if d["booked"]]
    assert len(held) == 1 and held[0]["start"] == a["start"]
    sim_client.cmd_pass_time(SimpleNamespace(appointment=aid, hours=15))
    assert world.appt(aid)["closedReason"] == "no_answer"
    assert not any(d["booked"] for d in world.db.dump(f"therapists/{tid}/availability/").values())
