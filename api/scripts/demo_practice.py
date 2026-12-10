"""Fill a test therapist's account with a busy demo practice, to see the portal as a
therapist who has worked for a while sees it. Run from api/ with the venv active:

  # profile, weekly hours, six months of sessions, notes, reviews, shared journals
  # and upcoming bookings (run it again to start over with fresh requests)
  python -m scripts.demo_practice add you@example.com --name Adil --gender male

  # take the demo clients and everything about them away again (the profile stays)
  python -m scripts.demo_practice remove you@example.com

It never touches the therapist's real bookings. Every demo client is an account
demo-<name>-<therapist>@example.com without a password; their users document says
`demoPractice: <therapist id>`, and that is all `remove` goes by. Use it on test accounts only.
"""
from __future__ import annotations

import argparse
import random
import re
import sys
from datetime import datetime, timedelta

from app import appointments as ap
from app import booking, crypto, payments, reliability, slots
from app import booking_rules as rules
from app import notebooks as nb
from app.firebase import DELETE_FIELD, SERVER_TIMESTAMP, db, fb_auth
from app.slots import TZ, slot_booked

FEE, MINUTES = 3500, 50
HOUR, DAY = timedelta(hours=1), timedelta(days=1)

PROFILE = {
    "title": "Consultant psychiatrist",
    "yearsExperience": 9,
    "about": "I work with adults and university students who are dealing with anxiety, low mood, poor sleep and "
             "burnout. In our first session we go through what has been happening and what you would like to change. "
             "After that we agree on small steps you can try between sessions and review them together. I can also "
             "talk you through medication and whether it makes sense for you. You set the pace.",
    "specialties": ["Anxiety", "Depression", "Sleep", "Burnout", "Panic attacks", "Grief"],
    "languages": ["Urdu", "English", "Punjabi"],
    "sessionFee": FEE,
    "city": "Lahore",
}
_FULL = [{"start": "10:00", "end": "14:00"}, {"start": "16:00", "end": "20:00"}]
SCHEDULE = {
    "sessionMinutes": MINUTES, "bufferMinutes": 10, "timeOff": [],
    "weekly": {"mon": _FULL, "tue": _FULL, "wed": _FULL, "thu": _FULL,
               "fri": [{"start": "15:00", "end": "20:00"}], "sat": [{"start": "11:00", "end": "15:00"}], "sun": []},
}

# name, first session (days ago), days between, hour, how many at most, tags, summary, what they brought
CLIENTS = [
    ("Hira N.", 167, 14, 10, 99, ["anxiety", "work"],
     "Product designer, 29. Generalised anxiety, worse around deadlines. Responds well to worry time and breathing. "
     "Aim: speak up in reviews without rehearsing the night before.",
     ["Worry is there most of the day, mainly about work. Checks messages until late.",
      "Tried worry time four evenings out of seven. Says it felt odd at first, then useful.",
      "Presented to the team on Tuesday. Heart racing for the first minutes, then it settled.",
      "A colleague's comment stayed in mind for two days. Noticed the thought and wrote it down.",
      "Two weeks without late-night message checking. More patient at home."]),
    ("Usman K.", 160, 14, 17, 99, ["low mood", "medication"],
     "Accountant, 41. Second episode of low mood. On sertraline 50 mg since the third session, tolerated well. "
     "Brother is a strong support. Review dose every third session.",
     ["Low energy most mornings. Stopped going to Friday cricket.",
      "Sleeping six hours. Appetite better. Mild nausea in the first week of tablets, gone now.",
      "Went back to cricket once. Enjoyed it more than expected.",
      "Busy month at work, skipped two doses. No withdrawal symptoms.",
      "Mood steady. Planning a trip to Hunza with his brother."]),
    ("Mehwish A.", 138, 7, 12, 10, ["grief"],
     "Teacher, 36. Came after her father's death. Completed the work we planned and finished after ten sessions. "
     "Knows she can come back any time.",
     ["Cries most evenings. Avoids her father's room.",
      "Went through photographs with her mother for the first time.",
      "Less guilt about the last days in hospital. Read me a letter she wrote to him.",
      "Back to teaching full days. Sad, but the sadness comes and goes."]),
    ("Daniyal R.", 120, 14, 18, 99, ["panic attacks"],
     "Software engineer, 27. Panic attacks since spring, mostly while driving. Medical checks clear. "
     "Working through a ladder of drives, from his own street to the motorway.",
     ["Three attacks this week, one on the canal road. Afraid of the next one.",
      "Drove around the block every day. Fear peaked at 7 of 10 and came down to 3.",
      "One attack in the office. Stayed at the desk and it passed in ten minutes.",
      "Drove to Model Town alone. Proud of it.",
      "No attacks for two weeks. Next step is the ring road."]),
    ("Zainab S.", 97, 7, 16, 99, ["exams", "sleep"],
     "Final-year medical student, 23. Exam stress and poor sleep. Sleep diary running. "
     "Do not schedule on Tuesdays, she has ward rounds.",
     ["Sleeping four to five hours. Studies in bed until 2 am.",
      "Moved the books out of the bedroom. Fell asleep faster on five nights.",
      "Mock exam went better than she feared. Still compares herself with her room-mates.",
      "Called her mother after a bad day instead of staying alone.",
      "Seven hours on most nights. Started to take Fridays off."]),
    ("Hamza T.", 81, 14, 11, 99, ["burnout"],
     "Runs a small business, 38. Burnout with irritability at home. Has agreed to hand over the evening orders. "
     "Wife may join one session.",
     ["Works twelve hours, seven days. Snaps at the children and regrets it.",
      "Handed the evening orders to his cousin for one week. Nothing went wrong.",
      "Had dinner at home four times. Felt restless for the first two.",
      "Took a full Sunday off. Phone stayed in the drawer."]),
    ("Iqra B.", 62, 7, 13, 99, ["social anxiety"],
     "University student, 20. Avoids speaking in class and eating in the canteen. Small experiments each week. "
     "Prefers concrete tasks over talking about feelings.",
     ["Skipped two seminars because of group work.",
      "Asked one question in class. Nobody laughed, which surprised her.",
      "Ate in the canteen with a friend, twice.",
      "Gave a five-minute talk. Voice shook at first, and she finished it."]),
    ("Fahad M.", 45, 14, 19, 99, ["sleep", "shift work"],
     "Nurse, 33, rotating night shifts. Trouble falling asleep after nights. No sign of a sleep disorder.",
     ["After night shifts he lies awake until noon.",
      "Dark curtains and no phone after the shift. Slept five hours in one go."]),
    ("Noor F.", 25, 7, 17, 99, ["new mother", "low mood"],
     "First child is five months old. Low mood since the second month. No thoughts of harm, asked each session. "
     "Her sister helps on weekends.",
     ["Feels flat and tired. Worries that she isn't a good mother.",
      "Slept six hours while her sister had the baby. Laughed in session today.",
      "Went for a walk with the pram on three days."]),
    ("Saad J.", 9, 14, 12, 1, ["first sessions"],
     "", ["First session. Stress after moving from Multan for work, misses his family."]),
]
NEW = ["Ayla W.", "Rayyan H.", "Maham I."]  # have only sent a request

SEEN = ["Good eye contact, speech at a normal pace.", "Tired at the start, more open as we went on.",
        "Calm. Reflects well on the past week.", "Restless hands when talking about work, settled later.",
        "Warm and engaged. Laughed twice."]
THINK = ["Steady progress.", "Avoidance is still the main thing that keeps it going.",
         "Improvement over the last sessions, worth protecting.", "No risk to self or others reported today.",
         "The link between sleep and mood is clear to both of us now."]
PLAN = ["Keep the diary, bring it next time.", "Same step again this week, then one harder.",
        "Plan one pleasant thing for the weekend.", "Continue as agreed, review in two sessions.",
        "Breathing exercise twice a day, not only when anxious."]
FOLLOW = ["Ask about the sleep diary", "Review the list of small steps", "Check how the family talk went",
          "Go over the breathing exercise again", "Ask about medication side effects"]

# (client, session) -> what happened instead of an ordinary session
SPECIAL = {
    ("Hira N.", 5): "client_early", ("Usman K.", 4): "client_late", ("Mehwish A.", 3): "therapist_old",
    ("Daniyal R.", 3): "missed", ("Zainab S.", 5): "client_early", ("Zainab S.", 9): "moved",
    ("Hamza T.", 3): "therapist", ("Iqra B.", 4): "client_late", ("Iqra B.", 7): "agreed",
    ("Hira N.", 9): "moved", ("Fahad M.", 2): "walked_out", ("Usman K.", 8): "missed",
}
REVIEWS = [  # client, session, stars, words
    ("Hira N.", 3, 5, "Listens first and doesn't rush. I left with two things to try."),
    ("Usman K.", 2, 4, "Explained the medication clearly and answered all my questions."),
    ("Mehwish A.", 5, 5, "Kind and patient at a very hard time."),
    ("Mehwish A.", 10, 5, ""),
    ("Daniyal R.", 4, 5, "Practical steps that actually helped with my panic attacks."),
    ("Zainab S.", 2, 4, ""),
    ("Zainab S.", 7, 5, "My sleep is so much better. Very easy to talk to."),
    ("Hamza T.", 2, 3, "Good advice, but the first session felt a bit short."),
    ("Hamza T.", 5, 5, ""),
    ("Iqra B.", 3, 5, "Never made me feel judged."),
    ("Iqra B.", 8, 4, "Clear tasks each week, which suits me."),
    ("Noor F.", 2, 5, "I felt understood from the first minute."),
    ("Usman K.", 9, 5, ""),
]
JOURNALS = [  # client, days ago, title, text, topics
    ("Zainab S.", 3, "After the mock exam", "It went better than I expected. I still compared my answers with everyone "
     "afterwards, which I know doesn't help. Slept six hours.", (["Exams", "Sleep"], ["Mock exam"])),
    ("Zainab S.", 11, "A bad ward round", "I froze when the professor asked me a question. Called Ammi in the evening "
     "and felt lighter.", (["Ward rounds"], ["Call with mother"])),
    ("Hira N.", 5, "Design review", "I spoke first today. My hands were cold but nobody noticed. Wrote the worry down "
     "and left it for seven o'clock.", (["Work"], ["Design review"])),
    ("Noor F.", 2, "Walk to the park", "Three walks this week. The baby slept the whole way and I had a coffee by "
     "myself.", (["Tiredness"], ["Walk in the park"])),
]


def die(msg):
    sys.exit(f"error: {msg}")


def therapist(email: str) -> str:
    try:
        u = fb_auth().get_user_by_email(email)
    except fb_auth().UserNotFoundError:
        die(f"no account for {email}")
    if (u.custom_claims or {}).get("role") != "therapist":
        die(f"{email} is not a therapist")
    return u.uid


def tref(tid: str):
    return db().collection("therapists").document(tid)


def local(day: datetime, hour: int) -> datetime:
    return day.astimezone(TZ).replace(hour=hour, minute=0, second=0, microsecond=0)


# ---------------------------------------------------------------- take it away
def remove(tid: str) -> int:
    n = 0
    for u in list(db().collection("users").where("demoPractice", "==", tid).stream()):
        aids = []
        for s in db().collection("appointments").where("userId", "==", u.id).stream():
            d = s.to_dict()
            for i in booking.held_ids(d):
                sl = ap.slot_ref(d["therapistId"], i).get()
                if sl.exists and sl.to_dict().get("appointmentId") == s.id:
                    sl.reference.update({"booked": False, "appointmentId": DELETE_FIELD})
            for kind in ("advance", "refund", "payout"):
                db().document(f"payments/{s.id}-{kind}").delete()
            s.reference.delete()
            aids.append(s.id)
        db().recursive_delete(nb.nb_ref(nb.notebook_id(tid, u.id)))
        for s in db().collection("notifications").where("recipientId", "==", u.id).stream():
            s.reference.delete()
        for s in db().collection("shares").where("userId", "==", u.id).stream():
            s.reference.delete()
        for i in range(0, len(aids), 30):
            for s in db().collection("notifications").where("payload.appointmentId", "in", aids[i:i + 30]).stream():
                s.reference.delete()
        db().recursive_delete(u.reference)
        try:
            fb_auth().delete_user(u.id)
        except fb_auth().UserNotFoundError:
            pass
        n += len(aids)
    for s in tref(tid).collection("reviews").where("demo", "==", True).stream():
        s.reference.delete()
    count_reviews(tid)
    return n


def count_reviews(tid: str) -> dict:
    stars = [0] * 5
    for s in tref(tid).collection("reviews").stream():
        stars[s.get("stars") - 1] += 1
    n = sum(stars)
    avg = round(sum((i + 1) * x for i, x in enumerate(stars)) / n, 1) if n else None
    r = {"stars": stars, "count": n, "average": avg}
    tref(tid).update({"reviews": r, "rating": avg})
    return r


# ---------------------------------------------------------------- put it there
def client(tid: str, name: str, since: datetime) -> str:
    slug = re.sub(r"[^a-z]+", "-", name.lower()).strip("-")
    u = fb_auth().create_user(email=f"demo-{slug}-{tid[:6].lower()}@example.com", display_name=name)
    fb_auth().set_custom_user_claims(u.uid, {"role": "user"})
    db().document(f"users/{u.uid}").set({"displayName": name, "role": "user", "createdAt": since, "demoPractice": tid})
    db().document(f"users/{u.uid}/consents/bookingRules").set(
        {"type": "bookingRules", "granted": True, "grantedAt": since, "revokedAt": None, "noticeVersion": rules.VERSION})
    return u.uid


class Writes:
    """What payments.settle() needs from a transaction, sent in batches."""

    def __init__(self):
        self.batch, self.n = db().batch(), 0

    def set(self, ref, data):
        self.batch.set(ref, data)
        self.n += 1
        if self.n % 400 == 0:
            self.batch.commit()
            self.batch = db().batch()

    def done(self):
        self.batch.commit()


def past_session(w: Writes, base: dict, start: datetime, what: str) -> tuple[str, dict]:
    """One finished booking with the same fields the backend would have left."""
    ref = db().collection("appointments").document()
    end, paid = start + timedelta(minutes=MINUTES), start - 4 * DAY
    a = {**base, "slotId": start.astimezone(TZ).strftime("%Y%m%d-%H%M"), "start": start, "end": end, "fee": FEE,
         "note": "", "createdAt": paid - 9 * HOUR, "acceptedAt": paid - 5 * HOUR, "confirmedAt": paid,
         "replyBy": paid + 15 * HOUR, "payBy": paid + 7 * HOUR, "graceUntil": None, **booking.CLEARED,
         "userRescheduled": False, "therapistRescheduled": False, "broken": [], "rating": None, "roomName": None,
         "userJoinedAt": None, "therapistJoinedAt": None, "endedAt": None, "endedBy": None, "demo": True}
    if what in ("declined", "unpaid", "withdrawn"):
        by = {"declined": "therapist", "unpaid": "system", "withdrawn": "user"}[what]
        a.update({"status": ap.REJECTED if what == "declined" else ap.CANCELLED, "closedReason": what,
                  "cancelledBy": by, "cancelledAt": paid, "confirmedAt": None,
                  "rejectMessage": "I'm fully booked in the evenings this month." if what == "declined" else ""})
        if what != "unpaid":
            a["acceptedAt"] = a["payBy"] = None
        w.set(ref, {**a, "updatedAt": a["cancelledAt"]})
        return ref.id, a
    a.update(payments.take_advance(w, ref.id, a, paid))

    def closed(by, at, percent, **more):
        a.update({"status": ap.CANCELLED, "closedReason": "cancelled", "cancelledBy": by, "cancelledAt": at,
                  **payments.settle(w, ref.id, a, percent, at), **more})

    if what == "client_early":
        closed("user", start - 2 * DAY, 100)
    elif what == "client_late":
        closed("user", start - 9 * HOUR, 50)
    elif what in ("therapist", "therapist_old"):
        at = start - 2 * DAY
        closed("therapist", at, 100, cancelReason="I have to travel for a family matter. I'm sorry for the short notice.",
               broken=[reliability.broken_item("cancelled", rules.cancel_weight(at, start), at, at, start)])
    elif what == "missed":
        at = start + 15 * timedelta(minutes=1)
        a.update({"status": ap.NO_SHOW, "noShowBy": "user", "therapistJoinedAt": start, "endedAt": at,
                  "endedBy": "system", **payments.settle(w, ref.id, a, 0, at)})
    else:
        early = {"agreed": 15, "walked_out": 20, "client_left": 10}.get(what, 0)
        ended = end - timedelta(minutes=early)
        a.update({"status": ap.COMPLETED, "readyAt": start - 10 * timedelta(minutes=1), "startedAt": start,
                  "userJoinedAt": start, "therapistJoinedAt": start, "endedAt": ended, "endedBy": "therapist",
                  "roomName": f"appt-{ref.id}", "presence": {"user": False, "therapist": False}})
        if what == "moved":
            a.update({"previousStart": start - DAY, "movedBy": "user", "movedAt": start - 3 * DAY,
                      "userRescheduled": True})
        if what == "walked_out":  # the therapist left early, the client stayed: settled at the planned end
            e = rules.early_end(start, end, ended)
            a.update({"endedBy": "system", "therapistLeftAt": ended,
                      "earlyEnd": {**e, "state": what, "at": ended, "refund": rules.split(FEE, e["percent"])[0]},
                      **payments.settle(w, ref.id, a, e["percent"], end),
                      "broken": [reliability.broken_item("ended_early", e["weight"], end, ended, start)]})
        elif early:  # the client said yes in the call, or had left: paid in full
            a.update({"earlyEnd": {"minutes": early, "state": what, "at": ended}, **payments.settle(w, ref.id, a, 0, ended)})
            if what == "agreed":
                a["endRequest"] = {"state": "agreed", "at": ended - timedelta(seconds=20), "until": ended + timedelta(seconds=40),
                                   "answeredAt": ended}
        else:
            a.update(payments.settle(w, ref.id, a, 0, ended))
    w.set(ref, {**a, "updatedAt": a.get("settledAt") or a["endedAt"]})
    return ref.id, a


def note_html(brought: str, rnd: random.Random) -> str:
    parts = [("Subjective", brought), ("Objective", rnd.choice(SEEN)), ("Assessment", rnd.choice(THINK)),
             ("Plan", rnd.choice(PLAN))]
    return "".join(f"<h3>{h}</h3><p>{t}</p>" for h, t in parts)


def notebook(w: Writes, tid: str, uid: str, spec: tuple, sessions: list[tuple[str, dict]], at: datetime,
             rnd: random.Random) -> None:
    """The notes a therapist would have: most pages finalized, the latest still a draft."""
    name, *_, tags, summary, brought = spec
    nid, last = nb.notebook_id(tid, uid), sessions[-1][1]["endedAt"]
    w.set(nb.nb_ref(nid), {
        "therapistId": tid, "clientId": uid, "clientDisplayName": name, "tags": tags, "keyVersion": crypto.KEY_VERSION,
        "pinnedSummaryEnc": nb.seal(tid, summary, nb.ctx_pinned(nid)), "pinnedUpdatedAt": last if summary else None,
        "createdAt": sessions[0][1]["confirmedAt"], "lastOpenedAt": last, "lastEditedAt": last})
    for n, (aid, a) in enumerate(sessions, 1):
        # early sessions open with the first lines, later ones with the last
        i = min((n - 1) * len(brought) // max(len(sessions), len(brought)), len(brought) - 1)
        done = n < len(sessions) or a["endedAt"] < at - 4 * DAY
        w.set(nb.page_ref(nid, aid), {
            "type": "session", "appointmentId": aid, "sessionStart": a["start"], "sessionNumber": n,
            "title": nb.session_title(n, a["start"]), "template": "SOAP", "tags": tags[:1] if n % 3 else tags,
            "contentEnc": nb.seal(tid, note_html(brought[i], rnd), nb.ctx_page(nid, aid)),
            "keyVersion": crypto.KEY_VERSION, "status": "finalized" if done else "draft", "edited": True, "rev": 3,
            "createdAt": a["confirmedAt"], "updatedAt": a["endedAt"],
            **({"finalizedAt": a["endedAt"] + HOUR} if done else {})})
    for k, (aid, a) in enumerate(sessions[-4:]):
        ref, nxt = nb.nb_ref(nid).collection("followUps").document(), sessions[-4:][k + 1:k + 2]
        w.set(ref, {"textEnc": nb.seal(tid, FOLLOW[(k + len(name)) % len(FOLLOW)], nb.ctx_followup(nid, ref.id)),
                    "done": bool(nxt), "sourcePageId": aid, "donePageId": nxt[0][0] if nxt else None,
                    "createdAt": a["endedAt"], "doneAt": nxt[0][1]["endedAt"] if nxt else None})


def free_from(tid: str, frm: datetime, hour: int) -> str | None:
    """The first free time from `frm` on at this hour, or the closest to it that day."""
    rows = [s for s in tref(tid).collection("availability").where("start", ">=", frm).order_by("start").stream()
            if not slot_booked(s.to_dict())]
    if not rows:
        return None
    day = [s for s in rows if s.id[:8] == rows[0].id[:8]]
    return min(day, key=lambda s: abs(s.get("start").astimezone(TZ).hour - hour)).id


def add(tid: str, name: str | None, gender: str) -> None:
    at, rnd = ap.now(), random.Random(7)
    t = tref(tid).get().to_dict()
    if t.get("verificationStatus") != "Verified" or not t.get("published"):
        die("the therapist must be Verified and have a published profile")
    if (t.get("bookingRules") or {}).get("version") != rules.VERSION:
        die("the therapist must agree to the booking rules first")
    remove(tid)

    # ---- profile and hours
    name = name or t["profile"]["fullName"]
    prof = {**PROFILE, "fullName": name, "gender": gender}
    if t.get("profession") != "psychiatrist":  # psychologists don't prescribe
        prof.update(title="Clinical psychologist", about=re.sub(r"I can also talk .*? for you\. ", "", prof["about"]))
    tref(tid).update({**{f"profile.{k}": v for k, v in prof.items()}, "schedule": SCHEDULE, "hasSchedule": True,
                      "updatedAt": SERVER_TIMESTAMP})
    fb_auth().update_user(tid, display_name=name)
    for s in db().collection("appointments").where("therapistId", "==", tid).stream():
        s.reference.update({"therapistName": name})
    print("hours    ", slots.sync(tid, SCHEDULE))
    t = tref(tid).get().to_dict()

    # ---- the past six months
    w, taken, uids, held = Writes(), set(), {}, {}
    for s in db().collection("appointments").where("therapistId", "==", tid).stream():
        taken.add(s.get("start"))
    counts: dict[str, int] = {}
    for spec in CLIENTS:
        cname, first, every, hour, most, *_ = spec
        uid = uids[cname] = client(tid, cname, at - (first + 6) * DAY)
        base = {"userId": uid, "userDisplayName": cname, "therapistId": tid, "therapistName": name}
        done, kept = [], {}
        for n in range(1, most + 1):
            start = local(at - (first - (n - 1) * every) * DAY, hour)
            while start.weekday() == 6 or start in taken:
                start += HOUR if start.weekday() != 6 else DAY
            if start + timedelta(minutes=MINUTES) > at - 5 * HOUR:
                break
            taken.add(start)
            what = SPECIAL.get((cname, n), "done")
            aid, a = past_session(w, base, start, what)
            counts[what] = counts.get(what, 0) + 1
            if a["status"] == ap.COMPLETED:
                done.append((aid, a))
                kept[n] = (aid, a)
        held[cname] = kept
        for n, (aid, a) in enumerate(done, 1):
            w.set(db().document(f"appointments/{aid}"), {**a, "sessionNumber": n, "updatedAt": a["endedAt"],
                                                         "notebookId": nb.notebook_id(tid, uid)})
        notebook(w, tid, uid, spec, done, at, rnd)
    # one that ended early today, after the client had left the call
    base = {"userId": uids["Saad J."], "userDisplayName": "Saad J.", "therapistId": tid, "therapistName": name}
    start = (at - 4 * HOUR).astimezone(TZ).replace(minute=0, second=0, microsecond=0)
    aid, a = past_session(w, base, start, "client_left")
    nid = nb.notebook_id(tid, uids["Saad J."])
    w.done()
    _, n = nb.ensure_session_page(aid, a)
    db().document(f"appointments/{aid}").update({"notebookId": nid, "sessionNumber": n})

    # ---- requests that never became sessions
    w = Writes()
    for cname in NEW:
        uids[cname] = client(tid, cname, at - 40 * DAY)
    for cname, ago, what in (("Maham I.", 33, "declined"), ("Rayyan H.", 19, "unpaid"), ("Fahad M.", 26, "withdrawn")):
        past_session(w, {**base, "userId": uids[cname], "userDisplayName": cname}, local(at - ago * DAY, 19), what)

    # ---- reviews and shared journals
    for cname, n, stars, text in REVIEWS:
        if n not in held[cname]:
            continue
        aid, a = held[cname][n]
        db().document(f"appointments/{aid}").update({"rating": stars, "ratedAt": a["endedAt"] + 2 * HOUR})
        w.set(tref(tid).collection("reviews").document(),
              {"stars": stars, "text": text, "month": a["endedAt"].astimezone(TZ).strftime("%Y-%m"), "demo": True})
    for k, (cname, ago, title, text, (stress, events)) in enumerate(JOURNALS):
        uid, jid, when = uids[cname], f"demo{k}", local(at - ago * DAY, 21)
        w.set(db().document(f"users/{uid}/journals/{jid}"), {
            "title": title, "text": text, "body": None, "source": "text", "clientId": jid, "createdAt": when,
            "editedAt": None, "version": 1, "analysisStatus": "done", "bookmarked": False, "photos": [],
            "topics": {"stressors": stress, "events": events, "version": 1, "at": when}})
        w.set(db().document(f"shares/{uid}_{tid}_journal_{jid}"),
              {"userId": uid, "therapistId": tid, "itemType": "journal", "itemRef": jid, "sharedAt": when + HOUR,
               "revokedAt": None})
    w.done()
    print("past     ", counts)
    r = count_reviews(tid)
    print("reviews  ", r)

    # ---- upcoming, through the same code the app and portal use
    def ask(cname, days, hour, note="") -> str:
        sid = free_from(tid, max(local(at + days * DAY, 0), at + 4 * HOUR), hour)
        return booking.request(uids[cname], cname, tid, t, sid, note)

    def book(cname, days, hour) -> str:
        aid = ask(cname, days, hour)
        booking.accept(aid)
        booking.pay(aid, FEE)
        return aid

    for cname, days, hour in (("Zainab S.", 0, 16), ("Iqra B.", 0, 18), ("Noor F.", 1, 17), ("Hira N.", 2, 16),
                              ("Usman K.", 5, 17), ("Hamza T.", 6, 11)):
        book(cname, days, hour)
    aid = book("Daniyal R.", 2, 18)
    booking.ask_move(aid, free_from(tid, local(at + 5 * DAY, 0), 18))  # waits for the therapist
    booking.accept(ask("Saad J.", 7, 12))  # waits for the payment
    ask("Ayla W.", 2, 17, "I have trouble sleeping since I changed jobs. First time talking to anyone about it.")
    ask("Rayyan H.", 3, 11, "Anxiety before exams.")
    ask("Fahad M.", 6, 19)
    aid = ask("Maham I.", 1, 12, "Afternoons are best for me.")
    booking.offer(aid, [free_from(tid, local(at + 8 * DAY, 0), 17), free_from(tid, local(at + 9 * DAY, 0), 12)],
                  "That day is full. Would one of these work?")

    m = reliability.refresh(tid, ap.now())
    print(f"score     {m['score']} ({m['sessions']} sessions, {m['broken']:g} broken)")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("what", choices=["add", "remove"])
    p.add_argument("email", help="the test therapist's email")
    p.add_argument("--name", help="change the therapist's name")
    p.add_argument("--gender", choices=["female", "male", "unspecified"], default="unspecified")
    a = p.parse_args()
    tid = therapist(a.email)
    if a.what == "remove":
        print(remove(tid), "demo bookings removed")
        reliability.refresh(tid, ap.now())
    else:
        add(tid, a.name, a.gender)


if __name__ == "__main__":
    main()
