"""One-off: switch the live data to the booking policy, Version 2 (December 2026).

All sessions from before the policy were test data, so they are deleted rather than
converted. What it does:

* deletes every appointment with its attendance events, its notifications, and the
  session note pages (with versions, addenda and follow-ups) that belong to it, and
  notebooks that are empty after that;
* frees every booked slot, and removes the in-person/video field from slots;
* therapists: in-person hours become video hours, the clinic address goes, and the
  CNIC gets a fingerprint so a suspension can follow the person.

It keeps accounts, profiles, credentials, journals, journal shares, free notebook
pages and pinned summaries.

Run from api/ with the venv active:

  python -m scripts.switch_to_booking_v2                        # dry run: counts only
  python -m scripts.switch_to_booking_v2 --apply --backup DIR   # back up to DIR, then change

DIR must be outside the repository: the backup holds people's data. Notes in it stay
encrypted, as they are in Firestore. Safe to run more than once.
"""
from __future__ import annotations

import argparse
import base64
import json
import sys
from collections import Counter
from datetime import datetime
from pathlib import Path

from app import crypto, reliability
from app.firebase import DELETE_FIELD, db
from app.keys import get_data_key
from app.slots import DAYS, slot_booked

REPO = Path(__file__).resolve().parents[2]


def _tree(ref) -> list:
    """A document's snapshot and everything below it."""
    out = [ref.get()]
    for col in ref.collections():
        for s in col.stream():
            out += _tree(s.reference)
    return [s for s in out if s.exists]


def plan() -> tuple[list, list, Counter]:
    """(snapshots to delete, [(snapshot, changes)], counts)."""
    delete, change, n = [], [], Counter()
    d = db()
    for s in d.collection("appointments").stream():
        n["appointments"] += 1
        delete += _tree(s.reference)
    for s in d.collection("notifications").stream():
        if (s.to_dict().get("payload") or {}).get("appointmentId"):
            n["notifications"] += 1
            delete.append(s)
    for nb in d.collection("notebooks").stream():
        pages = list(nb.reference.collection("pages").stream())
        session = {p.id for p in pages if p.to_dict().get("type") == "session"}
        fus = list(nb.reference.collection("followUps").stream())
        gone = [f for f in fus if f.to_dict().get("sourcePageId") in session]
        n["session note pages"] += len(session)
        n["follow-ups"] += len(gone)
        summary = list(nb.reference.collection("summaryVersions").limit(1).stream())
        pinned = nb.to_dict().get("pinnedSummaryEnc")
        # an empty sealed text is only the nonce and the tag
        has_summary = bool(summary) or (pinned and len(bytes(pinned)) > crypto.NONCE_BYTES + 16)
        if len(session) == len(pages) and len(gone) == len(fus) and not has_summary:
            n["empty notebooks"] += 1
            delete += _tree(nb.reference)
        else:
            n["notebooks kept"] += 1
            for p in pages:
                if p.id in session:
                    delete += _tree(p.reference)
            delete += gone
    for t in d.collection("therapists").stream():
        td, upd = t.to_dict(), {}
        n["therapists"] += 1
        if "clinicAddress" in (td.get("profile") or {}):
            upd["profile.clinicAddress"] = DELETE_FIELD
        weekly = (td.get("schedule") or {}).get("weekly") or {}
        if any("mode" in r for day in weekly.values() for r in day):
            n["therapists with in-person hours"] += any(r.get("mode") != "online" for day in weekly.values() for r in day)
            upd["schedule.weekly"] = {k: [{"start": r["start"], "end": r["end"]} for r in weekly.get(k, [])] for k in DAYS}
        if upd:
            change.append((t, upd))
        for c in t.reference.collection("credentials").stream():
            cd = c.to_dict()
            if cd.get("cnicEncrypted") and not cd.get("cnicHash"):
                n["CNIC fingerprints"] += 1
                change.append((c, {"cnicHash": None}))  # worked out when applying
        for s in t.reference.collection("availability").stream():
            sd = s.to_dict()
            booked = slot_booked(sd)
            if booked or "mode" in sd or "bookedBy" in sd:
                n["booked slots freed"] += booked
                n["slots updated"] += 1
                change.append((s, {"booked": False, "appointmentId": DELETE_FIELD, "bookedBy": DELETE_FIELD,
                                   "mode": DELETE_FIELD}))
    return delete, change, n


def _json(v):
    if isinstance(v, (bytes, bytearray)):
        return {"base64": base64.b64encode(bytes(v)).decode()}
    if isinstance(v, datetime):
        return {"time": v.isoformat()}
    return str(v)


def backup(folder: Path, delete: list, change: list) -> Path:
    folder = folder.resolve()
    if folder == REPO or REPO in folder.parents:
        sys.exit("error: choose a backup folder outside the repository")
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"before-booking-v2-{datetime.now():%Y%m%d-%H%M%S}.json"
    path.write_text(json.dumps({
        "deleted": {s.reference.path: s.to_dict() for s in delete},
        "changed": {s.reference.path: s.to_dict() for s, _ in change}}, default=_json), encoding="utf-8")
    return path


def _fingerprint(snap) -> str:
    """Section 8: worked out from the encrypted CNIC; the number itself isn't stored."""
    tid = snap.reference.path.split("/")[1]
    cnic = crypto.decrypt_text(get_data_key(tid), bytes(snap.to_dict()["cnicEncrypted"]), f"cnic:{snap.reference.path}")
    return reliability.link_identity(tid, cnic)


def apply(delete: list, change: list) -> None:
    ops = [("delete", s.reference, None) for s in reversed(delete)]  # children before parents
    for s, upd in change:
        if "cnicHash" in upd:
            upd = {"cnicHash": _fingerprint(s)}
        ops.append(("update", s.reference, upd))
    for i in range(0, len(ops), 400):  # a batch holds up to 500 writes
        batch = db().batch()
        for op, ref, data in ops[i:i + 400]:
            batch.delete(ref) if op == "delete" else batch.update(ref, data)
        batch.commit()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--apply", action="store_true", help="make the changes (default: dry run)")
    p.add_argument("--backup", type=Path, metavar="DIR", help="where to save the backup (needed with --apply)")
    a = p.parse_args()
    if a.apply and not a.backup:
        p.error("--apply needs --backup DIR")
    delete, change, n = plan()
    for k in sorted(n):
        print(f"{n[k]:>6}  {k}")
    print(f"{len(delete)} documents to delete, {len(change)} to change")
    if not a.apply:
        return print("dry run: nothing written")
    print("backup:", backup(a.backup, delete, change))
    apply(delete, change)
    print("done")


if __name__ == "__main__":
    main()
