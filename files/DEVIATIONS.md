# Deviations from the design document (v2)

What we built differently from `files/EmpathOS Product & Technical Design Document v2.md`, and why.

## Journal (section 3.9)

- **The journal follows the Journal Module Spec and its mockups (`files/Journal/`), not section 3.9's screens.**
  - Why: the spec came later and replaces them: photos, formatting, bookmarks, Generate prompt, Insights tiles, a PIN
    lock, PDF export and Select mode.
- **Inside the journal, the look is the mockups' (paper background, Nunito, steel blue), not the app's theme.**
  - Why: the spec and mockups define it; the rest of the app keeps its own theme.
- **Photos are stored in Firestore, compressed on the phone (one document per photo, up to about 850 KB), not in
  Cloud Storage.**
  - Why: Cloud Storage needs a paid plan, and Firestore keeps photos working offline with their entry.
- **Forgot PIN uses a Firebase email sign-in link and a small page of its own (`empathos-pin-reset.web.app`).**
  - Why: the spec asks for an email reset; this needs no mail server, and the page is kept apart from the portal.
- **Voice is a panel inside the editor, with no separate Speak screen or voice notice.**
  - Why: the spec puts voice in the editor's toolbar. The journal privacy notice already says that
    speech is sent to Deepgram and the recording isn't kept.
- **Topics are not shown on each entry any more, only in Insights and to the therapist.**
  - Why: the spec's entry screens have no topic chips; Insights shows "Things you wrote about".

- **No emotion detection on journal entries** (the doc uses DistilBERT on each entry).
  - Why: emotions from journals are not shown anywhere, in the app or in the therapist portal, so the model added work and risk for no visible result.
- **Topics are saved on the entry itself, not in an `insights` sub-collection** (section 6).
  - Why: deleting an entry then removes its topics in the same write, even offline (FR7.7). It also needs fewer Firestore reads on the free plan.
- **Offline entries use Firestore's own offline storage, not an encrypted Hive/SQLCipher store** (section 6, "Device").
  - Why: Firestore already saves writes on the phone and uploads them later. Entry ids are made on the phone, so a retry never creates a duplicate (FR7.8, FR7.9). This needs no extra package or sync code.
- **Voice entries are turned into text by Deepgram (Nova-3) streamed live through a backend WebSocket (`/journals/listen`), not by Google Cloud Speech-to-Text through `POST /journals/transcribe`** (sections 3.9, 5.8, 7.1).
  - Why: the words appear while the client talks, instead of after a recording is uploaded. The backend relays the audio as it arrives and keeps none of it, so nothing has to be deleted afterwards (FR7.4). The Deepgram key stays on the backend.
  - Trade-off: voice needs an internet connection. The client still checks and fixes the text before saving (FR7.3).
- **Gemini uses a free Google AI Studio key.**
  - Why: the project has to cost nothing. On the free tier Google may use the text sent to it, so the privacy notice says this, and only demo entries should be used.

## Booking (section 3.12)

Booking, cancelling and rescheduling follow the **booking policy, Version 2** (`files/booking/`), which came later and
replaces section 3.12. The prototype in the same folder guides the screens. Where they differ, the policy wins.

**Changed from the design document**
- **A session is booked only when the client has paid.** The steps are request, accept, pay. The fee is required and the
  client pays all of it.
  - Payment is a **demo**: "Pay with Easypaisa" moves no real money. The records are real (advance, refund, payout).
- **No in-person sessions.** Each therapist sets one session length and one fee.
- **Cancelling has a cost, and a client's reschedule is a request.** Both were free and instant until the start.
- **Ratings are public reviews** (stars and optional text, without the client's name). They were private.
- **The CNIC also has a keyed fingerprint,** so a suspension follows the person to a new account. The number itself stays
  encrypted.

**Where the prototype breaks the policy**
- It sometimes drops the 2-hour locked refund after a rejected reschedule. The app always gives it.
- It lets an offer on a client's reschedule outlive the original session. Here the offer ends when that session starts.
- It marks a session done after 50 minutes. Here LiveKit attendance and the therapist's End button decide.

**Left out of, or changed from, the prototype**
- The app's pages follow the prototype's design: type (Nunito), colours, icons, cards, sheets and spacing. The journal
  keeps the look from its own mockups.
- The portal's booking pages follow the prototype's layouts, in the portal's own theme, fonts and sizes. It keeps all its
  tabs: the prototype's Requests and Schedule are both under Appointments, and Booking rules is under Reliability.
- When offering times, the portal shows 6 days at a time, with arrows for later days. The prototype only has 6 days.
- The bottom bar has no Talk tab, because the companion isn't built.
- No "Best match" sorting. There is also a filter by concern.
- The app never says EmpathOS verified a therapist. It says what was checked: the PMDC licence or the degree with HEC.
- No payment method setting and no Easypaisa number, because the payment is a demo. The public profile has no degree
  field, so it shows the profession.
- The calendar shows 28 days, not 42. Session length is the therapist's own, not always 50 minutes.
- After a therapist cancels, the app links to the Safety Hub numbers, not to the companion.

**What the policy doesn't say, and what we chose**
- The locked refund rate also holds while the therapist's counter-offer is open, and for 2 hours after it is withdrawn or
  its times run out.
- If nobody joins, or our own server was down, the client gets a full refund and the score isn't affected.
- If nobody presses End, the session ends by itself 15 minutes after the scheduled end, and the therapist is paid if both
  joined. At the scheduled end the portal warns the therapist that this will happen. The design document says the system
  never ends a session on time; this was changed on 2026-12-10 so a forgotten call doesn't stay open.
- Ending early (changed on 2026-12-10, so a client can't say "no" afterwards just to get money back):
  - Nobody can end a session in its first 15 minutes, the no-show period.
  - After that, a client in the call is asked in the call. It ends only if they say yes; no answer in 1 minute counts as
    no, and the therapist can ask again after 2 minutes. A client who has been gone 5 minutes isn't asked. In the last 5
    minutes it ends straight away. Ended this way, the therapist is paid in full.
  - A therapist who leaves more than 5 minutes early without ending, while the client stays at least 5 minutes, walked
    out: at the planned end the client gets back the share for the missed time, and it counts as half a broken session,
    or a whole one if more than half was missed. Nothing changes if our server was down.
  - Not covered yet: a therapist leaving an abusive client counts as a walk-out. That needs a way to report a client.
- Starting early (added 2026-12-17): the room opens 10 minutes before. If both are in the call before the booked start,
  the session runs from then: the first 15 minutes, the last 5 minutes, the planned end and a walk-out's missed time all
  follow it. No-shows, reminders, cancellation deadlines and the automatic end keep the booked time, so nobody loses out
  because the other person came early. A late start doesn't push the end back.
- Either side can back out of an accepted, unpaid booking at no cost.
- Score bands come from the prototype, because the policy's graphic is missing: green from 98, orange from 95, red under
  95, and suspension under 90 with at least 3 broken sessions.
- A reliability suspension only stops new bookings. An admin suspension locks the account and refunds paid sessions.
- After a client's reschedule is accepted, their refund can't be higher than it was when they asked. Without this, a
  client could reschedule 3 hours before and then cancel for a full refund. The rule was added to section 5 of the policy.

- **A booked slot stores `booked: true` and the appointment id, not `bookedBy` (the client's id)** (section 6).
  - Why: availability is publicly readable, so `bookedBy` would show anyone which client booked which therapist.

## Notifications

- **In-app notifications only, no FCM push yet** (the doc sends push reminders 24 h and 15 min before a session).
  - Why: this keeps the first build simple. Push can be added later without changing the data.

## Safety Hub (SDS Module 1 FE-9, Module 10 FE-9)

- **In a call, the Safety Hub button is hidden while the therapist is there** (2026-12-17). The SDS asks for it on every
  main screen, including video calls.
  - Why: with the therapist present, they are the help. It still shows while the client is alone: in the waiting room, and
    when the therapist drops out.

## Credential expiry (SDS Module 12 FE-5)

- **Only PMDC registrations expire.** Psychologists are verified by degree, which has no end date.
- **Booked sessions go ahead after an expiry**; only the profile and new bookings stop, and those clients are told.
  - Why: the client has paid and may need the session.

## Therapist portal

- **Trends are demo data for now** (section 3.13).
  - Why: trends come from companion sessions, and the companion isn't built yet.
- **Built-in note templates (SOAP, DAP) can be edited or deleted; only Blank is fixed.**
  - Editing a built-in saves the therapist's own copy under the built-in's id, with "Reset to original" to go back.
    Deleting one hides it (`hidden: true`), with "Bring back" to restore it.

## Sign-in

- **The backend accepts Firebase tokens up to 10 seconds early.**
  - Why: the development laptop's clock runs behind Google's, which made fresh tokens fail with "Please sign in again".
