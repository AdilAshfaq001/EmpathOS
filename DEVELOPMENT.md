# EmpathOS: developer guide

Setup, running, testing and helper scripts. For an overview of the project, see [README.md](README.md).

Source of truth: `files/EmpathOS Product & Technical Design Document v2.md`.
Where the mockups (`files/index.html`) disagree with v2, v2 wins (no SMS 2FA, backup codes instead;
no counsellors; 3 MB uploads).

```
api/                FastAPI backend (roles, 2FA, encryption, admin actions, LiveKit rooms, notebooks)
therapist-portal/   React + Vite therapist and admin dashboard
user-app/           Flutter Android app for clients (booking, video sessions, journal and sharing)
firebase/           Firestore security rules and indexes; pin-reset/ is the journal PIN reset page
firebase.json       Firebase CLI config (rules + hosting)
```

## One-time setup

1. **Firebase console** (project `empathos-b9b6e`)
   - Authentication > Sign-in method: enable **Email/Password**, with **Email link (passwordless sign-in)** on too
     (the journal's Forgot PIN uses it). Authorized domains must include `empathos-pin-reset.web.app`.
   - Firestore: create the database if it doesn't exist.
   - Project settings > Service accounts > **Generate new private key**. Save it as
     `api/serviceAccount.json` (git-ignored, never share it).
2. **Backend**
   ```bash
   cd api
   python -m venv .venv
   .venv\Scripts\activate          # Windows
   pip install -r requirements.txt
   ```
   `api/.env` holds the LiveKit secret, the `MASTER_KEY`, the `GEMINI_API_KEY` (journal topics; without it,
   entries simply wait for topics) and the `DEEPGRAM_API_KEY` (spoken journal entries; without it, voice says it
   isn't available). **Back up `MASTER_KEY` offline**: if it's lost, every notebook and credential
   file becomes unreadable. See `api/.env.example`. The Gemini and Deepgram keys stay in `api/.env` only, never in the apps.
3. **Deploy Firestore rules** (from the repo root):
   ```bash
   firebase login
   firebase deploy --only firestore:rules,firestore:indexes
   ```
   Hosting has two sites (targets in `.firebaserc`): `portal` (the built portal, `therapist-portal/dist`) and
   `pin-reset` (`firebase/pin-reset/`, the page the journal's Forgot PIN email opens). Deploy one at a time, e.g.
   `firebase deploy --only hosting:pin-reset`.
4. **Create the first admin** (from `api/`, venv active):
   ```bash
   python -m scripts.create_admin --email you@example.com --name "Admin · Your name"
   ```

## Run locally

```bash
# terminal 1
cd api && .venv\Scripts\activate && uvicorn app.main:app --reload --port 8000
# terminal 2
cd therapist-portal && npm install && npm run dev
```

Portal: http://localhost:5173 · API docs: http://localhost:8000/docs

## Android app (`user-app/`)

So far the app covers what a client needs to see a therapist: sign up, a Home screen, find a verified therapist,
request a time, pay when it's accepted (a demo payment), My sessions (cancel or ask to reschedule, with the exact
refund shown), the pre-call check, the waiting room, the video call, an optional review afterwards, and in-app
notifications (push comes later). A bottom bar has Home, Journal, Therapists and Me.

Booking follows the policy in `files/booking/`. Every deadline, refund and score number is in `api/app/booking_rules.py`
and nowhere else: the app and portal ask the backend (`GET /appointments/{id}/options`).

It also has the **journal**: a one-time privacy notice, writing, editing and deleting entries (also offline; they
upload by themselves later, once each), topics found by Gemini (stressors and events, no emotions), sharing entries
with a therapist who accepted the client (and stopping), a Sharing screen and weekly Journal insights. Entries can
also be **spoken**: the speech becomes text while the client talks, and the client checks and fixes the text before
saving.

Voice uses Deepgram's live speech to text (Nova-3, English). The app streams the microphone (16 kHz, 16-bit mono PCM)
over a WebSocket to the backend's `/journals/listen`, which checks the Firebase ID token and relays the audio to
Deepgram with `DEEPGRAM_API_KEY`. The words come back as they are heard. The key never reaches the app, no audio is
saved, and Deepgram is asked not to use it for training (`mip_opt_out`). Without the key, or offline, the voice panel
says voice isn't available right now.

The companion and the full Safety Hub come later; during calls the Safety Hub button offers Rescue 1122 and Police 15.
A full description of what is built is in `IMPLEMENTED.md`; changes from the design document are in `files/DEVIATIONS.md`.

**Tablet over USB (one time):** on the tablet, Settings > About tablet > Software information > tap
**Build number** 7 times, then Settings > Developer options > **USB debugging** on. Plug it in and allow the
laptop when the tablet asks. `adb devices` should list it; if it doesn't, install your tablet maker's USB driver
(Samsung: "Samsung Android USB Driver"). Flutter is in `E:\flutter\bin` (add it to PATH, or prefix commands).

**Run it** (the API must be running, see above):

```bash
# terminal 2: let the tablet's localhost reach the laptop, then start the app
adb reverse tcp:8000 tcp:8000
cd user-app
flutter run --dart-define=API_URL=http://localhost:8000
```

The first build takes about 5 to 10 minutes (Gradle); later ones are quick. A few build settings differ from Flutter's
template on purpose, so keep them when upgrading packages:

- `android/gradle.properties` caps Gradle's memory (the template asks for 8 GB, which crashed the build on this
  8 GB laptop) and turns off Kotlin's incremental compiler, which fails when the project (`E:`) and the plugin
  sources (the pub cache on `C:`) are on different drives.
- `android/settings.gradle.kts` uses Kotlin 2.4, because the Firebase Android SDKs are built with it.
- `pubspec.yaml` keeps `permission_handler` on 12.x, because 13.x needs Android Gradle Plugin 9.

Run `adb reverse` again whenever you replug the tablet. The emulator needs no `adb reverse`; it reaches the laptop as
`--dart-define=API_URL=http://10.0.2.2:8000`. Debug builds allow plain `http` only to localhost, 127.0.0.1 and
10.0.2.2; a release build needs an `https` API URL. Firebase settings for Android are in
`user-app/lib/firebase_options.dart` and `user-app/android/app/google-services.json` (public client config).

**Try a whole session:** sign up in the app, then make a time that starts in a few minutes on your own (Verified,
published) therapist account, book it from the tablet, accept it in the portal, pay in the app, and join from both:

```bash
cd api
.venv\Scripts\python -m scripts.sim_client slot --therapist you@example.com --in 5
```

Slots are public, so a booked slot says only `booked: true` (plus the appointment id, which only the two people in
it can open), never who booked it. This differs from the v2 data model, which had `bookedBy`;
`python -m scripts.migrate_slots [--apply]` converts old slots.

A database from before the booking policy needs `python -m scripts.switch_to_booking_v2` once. It deletes **every**
appointment with its session notes, frees the slots, turns in-person hours into video hours and adds CNIC fingerprints.
Without `--apply` it only lists what it would do. It was run on the project's database on 8 December 2026.

## Tests

| Suite | Command | What it covers |
| --- | --- | --- |
| API unit | `cd api` then `.venv\Scripts\python -m pytest` | Every route on in-memory Firestore, Auth and LiveKit fakes (fast, offline) |
| Portal unit | `cd therapist-portal` then `npm test` | Components and pages (Vitest + Testing Library), API mocked |
| App unit and widget | `cd user-app` then `flutter test` | Models, API client, Firestore queries (fake Firestore), every booking, call and journal screen with fake repositories and a scripted call |
| System (live) | `cd api` then `.venv\Scripts\python -m pytest tests/system -v` | The whole system, M0-M7 and the app on a device, against the real Firebase project, LiveKit Cloud and Gemini |

Run the portal tests from **PowerShell** (or any shell where the drive letter is upper-case, `E:\`).
From Git Bash the path starts with `e:` and Vitest reports "failed to find the current suite".

The system tests create throwaway `sys-*@example.com` and `e2e-*@example.com` accounts and delete everything
they made at the end, even after a failure. They need deployed rules, `api/serviceAccount.json` and the LiveKit
keys in `api/.env` (test_05 and test_06 also need `GEMINI_API_KEY`; test_06 also needs `DEEPGRAM_API_KEY` and uses Deepgram credit). Six parts, about 30 minutes in all (most of it
network round trips to Firebase, and building the app):

- `test_01`: onboarding, 2FA, credentials, admin review, profile and hours, booking rules, request,
  offer, pay, reschedule, cancel and refunds, suspension (`scripts/e2e_check.py`).
- `test_02`: a real LiveKit call with two participants (synthetic camera and microphone), attendance from LiveKit,
  intruders removed, ending closes the room, review; encrypted notes, finalize, addenda, follow-ups carried over;
  signed webhooks; the no-show clock; journals and shares under the Firestore rules (create, revoke, re-share,
  delete); templates; another therapist walled off; suspension.
- `test_03`: the portal in Microsoft Edge (Playwright): sign in with the authenticator code, accept a request,
  hold the video call with the browser's fake camera, write notes during the call, end it, read the shared journal,
  find the note by search. Needs `pip install playwright` (it uses the Edge you already have) and Node.js.
  It builds the portal into a temp folder, so a dev server you have open isn't touched.
  Set `EMPATHOS_HEADED=1` to watch it, or `EMPATHOS_SHOTS=<folder>` to keep its screenshots.
- `test_04`: the Android app on the plugged-in tablet (or the `Pixel_4` emulator, started headless, when nothing is
  plugged in). The app signs up through its screens, finds the therapist, requests a time, gets a banner when
  the test accepts, pays (demo), passes the pre-call check, waits in the waiting room, sees the therapist's video (the test joins
  as a LiveKit participant), and leaves a review after the test ends it. Needs Flutter (on PATH, or
  `FLUTTER_ROOT=E:\flutter`) and adb. Keep the tablet unlocked. The first run builds the app (several minutes).
  Set `EMPATHOS_APP_LOG=1` to see the app's output.
- `test_05`: the journal on the tablet. The app accepts the privacy notice, writes an entry shared with the test
  therapist, who reads it with Gemini's topics; the test turns the tablet's Wi-Fi and mobile data off over adb, the
  app writes three entries, and after the network comes back each appears exactly once; then stop sharing (the
  therapist gets 404), share again and delete. The tablet's network is put back as it was, even after a failure.
  Run it with `PYTHONIOENCODING=utf-8` if you send its output to a file.
- `test_06`: a spoken journal entry on the tablet, with the real speech engine. A test can't talk, so a recording
  (`tests/system/data/spoken_entry.wav`, made with Windows' built-in voice) plays through the microphone's path in
  real time. The test grants the microphone over adb and pushes the recording; the app shows the words, the client
  fixes one and saves; the test checks the entry is text with `source: 'voice'`, gets Gemini's topics, and that no
  audio file is left in the app's storage. It prints how long the first words took.

### Video calls on your machine

The room works with no extra setup: attendance is read from LiveKit by polling (the room page, End session and the
ticker). For instant updates, add a LiveKit webhook (LiveKit Cloud > Settings > Webhooks) pointing at
`https://<public URL>/webhooks/livekit`. Locally that needs a tunnel, for example
`cloudflared tunnel --url http://localhost:8000`. Webhooks are signed with your LiveKit key; unsigned ones are refused.

### Testing appointments without the Android app (portal side)

`api/scripts/sim_client.py` creates test clients (`sim-<name>@example.com`) and books real slots through the API,
exactly as the app will. Journals and shares are written to Firestore as the client, so the security rules apply
just as they will for the Android app. Your therapist account must be Verified with a published profile.

```bash
cd api
.venv\Scripts\python -m scripts.sim_client book --therapist you@example.com --client "Sara M." --count 2 --note "Exam stress"
.venv\Scripts\python -m scripts.sim_client list --therapist you@example.com
.venv\Scripts\python -m scripts.sim_client pay --appointment <id>          # after you accept it in the portal
.venv\Scripts\python -m scripts.sim_client pick --appointment <id> --n 1   # take the first time you offered
.venv\Scripts\python -m scripts.sim_client decline --appointment <id>      # none of the offered times fit
.venv\Scripts\python -m scripts.sim_client reschedule --appointment <id>
.venv\Scripts\python -m scripts.sim_client cancel --appointment <id>
.venv\Scripts\python -m scripts.sim_client withdraw --appointment <id>     # take back a request
.venv\Scripts\python -m scripts.sim_client history --therapist you@example.com --client "Sara M." --count 12 --broken 1

# make 10 hours pass for one test booking, to see its deadlines and refund change
.venv\Scripts\python -m scripts.sim_client pass-time --appointment <id> --hours 10

# try the session room now: a time starting in 5 minutes, requested; accept it in the portal, pay, then join
.venv\Scripts\python -m scripts.sim_client book --therapist you@example.com --client "Sara M." --in 5
.venv\Scripts\python -m scripts.sim_client join --appointment <id>     # joins as the client (test camera + mic)

# shared records
.venv\Scripts\python -m scripts.sim_client journal --client "Sara M." --title "After the mock exam" --text "I thought it would go worse." --stressor Exams --event "Mock exam" --share-with you@example.com
.venv\Scripts\python -m scripts.sim_client share --client "Sara M." --therapist you@example.com --trends
.venv\Scripts\python -m scripts.sim_client revoke --client "Sara M." --therapist you@example.com --journal <id>

.venv\Scripts\python -m scripts.sim_client cleanup     # removes every sim client, their bookings and shares
```

`history` adds past completed sessions (marked `simulated: true`) so the dashboard chart and the reliability
score have data; `--broken 1` makes one of them a late cancellation.

To see the portal as a therapist with a busy practice sees it, fill a **test** therapist's account. It must be Verified and
published. This replaces its profile text and weekly hours. Run `add` again for fresh requests, because open ones close
after 24 hours:

```powershell
.venv\Scripts\python -m scripts.demo_practice add you@example.com --name "Dr. Demo" --gender female
.venv\Scripts\python -m scripts.demo_practice remove you@example.com   # the demo clients and their sessions; the profile stays
```
`--stressor` and `--event` write topics directly (shown as "Topics in this entry"); entries written in the app get
theirs from Gemini.

## How sign-in works

Password sign-in (Firebase Auth) → email verified → 6-digit authenticator code checked by the backend (`pyotp`)
→ backend returns a Firebase custom token that adds `mfa: true` to the session → Firestore rules and the API
require that claim for therapists and admins. Backup codes (10, single use) replace SMS.

## Build status (portal)

| Milestone | Status |
| --- | --- |
| M0 Foundations: shell, routing guards, API skeleton, rules | Done |
| M1 Therapist onboarding: join, email verification, 2FA, credentials, status | Done |
| M2 Admin console: queue, case review with evidence, decisions, suspend/restore, audit log | Done |
| M3 Profile and availability: public profile, session length and fee, weekly hours → 28-day slots, time off, publish | Done |
| M4 Appointments and dashboard: booking API, requests, ticker, dashboard | Done |
| Booking policy V2: offers, payment (demo), refunds, reschedule requests, reliability score and suspensions, reviews | Done |
| M5 Video sessions (LiveKit): pre-call check, join window, two-person room, attendance from LiveKit, end session, no-shows | Done |
| M6 Notebook: notebooks list and search, encrypted pages (TipTap), autosave, finalize and addenda, follow-ups, pinned summary, templates | Done |
| M7 Shared records: clients, shared journals (read-only), demo trends, recent shares on the dashboard | Done |

Trends use demo data and say so ("Demo data", "AI-generated estimate, not a diagnosis") until the
Android app's analysis exists. Guidance is a later milestone.

## Build status (Android app)

| Part | Status |
| --- | --- |
| Sign up and sign in (role `user`; therapist and admin emails sent to the portal), password reset | Done |
| M10.1 Find a therapist: verified and published only, badge, search, filters, sorting, reviews, sessions kept | Done |
| A14 Therapist profile and M10.2 booking: month calendar, live slots, note, how booking works | Done |
| M10.3 My sessions and A15 details: 3 steps, offered times, demo payment, reschedule, cancel with the exact refund | Done |
| A17 pre-call check, A18 waiting room, M17 video call (LiveKit), A19 review | Done |
| In-app notifications: bell, list, banner when one arrives | Done (push later) |
| Bottom bar (Home, Journal, Therapists, Me) and Home with the next session | Done |
| A10 Journal: privacy notice, list, search, write, edit, delete, offline with "Waiting to upload" | Done |
| Journal topics from Gemini (stressors and events), "Based on an earlier version" after edits | Done |
| A16 Sharing: share switch per entry, Sharing screen, stop and share again; A12 Journal insights | Done |
| Voice journal entries: live speech to text (Deepgram Nova-3, through the backend), check and fix, then save | Done |
| Companion, Safety Hub, Wellness Hub, guidance | Later |
