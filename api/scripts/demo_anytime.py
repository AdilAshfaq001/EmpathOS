"""Book one session between a test therapist and a test client that can be joined and ended
at any time, for showing the video call live. Run from api/ with the venv active:

  python -m scripts.demo_anytime therapist@example.com client@example.com

The booking goes through the same steps as in the app (request, accept, demo payment). Then
it gets `joinAnytime` (app/appointments.py anytime()): no 10-minute wait, no no-show, no
automatic end, and End works straight away. Only this booking; nothing in the API can set it.
Run it again for a new one after a session was ended.
"""
import sys

from app import appointments as ap
from app import booking
from app.firebase import db, fb_auth
from app.slots import slot_booked


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    tid, uid = (fb_auth().get_user_by_email(e).uid for e in sys.argv[1:])
    t = db().document(f"therapists/{tid}").get().to_dict()
    name = (db().document(f"users/{uid}").get().to_dict() or {}).get("displayName") or "Client"
    open_ = [s for s in db().collection("appointments").where("userId", "==", uid).stream()
             if s.get("therapistId") == tid and s.to_dict().get("joinAnytime") and s.get("status") in ap.ACTIVE]
    if open_:
        sys.exit(f"There is one already: {open_[0].id}, {ap.local_label(open_[0].get('start'))}, {open_[0].get('status')}")
    rows = db().collection("therapists").document(tid).collection("availability").where(
        "start", ">", ap.now() + booking.timedelta(hours=1)).order_by("start").stream()
    aid = None
    for s in rows:
        if slot_booked(s.to_dict()):
            continue
        try:
            aid = booking.request(uid, name, tid, t, s.id, "I'd like to talk about stress before my exams.")
            break
        except booking.Refused:
            continue
    if not aid:
        sys.exit("No free time in the therapist's calendar.")
    booking.accept(aid)
    booking.pay(aid, t["profile"]["sessionFee"])
    # Ready shows Join in the portal's lists too
    booking.ref(aid).update({"joinAnytime": True, "status": ap.READY, "readyAt": ap.now()})
    print("booked", aid, ap.local_label(booking.ref(aid).get().get("start")))


if __name__ == "__main__":
    main()
