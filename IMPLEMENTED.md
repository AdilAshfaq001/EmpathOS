# EmpathOS: what is implemented

Status as of 8 December 2026. The design reference is `files/EmpathOS Product & Technical Design Document v2.md`.
Booking follows the booking policy, Version 2 (`files/booking/`). Changes from these documents are listed in
`files/DEVIATIONS.md`.

## 1. System overview

EmpathOS has four parts, all running at no cost (Firebase Spark plan):

| Part | Technology | Used by |
|---|---|---|
| **Therapist portal** (`therapist-portal/`) | React + Vite | Therapists and admins, in the browser |
| **Android app** (`user-app/`) | Flutter, Riverpod, go_router | Clients |
| **Backend** (`api/`) | Python FastAPI, APScheduler | Both apps; all trusted actions go through it |
| **Database and sign-in** (`firebase/`) | Firebase Authentication + Cloud Firestore, with security rules | Both apps and the backend |

External services:
- **LiveKit Cloud:** video calls.
- **Google Gemini:** finds the topics in journal entries.

**Main rule of the design:** the apps only read data, and write a few things of their own, such as journal entries
and shares. Everything that changes someone else's data (bookings, statuses, verification, notes) goes through the
backend, and the Firestore rules block it from the apps.

---

## 2. Accounts, sign-in and security

### Sign-in
- **Clients:** email and password in the Android app, plus a password reset.
- **Therapists and admins:** email and password, then a verified email, then **two-factor authentication** with an
  authenticator app (6-digit code).
  - 10 single-use **backup codes** replace SMS, because SMS isn't free.
  - After 5 wrong codes, two-step sign-in is paused for 5 minutes. The last 3 tries say how many are left, and a backup
    code that was already used says so.
  - After 5 wrong passwords for an email, the portal pauses sign-in for that email for 5 minutes in that browser.
    Firebase also slows down repeated wrong passwords on its side.
  - Only a correct code makes the backend add an `mfa: true` mark to the session. Both the API and the Firestore
    rules require that mark for therapists and admins.
- **Account settings** (portal):
  - set up 2FA again;
  - make new backup codes (needs a fresh authenticator code);
  - sign out of every device.
- **Sensitive changes** need a sign-in within the last 5 minutes.
- **Roles** (`user`, `therapist`, `admin`) are stored on the Firebase account. A therapist or admin who signs in to
  the app is sent to the portal, and the other way round.
- **Suspension** works at once, because the backend checks the therapist's status on every request.

### Encryption
- **Envelope encryption** (AES-256-GCM):
  - Each therapist has their own random data key.
  - That key is stored in Firestore only encrypted with the backend's `MASTER_KEY`. The master key lives only in
    server settings, never in Firestore, Git or the apps.
  - Each encrypted value is tied to its document path, so it can't be copied to another document and still decrypt.
- **What is encrypted:**
  - notebook pages, addenda, follow-ups, the pinned summary and saved versions;
  - CNIC numbers (plus a keyed fingerprint, so a suspension follows the person to a new account);
  - credential files and admin evidence.
- **Files** (CNIC photos, selfie, certificates; up to 3 MB):
  - The backend checks the real file type, encrypts the file, and saves it in Firestore as chunks of up to 900 KB.
  - Cloud Storage isn't used, because it needs a paid plan.

### Privacy
- Therapists see a client's **display name only**, never their email or phone.
- Admins never see wellness data, notes or journals.
- The **audit log** (`auditLog`) records every admin decision, suspension and restore, with the reason.
  - Nobody can change or delete entries.
  - Clients appear only by id, never by name.
- Public availability slots never name the client (`booked: true` plus the appointment id).

---

## 3. Therapist portal (React)

### 3.1 Joining and verification
- **Join:** the therapist chooses a profession:
  - **psychiatrist**, verified with PMDC;
  - **clinical psychologist**, verified with HEC.
- Then email verification, then 2FA setup with backup codes.
- **Credentials form:**
  - full name as on the PMDC register;
  - CNIC number (encrypted; shown masked as `12345-***-1`);
  - PMDC registration number, or the clinical degree, university, year and HEC attestation;
  - uploads: CNIC front and back, a selfie, and certificates.
- **Status page:** "We're checking your documents". It then shows the result:
  - Verified;
  - Needs more information: the Verification tab shows the admin's reason with the credentials form under it
    (earlier answers and uploads kept), so the therapist updates and sends it again without leaving the portal;
  - Rejected.

### 3.2 Admin console
- **Review queue:** applications grouped as new, needs more information, and done.
- **Case review:**
  - the application, and each uploaded document (decrypted on request);
  - a checklist for "Check against the official register";
  - evidence uploads (encrypted), such as a screenshot of the PMDC register;
  - a PMDC validity date for psychiatrists.
- **Decision:** Verified, Needs more information or Rejected.
  - The reason is required and goes to the audit log.
  - The therapist is notified.
  - When a therapist is verified, the review notes are removed from their now-public profile.
- **Therapists list:** search, plus **Suspend** and **Restore**, each with a written reason. Suspending a therapist:
  - hides their profile;
  - signs them out everywhere;
  - cancels their future appointments, refunds the paid ones in full, and notifies the clients.
- **Audit log** viewer.

### 3.3 Profile and availability
- **Public profile:** title, gender (or "Prefer not to say"), about, specialties, languages, years of experience, city, one session length and one fee
  (required). A preview shows "How clients see your profile".
- **Weekly availability:** a card shows the hours for each day and opens the editor in a popup; "Next 7 days" shows the
  slots below it.
  - time ranges for each weekday, with an AM/PM switch, plus time-off dates;
  - night hours can run past midnight (Friday 10:30 PM to 2:00 AM is marked "next day"). They belong to the day they
    start on, must end before noon (so a mixed-up AM and PM is caught), and can't overlap the next day's hours. A day
    off also removes the night hours that would run into it;
  - the hours of any day can be copied to any other days, the weekdays or the weekend;
  - the backend turns them into individual bookable slots for the next **28 days** (Pakistan time);
  - this window moves forward every night.
- **Slot syncing:** when the hours change, booked slots are never touched, unused slots are removed and new ones are
  added.
- **Publishing:** only a Verified therapist with a complete profile can publish, after agreeing to the booking
  rules. A published profile must stay complete.

### 3.4 Appointments and dashboard
- **Dashboard:**
  - Today's sessions;
  - "Needs your attention" (booking requests);
  - counts for this week and for sessions completed this month;
  - a **Sessions per month** chart;
  - "Shared with you this week".
- **Appointments page:**
  - **Requests:** new bookings, reschedule requests, waiting for payment and the therapist's own offers, each with its
    deadline. Actions: Accept, Offer times (up to 3), Decline and Withdraw.
  - **Upcoming:** sessions today, in the next 7 days, payments held and open requests, then the sessions by day.
    Reschedule (offer up to 3 new times) and Cancel. The effect on the score is shown before confirming.
  - **Past:** how each session ended and where the money went.
- **Reliability page:** the score and its band, what counted and when it drops off, and the booking rules.
- **Appointment statuses:** Pending → (Offered) → Accepted (waiting for payment) → **Confirmed (paid)** → Ready →
  In progress → Completed; also Rejected, Cancelled and No-show.

**The booking rules** (all in `api/app/booking_rules.py`):

| Rule | What happens |
|---|---|
| Answering a request | 24 hours, or until the session starts; then it closes and nothing is charged |
| Paying | 12 hours, or 1 hour before the session if sooner (at least 30 minutes) |
| Client cancels | 100% back more than 24 hours before, 50% from 24 to 2 hours, nothing under 2 hours; the rest goes to the therapist |
| Paid at short notice | 100% back for 1 hour after paying (15 minutes if the session is under 2 hours away) |
| Client reschedules | Once per booking, more than 2 hours before; the therapist has up to 12 hours to answer, and the original time stays until then |
| Reschedule refused or unanswered | The refund rate from when they asked stays for 2 hours |
| Cancelling after an accepted reschedule | Never more than the rate when they asked, so 50% at most if that was under 24 hours before |
| Therapist cancels or misses it | 100% back; counts as 0.25, 0.5 or 1 broken session by how late it was, and 2 for a no-show |
| Therapist wants to end early | Not in the first 15 minutes (the no-show period). After that, a client in the call is asked in the call; it ends only if they say yes (no answer in 1 minute counts as no, and the therapist can ask again after 2 minutes). A client who has been gone 5 minutes isn't asked. In the last 5 minutes it ends straight away. Ended this way, the therapist is paid in full |
| Therapist leaves more than 5 minutes early without ending, and the client stays at least 5 minutes | Settled at the planned end: the fee for the missed time goes back, and it counts as 0.5 broken session, or 1 if more than half was missed. Nothing changes if our server was down |
| Both join before the booked start | The session counts from then, so these ending rules come that much sooner; no-shows, cancellation deadlines and the automatic end keep the booked time |
| Nobody presses End | The session ends by itself 15 minutes after the scheduled end; the portal warns the therapist at the scheduled end |
| Nobody joins, or our server was down | 100% back; doesn't count |
| Score | Share of sessions kept in the last 90 days, shown after 10 sessions |
| Suspension | Score under 90 with at least 3 broken sessions: no new bookings for 1 month, then 3 months, 1 year, permanent |

- **Payment is a demo:** no real money moves. Advances, refunds and payouts are recorded in the same write as the status
  change, so nothing is recorded twice.
- **Automatic jobs on the backend:**
  - every minute: sessions become **Ready** 10 minutes before the start; requests, offers and payments past their
    deadline close and free their times; sessions nobody, or only one person, joined become a **No-show**; sessions nobody ended close 15 minutes after
    the scheduled end; money is paid out;
  - every 5 minutes: in-app **reminders** to both people, about 24 hours and 15 minutes before;
  - every night: scores are updated.

### 3.5 Video sessions (LiveKit)
- **Pre-call check:** camera preview and a microphone level meter.
- **Joining:** the backend checks every rule before handing out a short-lived token for that one room:
  - the session is paid;
  - the therapist is Verified;
  - the status allows joining;
  - the join window is open (10 minutes before the start).
- **Room:** one room per appointment, for 2 people at most.
  - LiveKit Cloud doesn't enforce the limit itself, so the backend removes anyone unexpected.
- **Attendance** comes from LiveKit, never from the apps: signed webhooks, plus regular polling, so it works without
  a public URL. The room shows a "Time in session" timer.
- **Ending:** only the therapist ends a session. The status becomes Completed and the room closes. End is off in the
  first 15 minutes. Ending early asks the client first and shows "Waiting for Sara's answer…"; Leave warns when leaving
  early would count as walking out (see the booking rules).
- **Layout:** the room fits the window, so Join is always in view and only the notes scroll. The client's whole picture is
  shown, whatever the shape of their screen.
- **Notes during the call:** the session's notebook page is open beside the video.

### 3.6 Notebook (encrypted clinical notes)
- **One notebook per client.** All its content is encrypted with the therapist's key. Only the owning therapist can
  open it, and only through the backend.
- **Session pages:**
  - one is created automatically when a session is booked (paid), moved with it when it's rescheduled, and removed if the appointment is cancelled
    before anything is written;
  - pages are numbered in session order.
- **Free pages,** such as Background or Treatment plan.
- **Editor:** a rich-text editor (TipTap) with **autosave**.
- **Finalizing:** a finalized page is locked; corrections become dated **addenda**.
  - Earlier versions are kept and can be viewed.
- **Pinned summary:** written only by the therapist, with its own version history.
- **Follow-ups:** the therapist adds them, ticks them off or deletes them. Open follow-ups are carried onto the next
  session page.
- **Templates:** the therapist's own page templates; they can create, rename and reorder them. SOAP and DAP can also
  be edited (with a reset to the original) or deleted (and brought back). Only Blank is fixed. Any template can be set
  as the default that new session pages start from (`settings/notebook`). Switching the template on a page renames the
  headings in order and keeps the text under each one.
- **Search** across all notes. The text is decrypted for the signed-in therapist and searched in the browser.

### 3.7 Clients and shared records
- **Clients list,** with search. A client is anyone who has booked a session with the therapist.
- **Client page:**
  - their sessions;
  - the client's star ratings;
  - "Recently shared";
  - the pinned summary from the notebook;
  - an **Emotion trend** chart, which uses demo data for now and is labelled "Demo data" and "AI-generated estimate,
    not a diagnosis".
- **Shared journal entries,** read-only, with "Topics in this entry" from Gemini.
  - A therapist sees an entry only while the client is actively sharing it.
  - Stopped shares and deleted entries disappear from every list and page.

### 3.8 Look
- **Speed:** pages opened before show their last data at once and refresh behind it. It is kept in memory only, never includes
  notes or shared entries, and is cleared on sign-out. The backend reads what a page needs at the same time.
- One visual style across every screen: a soft lavender palette, Newsreader + Hanken Grotesk fonts, and status
  colours (green booked, amber waiting, grey done).

---

## 4. Android app for clients (Flutter)

Tested on a Samsung Galaxy Tab (Android 14), with the `Pixel_4` emulator as a fallback.

### 4.1 Account and home
- Welcome, sign up, sign in and forgot password. A new account gets the `user` role through the backend.
- **Home:**
  - "Hello, <name>";
  - the next session with its status, or what it's waiting for.
- **Bottom bar:** Home, Journal, Therapists (with a count of bookings waiting for the client) and Me (account, how
  booking works, sign out).

### 4.2 Finding and booking a therapist
- **Find a therapist:**
  - only Verified, published therapists are shown;
  - each card shows a "verified with PMDC" or "verified with HEC" badge, the fee, the stars, the share of sessions kept
    and the next open time;
  - search, filters by concern, language and gender, and sorting by name, fee, sessions kept or soonest.
- **Therapist profile:** about, specialties, languages, session length, fee, "Keeps X% of sessions" and reviews
  (stars, text and month; the client's name is never shown).
- **Booking:**
  - a month calendar with live free times (a time taken by someone else disappears at once);
  - an optional note for the therapist (200 characters);
  - the first time, a short explanation of how booking works, to agree to.
  - The backend books the slot in a transaction, so two people can never book the same slot.
- **My sessions:** Upcoming and Past. The session page shows:
  - the 3 steps (requested, accepted, paid) with countdowns;
  - the times the therapist offered, to pick from;
  - the demo "Pay with Easypaisa" screen, marked as no real money;
  - "What you're sharing".
- **Cancelling** shows the exact refund and "Why this amount?" first, and offers a free reschedule when one is allowed.
  If the amount changes before the client confirms, nothing happens and the new amount is shown.
- **When the therapist cancels or misses it:** the refund, other therapists free around that time (one tap to their
  booking page), and the emergency numbers.

### 4.3 Video session
- **Pre-call check:** camera and microphone permissions, preview and a level meter.
- **Waiting room:** until the therapist joins.
- **Video call** (LiveKit):
  - mute, camera on and off, switch camera, and leave;
  - a **Safety** button offering Rescue 1122 and Police 15.
- **Ending early:** when the therapist asks to end early, the call shows "… would like to end the session now. Is that
  okay?" with "Yes, end it" and "No, continue", and the seconds left. Nothing is asked after the session. A walk-out
  refund shows on the session page and in a notification.
- **Get ready:** the camera preview has the camera's shape and shows the whole picture.
- **Review** after the session: 1 to 5 stars and optional text (500 characters), once, and it can be skipped. The client
  is told it will be public, without their name.

### 4.4 Notifications
- **In-app notifications:** a bell with a count, a list, and a banner when one arrives (for example, "accepted
  your request").
- They cover answers, offered times, payment deadlines, reschedules, cancellations and refunds, no-shows and reminders.
- Push notifications come later.

### 4.5 Journal (Journal Module Spec, `files/Journal/`)
The journal follows the Journal Module Spec and its mockups. Inside the journal it has its own look from the
mockups: a warm paper background, white cards, Nunito type, a steel-blue accent and an orange bookmark colour.

- **Privacy notice, shown once** before the journal opens.
  - It says where entries and photos are stored, that Gemini reads them to find topics and writing prompts, that only
    the client can read them unless they share one, that any entry can be deleted, and that the journal can be locked
    with a PIN.
  - It links to the Safety Hub numbers. Accepting it is saved as a consent record (FR2.9).
- **Home screen:**
  - entries newest first, grouped as This week and then by month;
  - each card shows the date and time, the title and a 2-line excerpt (an untitled entry shows its words instead),
    up to 3 photo thumbnails, a bookmark mark, a **"Shared with therapist"** pill and an upload mark while it is
    saved only on the phone;
  - top bar: Back, **Journal**, Search and the three-dot menu (**Insights**, **Lock Journal**, **Export**,
    **Select Entries**); a **+** button opens Create Entry;
  - **tap** an entry to read it; **long-press** for Edit, Add/Remove Bookmark, Share/Unshare with Therapist and Delete.
- **Reading an entry:** date and time ("Edited …" when edited), title, the formatted text, the photos (tap for full
  screen, swipe between them), and whether it's shared. The top bar has Bookmark, Edit and More (share, export,
  delete).
- **Search:** words in titles and entries, plus **Bookmarked**, **Photos** and **Shared with Therapist** filters. An
  entry must match every filter that's on and the words; a line says how many match.
- **Select mode:** tick entries, then **Delete**, **Export** or the adaptive **Share** button:
  - none shared: "Share N entries with Dr. …";
  - all shared: the button becomes **Unshare**;
  - some shared: a sheet lists each entry as "Will be shared" or "Already shared", with **Share N entries** and
    **Unshare all N instead**;
  - no therapist yet: the button is greyed, with "Connect with a therapist to share entries".
  - After acting, Select mode ends and a message says what happened; cancelling keeps the selection.
- **Create and edit an entry:**
  - top bar: Back, **Aa** and **Save**; an optional title (120 characters) and the text (up to 20,000 characters);
  - **Aa** opens the format panel: **B, I, U, S**, 11 font colours, and **Bullets, Dashes, Numbered** lists (Enter
    continues a list, Enter on an empty item ends it; numbers renumber themselves);
  - the formatting is stored as `body` (blocks of styled runs) only when there is any; `text` stays plain, so
    search, word counts, topics and older readers work as before;
  - toolbar: **Generate prompt**, **Add pictures** (gallery), **Camera** and **Voice entry**;
  - **photos:** up to 5, shown in a strip under the text; each is compressed on the phone (at most 1600 px and about
    850 KB, orientation fixed) with a 220 px thumbnail;
  - **Share to Therapist** toggle at the bottom (greyed with a hint when there is no therapist yet);
  - Save is instant (the phone's store first). Leaving with changes asks "Discard changes?".
- **Generate prompt** (Gemini):
  - the first time, a notice explains that the title, text and photos are sent to Gemini (**Not now** / **Accept**,
    saved as its own consent record);
  - an empty entry: "No writing prompt yet. To get personalized prompts, start writing or add a photo.";
  - Gemini suggests 2 or 3 short questions about what was written or shown; tapping one adds it to the entry as a
    styled prompt line, with the cursor under it;
  - nothing to go on: "Couldn't generate a prompt. Write more content or add a photo."; offline, it says so.
- **Voice entry** (FR7.2–7.4): a panel in the editor.
  - **The speech becomes text while the client talks**: the app streams the microphone to the backend, which relays
    it to Deepgram (Nova-3, English) and sends the words back. The Deepgram key stays on the backend, and the audio
    is never saved.
  - "Listening" with a timer (up to 10 minutes), the words appearing live, **Pause/Resume**, and **Add to entry**,
    which puts the words in at the cursor to check and fix before saving. The entry is saved with
    `source: 'voice'`.
  - **Connecting:** the microphone starts at once; what is said while the connection opens is held and sent as soon
    as it's open, so the first words count. Deepgram adds punctuation and capitals.
  - Microphone refused (Open settings), nothing heard (Try again) and no connection ("Voice isn't available right
    now") are handled.
- **Insights:** tiles for **Entries this year**, **Current streak**, **Longest streak** (consecutive days with an
  entry) and **Words written**; a **This week** card with dots for the days written, the things written about (from
  Gemini's topics) and **"Something that seemed to help"** (one Gemini sentence about the week, with **See entries**);
  earlier weeks follow. "Only you see these unless you choose to share."
- **Lock Journal:**
  - a 4–6 digit PIN, asked every time the journal is opened (leaving the journal locks it again); it covers every
    journal screen, Insights included;
  - the PIN is stored only as a salted PBKDF2-SHA256 hash (20,000 rounds) and checked on the phone; 5 wrong tries
    mean a 30-second wait;
  - **Change PIN** and **Turn Off Lock** need the current PIN;
  - **Forgot PIN?** emails a sign-in link (Firebase email-link sign-in). It opens a small page on its own site
    (`empathos-pin-reset.web.app`) that signs the client in, removes the PIN and signs out. The app then says once:
    "Your journal PIN was removed."
  - Shared entries stay readable by the therapist while the journal is locked.
- **Export:** one folder, `EmpathOS Journal YYYY-MM-DD`, with one PDF per entry (date, title, formatted text,
  photos), named by title (untitled: `YYYY-MM-DD HH-mm.pdf`; a repeated title gets its date and time). **Save folder
  to phone** opens Android's folder picker, so the user chooses where it goes (it opens where they saved last time,
  or in Documents; Android 11 and later don't let apps take the Download folder itself, only folders inside it).
  Closing the picker saves nothing. No storage permission is needed. **Share…** opens the share sheet.
- **Works offline:** entries and photos save on the phone and upload by themselves later. Each entry's and photo's id
  is made on the phone, so a retried upload never creates a duplicate (FR7.8, FR7.9).
- **Deleting** (after a confirmation) removes the entry, its photos and its topics, and stops every share of it, in
  one write that also works offline (FR7.7).
- **AI topics** (Gemini): after an entry uploads, the backend finds its **stressors** and **events** from the text and
  the photos. They are plain words (a filter removes clinical terms), shown in Insights. A therapist sees only the life
  events on shared entries (the portal no longer shows stressors). Gemini is asked only if the client accepted the privacy notice; a check every 5 minutes picks up entries
  saved offline.
- **Sharing** (section 3.13): an entry is shared with every therapist who has accepted the client; stopping removes
  the therapist's access at once. The therapist sees the formatting and the photos.

### 4.6 Look
- A calm, light theme (linen background, white cards, harbour-blue accent) with shared components: page layout,
  cards, tags, section labels and empty states.

---

## 5. Backend (FastAPI)

### API groups

| Group | Endpoints | Used by |
|---|---|---|
| `/auth/mfa` | status, setup, enable, verify, backup codes, sign out everywhere | Portal |
| `/therapists` | register, my application, upload credential files, submit credentials | Portal |
| `/therapists/me` | profile, weekly schedule, booking rules, reliability, publish | Portal |
| `/therapists/free-around` | therapists free around a given time | App |
| `/admin` | review cases, files, evidence, decisions, therapists list, suspend, restore, audit log | Portal (admin) |
| `/users/me/init` | gives a new app account its role | App |
| `/appointments` | book, accept, reject, offer, pick, decline-offer, pay, withdraw, options, cancel, reschedule (client), propose (therapist), join, presence, end, rating | App and portal |
| `/notebooks` | list, search text, pages, finalize, addenda, versions, summary, follow-ups | Portal |
| `/clients` | client list, client detail, recent shares, one shared journal entry and its photos | Portal |
| `/journals/{id}/analyze` | asks Gemini for an entry's topics (text and photos) | App |
| `/journals/prompts` | Generate prompt: 2–3 questions about the entry being written | App |
| `/journals/insights/helped` | "Something that seemed to help" for one week (cached) | App |
| `/webhooks/livekit` | signed attendance events from LiveKit | LiveKit |

### Scheduled jobs (APScheduler)

| Job | When | What it does |
|---|---|---|
| Extend slots | Every night, 00:15 | Moves each therapist's 28-day slot window forward |
| Appointment ticker | Every minute | Ready status, every booking deadline, attendance sync, no-shows, payouts |
| Reliability | Every night, 00:30 | Updates every therapist's score |
| Reminders | Every 5 minutes | In-app reminders 24 hours and 15 minutes before |
| Journal topics | Every 5 minutes | Analyses entries still waiting for topics (up to 20 per run) |

### Helper scripts (`api/scripts/`)
- `create_admin.py`: creates the first admin account.
- `sim_client.py`: stands in for a client, to test the portal without the app. It can book, pay, pick an offered
  time, cancel, reschedule, make hours pass for a test booking, add past sessions, make slots, join a call, write journals, share and stop sharing.
- `demo_practice.py`: fills a test therapist's account with a profile, six months of sessions, notes, reviews and upcoming
  bookings, and can take them away again.
- `migrate_slots.py`, `migrate_journal_topics.py`, `switch_to_booking_v2.py`: one-off data migrations.
- `e2e_check.py`, `live.py`: helpers for the live tests.

---

## 6. Firestore security rules

The rules are deployed to project `empathos-b9b6e`. In short:
- A client reads and writes only their own data.
- Journal entries are checked field by field:
  - only the known fields (title, text, formatted body, bookmark, up to 5 photo thumbnails);
  - the id must match `clientId`;
  - lengths are limited;
  - the app can't write topics or change `createdAt`; a bookmark alone isn't counted as an edit.
- Journal photos (`journals/{id}/photos/{pid}`) are the owner's only, at most 900 KB each, and can't be changed.
- The journal PIN lock (`private/journalLock`) holds only a salted hash; only its owner can read or change it.
- A client can create a share only for their own existing entry, and can only stop or restart it.
- Therapist profiles, slots and reviews can be read by anyone, but only the backend writes them.
- Appointments are readable by their two participants only. Only the backend writes them.
- Notebooks, credentials, files, keys, MFA data, evidence, payment records and suspensions are **backend-only**; no app can read them.
- The audit log is read by admins only, and written by the backend only.

---

## 7. Testing

| Suite | Tests | What it covers |
|---|---|---|
| Backend unit (`api/tests/unit`) | 261 passing | Every route, with in-memory Firestore, Auth, LiveKit and Gemini fakes |
| Portal unit (Vitest) | 154 passing | Components and pages, with the API mocked |
| App unit and widget (`flutter test`) | 250 passing | Models, repositories, speech text clean-up, and every booking, call and journal screen |
| Live system tests (`api/tests/system`) | 6 suites | The whole system against the real Firebase project, LiveKit and Gemini |

The live system suites:
1. **test_01:** onboarding, 2FA, credentials, admin review, profile and hours, the whole booking policy,
   suspension.
2. **test_02:**
   - a real two-person LiveKit call, attendance, removing intruders, ending, review;
   - encrypted notes, finalize and addenda, follow-ups;
   - webhooks and no-shows;
   - journal and share rules;
   - one therapist walled off from another's data.
3. **test_03:** the portal in Microsoft Edge (Playwright): sign in with 2FA, accept a request, hold a video call,
   write notes, read a shared journal.
4. **test_04:** the Android app on the tablet. It signs up, finds the therapist, requests a time, pays (demo)
   when it's accepted, passes the pre-call check and the waiting room, holds the video call, and leaves a review.
5. **test_05:** the journal on the tablet:
   - privacy notice, then a formatted entry (a bold bulleted line) with two photos and a Gemini writing prompt,
     shared with the therapist, who reads the formatting and the photos;
   - Gemini topics (from the text and photos), shown in Insights;
   - **three entries written with Wi-Fi off, each uploading exactly once**;
   - bookmark and search; stop sharing (the therapist loses access, photos too); share two entries from Select mode;
   - export: the test chooses a folder in Android's folder picker (through uiautomator), then checks one PDF per entry there;
   - lock with a PIN (stored only as a hash); the Forgot PIN link opened in a real browser removes it, and the app
     says so; delete (the photos go too).
6. **test_06:** a spoken entry on the tablet, with the real speech engine. A recording plays through the microphone's
   path in real time (a test can't speak); the words appear, the client fixes one in the editor and saves; the entry
   is text with `source: 'voice'`, gets Gemini topics, and no audio file is left in the app's storage.

---

## 8. Not built yet

- AI companion: the 3D avatar, voice conversation, Dual-RAG memory, and emotion detection from face, voice and text.
- Therapist guidance rules for the companion.
- Insight Cards and Advice Cards after companion sessions; real emotion trends (the portal shows demo data).
- Grounding and Wellness Hub; the full Safety Hub (only the emergency numbers in calls and the journal notice).
- Real payments (Easypaisa is a demo).
- Push notifications (FCM) and reminder emails to therapists.
