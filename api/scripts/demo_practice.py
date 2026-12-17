"""Fill a test therapist's account with a busy demo practice, to see the portal as a
therapist who has worked for a while sees it. Run from api/ with the venv active:

  # profile, weekly hours, fourteen months of sessions, notes, reviews, shared journals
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
    ("Sana L.", 431, 14, 15, 18, ["relationship", "stress"],
     "Banker, 34. Came with constant arguments at home and tension headaches. Learned to raise one thing at a time. "
     "Finished after eight months, husband joined two sessions.",
     ["Arguing most evenings, then not speaking for days. Headaches three times a week.",
      "Wrote down what she wants to say before saying it. Two calm talks this week.",
      "Husband joined today. Both agreed on one evening a week without phones.",
      "One argument in the last month. It ended the same night.",
      "Headaches rare now. Feels heard at home more often than not."]),
    ("Bilal Q.", 396, 14, 18, 16, ["health anxiety"],
     "Sales manager, 45. Worried about his heart after a colleague's death. Cardiology clear, twice. "
     "Stopped checking his pulse. Finished, with a check-in if it returns.",
     ["Checks his pulse many times a day. Two emergency visits in a month, both clear.",
      "Checked his pulse five times a day instead of twenty.",
      "Climbed the stairs at work without stopping to check.",
      "Read a news story about heart disease and went on with his day."]),
    ("Rabia D.", 342, 7, 13, 18, ["separation", "low mood"],
     "Lecturer, 39. Separated after eleven years. Two school-age children. Finished well and went back to her research.",
     ["Sleeps badly, cries when the children are away. Feels she has failed.",
      "Told her two closest friends. Both stayed on the phone for hours.",
      "First weekend alone with a plan: a film, lunch with her sister.",
      "Applied for the conference she had dropped last year.",
      "Talks about next year now, not only last year."]),
    ("Kamran Y.", 298, 14, 10, 99, ["retirement", "grief"],
     "Retired engineer, 63. Lost his wife three years ago and his routine last year. Does well with fixed plans in the "
     "week. Son in Canada calls on Sundays.",
     ["The days feel long and empty since he retired. Eats alone.",
      "Walks every morning now. Talked about his wife for most of the hour.",
      "Started to help at the neighbourhood school on Tuesdays.",
      "Had two old colleagues over for tea.",
      "Looks forward to Tuesdays. Plans to grow vegetables this winter."]),
    ("Aleena G.", 251, 7, 17, 13, ["exams", "perfectionism"],
     "A-level student, 18. Very high standards, stopped eating properly before exams. Parents supportive. "
     "Finished after her results.",
     ["Studies ten hours a day and skips meals. Says anything below first place is failure.",
      "Three meals a day for a week. Handed in an essay without rewriting it.",
      "Took a break every two hours. Marks stayed the same.",
      "Results are in. Pleased, and surprised that she didn't cry."]),
    ("Tariq J.", 214, 14, 19, 99, ["anger", "family"],
     "Contractor, 42. Came because of his temper at home. Uses a twelve-minute walk before he answers. "
     "Father had the same pattern.",
     ["Shouts most days and regrets it at night. No violence at home, asked directly.",
      "Left the room twice instead of shouting. Came back calmer both times.",
      "Talked about his own father for the first time.",
      "His son asked him to play football. That has not happened in a year.",
      "One loud evening in six weeks. Said sorry the same night."]),
    ("Hira N.", 265, 14, 10, 99, ["anxiety", "work"],
     "Product designer, 29. Generalised anxiety, worse around deadlines. Responds well to worry time and breathing. "
     "Aim: speak up in reviews without rehearsing the night before.",
     ["Worry is there most of the day, mainly about work. Checks messages until late.",
      "Tried worry time four evenings out of seven. Says it felt odd at first, then useful.",
      "Presented to the team on Tuesday. Heart racing for the first minutes, then it settled.",
      "A colleague's comment stayed in mind for two days. Noticed the thought and wrote it down.",
      "Two weeks without late-night message checking. More patient at home."]),
    ("Usman K.", 236, 14, 17, 99, ["low mood", "medication"],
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

# what a later session adds when the same theme goes on
EXTRA = [
    "Slept better than last time, five good nights out of seven.", "A harder week. One bad day, the rest was manageable.",
    "Did the homework on most days and brought the notes.", "Forgot the diary. Went through the week from memory instead.",
    "Family visit at the weekend, tiring but good.", "Less tense at work. Took a proper lunch break on three days.",
    "Noticed the early signs sooner this time and used the breathing exercise.",
    "Missed the evening walks because of the weather. Wants to start again.",
    "A disagreement at home, talked about on the same day.", "Asked good questions about why the exercises work.",
    "Energy is better in the mornings. Evenings are still slow.", "Saw friends twice, which is new.",
    "Brought up an old worry. We agreed to look at it step by step.", "A quiet two weeks. Used the time to go over what helps.",
]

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
    ("Hira N.", 9): "moved",
    ("Usman K.", 8): "missed", ("Sana L.", 6): "client_early", ("Rabia D.", 9): "moved", ("Bilal Q.", 11): "missed",
    ("Kamran Y.", 12): "moved", ("Tariq J.", 7): "client_late", ("Aleena G.", 8): "client_early",
    ("Kamran Y.", 17): "agreed",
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
    ("Usman K.", 14, 5, "Eight months in and I feel like myself again."),
    ("Hira N.", 12, 5, "Remembers everything, even small things from months ago."),
    ("Sana L.", 4, 5, "We argue less, and we know how to stop. Thank you."),
    ("Sana L.", 17, 5, "Worth every session."),
    ("Bilal Q.", 5, 4, "Took my worry seriously and didn't just tell me to relax."),
    ("Bilal Q.", 15, 5, ""),
    ("Rabia D.", 3, 5, "Gentle and honest. I never felt rushed."),
    ("Rabia D.", 12, 5, ""),
    ("Rabia D.", 18, 5, "Helped me through the worst year of my life."),
    ("Kamran Y.", 6, 5, "Speaks plainly and with respect. Very good with older people."),
    ("Kamran Y.", 15, 4, ""),
    ("Aleena G.", 5, 5, "He explained things to my parents too, which helped a lot."),
    ("Aleena G.", 13, 5, ""),
    ("Tariq J.", 5, 4, "Direct, no judgement. Evening times are useful."),
    ("Tariq J.", 12, 5, "My family has noticed the difference."),
    ("Daniyal R.", 8, 5, ""),
]
JOURNALS = [  # client, days ago, title, text, topics (stressors, events)
    ("Zainab S.", 3, "After the mock exam", "It went better than I expected. I still compared my answers with everyone "
     "afterwards, which I know doesn't help. Slept six hours.", (["Exams", "Sleep"], ["Mock exam"])),
    ("Zainab S.", 11, "A bad ward round", "I froze when the professor asked me a question. Called Ammi in the evening "
     "and felt lighter.", (["Ward rounds"], ["Call with mother"])),
    ("Zainab S.", 24, "Books out of the bedroom", "Day five of no books in bed. The first night felt wrong, like I was "
     "being lazy. Last night I was asleep before midnight and I didn't dream about the pharmacology list.",
     (["Sleep", "Exams"], ["New bedtime routine"])),
    ("Zainab S.", 46, "Everyone else is ahead", "Maryam has finished the whole surgery syllabus. I have done half. I sat "
     "in the library for three hours and read the same page.\n\nWriting it down, I notice I only compare myself with the "
     "one person who is ahead.", (["Exams", "Comparing with others"], ["Library day"])),
    ("Zainab S.", 70, "First Friday off", "No studying today. Went for chai with Amna and we talked about everything "
     "except medicine. I felt guilty until about four o'clock, and after that I forgot to.",
     (["Exams"], ["Day off", "Chai with Amna"])),
    ("Hira N.", 5, "Design review", "I spoke first today. My hands were cold but nobody noticed. Wrote the worry down "
     "and left it for seven o'clock.", (["Work"], ["Design review"])),
    ("Hira N.", 19, "Phone in the kitchen", "Left the phone in the kitchen at ten. Checked it once. There were two "
     "messages and neither was about me. I think I expected a disaster.", (["Late messages"], ["Phone-free evening"])),
    ("Hira N.", 37, "That comment again", "Bilal said the layout was \"a bit safe\" and I have been turning it over since "
     "Tuesday. I wrote two columns like we practised: what he said, and what I added myself. The second one was much "
     "longer.", (["Feedback at work"], ["Team meeting"])),
    ("Hira N.", 88, "Weekend in Murree", "Two days with my cousins. I didn't open my laptop. It rained and we played cards "
     "the whole evening. I slept nine hours.", ([], ["Trip to Murree", "Time with cousins"])),
    ("Hira N.", 140, "Deadline week", "Four nights in a row awake at three, going through the slides in my head. I know "
     "them. I still go through them.", (["Deadlines", "Sleep"], ["Presentation week"])),
    ("Noor F.", 2, "Walk to the park", "Three walks this week. The baby slept the whole way and I had a coffee by "
     "myself.", (["Tiredness"], ["Walk in the park"])),
    ("Noor F.", 9, "Six hours", "Sadia took the baby for the night and I slept six hours. I woke up and for a second I "
     "felt like myself. Then I missed him, which surprised me.", (["Tiredness"], ["Night at sister's"])),
    ("Noor F.", 16, "Everyone says enjoy it", "People keep telling me to enjoy this time. I smile and say yes. Today I "
     "told Sadia it is hard and she didn't look shocked at all.", (["Expectations of others"], ["Talk with sister"])),
    ("Daniyal R.", 4, "Ring road, first time", "Got on at Thokar and off at the next exit. Seven minutes. My heart was "
     "going but I kept my hands loose like we practised. I sat in the car afterwards and laughed.",
     (["Driving"], ["Drive on the ring road"])),
    ("Daniyal R.", 22, "Ten minutes at my desk", "It started at 11:40 in the office. I didn't go to the washroom this "
     "time. I counted, I looked at the plant, and by 11:50 I was answering emails.", (["Work"], ["Hard moment at work"])),
    ("Daniyal R.", 53, "Model Town and back", "Drove to Khala's house alone. She had no idea it was a big deal and gave me "
     "biryani to take home. Best biryani of my life.", (["Driving"], ["Visit to aunt"])),
    ("Daniyal R.", 96, "Canal road", "Had to pull over again. A man knocked on the window to ask if I was all right. I was "
     "embarrassed all day. Took the bus home.", (["Driving"], ["Pulled over on canal road"])),
    ("Usman K.", 6, "Booking Hunza", "We booked the rooms for April. Bhai wants to drive, I said only if we stop in "
     "Besham. I caught myself looking forward to something.", ([], ["Trip planned with brother"])),
    ("Usman K.", 33, "Friday cricket", "Went back. Out for four runs, dropped a catch, and they still asked if I'm coming "
     "next week.", ([], ["Cricket with friends"])),
    ("Usman K.", 75, "Month end", "Closing the books until nine every night. Missed dinner with the children three times. "
     "Mornings are heavy again this week.", (["Work hours"], ["Month-end closing"])),
    ("Usman K.", 160, "Getting up", "It took me an hour to get out of bed. Shaved, which I hadn't done since Sunday. "
     "Writing it here because you asked me to note the small things.", (["Mornings"], ["A slow morning"])),
    ("Hamza T.", 7, "Sunday, really off", "Phone in the drawer from Saturday night. Took the kids to the zoo. My son held "
     "my hand the whole way and I kept thinking how long it has been.", (["Work hours"], ["Trip to the zoo"])),
    ("Hamza T.", 29, "The evening orders", "Third week of Asad doing the evening orders. He made one mistake and fixed it "
     "himself. I had nothing to do at eight and ended up washing the car.", (["Business"], ["Handed over the orders"])),
    ("Hamza T.", 58, "I shouted again", "Over a glass of water. She is six. I said sorry before she slept and she said "
     "it's okay Baba, which made it worse.", (["Temper at home"], ["Said sorry to daughter"])),
    ("Iqra B.", 1, "Five minutes", "I gave the talk. My voice shook for the first slide and then I was just talking. "
     "Someone asked a question and I knew the answer.", (["Speaking in class"], ["Class presentation"])),
    ("Iqra B.", 13, "Canteen, twice", "Ate in the canteen on Monday and Wednesday with Hafsa. Nobody looked. I checked.",
     (["Being watched"], ["Lunch with Hafsa"])),
    ("Iqra B.", 34, "One question", "I asked a question in statistics. Three other people wrote down the answer, so they "
     "didn't know either.", (["Speaking in class"], ["Asked a question"])),
    ("Iqra B.", 55, "Skipped again", "Group work today, so I said I was ill. Sat in the car park until the next class. I "
     "don't want to do this for three more years.", (["Group work"], ["Missed a seminar"])),
    ("Fahad M.", 8, "Dark curtains", "Finally put up the curtains. Five hours straight after the night shift. My mother "
     "thought I had gone out.", (["Night shifts", "Sleep"], ["New curtains"])),
    ("Fahad M.", 21, "Awake at noon", "Home at eight, in bed at nine, still awake at noon. Every motorbike in the street "
     "goes past my window.", (["Night shifts", "Noise"], ["Night shift"])),
    ("Fahad M.", 38, "A good shift", "A patient's father thanked all of us by name. I was tired but I walked home "
     "instead of taking the rickshaw.", ([], ["Thanked by a family", "Walk home"])),
    ("Kamran Y.", 10, "The garden", "Planted the winter vegetables. Saleem from next door came to tell me I was doing it "
     "wrong and stayed for two hours.", ([], ["Gardening", "Neighbour's visit"])),
    ("Kamran Y.", 41, "Tuesdays at the school", "Taught fractions to four boys today. One of them asked if I am coming "
     "next week. I said yes before I thought about it.", ([], ["Volunteering at school"])),
    ("Kamran Y.", 103, "Nothing in the diary", "Thirty-four years of meetings and now the diary is empty. I read the "
     "newspaper twice.", (["Retirement", "Empty days"], ["A quiet day"])),
    ("Kamran Y.", 180, "Her birthday", "Nasreen would have been 61. I took the children to the restaurant she liked. We "
     "ordered too much, as she would have.", (["Missing his wife"], ["Family dinner"])),
    ("Tariq J.", 12, "Walked away", "The contractor lied to my face and I walked around the block before I answered. "
     "Twelve minutes. Then I told him what I needed, and he did it.", (["Work"], ["Argument with contractor"])),
    ("Tariq J.", 48, "What my son said", "He told his mother he checks what mood I am in before he comes into the room. I "
     "used to do that with my father.", (["Temper at home"], ["Talk with wife"])),
    ("Tariq J.", 117, "Football in the street", "Played with my son and the neighbours' boys until Maghrib. My knees "
     "hurt. He told everyone I was the goalkeeper.", ([], ["Football with son"])),
    ("Mehwish A.", 78, "Abbu's letter", "I finished the letter to him. I read it out loud in his room and then I opened "
     "the window. It is just a room now, and it is still his.", (["Missing her father"], ["Wrote a letter"])),
    ("Mehwish A.", 92, "Photographs", "Ammi and I went through the old album. We laughed at his wedding moustache. I "
     "didn't think we would laugh.", (["Missing her father"], ["Looked at photographs"])),
    ("Mehwish A.", 120, "His room", "I went in to get a charger and came out without it.",
     (["Missing her father"], ["A hard evening"])),
    ("Sana L.", 200, "What I want to say", "Made a list before dinner, like we practised. Said two of the five things. He "
     "listened to both.", (["Arguments at home"], ["Talk with husband"])),
    ("Sana L.", 260, "Quiet house", "He slept in the other room again. I cleaned the kitchen at midnight because it was "
     "the only thing I could fix.", (["Arguments at home"], ["Argument"])),
    ("Aleena G.", 160, "Result day", "I passed. Not first, not third, and I am all right. Baba bought mithai for the "
     "whole street.", (["Results"], ["Exam results"])),
    ("Aleena G.", 195, "Timetable", "Two hours, then a break, then two hours. I kept to it for four days. On the fifth I "
     "didn't, and I started again on the sixth.", (["Exams"], ["New study plan"])),
    ("Saad J.", 2, "Third month in Lahore", "I know the bus routes now, and the man at the tandoor knows my order. Sunday "
     "evenings are still the longest part of the week.", (["Missing home"], ["Settling in Lahore"])),
    ("Saad J.", 7, "Called home", "Ammi put the phone on the table so I could hear everyone eating. I stayed on for forty "
     "minutes and hardly said anything.", (["Missing home"], ["Call with family"])),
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
    seen, pool = -1, rnd.sample(EXTRA, len(EXTRA))
    for n, (aid, a) in enumerate(sessions, 1):
        # early sessions open with the first lines, later ones with the last
        i = min((n - 1) * len(brought) // max(len(sessions), len(brought)), len(brought) - 1)
        said = brought[i] if i != seen else pool[n % len(pool)]
        seen = i
        done = n < len(sessions) or a["endedAt"] < at - 4 * DAY
        w.set(nb.page_ref(nid, aid), {
            "type": "session", "appointmentId": aid, "sessionStart": a["start"], "sessionNumber": n,
            "title": nb.session_title(n, a["start"]), "template": "SOAP", "tags": tags[:1] if n % 3 else tags,
            "contentEnc": nb.seal(tid, note_html(said, rnd), nb.ctx_page(nid, aid)),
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


def add(tid: str, name: str | None, gender: str, keep_hours: bool = False) -> None:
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
    schedule = t["schedule"] if keep_hours and t.get("schedule") else SCHEDULE
    tref(tid).update({**{f"profile.{k}": v for k, v in prof.items()}, "schedule": schedule, "hasSchedule": True,
                      "updatedAt": SERVER_TIMESTAMP})
    fb_auth().update_user(tid, display_name=name)
    for s in db().collection("appointments").where("therapistId", "==", tid).stream():
        s.reference.update({"therapistName": name})
    print("hours    ", slots.sync(tid, schedule))
    t = tref(tid).get().to_dict()

    # ---- the past fourteen months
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

    for cname, days, hour in (("Zainab S.", 0, 18), ("Iqra B.", 0, 19), ("Noor F.", 1, 17), ("Hira N.", 2, 16),
                              ("Usman K.", 5, 17), ("Hamza T.", 6, 11),
                              ("Kamran Y.", 3, 10), ("Tariq J.", 4, 19)):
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
    p.add_argument("--keep-hours", action="store_true", help="keep the weekly hours the therapist has set")
    a = p.parse_args()
    tid = therapist(a.email)
    if a.what == "remove":
        print(remove(tid), "demo bookings removed")
        reliability.refresh(tid, ap.now())
    else:
        add(tid, a.name, a.gender, a.keep_hours)


if __name__ == "__main__":
    main()
