"""One-off: move journal topics from the old `insights` sub-collection
(users/{uid}/journals/{jid}/insights/{id}: kind, value) onto the entry itself
(`topics: {stressors, events, version}`), where the backend now keeps them.
Emotion insights are dropped: emotions are no longer extracted from journals.

    python -m scripts.migrate_journal_topics           # show what would change
    python -m scripts.migrate_journal_topics --apply   # change it
"""
import argparse
from collections import defaultdict

from app.firebase import db


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true")
    a = ap.parse_args()
    found = defaultdict(list)
    for s in db().collection_group("insights").stream():
        parts = s.reference.path.split("/")
        if len(parts) == 6 and parts[0] == "users" and parts[2] == "journals":
            found["/".join(parts[:4])].append(s)
    if not found:
        print("nothing to move")
    for entry_path, docs in found.items():
        entry = db().document(entry_path).get()
        stressors = [d.get("value") for d in docs if d.to_dict().get("kind") == "stressor" and d.get("value")]
        events = [d.get("value") for d in docs if d.to_dict().get("kind") == "event" and d.get("value")]
        print(f"{entry_path}: {len(docs)} insight docs -> stressors {stressors}, events {events}"
              + ("" if entry.exists else " (entry deleted: insights removed only)"))
        if not a.apply:
            continue
        b = db().batch()
        if entry.exists and (stressors or events):
            b.update(entry.reference, {"topics": {"stressors": stressors, "events": events,
                                                  "version": entry.to_dict().get("version", 1)},
                                       "analysisStatus": "done"})
        for d in docs:
            b.delete(d.reference)
        b.commit()
    if found and not a.apply:
        print("\ndry run: add --apply to change it")


if __name__ == "__main__":
    main()
