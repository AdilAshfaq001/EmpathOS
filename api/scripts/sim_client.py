"""Client simulator: a scripted stand-in for the Android app (user-app/).

Run from api/ with the venv active:

  # book the next 2 free slots (on different days) as "Sara M."
  python -m scripts.sim_client book --therapist you@example.com --client "Sara M." --count 2 --note "Exam stress"

  # book the earliest free slot (useful for testing the join window later)
  python -m scripts.sim_client book --therapist you@example.com --client "Bilal R." --soonest

  # add a time starting in 5 minutes and book it (try the session room right away)
  python -m scripts.sim_client book --therapist you@example.com --client "Sara M." --in 5

  # add a free time starting in 5 minutes, to book from the Android app
  python -m scripts.sim_client slot --therapist you@example.com --in 5

  # answer as the client: pay an accepted session, pick an offered time, or say none fit
  python -m scripts.sim_client pay --appointment <id>
  python -m scripts.sim_client pick --appointment <id> --n 1
  python -m scripts.sim_client decline --appointment <id>

  # make 10 hours pass for one test booking, to see deadlines and refunds change
  python -m scripts.sim_client pass-time --appointment <id> --hours 10

  # join a booked session as the client, with a test camera and microphone
  python -m scripts.sim_client join --appointment <id>

  # write a journal entry and share it (or trends / insight cards), then revoke
  python -m scripts.sim_client journal --client "Sara M." --title "After the mock exam" --text "..." --share-with you@example.com
  python -m scripts.sim_client share --client "Sara M." --therapist you@example.com --trends
  python -m scripts.sim_client revoke --client "Sara M." --therapist you@example.com --journal <id>

  # see this therapist's appointments
  python -m scripts.sim_client list --therapist you@example.com

  # cancel, withdraw, or ask to reschedule, as the client
  python -m scripts.sim_client cancel --appointment <id>
  python -m scripts.sim_client withdraw --appointment <id>
  python -m scripts.sim_client reschedule --appointment <id>

  # add past sessions so the dashboard chart and the reliability score have history
  # (marked simulated; --broken 2 makes the first two of them late cancellations)
  python -m scripts.sim_client history --therapist you@example.com --client "Sara M." --count 12 --broken 1

  # remove every simulated client, their appointments and freed slots
  python -m scripts.sim_client cleanup

Client accounts are sim-<name>@example.com, created with the Admin SDK and
signed in with custom tokens (no passwords). Bookings go through the real API;
journals and shares go through Firestore as the client, so the security rules
apply exactly as they do for the Android app.
"""
from __future__ import annotations

import argparse
import re
import secrets
import sys
import time
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from app import appointments as ap
from app import booking, reliability
from app import booking_rules as rules
from app.firebase import DELETE_FIELD, SERVER_TIMESTAMP, db, fb_auth
from app.main import app
from app.notebooks import notebook_id
from app.slots import TZ, slot_booked
from scripts import live

api = TestClient(app)


def die(msg):
    sys.exit(f"error: {msg}")


def therapist_uid(email: str) -> str:
    try:
        u = fb_auth().get_user_by_email(email)
    except fb_auth().UserNotFoundError:
        die(f"no account for {email}")
    if (u.custom_claims or {}).get("role") != "therapist":
        die(f"{email} is not a therapist")
    return u.uid


def client_account(name: str):
    slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") or "client"
    email = f"sim-{slug}@example.com"
    try:
        u = fb_auth().get_user_by_email(email)
    except fb_auth().UserNotFoundError:
        u = fb_auth().create_user(email=email, display_name=name)
    tok = id_token(u.uid)
    r = api.post("/users/me/init", headers=auth(tok), json={"displayName": name})
    if r.status_code != 200:
        die(f"init failed: {r.text}")
    db().document(f"users/{u.uid}/consents/bookingRules").set(
        {"type": "bookingRules", "granted": True, "grantedAt": SERVER_TIMESTAMP, "revokedAt": None,
         "noticeVersion": rules.VERSION})  # they ticked "I understand"
    return u.uid, id_token(u.uid)  # fresh token carries role=user


def id_token(uid: str) -> str:
    return live.id_token(uid)


def auth(tok):
    return {"Authorization": f"Bearer {tok}"}


def free_slots(tid: str):
    now = datetime.now(timezone.utc)
    col = db().collection("therapists").document(tid).collection("availability")
    return [s for s in col.where("start", ">=", now).order_by("start").stream() if not slot_booked(s.to_dict())]


def add_slot(tid: str, in_minutes: int, minutes: int = 50) -> str:
    """A free time starting in `in_minutes` minutes (marked simulated; the
    daily slot job removes it again if nobody books it)."""
    start = (datetime.now(timezone.utc) + timedelta(minutes=in_minutes)).replace(second=0, microsecond=0)
    sid = start.astimezone(TZ).strftime("%Y%m%d-%H%M")
    db().document(f"therapists/{tid}/availability/{sid}").set(
        {"start": start, "end": start + timedelta(minutes=minutes), "booked": False, "simulated": True})
    return sid


def cmd_slot(a):
    """Add a free time for the Android app to book (try the call right away)."""
    tid = therapist_uid(a.therapist)
    t = db().document(f"therapists/{tid}").get().to_dict()
    if t.get("verificationStatus") != "Verified" or not t.get("published"):
        die("the therapist must be Verified and have a published profile")
    minutes = int((t.get("schedule") or {}).get("sessionMinutes") or 50)
    sid = add_slot(tid, a.in_minutes, minutes)
    start = db().document(f"therapists/{tid}/availability/{sid}").get().get("start")
    print(f"added    {ap.local_label(start)}  (slot {sid}); book it from the app")


def cmd_book(a):
    tid = therapist_uid(a.therapist)
    t = db().document(f"therapists/{tid}").get().to_dict()
    if t.get("verificationStatus") != "Verified" or not t.get("published"):
        die("the therapist must be Verified and have a published profile")
    uid, tok = client_account(a.client)
    if a.in_minutes is not None:
        sid = add_slot(tid, a.in_minutes)
    slots = free_slots(tid)
    if a.in_minutes is not None:
        slots = [x for x in slots if x.id == sid]
    if not slots:
        die("no free slots; add weekly hours on the Profile and availability page")
    picked, days = [], set()
    for s in slots:
        day = s.id[:8]
        if a.soonest or day not in days:
            picked.append(s)
            days.add(day)
        if len(picked) == a.count:
            break
    for s in picked:
        r = api.post("/appointments", headers=auth(tok), json={"therapistId": tid, "slotId": s.id, "note": a.note})
        print(("requested " if r.status_code == 201 else "FAILED    ") + ap.local_label(s.get("start")),
              r.json().get("appointmentId", r.text))


def cmd_list(a):
    tid = therapist_uid(a.therapist)
    rows = [(s.id, s.to_dict()) for s in db().collection("appointments").where("therapistId", "==", tid).stream()]
    for aid, d in sorted(rows, key=lambda r: r[1]["start"]):
        print(f"{aid}  {ap.local_label(d['start']):<24} {d['status']:<12} {d.get('userDisplayName')}")
        ch = d.get("change") or d.get("offer")
        for n, x in enumerate((ch or {}).get("slots", []), 1):
            print(f"{'':>22}{ch.get('state', 'offered')} {n}: {ap.local_label(x['start'])}")
    if not rows:
        print("no appointments")


def _client_token_for(aid):
    snap = db().document(f"appointments/{aid}").get()
    if not snap.exists:
        die("no such appointment")
    return snap.to_dict(), id_token(snap.get("userId"))


def _do(a, action, **body):
    _, tok = _client_token_for(a.appointment)
    r = api.post(f"/appointments/{a.appointment}/{action}", headers=auth(tok), json=body)
    print(r.status_code, r.json())


def cmd_pay(a):
    _do(a, "pay", amount=_client_token_for(a.appointment)[0]["fee"])


def cmd_pick(a):
    d, _ = _client_token_for(a.appointment)
    slots = ((d.get("change") or d.get("offer")) or {}).get("slots", [])
    if not 1 <= a.n <= len(slots):
        die(f"{len(slots)} times are on offer")
    _do(a, "pick", slotId=slots[a.n - 1]["slotId"])


def cmd_cancel(a):
    _, tok = _client_token_for(a.appointment)
    o = api.get(f"/appointments/{a.appointment}/options", headers=auth(tok)).json()
    if not o.get("canCancel"):
        die("only a booked session can be cancelled; use withdraw")
    print(f"refund   Rs {o['refund']:,} ({o['percent']}%, {o['why']})")
    _do(a, "cancel", reason=a.reason, expect=o["refund"])


def cmd_reschedule(a):
    d, _ = _client_token_for(a.appointment)
    slots = [s for s in free_slots(d["therapistId"]) if s.get("start") > d["start"]]
    if not slots:
        die("no later free slot")
    print("asking for", ap.local_label(slots[0].get("start")))
    _do(a, "reschedule", slotId=slots[0].id)


def _earlier(v, by):
    if isinstance(v, datetime):
        return v - by
    if isinstance(v, dict):
        return {k: _earlier(x, by) for k, x in v.items()}
    return [_earlier(x, by) for x in v] if isinstance(v, list) else v


def cmd_pass_time(a):
    """Every time on this one booking moves earlier, as if the hours had passed. Its
    slots move with it. For demos: use it on test bookings only."""
    ref = db().document(f"appointments/{a.appointment}")
    snap = ref.get()
    if not snap.exists:
        die("no such appointment")
    d, by = snap.to_dict(), timedelta(hours=a.hours)
    tid, new_ids = d["therapistId"], {}
    held = {i: ap.slot_ref(tid, i).get() for i in booking.held_ids(d)}
    for i, s in held.items():
        if s.exists:
            start = s.get("start") - by
            new_ids[i] = start.astimezone(TZ).strftime("%Y%m%d-%H%M")
            there = ap.slot_ref(tid, new_ids[i]).get()
            if there.exists and slot_booked(there.to_dict()) and there.to_dict().get("appointmentId") != a.appointment:
                die(f"another booking is at {ap.local_label(start)}")
    for i in new_ids:
        ap.slot_ref(tid, i).update({"booked": False, "appointmentId": DELETE_FIELD})
    for i, new in new_ids.items():
        ap.slot_ref(tid, new).set({"start": held[i].get("start") - by, "end": held[i].get("end") - by, "booked": True,
                                   "appointmentId": a.appointment, "simulated": True})

    def rename(v):
        if isinstance(v, dict):
            return {k: new_ids.get(x, x) if k == "slotId" else rename(x) for k, x in v.items()}
        return [rename(x) for x in v] if isinstance(v, list) else v

    ref.update(rename(_earlier(d, by)))
    booking.bring_up_to_date(a.appointment, ap.now())
    d = ref.get().to_dict()
    print(f"{a.hours:g} hours passed: {d['status']}, session {ap.local_label(d['start'])}"
          + (f" ({d['closedReason']})" if d.get("closedReason") else ""))


def cmd_history(a):
    tid = therapist_uid(a.therapist)
    t = db().document(f"therapists/{tid}").get().to_dict()
    uid, _ = client_account(a.client)
    now = datetime.now(timezone.utc)
    fee = t["profile"].get("sessionFee") or 3000
    for i in range(a.count):
        start = (now - timedelta(days=1 + i * 85 // max(a.count, 12))).replace(minute=0, second=0, microsecond=0) - timedelta(hours=i % 3)
        late = i < a.broken
        status = "Cancelled" if late else "Completed"
        money = {"paid": fee, "refund": fee if late else 0, "payout": 0 if late else fee, "held": 0,
                 "refundPercent": 100 if late else 0}
        ref = db().collection("appointments").document()
        ref.set({
            "userId": uid, "userDisplayName": a.client, "therapistId": tid,
            "therapistName": t["profile"].get("fullName", ""), "slotId": f"sim-{ref.id}",
            "start": start, "end": start + timedelta(minutes=50), "fee": fee, "status": status, "note": "",
            "simulated": True, "createdAt": start - timedelta(days=5), "updatedAt": SERVER_TIMESTAMP,
            "paidAt": start - timedelta(days=4), "confirmedAt": start - timedelta(days=4), "settledAt": start,
            "money": money, "rating": None,
            **({"cancelledBy": "therapist", "closedReason": "cancelled", "cancelledAt": start - timedelta(hours=5),
                "broken": [reliability.broken_item("cancelled", 1.0, start - timedelta(hours=5),
                                                   start - timedelta(hours=5), start)]} if late else
               {"endedAt": start + timedelta(minutes=50), "endedBy": "therapist", "broken": []}),
        })
        print("added    ", ap.local_label(start), status)
    m = reliability.refresh(tid, ap.now())
    print(f"score     {m['score']} ({m['sessions']} sessions, {m['broken']:g} broken)")


def _share_args(a):
    if a.journal:
        return "journal", a.journal
    return ("trends", "all") if a.trends else ("insightCards", "all")


def cmd_journal(a):
    uid, tok = client_account(a.client)
    rest = live.Rest(tok)
    jid = "sim" + secrets.token_hex(5)
    r = rest.create(f"users/{uid}/journals/{jid}", {"title": a.title, "text": a.text}, server_time=["createdAt"])
    if r.status_code != 200:
        die(f"journal refused ({r.status_code}): {r.text[:200]}")
    if a.stressor or a.event:  # what Gemini would pick out (the backend writes topics on the entry)
        db().document(f"users/{uid}/journals/{jid}").update({
            "topics": {"stressors": a.stressor or [], "events": a.event or [], "version": 1},
            "analysisStatus": "done"})
    print("journal  ", jid)
    if a.share_with:
        r = live.share(rest, uid, therapist_uid(a.share_with), "journal", jid)
        print("shared   " if r.status_code == 200 else f"REFUSED  {r.status_code} {r.text[:200]}")


def cmd_share(a, revoke=False):
    uid, tok = client_account(a.client)
    tid = therapist_uid(a.therapist)
    kind, ref = _share_args(a)
    rest = live.Rest(tok)
    cur = rest.get(f"shares/{live.share_id(uid, tid, kind, ref)}")
    active = cur.status_code == 200 and "nullValue" in str(cur.json()["fields"].get("revokedAt"))
    if revoke:
        r = live.revoke(rest, uid, tid, kind, ref)
    elif active:
        return print(f"already shared {kind} {ref}")
    elif cur.status_code == 200:  # shared before and revoked: share again
        r = live.reshare(rest, uid, tid, kind, ref)
    else:
        r = live.share(rest, uid, tid, kind, ref)
    word = "revoked  " if revoke else "shared   "
    print(word + f"{kind} {ref}" if r.status_code == 200 else f"REFUSED  {r.status_code} {r.text[:300]}")


def cmd_join(a):
    """Join as the client with a synthetic camera and microphone until the
    therapist ends the session (or Ctrl+C)."""
    d, tok = _client_token_for(a.appointment)
    r = api.post(f"/appointments/{a.appointment}/join", headers=auth(tok))
    if r.status_code != 200:
        die(f"can't join ({r.status_code}): {r.json().get('detail')}")
    j = r.json()
    peer = live.Peer("sim")
    try:
        peer.connect(j["url"], j["token"])
        print(f"in the room as {d.get('userDisplayName')} ({j['status']}); waiting for {j['otherName']}…")
        seen = set()
        end = time.monotonic() + a.seconds
        while time.monotonic() < end and not peer.disconnected.is_set():
            now = set(peer.remote())
            for ident in now - seen:
                print("joined   ", ident)
            for ident in seen - now:
                print("left     ", ident)
            seen = now
            time.sleep(1)
        print("room closed" if peer.disconnected.is_set() else "time's up, leaving")
    except KeyboardInterrupt:
        print("leaving")
    finally:
        peer.close()


def cmd_cleanup(_a):
    n = 0
    for u in fb_auth().list_users().iterate_all():
        if not (u.email or "").startswith("sim-") or not u.email.endswith("@example.com"):
            continue
        aids = []
        for s in db().collection("appointments").where("userId", "==", u.uid).stream():
            d = s.to_dict()
            for i in booking.held_ids(d):
                slot = ap.slot_ref(d["therapistId"], i).get()
                if slot.exists and slot.to_dict().get("appointmentId") == s.id:
                    slot.reference.update({"booked": False, "appointmentId": DELETE_FIELD})
            for pay in db().collection("payments").where("appointmentId", "==", s.id).stream():
                pay.reference.delete()
            nb = db().collection("notebooks").document(notebook_id(d["therapistId"], u.uid))
            db().recursive_delete(nb)
            s.reference.delete()
            aids.append(s.id)
            n += 1
        for s in db().collection("notifications").where("recipientId", "==", u.uid).stream():
            s.reference.delete()
        for s in db().collection("shares").where("userId", "==", u.uid).stream():
            s.reference.delete()
        for i in range(0, len(aids), 30):  # the therapist's notifications about these bookings
            for s in db().collection("notifications").where("payload.appointmentId", "in", aids[i:i + 30]).stream():
                s.reference.delete()
        db().recursive_delete(db().document(f"users/{u.uid}"))
        fb_auth().delete_user(u.uid)
        print("removed  ", u.email)
    print(f"{n} appointments removed")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("book")
    b.add_argument("--therapist", required=True)
    b.add_argument("--client", required=True)
    b.add_argument("--count", type=int, default=1)
    b.add_argument("--soonest", action="store_true", help="take the earliest slots, even on the same day")
    b.add_argument("--note", default="")
    b.add_argument("--in", dest="in_minutes", type=int, metavar="MIN",
                   help="add a time starting in MIN minutes and request it")
    sl = sub.add_parser("slot", help="add a free time for the Android app to book")
    sl.add_argument("--therapist", required=True)
    sl.add_argument("--in", dest="in_minutes", type=int, default=5, metavar="MIN",
                    help="minutes from now (default 5)")
    lst = sub.add_parser("list")
    lst.add_argument("--therapist", required=True)
    c = sub.add_parser("cancel")
    c.add_argument("--appointment", required=True)
    c.add_argument("--reason", default="Something came up.")
    for name in ("pay", "pick", "decline", "withdraw", "reschedule", "pass-time"):
        x = sub.add_parser(name)
        x.add_argument("--appointment", required=True)
        if name == "pick":
            x.add_argument("--n", type=int, default=1, help="which offered time (1 to 3)")
        if name == "pass-time":
            x.add_argument("--hours", type=float, required=True)
    h = sub.add_parser("history")
    h.add_argument("--therapist", required=True)
    h.add_argument("--client", required=True)
    h.add_argument("--count", type=int, default=4)
    h.add_argument("--broken", type=int, default=0, help="how many were late cancellations by the therapist")
    j = sub.add_parser("join")
    j.add_argument("--appointment", required=True)
    j.add_argument("--seconds", type=int, default=3600, help="leave after this long")
    jr = sub.add_parser("journal")
    jr.add_argument("--client", required=True)
    jr.add_argument("--title", default="")
    jr.add_argument("--text", required=True)
    jr.add_argument("--stressor", action="append", help="a topic the AI would find (repeatable)")
    jr.add_argument("--event", action="append", help="an event the AI would find (repeatable)")
    jr.add_argument("--share-with", metavar="THERAPIST_EMAIL")
    for name in ("share", "revoke"):
        x = sub.add_parser(name)
        x.add_argument("--client", required=True)
        x.add_argument("--therapist", required=True)
        g = x.add_mutually_exclusive_group(required=True)
        g.add_argument("--journal", metavar="JOURNAL_ID")
        g.add_argument("--trends", action="store_true")
        g.add_argument("--insight-cards", action="store_true")
    sub.add_parser("cleanup")
    a = p.parse_args()
    {"book": cmd_book, "slot": cmd_slot, "list": cmd_list, "cancel": cmd_cancel, "reschedule": cmd_reschedule,
     "pay": cmd_pay, "pick": cmd_pick, "decline": lambda x: _do(x, "decline-offer"),
     "withdraw": lambda x: _do(x, "withdraw"), "pass-time": cmd_pass_time,
     "history": cmd_history, "join": cmd_join, "journal": cmd_journal, "share": cmd_share,
     "revoke": lambda x: cmd_share(x, revoke=True), "cleanup": cmd_cleanup}[a.cmd](a)


if __name__ == "__main__":
    main()
