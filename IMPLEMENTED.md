# EmpathOS: what is implemented

Status as of 5 December 2026. The design reference is `files/EmpathOS Product & Technical Design Document v2.md`.
Changes from that document are listed in `files/DEVIATIONS.md`.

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
  - After 5 wrong codes, sign-in is locked for 5 minutes.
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
  - CNIC numbers;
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
  - Needs more information, with the admin's reason, and the therapist can send again;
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
  - cancels their future appointments, and the clients are notified.
- **Audit log** viewer.

### 3.3 Profile and availability
- **Public profile:** title, about, specialties, languages, years of experience, city, clinic address and an optional
  fee. A preview shows "How clients see your profile".
- **Weekly availability:**
  - time ranges for each weekday, plus time-off dates;
  - the backend turns them into individual bookable slots for the next **28 days** (Pakistan time);
  - this window moves forward every night.
- **Slot syncing:** when the hours change, booked slots are never touched, unused slots are removed and new ones are
  added.
- **Publishing:** only a Verified therapist with a complete profile can publish. A published profile must stay
  complete.

### 3.4 Appointments and dashboard
- **Dashboard:**
  - Today's sessions;
  - "Needs your attention" (booking requests);
  - counts for this week and for sessions completed this month;
  - a **Sessions per month** chart;
  - "Shared with you this week".
- **Appointments page:** Booking requests, Upcoming sessions and Past appointments.
- **Actions:** accept, reject or cancel (with a reason), and close in-person sessions as Completed or No-show.
- **Appointment statuses:** Pending → Confirmed or Rejected; Confirmed → Ready (online) → In progress → Completed;
  also No-show and Cancelled. Nothing can change after the start time, except closing a session out.
- **Automatic jobs on the backend:**
  - every minute:
    - online sessions become **Ready** 10 minutes before the start;
    - requests nobody answered are cancelled at the start time, and the slot is freed;
    - an online session where both people never joined becomes a **No-show** 15 minutes after the start;
  - every 5 minutes: in-app **reminders** to both people, about 24 hours and 15 minutes before.

### 3.5 Video sessions (LiveKit)
- **Pre-call check:** camera preview and a microphone level meter.
- **Joining:** the backend checks every rule before handing out a short-lived token for that one room:
  - the session is online;
  - the therapist is Verified;
  - the status allows joining;
  - the join window is open (10 minutes before the start).
- **Room:** one room per appointment, for 2 people at most.
  - LiveKit Cloud doesn't enforce the limit itself, so the backend removes anyone unexpected.
- **Attendance** comes from LiveKit, never from the apps: signed webhooks, plus regular polling, so it works without
  a public URL. The room shows a "Time in session" timer.
- **Ending:** only the therapist ends a session. The status becomes Completed and the room closes.
- **Notes during the call:** the session's notebook page is open beside the video.

### 3.6 Notebook (encrypted clinical notes)
- **One notebook per client.** All its content is encrypted with the therapist's key. Only the owning therapist can
  open it, and only through the backend.
- **Session pages:**
  - one is created automatically when an appointment is confirmed, and removed if the appointment is cancelled
    before anything is written;
  - pages are numbered in session order.
- **Free pages,** such as Background or Treatment plan.
- **Editor:** a rich-text editor (TipTap) with **autosave**.
- **Finalizing:** a finalized page is locked; corrections become dated **addenda**.
  - Earlier versions are kept and can be viewed.
- **Pinned summary:** written only by the therapist, with its own version history.
- **Follow-ups:** the therapist adds them, ticks them off or deletes them. Open follow-ups are carried onto the next
  session page.
- **Templates:** the therapist's own page templates; they can create, rename and reorder them.
- **Search** across all notes. The text is decrypted for the signed-in therapist and searched in the browser.

### 3.7 Clients and shared records
- **Clients list,** with search. A client is anyone the therapist has accepted at least once.
- **Client page:**
  - their sessions;
  - session ratings;
  - "Recently shared";
  - the pinned summary from the notebook;
  - an **Emotion trend** chart, which uses demo data for now and is labelled "Demo data" and "AI-generated estimate,
    not a diagnosis".
- **Shared journal entries,** read-only, with "Topics in this entry" from Gemini.
  - A therapist sees an entry only while the client is actively sharing it.
  - Stopped shares and deleted entries disappear from every list and page.

### 3.8 Look
- One visual style across every screen: a soft lavender palette, Newsreader + Hanken Grotesk fonts, and status
  colours (green confirmed, amber pending, grey done).

---

## 4. Android app for clients (Flutter)

Tested on a Samsung Galaxy Tab (Android 14), with the `Pixel_4` emulator as a fallback.

### 4.1 Account and home
- Welcome, sign up, sign in and forgot password. A new account gets the `user` role through the backend.
- **Home:**
  - "Hello, <name>";
  - the next appointment with its status;
  - tiles for Find a therapist, My appointments ("1 upcoming") and Journal ("2 entries this week").

### 4.2 Finding and booking a therapist
- **Find a therapist:**
  - only Verified, published therapists are shown;
  - each card shows a "verified with PMDC" or "verified with HEC" badge and their next open time;
  - search and concern chips.
- **Therapist profile:** about, specialties, languages, fee and clinic.
- **Booking:**
  - a week strip, with live free slots (a slot taken by someone else disappears at once);
  - choice of video or in person;
  - an optional note for the therapist.
  - The backend books the slot in a transaction, so two people can never book the same slot.
- **My appointments:** Upcoming and Past.
  - The details page shows the status, the time and "What you're sharing".
  - The client can **change** or **cancel** until the start time.

### 4.3 Video session
- **Pre-call check:** camera and microphone permissions, preview and a level meter.
- **Waiting room:** until the therapist joins.
- **Video call** (LiveKit):
  - mute, camera on and off, switch camera, and leave;
  - a **Safety** button offering Rescue 1122 and Police 15.
- **Rating** after the session: 1 to 5 stars, once, and it can be skipped.

### 4.4 Notifications
- **In-app notifications:** a bell with a count, a list, and a banner when one arrives (for example, "booking
  confirmed").
- They cover requests, accept, reject, changes, cancellations, expired requests and reminders.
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
  - **The speech becomes text on the tablet itself** (sherpa-onnx, open source), while the client talks. The audio is
    never saved and never uploaded.
  - "Listening" with a timer (up to 10 minutes), the words appearing live, **Pause/Resume**, and **Add to entry**,
    which puts the words in at the cursor to check and fix before saving. The entry is saved with
    `source: 'voice'`.
  - **Models:** a streaming English model (about 70 MB) and a punctuation model (7 MB), bundled with the app. Loading
    takes about 20 seconds on the test tablet, so for people who have used voice before they start loading when the
    editor opens; the microphone starts at once anyway and the words appear once the models are ready.
  - Microphone refused (Open settings), nothing heard (Try again) and phones that can't run the models are handled.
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
  the photos. They are plain words (a filter removes clinical terms), shown in Insights and to a therapist on shared
  entries. Gemini is asked only if the client accepted the privacy notice; a check every 5 minutes picks up entries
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
| `/therapists/me` | profile, weekly schedule, publish | Portal |
| `/admin` | review cases, files, evidence, decisions, therapists list, suspend, restore, audit log | Portal (admin) |
| `/users/me/init` | gives a new app account its role | App |
| `/appointments` | book, reschedule, cancel, accept, reject, complete, no-show, join, presence, end, rate | App and portal |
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
| Appointment ticker | Every minute | Ready status, expiring requests, attendance sync, no-shows |
| Reminders | Every 5 minutes | In-app reminders 24 hours and 15 minutes before |
| Journal topics | Every 5 minutes | Analyses entries still waiting for topics (up to 20 per run) |

### Helper scripts (`api/scripts/`)
- `create_admin.py`: creates the first admin account.
- `sim_client.py`: stands in for a client, to test the portal without the app. It can book, add past sessions, make
  slots, join a call, write journals, share and stop sharing.
- `migrate_slots.py`, `migrate_journal_topics.py`: one-off data migrations.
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
- Therapist profiles and slots can be read by anyone, but only the backend writes them.
- Appointments are readable by their two participants only. Only the backend writes them.
- Notebooks, credentials, files, keys, MFA data and evidence are **backend-only**; no app can read them.
- The audit log is read by admins only, and written by the backend only.

---

## 7. Testing

| Suite | Tests | What it covers |
|---|---|---|
| Backend unit (`api/tests/unit`) | 138 passing | Every route, with in-memory Firestore, Auth, LiveKit and Gemini fakes |
| Portal unit (Vitest) | 93 passing | Components and pages, with the API mocked |
| App unit and widget (`flutter test`) | 202 passing | Models, repositories, speech text clean-up, and every booking, call and journal screen |
| Live system tests (`api/tests/system`) | 6 suites | The whole system against the real Firebase project, LiveKit and Gemini |

The live system suites:
1. **test_01:** onboarding, 2FA, credentials, admin review, profile and hours, booking, suspension.
2. **test_02:**
   - a real two-person LiveKit call, attendance, removing intruders, ending, rating;
   - encrypted notes, finalize and addenda, follow-ups;
   - webhooks and no-shows;
   - journal and share rules;
   - one therapist walled off from another's data.
3. **test_03:** the portal in Microsoft Edge (Playwright): sign in with 2FA, accept a request, hold a video call,
   write notes, read a shared journal.
4. **test_04:** the Android app on the tablet. It signs up, finds the therapist, books, gets the confirmation, passes
   the pre-call check and the waiting room, holds the video call, and rates the session.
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
- Push notifications (FCM) and reminder emails to therapists.
