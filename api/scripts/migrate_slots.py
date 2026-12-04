"""One-off: booked slots stop naming the client (privacy fix, December 2026).

Slots in therapists/{tid}/availability are publicly readable, because the app
lists free times. They used to keep the booking client's uid in `bookedBy`;
now a booked slot only says `booked: true`, plus the id of its appointment,
which only the client and the therapist can read.

Run from api/ with the venv active:

  python -m scripts.migrate_slots            # dry run: shows what would change
  python -m scripts.migrate_slots --apply    # convert the slots

Safe to run more than once.
"""
from __future__ import annotations

import argparse

from app.firebase import DELETE_FIELD, db


def changes(slot: dict) -> dict | None:
    """The update one slot needs, or None if it's already in the new shape."""
    if "bookedBy" in slot:
        return {"booked": slot["bookedBy"] is not None or bool(slot.get("booked")), "bookedBy": DELETE_FIELD}
    if "booked" not in slot:
        return {"booked": False}
    return None


def migrate(apply: bool = False) -> dict:
    out = {"therapists": 0, "slots": 0, "booked": 0, "free": 0}
    pending = []
    for t in db().collection("therapists").stream():
        out["therapists"] += 1
        for s in t.reference.collection("availability").stream():
            out["slots"] += 1
            upd = changes(s.to_dict() or {})
            if upd is None:
                continue
            out["booked" if upd["booked"] else "free"] += 1
            pending.append((s.reference, upd))
    if apply:
        for i in range(0, len(pending), 400):  # a batch holds up to 500 writes
            batch = db().batch()
            for ref, upd in pending[i:i + 400]:
                batch.update(ref, upd)
            batch.commit()
    out["changed" if apply else "toChange"] = len(pending)
    return out


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--apply", action="store_true", help="write the changes (default: dry run)")
    a = p.parse_args()
    r = migrate(apply=a.apply)
    word = "converted" if a.apply else "would convert"
    print(f"{r['slots']} slots across {r['therapists']} therapists; {word} "
          f"{r.get('changed', r.get('toChange'))} ({r['booked']} booked, {r['free']} free)")
    if not a.apply and r["toChange"]:
        print("dry run: nothing written. Run again with --apply.")


if __name__ == "__main__":
    main()
