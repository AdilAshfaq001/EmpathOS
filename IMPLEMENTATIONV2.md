# EmpathOS: how it is built today (implementation v2)

This file describes what the code in this repository does as of 2026-12-17. It covers only behaviour that exists in the code. Planned work is only named, in the overview, the module statuses (sections 1.3 and 7) and the gaps list (section 11). Every point names the files it comes from. Anything that could not be confirmed from the code is marked **unclear**.

Paths are relative to the repository root.

---

## 1. Overview

EmpathOS is an emotional wellness platform for Pakistan. It connects people who want support with verified psychiatrists and clinical psychologists, and gives them a private journal to use between sessions. It does not replace professional mental healthcare.

**What works today:**
- **Clients** use an Android app. They find a therapist, book and pay (demo payments only), meet by video, and rate the session. They also keep a text or voice journal, and choose which entries a therapist can see.
- **Therapists** use a web portal. They submit their credentials, and once verified they publish a profile and weekly hours, answer booking requests, hold video sessions, and keep an encrypted notebook for each client.
- **Admins** use the same portal. They check credentials, approve or reject therapists, suspend and restore them, and read the audit log.
- **The backend** sits behind both. It enforces the booking, refund and reliability rules, checks who may see what, encrypts therapists' notes and documents, and runs the scheduled jobs.

**What is planned but not here yet:** the AI voice companion with its avatar and emotion analysis, crisis detection, therapist guidance for the companion, the wellness activities, and community support. Section 1.3 shows the status of all 13 modules.

The code is in three parts, plus the shared Firebase setup:

| Part | Folder | Who uses it |
|---|---|---|
| Therapist and admin web portal (React) | `therapist-portal/` | Therapists and admins |
| Client app (Flutter, Android) | `user-app/` | Clients (role `user`) |
| Backend API (FastAPI, Python) | `api/` | Both front ends; scheduled jobs |
| Firebase config, security rules, PIN-reset page | `firebase/`, `firebase.json`, `.firebaserc` | Firebase project `empathos-b9b6e` |

### 1.1 Roles

The role is a Firebase Auth custom claim, `role`, set only by the backend.

| Role | Where it is set | Where it is used | Notes |
|---|---|---|---|
| `user` (client) | `POST /users/me/init` (`api/app/routers/users.py`) | Android app only | No 2FA. The portal signs a `user` out with "This portal is for therapists and the admin team…" (`therapist-portal/src/pages/auth/SignIn.jsx`). |
| `therapist` | `POST /therapists/register` (`api/app/routers/therapists.py`) | Portal only | Needs a verified email and TOTP 2FA (claim `mfa: true`). Has verification statuses (section 7.12.1). |
| `admin` | `api/scripts/create_admin.py` (CLI, password prompted) | Portal only (`/admin/*`) | Needs a verified email and TOTP 2FA. No admin sign-up screen exists. |

The app (`user-app/lib/data/auth_repo.dart`) refuses any account whose role is not `user` after init.

### 1.2 Main flows, end to end

1. **Client sign-up** (app):
   - email, password and name → `createUserWithEmailAndPassword`
   - `POST /users/me/init` sets `role=user` and creates `users/{uid}`
   - the token is refreshed
   (`user-app/lib/data/auth_repo.dart`, `user-app/lib/features/auth/auth_screens.dart`)
2. **Therapist onboarding** (portal):
   1. `/join`: `POST /therapists/register` (status `Draft`), then sign-in and a verification email.
   2. `/verify-email`.
   3. `/2fa/setup`: TOTP enrolment and backup codes.
   4. `/onboarding/credentials`: upload documents and submit (status `Submitted`).
   5. `/onboarding/status` shows the outcome.
   6. An admin reviews the case (status `Under review`), then decides `Verified`, `Needs more information` or `Rejected`.
   7. Once `Verified`, the therapist completes the profile (with an optional photo) and weekly hours, agrees to the booking rules and publishes. Psychiatrists renew their PMDC registration here before it runs out (section 7.12.4).
3. **Booking** (app → portal):
   1. The client finds a therapist (Discover) and opens the profile.
   2. Before the first request the client ticks the booking rules notice.
   3. The client picks a slot and adds an optional note → `Pending`.
   4. The therapist accepts (→ `Accepted`), offers up to 3 other times (→ `Offered`) or declines (→ `Rejected`).
   5. The client pays in demo mode (→ `Confirmed`).
   6. The ticker moves the session to `Ready` 10 minutes before the start.
   7. Both sides join the video room (→ `In progress`).
   8. The therapist ends the session, the client agrees to an early end, or the ticker auto-ends it (→ `Completed`).
   9. The client may rate the session.
4. **Changing a booking:** either side can cancel or reschedule a booked session under the policy rules (section 7.10.3).
5. **Journal** (app only):
   - The client writes, or dictates by voice, entries with up to 5 photos.
   - Gemini adds topics; the client can ask for writing prompts.
   - Insights, a PIN lock, PDF export, and sharing entries with therapists.
6. **Therapist records** (portal):
   - one encrypted notebook per client, with session pages (SOAP/DAP templates), free pages, follow-ups and a pinned summary
   - read-only shared journal entries on the client page
7. **Admin:** the review queue, case detail with decrypted documents, the evidence upload and decision, PMDC renewals, therapist suspend and restore, and the audit log.

### 1.3 The 13 modules

The modules are the ones in the SDS (section 1.7). Details are in section 7, under the same numbers.

| # | Module | Status | Endpoints | Main data | Main screens |
|---|---|---|---|---|---|
| 1 | Account, Profile and Safety Hub | Partly built | 5.1, 5.2 | `users`, `consents`, `mfa`, `keys` | Sign-in, 2FA and Settings (portal); sign-in, Home, Me and the safety sheet (app) |
| 2 | AI Companion Voice Sessions | Not built | none | rules only | none |
| 3 | Avatar Expression and Lip-Sync | Not built | none | none | none |
| 4 | Multimodal Emotion Analysis and Fusion | Not in this version yet | none | none | none |
| 5 | Dual-RAG and Response Engine | Not built | none | none | none |
| 6 | Crisis Detection and Support-First Response | Not built | none | none | none |
| 7 | Therapist Guidance | Not built | none | `guidance` (rules only) | none |
| 8 | Journaling and Daily Reflection | Built | 5.8 | `journals`, `private/journal…` | Journal (app), PIN-reset page |
| 9 | Session Insights and Wellness Hub | Not built | none | none | demo trend on the client page (portal) |
| 10 | Therapist Discovery, Booking, Appointments and Video Sessions | Built (demo payments) | 5.4, 5.5, 5.10, `/therapists/free-around` | `therapists`, `appointments`, `payments`, `notifications`, `identities` | Therapists, My sessions, call (app); Appointments, Session room, Reliability, Profile (portal) |
| 11 | Therapist Workspace and Shared Records | Built | 5.6, 5.7 | `notebooks`, `shares` | Dashboard, Clients, Notebooks (portal) |
| 12 | Therapist Onboarding and Administrative Verification | Built | 5.3, 5.9 | `credentials`, `files`, `evidence`, `private/renewal`, `auditLog` | Join, onboarding and admin pages (portal) |
| 13 | Community Support | Not built | none | none | none |

---

## 2. Tech stack

### 2.1 Backend (`api/`)

| Item | Value | Source |
|---|---|---|
| Language | Python (bytecode in `__pycache__` is `cpython-312`, so Python 3.12 is in use; no version pin file) | `api/app/**/__pycache__` |
| Framework | FastAPI `0.168.*` (Starlette ≥ 1.3.1), served by `uvicorn[standard] 0.32.*` | `api/requirements.txt` |
| Settings | `pydantic-settings 2.*`, read from `api/.env` | `api/app/config.py` |
| Firebase | `firebase-admin 6.*` (Firestore and Auth) | `api/app/firebase.py` |
| Crypto | `cryptography ≥ 50` (AES-256-GCM), `pyotp 2.9.*` (TOTP) | `api/app/crypto.py`, `api/app/mfa.py` |
| Video | `livekit-api 0.8.*` (server API, tokens, webhooks), `livekit 1.*` (rtc; scripts and system tests only) | `api/app/video.py` |
| Scheduler | `apscheduler 3.10.*` (in-process BackgroundScheduler, tz Asia/Karachi) | `api/app/main.py` |
| AI | `google-genai 3.*` (Gemini) | `api/app/topics.py` |
| Speech | `websockets 17.*` (relay to Deepgram) | `api/app/routers/voice.py` |
| Other | `email-validator 2.*`, `python-multipart`, `tzdata` | `api/requirements.txt` |
| Tests | `pytest 9.*`, `httpx 0.28.*`, `PyJWT 2.*`, `playwright 1.*` (drives the installed Microsoft Edge) | `api/requirements.txt`, `api/pytest.ini` |
| API title/version | `EmpathOS API`, `0.3.0` | `api/app/main.py` |

### 2.2 Therapist portal (`therapist-portal/`)

| Item | Value | Source |
|---|---|---|
| Language | JavaScript (JSX), ES modules | `therapist-portal/package.json` |
| UI | React `^19.3.1`, react-dom `^19.3.1` | same |
| Routing | `react-router ^8.5.3` | `therapist-portal/src/App.jsx` |
| Firebase web SDK | `firebase ^13.4.0` (Auth and Firestore) | `therapist-portal/src/firebase.js` |
| Video | `livekit-client ^2.26.2` | `therapist-portal/src/pages/therapist/SessionRoom.jsx`, `src/lib/video.js` |
| Editor | TipTap `^3.35.1` (`@tiptap/react`, `starter-kit`, `pm`, `extension-list`) | `src/components/notebook/*` |
| QR code | `qrcode.react ^4.2.0` (TOTP setup) | `src/pages/auth/MfaSetup.jsx` |
| Photo cropping | `react-easy-crop ^5.5.7` (profile photo) | `src/components/PhotoEditor.jsx` |
| Build | Vite `^8.4.0`, `@vitejs/plugin-react ^6.3.0` | `therapist-portal/vite.config.js` |
| Run locally | `npm run serve` builds the portal and serves the finished version on port 5173; `npm run dev` is the live-reload server for working on the code (same port, so one at a time) | `therapist-portal/package.json`, `HowToRUn.md` |
| Tests | Vitest `^5.1.2`, jsdom `^31`, Testing Library | `vite.config.js` (`src/**/*.test.{js,jsx}`) |
| Lint | ESLint `^10.15.0` with react-hooks and react-refresh plugins | `therapist-portal/eslint.config.js` |
| Styling | One hand-written stylesheet, `src/styles.css` (lavender `#6b5ca5`, fonts Newsreader and Hanken Grotesk); no CSS framework | `therapist-portal/src/styles.css`, `index.html` |
| State | React context (`SessionProvider`), hooks, Firestore `onSnapshot`, a small in-memory cache with preloading (`src/lib/useCached.js`, `src/lib/loads.js`); no Redux or Zustand | `src/auth/session.jsx` |

### 2.3 Client app (`user-app/`)

| Item | Value | Source |
|---|---|---|
| Language | Dart, SDK `^3.11.1` | `user-app/pubspec.yaml` |
| Framework | Flutter (Android; `applicationId com.empathos.app`, `minSdk 24`) | `user-app/android/app/build.gradle*` |
| App version | `1.0.0+1` | `pubspec.yaml` |
| Firebase | `firebase_core ^5.1.0`, `firebase_auth ^7.0.1`, `cloud_firestore ^7.1.0` | `pubspec.yaml` |
| State | `flutter_riverpod ^2.6.1` | `user-app/lib/state/providers.dart` |
| Routing | `go_router ^17.5.0` | `user-app/lib/router.dart` |
| HTTP / WS | `http ^1.6.0`, `web_socket_channel ^3.0.3` | `lib/data/api.dart`, `lib/speech/deepgram_engine.dart` |
| Video | `livekit_client ^2.14.0`, `permission_handler`, `wakelock_plus` | `lib/features/call/*` |
| Journal | `record ^6.2.1` (mic PCM), `image_picker` (gallery), `camera ^0.12.0` (our own camera screen with a cross: `journal_camera_screen.dart`), `image ^4.5.4`, `pdf ^3.12.0`, `share_plus`, `path_provider`, `crypto ^3.0.8` (PBKDF2 for the PIN) | `lib/features/journal/*`, `lib/data/journal_*` |
| Other | `intl`, `url_launcher`, `path_parsing` (icons), `cupertino_icons` | `pubspec.yaml` |
| Tests | `flutter_test`, `integration_test`, `fake_cloud_firestore ^4.5.0`, `flutter_lints ^6.0.0` | `pubspec.yaml`, `user-app/test/`, `user-app/integration_test/` |
| Font / colours | Nunito; `AppColors` primary `#6B5CA5` (lavender) | `lib/ui/theme.dart` |

### 2.4 Hosting and deploy

| What | How | Source |
|---|---|---|
| Firestore rules and indexes | `firebase deploy` uses `firebase/firestore.rules` and `firebase/firestore.indexes.json` | `firebase.json` |
| Portal | Firebase Hosting target `portal` (site `empathos-b9b6e`), public dir `therapist-portal/dist`, SPA rewrite `** → /index.html` | `firebase.json`, `.firebaserc` |
| Journal PIN-reset page | Firebase Hosting target `pin-reset` (site `empathos-pin-reset`), public dir `firebase/pin-reset`; headers `Cache-Control: no-store`, `Referrer-Policy: no-referrer`, `X-Frame-Options: DENY` | `firebase.json`, `.firebaserc` |
| Backend | **No deploy config in the repo** (no Dockerfile, Procfile or CI). Run locally with uvicorn on port 8000. Exactly one instance should run with the scheduler on. | `api/app/main.py`; no files found |
| Android app | Built locally as an APK; no store or CI config | none found |
| Emulators | Firebase emulators are configured (auth 9099, firestore 8080, UI). **Unclear** whether anything uses them: unit tests use in-memory fakes. | `firebase.json` |
| Portal ↔ API in development | `VITE_API_URL`, default `http://127.0.0.1:8000` | `therapist-portal/src/lib/api.js` |
| App ↔ API in development | `--dart-define=API_URL`, default `http://localhost:8000` (tablet via `adb reverse tcp:8000 tcp:8000`) | `user-app/lib/config.dart` |

### 2.5 Environment variables (names only)

**Backend (`api/.env`, read by `api/app/config.py`; template in `api/.env.example`):**

| Name | Purpose |
|---|---|
| `LIVEKIT_URL`, `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET` | LiveKit Cloud. Video is "not configured" if any is empty. |
| `MASTER_KEY` | 32 random bytes, base64. Wraps every per-owner data key. |
| `FIREBASE_PROJECT_ID` | Default `empathos-b9b6e`. |
| `FIREBASE_CREDENTIALS` | Path to the service account JSON. Default `./serviceAccount.json`, which is present in `api/` on this machine and git-ignored. |
| `CORS_ORIGINS` | Comma-separated. Default `http://localhost:5173`. |
| `GEMINI_API_KEY` | Gemini. When empty, journal topics stay pending and prompts return 503. |
| `GEMINI_MODELS` | Models tried in order. Default `gemini-3.5-flash-lite,gemini-3.8-flash`. |
| `DEEPGRAM_API_KEY` | Deepgram. When empty, the voice WebSocket closes with 4503. |
| `MAX_UPLOAD_BYTES`, `CHUNK_BYTES` | Optional overrides (defaults 3 MB and 900 KB). |
| `JOURNAL_SWEEP_MINUTES` | Optional (default 5). |
| `AUTH_CACHE_SECONDS` | Optional (default 60). How long reads may reuse a token's sign-in check (section 6.2); 0 turns it off. |
| `MFA_MAX_FAILURES`, `MFA_LOCK_MINUTES` | Optional (defaults 5 and 5). |
| `RATE_LIMITS`, `REQUESTS_PER_MINUTE`, `MAX_REQUEST_BYTES` | Optional (defaults `true`, 600 and 10 MB). Section 6.5. |
| `API_DOCS` | Optional (default `false`). `true` shows `/docs`, the list of every endpoint. |
| `RUN_SCHEDULER` | Read with `os.getenv` in `api/app/main.py`. Default `true`. |

**Portal:** `VITE_API_URL` (`therapist-portal/src/lib/api.js`). The Firebase web config (public API key, project and app ids) is hard-coded in `therapist-portal/src/firebase.js`, not taken from env.

**App:** `API_URL` and `PIN_RESET_URL` (dart-define; default `https://empathos-pin-reset.web.app/`) (`user-app/lib/config.dart`). The Firebase config is in `user-app/lib/firebase_options.dart`.

---

## 3. Architecture

### 3.1 Folder structure (tracked code)

```
api/
  app/
    main.py            FastAPI app, CORS, request timing, routers, APScheduler jobs
    config.py          settings (.env)
    firebase.py        Admin SDK init, db(), fb_auth(), transactional(), together() (parallel reads)
    security.py        token checks (with a short cache for reads), role dependencies,
                       verification statuses
    booking.py         booking engine (request/offer/accept/pay/move/cancel/end/no-show/walk-out)
    booking_rules.py   every policy number and pure rule function
    appointments.py    statuses, LiveKit attendance, ticker, reminders, notify()
    payments.py        demo payment ledger
    protect.py         request limits, size limit, security headers, id format (6.5)
    licenses.py        PMDC registration expiry, reminders and renewals
    reliability.py     reliability score, warnings, CNIC-linked suspensions
    slots.py           weekly hours → availability slot docs (28 days)
    video.py           LiveKit rooms, tokens, webhooks
    notebooks.py       notebook storage/encryption helpers
    topics.py          Gemini: journal topics, writing prompts, "what seemed to help"
    crypto.py, keys.py envelope encryption, per-owner data keys
    filestore.py       encrypted files as Firestore chunks
    mfa.py, audit.py   TOTP/backup codes, audit log
    routers/           admin, appointments, auth_mfa, clients, journals, notebooks,
                       profile, therapists, users, voice, webhooks
  scripts/             create_admin, demo_practice, sim_client, e2e_check, live,
                       migrate_slots, migrate_journal_topics, switch_to_booking_v2
  tests/unit/          offline tests (in-memory Firestore/Auth/LiveKit fakes)
  tests/system/        live tests against the real Firebase project and LiveKit (test_01..test_06)
therapist-portal/src/
  App.jsx, main.jsx, firebase.js, styles.css
  auth/session.jsx     session context, idle timeout, homeFor()
  components/          AppShell, AuthLayout, BookingModals, BookingRules, WeekHours, TrendChart, PhotoEditor,
                       Bell (notifications), LicenseCard (PMDC validity and renewal),
                       notebook/ (PageEditor, NoteEditor, parts), ui.jsx, Icon.jsx, …
  lib/                 api, appointments, notebooks, autosave, hours, clients, video, photo,
                       notifications, license, loads, useCached, format, …
  pages/auth/          SignIn, Join, Forgot, VerifyEmail, MfaSetup, MfaVerify
  pages/onboarding/    Credentials, Status
  pages/therapist/     Dashboard, Appointments, SessionRoom, Clients, Client, Notebooks,
                       Notebook, Templates, Reliability, Profile
  pages/admin/         Queue, Case, Renewal, Therapists, Audit
  pages/Settings.jsx
user-app/lib/
  main.dart, app.dart, router.dart, config.dart, firebase_options.dart
  data/                api, repos (auth, appointments, therapists, journal, journal_lock,
                       consents, notifications), models, journal photos/files
  state/providers.dart Riverpod providers
  features/            auth, home, therapists, appointments, call, journal, notifications, me
  speech/              Deepgram engine (via backend), transcript helpers
  ui/                  theme, widgets, icons, format, main_nav
firebase/              firestore.rules, firestore.indexes.json, pin-reset/index.html
files/                 design inputs (booking policy, Journal spec, mockups, logo, DEVIATIONS.md)
```

### 3.2 How the parts talk

| Path | Protocol | Notes |
|---|---|---|
| Portal → API | REST (JSON over HTTPS/HTTP), `Authorization: Bearer <Firebase ID token>` | `therapist-portal/src/lib/api.js`. FastAPI errors (`detail`) are shown as messages. |
| App → API | REST, same header; plus one **WebSocket** `/journals/listen` for voice | `user-app/lib/data/api.dart`, `user-app/lib/speech/deepgram_engine.dart` |
| Portal/App → Firestore | Direct SDK reads with **realtime listeners** (`onSnapshot`/`snapshots()`), under `firebase/firestore.rules` | Appointments, availability, therapist doc, templates, notifications, journal (app). The therapist's photo is a one-time read, not a listener. |
| App → Firestore writes | Journal entries and photos, shares, consents, journal lock, notification `readAt` | `firebase/firestore.rules` |
| Portal → Firestore writes | Notebook templates, the default template, notification `readAt` | `firebase/firestore.rules`, `src/lib/notifications.js` |
| Portal → Firestore writes | Notebook templates and the notebook default-template setting only | `therapist-portal/src/lib/notebooks.js` |
| Backend → Firestore/Auth | Admin SDK (bypasses rules) | `api/app/firebase.py` |
| Front ends → LiveKit | WebRTC with a short-lived room token from `POST /appointments/{aid}/join` | `api/app/video.py` |
| LiveKit → API | Signed webhook `POST /webhooks/livekit` (optional; polling covers attendance without it) | `api/app/routers/webhooks.py` |
| API → Deepgram | WebSocket relay | `api/app/routers/voice.py` |
| API → Gemini | `google-genai` SDK | `api/app/topics.py` |

There is no GraphQL. There are no server actions.

### 3.3 State management

- **Portal:**
  - `SessionProvider` (`src/auth/session.jsx`) holds the Firebase user, role, `mfa`, `emailVerified` and a live snapshot of `therapists/{uid}`.
  - `AppShell` subscribes to the therapist's appointments (`src/lib/appointments.js`, query `therapistId == uid`) and passes them to child pages through the outlet context.
  - Other data is fetched per page with `api()` and cached in memory by `src/lib/useCached.js` (cleared on sign-out). A page opened before shows its last answer at once while a fresh one loads.
  - What each page loads is listed in `src/lib/loads.js`, so pages and preloads share the same requests:
    - Clients, Notebooks and Reliability start loading 1.5 s after the portal opens, and again when the pointer or keyboard focus reaches their link. Client rows and shared entries preload the same way.
    - A full answer, shared items included, is shown from memory for at most 2 minutes, and is checked again when the page opens. After that only the part without notes and shared items is kept.
- **App:**
  - Riverpod providers (`lib/state/providers.dart`) wrap Firestore streams and repositories.
  - `go_router` redirects on the session (`lib/router.dart` `redirectFor`).
  - A therapist's photo is downloaded once per visit (`therapistPhotoProvider`), and again when the profile says there is a newer one.
  - Journal entries are written to Firestore directly, so they work offline through Firestore's local cache.
- **Backend:**
  - stateless apart from two in-process caches: unwrapped data keys (`api/app/keys.py`) and recent sign-in checks (`api/app/security.py`, section 6.2)
  - Firestore transactions for every booking change

---

## 4. Data model (Firestore)

Firestore is the only database. Rules are in `firebase/firestore.rules`. "Backend only" means clients have no read or write access; the backend uses the Admin SDK.

### 4.1 `users/{uid}` (clients)

| Field | Type | Written by | Notes |
|---|---|---|---|
| `displayName` | string (1–40) | backend `/users/me/init` | |
| `role` | `"user"` | backend | |
| `createdAt` | timestamp | backend | |
| `prefs` | map `{avatarEnabled: true, voiceOutput: true, cameraAnalysis: false}` | backend | Not read anywhere in the code (section 11). |

Rules: the owner can read and write the doc and any one-level subcollection except `sessions`, `insightCards` and `journals`, which have their own rules.

Subcollections:

| Path | Fields | Written by | Source |
|---|---|---|---|
| `users/{uid}/consents/bookingRules` | `granted`, `grantedAt`, `noticeVersion` (must equal backend `booking_rules.VERSION` = 2) | app | `user-app/lib/data/consents_repo.dart`; checked by `POST /appointments` |
| `users/{uid}/consents/journal` | `type`, `granted`, `grantedAt`, `revokedAt`, `noticeVersion` (1) | app | Gemini topics need it (`api/app/topics.py consented`) |
| `users/{uid}/consents/journalPrompts` | same shape (version 1) | app | Writing prompts need it |
| `users/{uid}/consents/callNotice_{tid}` | `granted`, `grantedAt`, `noticeVersion` (1) | app | Video-call notice per therapist (`consents_repo.dart`) |
| `users/{uid}/private/journalLock` | `salt`, `hash` (PBKDF2-HMAC-SHA256, 32 bytes, base64), `iterations` (20,000), `digits`, `setAt`, `resetAt` (null); the PIN-reset page overwrites the doc with `{resetAt}` only | app; PIN-reset page | `user-app/lib/data/journal_lock_repo.dart`, `firebase/pin-reset/index.html` |
| `users/{uid}/private/journalPrefs` | `usedVoice` | app | |
| `users/{uid}/private/journalInsights` | `helped: {<weekStart YYYY-MM-DD>: {sig, note, entryIds, at}}` | backend | Cache for "what seemed to help" (`api/app/topics.py helped`) |
| `users/{uid}/journals/{jid}` | see 4.2 | app (+ backend for topics) | |
| `users/{uid}/journals/{jid}/photos/{pid}` | `data` (bytes ≤ 900 KB), `createdAt` | app | Create, read and delete only; no update |
| `users/{uid}/sessions/{sid}/states/{t}`, `/turns/{n}` | none | nobody | Rules only; no code writes them (section 11) |

### 4.2 Journal entry `users/{uid}/journals/{jid}`

| Field | Type / limits | Notes |
|---|---|---|
| `title` | string ≤ 120 | |
| `text` | string ≤ 20,000 | Plain text, with list markers |
| `body` | string ≤ 200,000 or null | Formatted rich-text document (bold, colours, lists, prompts) |
| `source` | `text` \| `voice` | Can't change after create (it isn't in the update field list) |
| `clientId` | string == `jid` | Id made on the phone, so retries don't duplicate |
| `createdAt` | timestamp | |
| `editedAt` | timestamp or null | |
| `version` | int | Bumped on every edit |
| `analysisStatus` | `pending` \| `done` \| `failed` \| `skipped` | The app can only set `pending` |
| `analysisAttempts` | int | Backend; `failed` after 3 attempts |
| `bookmarked` | bool | Changing only this is not an edit |
| `photos` | list ≤ 5 of `{id, thumb (bytes), w, h}` | The full photo is in `photos/{pid}` |
| `topics` | `{stressors: [≤5 str], events: [≤5 str], version, at}` | Backend only. Emotions are not extracted. |

Source: `firebase/firestore.rules` (`validEntry`), `api/app/topics.py`, `user-app/lib/data/models.dart`.

### 4.3 `therapists/{tid}`

Readable by anyone when `verificationStatus == "Verified"` and `published == true`. The owner (with 2FA) and admins can always read it. All writes go through the backend.

| Field | Type | Notes |
|---|---|---|
| `profile.fullName` | string 3–80 | Set at registration; not editable through `/therapists/me/profile` |
| `profile.title` | string 3–60 | |
| `profile.gender` | `""` \| `female` \| `male` \| `unspecified` | |
| `profile.yearsExperience` | int 0–60 or null | |
| `profile.about` | string ≤ 800 (≥ 40 to publish) | |
| `profile.specialties` | list ≤ 8 strings (≤ 30 chars each, de-duplicated) | |
| `profile.languages` | list ≤ 6 strings | |
| `profile.sessionFee` | int 1–100,000 (PKR) or null | |
| `profile.city` | string ≤ 60 | |
| `profession` | `psychiatrist` \| `clinical_psychologist` | |
| `verificationStatus` | `Draft`, `Submitted`, `Under review`, `Needs more information`, `Verified`, `Rejected`, `Expired`, `Suspended` | `api/app/security.py`. Nothing sets `Expired`: a licence running out is `licenseExpired` instead (7.12.4). |
| `published`, `publishedAt` | bool, timestamp | |
| `currentCaseId`, `submittedAt`, `verifiedAt`, `badge`, `licenseExpiry`, `decisionReason` | | `badge`: "License verified with PMDC" or "Degree verified with HEC" |
| `licenseExpired`, `hiddenByExpiry`, `renewalWaiting`, `licenseReminded` `{for, days}` | | PMDC registration running out and its renewal (7.12.4, `api/app/licenses.py`). The renewal itself (`status`, `fileId`, `fileName`, `submittedAt`, `decidedAt`, `reason`) is in `private/renewal`, readable by the therapist only |
| `statusBeforeSuspension`, `suspendedAt` | | Admin suspension |
| `schedule` | `{sessionMinutes: 30\|45\|50\|60\|90, bufferMinutes: 0\|5\|10\|15\|30, weekly: {mon..sun: [{start "HH:MM", end "HH:MM"}]}, timeOff: [{from, to} ISO dates]}` | `api/app/routers/profile.py` |
| `hasSchedule` | bool | |
| `bookingRules` | `{version, agreedAt}` | Agreement to booking policy v2 |
| `reliability` | `{sessions, broken, score (float\|null), band: new\|green\|orange\|red, updatedAt}` | Public |
| `bookingsPausedUntil` | timestamp | Reliability suspension |
| `reviews` | `{stars: [n1..n5], count, average}` | |
| `rating` | float | Same as `reviews.average` |
| `photoVersion` | int or absent | Goes up with each new profile photo; absent when there is none |
| `lastPhotoVersion` | int or absent | Kept when a photo is removed, so the next one gets a higher version and open apps fetch it |
| `createdAt`, `updatedAt` | timestamp | |

Subcollections:

| Path | Fields | Access |
|---|---|---|
| `therapists/{tid}/private/account` | `email`, `phone` | Owner reads; backend writes |
| `therapists/{tid}/private/renewal` | `status`, `fileId`, `fileName`, `submittedAt`, `decidedAt`, `reason` | Owner reads; backend writes |
| `therapists/{tid}/public/photo` | `data` (JPEG or PNG bytes, ≤ 300 KB), `mime`, `version`, `updatedAt` | Public when Verified and published; owner and admins always; backend writes |
| `therapists/{tid}/credentials/{caseId}` | `track` (PMDC\|HEC), `fields` (see 7.12.1), `cnicEncrypted`, `cnicMasked` (`12345-***-1`), `cnicHash`, `fileIds {kind: fileId}`, `status`, `submittedAt`, `previousCaseId`, `reviewer`, `openedAt`, `reason`, `checks {name: bool}`, `decidedAt` | Backend only |
| `therapists/{tid}/files/{fileId}` + `/chunks/{nnnn}` | `purpose` ("credential", or "renewal" for a renewed PMDC certificate), `kind`, `caseId`, `superseded`, `name`, `mime`, `size`, `chunkCount`, `keyVersion`, `createdAt`; chunk `{data}` | Backend only (encrypted) |
| `therapists/{tid}/availability/{YYYYMMDD-HHMM}` | `start`, `end` (UTC), `booked` (bool), `appointmentId`, `createdAt`; legacy `bookedBy` still counts as booked | Public when Verified and published; owner always; backend writes |
| `therapists/{tid}/reviews/{random hex}` | `stars` 1–5, `text` ≤ 500, `month` `YYYY-MM` | Public like the profile; backend writes |
| `therapists/{tid}/templates/{id}` | `name` (1–60), `sections` (list ≤ 12), `updatedAt`, `hidden` | Owner reads and writes (portal) |
| `therapists/{tid}/settings/notebook` | `defaultTemplate` (string ≤ 128), `updatedAt` | Owner reads and writes |

### 4.4 `appointments/{aid}`

The client and the therapist of the appointment can read it. Nobody writes it except the backend. `events` is backend only.

| Field | Type / values |
|---|---|
| `userId`, `userDisplayName`, `therapistId`, `therapistName` | strings |
| `slotId`, `start`, `end` | slot id; UTC timestamps |
| `status` | see the table below |
| `note` | string ≤ 200 (the client's request note) |
| `fee` | int (copied from `profile.sessionFee` at request time) |
| `replyBy`, `acceptedAt`, `payBy`, `confirmedAt`, `paidAt` | timestamps |
| `offer` | `{slots: [{slotId, start, end}] (≤3), note, at}` or null |
| `change` | `{by: user\|therapist, state: asked\|offered, at, slots, note, replyBy, percent, offeredAt, weightMoved, weightDeclined}` or null |
| `lockedRefund` | `{percent, until}` or null |
| `refundCap` | int percent or absent |
| `graceUntil` | timestamp or null |
| `userRescheduled`, `therapistRescheduled` | bool (each side may reschedule once) |
| `previousStart`, `movedBy`, `movedAt` | after a reschedule |
| `money` | `{paid, refund, payout, held, refundPercent, refundBy}` |
| `settledAt` | timestamp |
| `broken` | list of `{what: cancelled\|move_declined\|moved\|no_show\|ended_early, weight, at, asked, start}` |
| `uncounted` | bool (excluded from the reliability score) |
| `closedReason` | `no_answer`, `unpaid`, `offer_ended`, `declined`, `none_fit`, `move_declined`, `withdrawn`, `offer_withdrawn`, `acceptance_withdrawn`, `cancelled`, `not_taking_bookings`, `therapist_unavailable` |
| `cancelledBy` (`user`\|`therapist`\|`system`), `cancelledAt`, `cancelReason`, `rejectMessage`, `moveRejectMessage` | why a request, or a reschedule request, was declined |
| `roomName` (`appt-<aid>`), `readyAt`, `startedAt`, `roomClosedAt` | |
| `presence` | `{user: bool, therapist: bool}` (from LiveKit) |
| `userJoinedAt`, `therapistJoinedAt`, `togetherAt`, `userLeftAt`, `therapistLeftAt` | `togetherAt`: both in the call for the first time |
| `endRequest` | `{state: asked\|declined\|agreed, at, until, answeredAt}` |
| `earlyEnd` | `{minutes, state: agreed\|client_left\|walked_out (legacy: asked\|settled), at, percent, weight, refund}` |
| `endedAt`, `endedBy` (`therapist`\|`system`) | |
| `noShowBy` (`user`\|`therapist`\|`both`\|`unknown`), `noShowAt` | |
| `reminders` | `{day, soon}` timestamps |
| `rating`, `ratedAt` | int 1–5 |
| `notebookId`, `sessionNumber` | set when paid |
| `createdAt`, `updatedAt` | |

**Appointment statuses** (`api/app/appointments.py`):

| Status | Meaning | Entered by |
|---|---|---|
| `Pending` | Client requested a slot; slot held | `POST /appointments` |
| `Offered` | Therapist offered 1–3 other times; all held | `POST /{aid}/offer` |
| `Accepted` | Agreed; waiting for payment | `accept`, or the client picks an offered time |
| `Confirmed` | Paid (booked) | `POST /{aid}/pay` |
| `Ready` | Join window open (10 min before) | ticker or first `join` |
| `In progress` | Both people have joined at least once | LiveKit attendance; or the ticker at the grace check if both had joined |
| `Completed` | Ended | `end`, `end-answer` yes, ticker auto-end or walk-out |
| `No-show` | Not both present 15 min after the start | ticker |
| `Cancelled` | Withdrawn, expired, cancelled, declined offer | various |
| `Rejected` | Therapist declined the request | `POST /{aid}/reject` |

`appointments/{aid}/events/{id}`: `{type: join|leave|room_closed|ended|end_asked, who, at, source: poll|webhook|api|ticker}`.

### 4.5 Other collections

| Collection | Fields | Access | Source |
|---|---|---|---|
| `payments/{aid}-{advance\|refund\|payout}` | `appointmentId`, `userId`, `therapistId`, `kind`, `amount`, `method: "easypaisa_demo"`, `demo: true`, `at`, (`dueBy`, `percent` for refunds) | Backend only | `api/app/payments.py` |
| `notebooks/{tid}_{uid}` | `therapistId`, `clientId`, `clientDisplayName`, `pinnedSummaryEnc`, `keyVersion`, `tags`, `createdAt`, `lastOpenedAt`, `lastEditedAt`, `pinnedUpdatedAt`, `pinnedVersionAt` | Backend only | `api/app/notebooks.py` |
| `notebooks/{nid}/pages/{pid}` | `type: session\|free`, `appointmentId` (session page id = appointment id), `sessionStart`, `sessionNumber`, `title`, `template`, `tags`, `contentEnc`, `keyVersion`, `status: draft\|finalized`, `edited`, `rev`, `addendaCount`, `lastVersionAt`, `finalizedAt`, `createdAt`, `updatedAt` | Backend only | |
| `…/pages/{pid}/addenda/{id}` | `textEnc`, `createdAt` | Backend only | |
| `…/pages/{pid}/versions/{id}` | `contentEnc`, `title`, `savedAt` (free pages only) | Backend only | |
| `notebooks/{nid}/followUps/{fid}` | `textEnc`, `done`, `sourcePageId`, `donePageId`, `createdAt`, `doneAt` | Backend only | |
| `notebooks/{nid}/summaryVersions/{id}` | `textEnc`, `savedAt` | Backend only | |
| `shares/{uid}_{tid}_{itemType}_{itemRef}` | `userId`, `therapistId`, `itemType: journal\|insightCards\|trends`, `itemRef` (journal id, or `all`), `sharedAt`, `revokedAt` | Client creates, revokes and re-shares (rules check the entry exists and the therapist is Verified); a Verified therapist reads active ones; no delete | `firebase/firestore.rules` |
| `notifications/{id}` | `recipientId`, `type`, `payload`, `createdAt`, `readAt` | Recipient reads; may update `readAt` only | `api/app/appointments.py notify` |
| `auditLog/{id}` | `actorId`, `actorRole`, `actorName`, `action`, `targetType`, `targetId`, `targetLabel`, `reason`, `evidencePath`, `extra`, `at` | Admin reads; backend writes | `api/app/audit.py` |
| `config/app` | optional `joinWindowMin` (default 10), `graceMin` (default 15) | Any signed-in person reads | `api/app/appointments.py` |
| `config/heartbeat` | `at`, `downFrom`, `downTo` (ticker gaps > 5 min) | Readable by signed-in people (rule on `config/*`) | |
| `mfa/{uid}` | `pendingSecretEnc`, `secretEnc`, `enrolled`, `enrolledAt`, `lastStep`, `failures`, `lockedUntil`, `backupCodes` (SHA-256 hashes), `usedBackupCodes`, `lastVerifiedAt` | Backend only | `api/app/routers/auth_mfa.py` |
| `keys/{ownerId}` | `wrapped` (data key wrapped by MASTER_KEY), `keyVersion`, `createdAt` | Backend only | `api/app/keys.py` |
| `evidence/{caseId}` + `files/{id}/chunks` | `therapistId`, `caseId`; encrypted file metadata and chunks | Backend only | `api/app/routers/admin.py` |
| `identities/{cnicFingerprint \| account-<tid>}` | `therapistIds`, `suspensions: [{nth, from, until, score, broken, therapistId}]` | Backend only | `api/app/reliability.py` |
| `guidance/{gid}` (+ `rules`, `flags`) | `therapistId`, `userId`, `status`, …; rules `active` | Rules allow reads; only admin suspend updates them; **nothing creates them** | `firebase/firestore.rules`, `api/app/routers/admin.py` |

**Indexes** (`firebase/firestore.indexes.json`):
- composite `notifications(recipientId ASC, createdAt DESC)`
- single-field `journals.analysisStatus` (collection and collection-group)

**Relationships:**
- `appointments.userId → users`, `appointments.therapistId → therapists`, `appointments.slotId → therapists/{tid}/availability`
- `notebooks` id = `therapistId_clientId`; session page id = appointment id
- `shares` link `users ↔ therapists`
- `payments` id = appointment id + kind
- credentials case ↔ files (`fileIds`, `caseId`)
- `identities` ↔ therapists via the CNIC fingerprint

---

## 5. API

The base URL is the backend root. Every endpoint except `/health`, `/therapists/register` and `/webhooks/livekit` needs `Authorization: Bearer <Firebase ID token>`.

**Auth dependencies** (`api/app/security.py`):

| Dependency | Who passes |
|---|---|
| `signed_in` | any valid token |
| `app_user` | `role=user` |
| `staff_pre_mfa` | therapist or admin, email verified (re-checked against Auth if the token is stale), no 2FA needed |
| `staff` | `staff_pre_mfa` + `mfa` claim |
| `therapist` | `staff` + role therapist + `therapists/{uid}` exists + not `Suspended` |
| `verified_therapist` | `therapist` + `Verified` |
| `admin` | `staff` + role admin |
| `participant` | `app_user`, or a therapist (any non-suspended status; not necessarily Verified) |

Errors:
- 401 for a bad or revoked token
- 403 for the wrong role or status
- 404 when the item is missing or not yours
- 409 for policy refusals (`booking.Refused` → 409 with the message)
- 400 or 422 for validation

**Timing:** every response carries a `Server-Timing` header (sign-in check, the rest, total), and requests over 1.5 s are logged (`api/app/main.py`).

### 5.1 Module 1: Health and users

| Method | Path | Auth | Input | Output |
|---|---|---|---|---|
| GET | `/health` | none | none | `{ok: true}` |
| POST | `/users/me/init` | `signed_in` | `{displayName 1–40}` | `{role: "user"}`; 409 if the account already has another role |

### 5.2 Module 1: Two-step sign-in (`api/app/routers/auth_mfa.py`)

| Method | Path | Auth | Input | Output |
|---|---|---|---|---|
| GET | `/auth/mfa/status` | `staff_pre_mfa` | none | `{enrolled, backupCodesLeft, sessionVerified}` |
| POST | `/auth/mfa/setup` | `staff_pre_mfa` | none | `{otpauthUri, secret}`; 409 if already enrolled |
| POST | `/auth/mfa/enable` | `staff_pre_mfa` | `{code}` | `{backupCodes [10], customToken}` |
| POST | `/auth/mfa/verify` | `staff_pre_mfa` | `{code}` (6 digits or backup code) | `{customToken, usedBackupCode, backupCodesLeft?}`; 400 wrong; 429 locked |
| POST | `/auth/mfa/signout-everywhere` | `staff` | none | `{ok}` (revokes refresh tokens) |
| POST | `/auth/mfa/backup-codes` | `staff` | `{code}` (fresh TOTP) | `{backupCodes}` |

### 5.3 Module 12: Therapist registration, application and credentials (`api/app/routers/therapists.py`)

| Method | Path | Auth | Input | Output |
|---|---|---|---|---|
| POST | `/therapists/register` | none | `{fullName 3–80, email, password 12–128, phone ^\+?[\d ]{10,16}$, profession}` | `{uid}` (201); 409 if the email exists |
| GET | `/therapists/me/application` | `therapist` | none | `{verificationStatus, profession, case{id, track, fields, cnicMasked, status, reason (Needs info/Rejected only), submittedAt, decidedAt}, files[], requiredFiles, optionalFiles, maxUploadBytes}` |
| POST | `/therapists/me/credentials/files` | `therapist` (status Draft or Needs info) | multipart `kind`, `file` (PDF/JPG/PNG by magic bytes, ≤ 3 MB) | `{id, kind, name, size, mime}` (201) |
| POST | `/therapists/me/credentials` | `therapist` (Draft or Needs info) | `{cnic "12345-1234567-1", pmdc{…} \| hec{…}}`; all required files uploaded | `{caseId, status: "Submitted"}` (201) |
| POST | `/therapists/me/renewal` | `therapist` (Verified psychiatrist, from 60 days before expiry) | multipart `file`: the renewed PMDC certificate (same checks as the credential files) | `{status}` (201); 409 when a renewal can't be sent now; 400 for a wrong file (audit logged) |
| GET | `/therapists/free-around` | `app_user` | `at` (datetime), `exclude` | `{therapists: [≤5 {therapistId, name, title, fee, slotId, start, end}]}`: the bookable therapist slot closest to `at` within ±24 h |

### 5.4 Module 10: Therapist profile, schedule, rules, publish (`api/app/routers/profile.py`, prefix `/therapists/me`)

| Method | Path | Auth | Input | Output |
|---|---|---|---|---|
| PUT | `/therapists/me/profile` | `therapist` | `ProfileIn` (section 4.3 limits) | `{ok, live}`; 400 if a published profile would become incomplete |
| PUT | `/therapists/me/schedule` | `therapist` | `{sessionMinutes, bufferMinutes, weekly, timeOff}` (rules in 7.10.2) | `{schedule, created, removed, updated, booked, freeSlots, bookedOutsideSchedule, windowDays: 28}` |
| POST | `/therapists/me/booking-rules` | `therapist` | none | `{version: 2}` (audit logged) |
| GET | `/therapists/me/reliability` | `therapist` | none | `{sessions, broken, score, band, items[], minSessions 10, days 90, suspension, pastSuspensions}` |
| POST | `/therapists/me/publish` | `therapist` | `{published: bool}` | `{published}`. Publishing needs `Verified`, a complete profile and agreed rules (403/400). |
| POST | `/therapists/me/photo` | `therapist` | multipart `file`: JPG or PNG by its header, ≤ 300 KB, each side 128–1024 px | `{photoVersion}`; 400 for a wrong file (audit logged) |
| DELETE | `/therapists/me/photo` | `therapist` | none | `{photoVersion: null}` (audit logged) |

### 5.5 Module 10: Appointments (`api/app/routers/appointments.py`)

| Method | Path | Auth | Input | Output / effect |
|---|---|---|---|---|
| POST | `/appointments` | `app_user` | `{therapistId, slotId, note ≤200}` | `{appointmentId, status: Pending}` (201). 404 if the therapist isn't bookable; 428 if the booking rules aren't agreed at version 2; 409 if the slot is taken or the client is busy then. |
| POST | `/appointments/{aid}/pick` | `app_user` (own) | `{slotId}` | Picks an offered time → `Accepted`, or accepts a therapist's reschedule → `Confirmed` |
| POST | `/appointments/{aid}/decline-offer` | `app_user` (own) | none | Offer → `Cancelled` (`none_fit`); declines a reschedule offer (see 7.10.3) |
| POST | `/appointments/{aid}/pay` | `app_user` (own) | `{amount}` (must equal fee) | `{status: Confirmed, paid}`; a repeat tap is idempotent |
| POST | `/appointments/{aid}/reschedule` | `app_user` (own) | `{slotId, expect?}` | Client's reschedule request `{status, replyBy, lockedPercent}` |
| GET | `/appointments/{aid}/options` | `participant` (own) | none | What cancel/reschedule would do now (client: refund, timeline; therapist: score effects) |
| POST | `/appointments/{aid}/cancel` | `participant` (own) | `{reason ≤200, expect?}` | Client: `{status, refund}`; therapist: `{status, weight}` |
| POST | `/appointments/{aid}/withdraw` | `participant` (own) | none | Withdraws a request, offer, acceptance or open change |
| POST | `/appointments/{aid}/accept` | `verified_therapist` (own) | none | Pending → Accepted, or accepts a client's reschedule |
| POST | `/appointments/{aid}/reject` | `therapist` (own; **not** required to be Verified) | `{message ≤200}` | Pending → Rejected, or declines a client's reschedule |
| POST | `/appointments/{aid}/offer` | `verified_therapist` (own) | `{slotIds 1–3 unique, note}` | Pending → Offered, or answers a client's reschedule with other times |
| POST | `/appointments/{aid}/propose` | `verified_therapist` (own) | `{slotIds 1–3, note, expect?}` | Therapist-initiated reschedule of a booked session |
| POST | `/appointments/{aid}/join` | `participant` (own) | none | `{url, token, room, identity, side, otherIdentity, otherName, status, start, end, expiresInSec: 900}`; 409 outside the window or status; 503 if video is unavailable |
| POST | `/appointments/{aid}/presence` | `participant` (own) | none | `{appointmentId, status, presence, userJoinedAt, therapistJoinedAt, roomClosedAt, end}` (synced from LiveKit) |
| POST | `/appointments/{aid}/end` | `verified_therapist` (own) | none | `{status: Completed, roomClosed, early}` or `{status: "asked", until}`; 409 refusals (7.10.5) |
| POST | `/appointments/{aid}/end-answer` | `app_user` (own) | `{agreed: bool}` | `{state: declined}` or `{state: agreed, status: Completed}` |
| POST | `/appointments/{aid}/rating` | `app_user` (own) | `{stars 1–5, text ≤500}` | `{rating}`; 409 unless Completed and unrated |

### 5.6 Module 11: Clients and shared records (`api/app/routers/clients.py`)

| Method | Path | Auth | Output |
|---|---|---|---|
| GET | `/clients` | `verified_therapist` | `{clients: [{uid, displayName, sessions, lastSession, nextSession, clientSince, shared{journals, newJournals, insightCards, trends}, ratings{count, average}, notebookId}]}` |
| GET | `/clients/shares/recent?days=1..60` (default 7) | `verified_therapist` | `{shares: [{clientUid, clientName, itemType, sharedAt, title, journalId}]}` |
| GET | `/clients/{uid}` | `verified_therapist` | Summary + `notebookId`, `pinnedSummary`, `journals[]` (title, excerpt), `entries[]` (the 5 newest shared entries in full, same shape as the next row), `categories`, `sessionsList` |
| GET | `/clients/{uid}/journals/{jid}` | `verified_therapist` | `{id, title, text, body, photos[{id,w,h}], createdAt, editedAt, sharedAt, insights{stressors, events}}`; 404 unless actively shared |
| GET | `/clients/{uid}/journals/{jid}/photos/{pid}` | `verified_therapist` | JPEG bytes, `Cache-Control: private, no-store` |

A "client" here is anyone the therapist accepted at least once (a booked status, or Cancelled with `confirmedAt`), or anyone who shared something with them.

### 5.7 Module 11: Notebooks (`api/app/routers/notebooks.py`, all `verified_therapist`, own notebooks only)

| Method | Path | Input | Output |
|---|---|---|---|
| GET | `/notebooks` | none | `{notebooks: [{id, clientDisplayName, pageCount, sessionPages, editedPages, openFollowUps, tags, createdAt, lastEditedAt, lastOpenedAt}]}` |
| GET | `/notebooks/search-text` | none | `{entries: [{notebookId, pageId, title, text, tags, updatedAt}]}`: decrypted plain text of everything, for search in the browser |
| GET | `/notebooks/{nid}` | none | Notebook with `pinnedSummary`, `pages` (meta), `followUps`; sets `lastOpenedAt` |
| GET | `/notebooks/{nid}/pages/{pid}` | none | Page meta + `content` (HTML), `addenda`, `followUps {added, carried}` |
| PUT | `/notebooks/{nid}/pages/{pid}` | `{content ≤200,000, title?, tags?, template?, rev?}` | `{rev, savedAt}`; 409 if finalized or the rev doesn't match |
| POST | `/notebooks/{nid}/pages` | `{title 1–80, template?, tags, content}` | `{id}` (free page) |
| POST | `/notebooks/{nid}/pages/{pid}/finalize` | none | `{status: finalized}` (session pages only, after the start) |
| POST | `/notebooks/{nid}/pages/{pid}/addenda` | `{text 1–4000}` | `{id, createdAt}` (finalized pages only) |
| GET | `/notebooks/{nid}/pages/{pid}/versions` | none | `{versions: [{id, title, savedAt}]}` |
| GET | `/notebooks/{nid}/pages/{pid}/versions/{vid}` | none | `{id, title, savedAt, content}` |
| PUT | `/notebooks/{nid}/summary` | `{text ≤2000}` | `{savedAt}` |
| GET | `/notebooks/{nid}/summary/versions` | none | `{versions: [{id, savedAt, text}]}` |
| POST | `/notebooks/{nid}/followups` | `{text 1–200, pageId?}` | `{id}` |
| PATCH | `/notebooks/{nid}/followups/{fid}` | `{done?, text?, pageId?}` | `{ok}` |
| DELETE | `/notebooks/{nid}/followups/{fid}` | none | `{ok}` |

### 5.8 Module 8: Journal (`api/app/routers/journals.py`, `api/app/routers/voice.py`)

| Method | Path | Auth | Input | Output |
|---|---|---|---|---|
| POST | `/journals/{jid}/analyze` | `app_user` | none | `{status, topics, reason?}`; analyses the caller's pending entry |
| POST | `/journals/prompts` | `app_user` + journal and prompts consent | `{title ≤120, text ≤20,000, photos[≤5] base64 JPEG ≤1.2 MB}` | `{prompts: [2–3 questions]}`; 403 without consent; 503 if busy or no key |
| POST | `/journals/insights/helped` | `app_user` | `{start, end}` (tz-aware, 6–8 days apart) | `{note, entryIds}` |
| WS | `/journals/listen` | Bearer token in the WS `authorization` header; role `user` | Binary PCM 16 kHz mono 16-bit frames (≤ 64 KB); text `{"type": KeepAlive\|Finalize\|CloseStream}` | `{"partial"}`, `{"final"}`, `{"done": true}`. Close codes 4401 (not signed in), 4403 (not a client), 4503 (unavailable). Session cap 11 min. |

### 5.9 Module 12: Admin (`api/app/routers/admin.py`, all `admin`)

| Method | Path | Input | Output |
|---|---|---|---|
| GET | `/admin/cases?bucket=waiting\|needs_info\|done` | none | `{cases: [{therapistId, name, profession, status, submittedAt, decidedAt, documents{have, required}}], counts}`; `counts` includes `renewals` |
| GET | `/admin/cases/{tid}` | none | Full case with the **decrypted CNIC**, contact email/phone, files and evidence list. Opening a `Submitted` case moves it to `Under review` (audit logged). |
| GET | `/admin/therapists/{tid}/files/{fid}` | none | Decrypted file bytes (`no-store`); audit logged "Viewed document" |
| POST | `/admin/cases/{tid}/evidence` | multipart `file` | `{id, name, mime}` (encrypted; audit logged) |
| GET | `/admin/cases/{tid}/evidence/{eid}` | none | Decrypted evidence bytes |
| GET | `/admin/renewals`, `/admin/renewals/{tid}` | none | PMDC renewals waiting; one with its file and registration fields |
| POST | `/admin/renewals/{tid}/decision` | `{approve, reason 5–1000, registerChecked, licenseExpiry?}` | `{status, published?}`; approving needs the register check and a date later than the current one |
| POST | `/admin/cases/{tid}/decision` | `{decision: Verified\|Needs more information\|Rejected, reason 5–1000, checks{}, licenseExpiry?}` | `{status}`; Verified needs ≥1 evidence file, and psychiatrists need a future `licenseExpiry` |
| GET | `/admin/therapists?status=` | none | `{therapists: [{therapistId, name, profession, verifiedWith, verifiedAt, status, licenseExpiry, licenseExpired, published, rating}]}` (default statuses Verified, Suspended, Expired) |
| POST | `/admin/therapists/{tid}/suspend` | `{reason 5–1000}` | `{status: Suspended, appointmentsCancelled}` |
| POST | `/admin/therapists/{tid}/restore` | `{reason}` | `{status}` (the status from before the suspension) |
| GET | `/admin/audit?limit=1..200&before=` | none | `{entries: [...], next}` |

### 5.10 Module 10: Webhooks

| Method | Path | Auth | Notes |
|---|---|---|---|
| POST | `/webhooks/livekit` | LiveKit signature (`Authorization` header verified with API key/secret) | Handles `participant_joined`, `participant_left`, `room_finished`; 401 bad signature; 503 if video isn't configured |

---

## 6. Authentication and security

### 6.1 Sign-up and login

| | Clients (app) | Therapists (portal) | Admins |
|---|---|---|---|
| Sign-up | Firebase `createUserWithEmailAndPassword`, then `/users/me/init` | `POST /therapists/register` (backend creates the Auth user, role claim, `therapists/{uid}` Draft and `private/account`), then sign-in and `sendEmailVerification` | `api/scripts/create_admin.py` only |
| Password rule | ≥ 8 characters (sign-up form validator in `auth_screens.dart`; `weak-password` message in `auth_repo.dart`) | ≥ 12 characters (portal `Join.jsx` and backend `RegisterIn` 12–128) | Prompted in the CLI; rule **unclear** |
| Email verification | Not required by the app or backend for clients (**no check found**) | Required (`staff_pre_mfa`; `/verify-email` page) | Required |
| 2FA | None | TOTP (authenticator app) + 10 backup codes, required | Same |
| Login errors | Never say which credential was wrong (`auth_repo.dart signInMessage`) | "Email or password is incorrect."; after 5 wrong passwords for an email, that browser waits 5 minutes (localStorage, `SignIn.jsx`); Firebase rate limiting also applies | Same as therapists |
| Password reset | `sendPasswordResetEmail` (Forgot screen) | `sendPasswordResetEmail` (`/forgot`) | Same |

### 6.2 Sessions and tokens

- Every API call needs a Firebase ID token, verified with revocation checking and a 10 s clock-skew allowance (`security.py`).
- **Reads reuse a recent check:** for clients and therapists, a GET may reuse the same token's revocation check and account document for up to 60 seconds (`AUTH_CACHE_SECONDS`), never past the token's expiry.
  - Every other method checks afresh and drops that person's remembered checks.
  - An admin change (verify, suspend, restore) drops everyone's, so a suspension by an admin takes effect at once.
  - A change made outside the API process can take up to 60 seconds to reach reads.
- **2FA:**
  - `/auth/mfa/verify` or `/enable` returns a Firebase **custom token** with the claim `mfa: true`.
  - The portal calls `signInWithCustomToken` (`MfaVerify.jsx`, `MfaSetup.jsx`).
  - Firestore rules and the API both require `email_verified == true` and `mfa == true` for therapists and admins.
- **TOTP details** (`api/app/mfa.py`):
  - 30 s step, accepts ±1 step, refuses steps ≤ `lastStep` (no reuse).
  - Secrets are AES-GCM encrypted with the owner's data key.
  - Backup codes look like `xxxx-xxxx` (alphabet without look-alikes), are stored as SHA-256(uid:code) and work once.
  - After 5 wrong codes, 2FA pauses for 5 minutes (429).
  - Each try runs in a Firestore transaction (`auth_mfa.py _attempt`), so guesses sent at the same moment are counted one by one and a code can't be used twice.
- **Portal idle timeout:** sign-out after 15 minutes without mouse, keyboard, click, scroll or touch (`session.jsx`).
- **Sign out everywhere:** revokes refresh tokens (`/auth/mfa/signout-everywhere`). Admin suspension also revokes the therapist's tokens.
- `recent_auth()` (sign-in within 5 minutes) exists in `security.py` but **is not used by any endpoint** (grep found no caller).
- **LiveKit tokens:** room-scoped, 15-minute TTL, identity `user-<uid>` or `therapist-<uid>`, `can_update_own_metadata=False`. The server removes anyone else who joins.

### 6.3 Roles and permissions (Firestore rules summary, `firebase/firestore.rules`)

| Data | Client | Therapist (2FA) | Admin (2FA) | Public |
|---|---|---|---|---|
| `users/{uid}` and own subcollections | own: read/write (journals per 4.2) | none | none | none |
| `therapists/{tid}` | read if Verified and published | own: read | read | read if Verified and published |
| availability, reviews | read (published) | own | none (no rule; **unclear** whether intended) | read (published) |
| profile photo (`public/photo`) | read (Verified and published) | own: read | read | read (Verified and published) |
| templates, settings | none | own: read/write | none | none |
| `appointments` | own: read | own: read | none | none |
| `shares` | own: create/revoke/re-share/read | Verified: read active ones addressed to them | none | none |
| `notifications` | own: read, update `readAt` | same | same | none |
| `auditLog` | none | none | read | none |
| `config/*` | read | read | read | none |
| notebooks, mfa, keys, evidence, payments, identities, credentials, files, events | none | none | none | none |

**Backend role checks:**
- therapists can't reach `/admin/*`
- admins never reach notebooks (only `verified_therapist`)
- clients reach only their own appointments and journals
- therapists read journal text only through active shares

### 6.4 What is encrypted

Envelope encryption is in `api/app/crypto.py` and `api/app/keys.py`:
- Each owner has a 256-bit data key.
- The key is stored wrapped by `MASTER_KEY` in `keys/{ownerId}`.
- Unwrapped keys live only in process memory.
- Encryption is AES-256-GCM with a 12-byte nonce, bound to a context string (usually the document path).

| Data | Encrypted? | Key |
|---|---|---|
| Notebook pages, versions, addenda, follow-ups, pinned summary and its versions | Yes | therapist's key |
| CNIC (in the credential case) | Yes (+ masked copy + HMAC fingerprint) | therapist's key / MASTER_KEY-derived HMAC |
| Credential files and admin evidence files | Yes (chunked ≤ 900 KB) | therapist's key |
| TOTP secrets | Yes | owner's key |
| Backup codes | Hashed (SHA-256), not encrypted | none |
| Journal PIN | Hashed on the phone (PBKDF2-HMAC-SHA256, 20,000 rounds, random salt) | none |
| Journal entries, photos, topics | **Not encrypted** by the app (stored as plain Firestore data, protected by rules only) | none |
| Appointments, notifications, profiles and profile photos, reviews, shares | Not encrypted | none |

Other measures:
- Public slots never name the client (`booked: true` + appointment id; `api/scripts/migrate_slots.py` converted the old `bookedBy`).
- Public reviews carry no name or id, only the month.
- Profile photos are redrawn in the browser before upload, which drops hidden file data such as where the photo was taken (`therapist-portal/src/lib/photo.js`).
- The audit log records client targets by id only.
- Admin file views send `Cache-Control: no-store`.
- Voice audio and words are not stored or logged by the backend.
- The Gemini and Deepgram keys are only on the backend.
- CORS: origins from `CORS_ORIGINS`, headers `Authorization` and `Content-Type`, no credentials.

### 6.5 Attacks and how EmpathOS stops them

Every test named here can be run on its own, without internet:

```
cd api
.venv\Scripts\python -m pytest tests/unit/test_security.py -v
cd ..\therapist-portal
npx vitest run src/security.test.jsx
```

| Attack | What it is | How it is stopped | Test |
|---|---|---|---|
| SQL injection | Typing database commands into a field | There is no SQL database. Firestore receives values, never query text. | `test_sql_and_nosql_injection_in_ids`, `test_injection_text_is_stored_as_plain_text` |
| NoSQL injection | Sending an object or a path instead of an id, to reach other data | Every id in a URL or a request must match `[A-Za-z0-9_-]` (`protect.py DocId`, `safe_ids`) and request types are checked by Pydantic | `test_nosql_path_injection_cannot_reach_another_document` |
| XSS (cross-site scripting) | Getting a script to run in someone else's page | React shows text as text; notes are read through the editor's allowed elements; raw HTML is never inserted. Second barrier: a Content Security Policy that runs only the portal's own scripts (`therapist-portal/security.js`) | `security.test.jsx` (4 tests), `test_stored_xss_is_returned_as_data_never_as_a_page` |
| CSRF (cross-site request forgery) | Another website using your signed-in browser to act as you | Sign-in is a token in the `Authorization` header, not a cookie, so browsers never send it by themselves. CORS allows only the portal's address. | `test_csrf_…`, `test_cors_only_allows_the_portal` |
| Clickjacking | Showing the portal inside an invisible frame on another site | `X-Frame-Options: DENY` and `frame-ancestors 'none'` on the portal and the API (`firebase.json`, also used by `npm run serve`) | `test_clickjacking_headers`, `security.test.jsx` |
| Brute force | Guessing 2FA codes | 5 wrong codes pause 2FA for 5 minutes, counted in a transaction; 20 tries a minute per address. Passwords: Firebase's own throttling, plus the portal's 5-try wait | `test_brute_force_…` (2 tests) |
| Replay | Using a code or message a second time | A TOTP step and a backup code work once | `test_replay_one_backup_code_used_many_times_at_once` |
| Forged or stolen session | Making up a token, or using an old one | Firebase's signature is checked on every call; sessions can be ended everywhere; 15-minute idle sign-out | `test_forged_tokens_are_refused`, `test_session_token_stops_working_…` |
| IDOR (broken access control) | Changing an id to open someone else's record | Every route checks ownership on the server and answers 404; Firestore rules deny by default | `test_idor_another_clients_appointment`, `tests/system/test_02` |
| Privilege escalation | Making yourself a therapist or admin | Roles and the `mfa` mark are set only by the backend, in the signed token | `test_privilege_escalation` |
| Mass assignment | Sending extra fields such as `status` or `fee` | Only the fields a route names are read | `test_mass_assignment_extra_fields_are_ignored` |
| Parameter tampering | Changing the price | The server compares the amount with the stored fee | `test_price_tampering` |
| Race condition | Two people booking one slot at once | Firestore transactions | `test_race_condition_two_clients_one_slot` |
| DoS (flooding) | Sending huge numbers of requests, or huge ones | 600 requests a minute per address, 10 sign-ups an hour, 10 MB a request (429 and 413) | `test_flooding_…`, `test_mass_fake_sign_ups_are_limited`, `test_oversized_requests_are_refused` |
| Malicious upload, path traversal | Uploading a program as a picture, or `../../file` | The type is read from the file's first bytes, 3 MB at most; files are stored encrypted under random ids, never on disk by name | `test_harmful_uploads` |
| Database theft | Reading copied data | AES-256-GCM for notes, credentials, CNICs and 2FA secrets (6.4) | `test_a_stolen_database_has_no_readable_notes_or_documents` |
| Man in the middle | Reading traffic on the way | HTTPS to Firebase, LiveKit and the public backend address; release builds of the app don't allow plain http | none |
| Information disclosure | Learning how the system works from it | `/docs` is off; errors carry no internals; sign-in never says which part was wrong | `test_the_list_of_endpoints_is_not_public`, `test_errors_do_not_show_internals` |
| Forged webhook | Pretending to be the video service | LiveKit's signature is checked | `test_fake_video_webhook` |
| Secrets in the code | Finding keys in the repository | Keys are in `api/.env`, which git ignores | `test_no_secrets_in_the_code` |
| Known holes in packages | Using a published weakness | Scanned on 2026-12-17 with `pip-audit` and `npm audit`: none known after updating | run both again |
| Command injection, XXE, unsafe deserialization, SSRF | Making the server run commands, read XML tricks, load objects, or fetch an address | The code has none of these features: no shell commands, XML, pickled data or user-supplied links | none |

**Not covered, and what a real launch would need:**
- **Large distributed floods (DDoS):** need the hosting provider's protection. The limits here are per address and in one process's memory.
- **AI cost abuse:** no daily limit per client on Gemini or Deepgram.
- **App copies:** the APK is signed with a debug key; a release key is needed. Screenshots and phone backups are not blocked.
- **Uploads:** PDFs are not scanned for scripts or viruses.
- **Prompt injection:** AI answers are filtered and can't change data, but the client's text isn't marked off from the instructions in any special way.
- **Shared computers:** a note that hasn't been saved yet stays in the browser's storage, unencrypted.
- **Account discovery:** therapist sign-up says when an email is already registered.
- **People:** phishing and a stolen unlocked phone can't be solved in code. 2FA helps therapists and admins with the first.

---

## 7. Features by module

This section follows the 13 modules of the SDS (`files/EmpathOS_SDS_Documentation.pdf`, section 1.7). The numbers match: 7.1 is Module 1, 7.13 is Module 13. Section 1.3 shows every module's status and where its endpoints, data and screens are.

### 7.1 Module 1: Account, Profile and Safety Hub

**Status: partly built.** Accounts, roles, two-step sign-in and consents work. The Safety Hub is only a sheet of emergency numbers.

#### 7.1.1 Accounts, sign-in and consents

- **Sign-up, login, password reset, 2FA and sessions:** see sections 6.1 and 6.2. **Roles:** section 1.1.
- **Consents** are separate documents under `users/{uid}/consents` (section 4.1): the booking rules, the journal notice, writing prompts and the video-call notice per therapist.
- **Portal Settings** (`Settings.jsx`, also `/admin/settings`):
  - **Sign-in:** 2FA status and new backup codes (needs a code).
  - **Sessions:** sign out everywhere.
  - **Verification:** status, for therapists.

#### 7.1.2 Home and Me (app)

- **Home** (`home_screen.dart`): three cards (Find a therapist, My sessions with the upcoming count, Journal with this week's count). The code comment says "the full Home dashboard, M3, comes later".
- **Me** (`me_screen.dart`): How booking works, Notifications (unread count), Sign out.
- **Bottom nav** (`ui/main_nav.dart`): Home, Journal, Therapists (with a waiting badge), Me.

#### 7.1.3 Safety Hub (app)

- `safety_sheet.dart` opens from the shield button in the app's page header, the journal and the session page. In a call the button shows only while the client is alone (waiting, or the therapist dropped out).
- It lists Rescue 1122 and Police 15, and a tap opens the phone's dialler. In a call it also offers "Leave the call".

#### 7.1.4 Not built

- personal contacts and Anchor Cards
- editing the client's display name, and the avatar, voice output and camera analysis settings (`users.prefs` is written but never read)
- withdrawing a consent from the app
- deleting an account

### 7.2 Module 2: AI Companion Voice Sessions

**Status: not built.**

- The Firestore rules have paths for companion sessions (`users/{uid}/sessions/{sid}/states` and `/turns`), but no code uses them.
- The Deepgram voice relay exists, but only for journal entries (7.8).

### 7.3 Module 3: Avatar Expression and Lip-Sync

**Status: not built.** Only the unused `users.prefs.avatarEnabled` value exists.

### 7.4 Module 4: Multimodal Emotion Analysis and Fusion

**Status: not in this version yet.** The "Emotion trend" chart in the portal shows example values (7.9).

### 7.5 Module 5: Dual-RAG and Response Engine

**Status: not built.** Gemini is used only for the journal (7.8).

### 7.6 Module 6: Crisis Detection and Support-First Response

**Status: not built.** No text is scanned for crisis language. The emergency numbers (7.1.3) are opened by the client.

### 7.7 Module 7: Therapist Guidance

**Status: not built.**

- The Firestore rules cover a `guidance` collection (with `rules` and `flags`), but nothing creates or shows guidance.
- Suspending a therapist ends any guidance documents (`api/app/routers/admin.py`).

### 7.8 Module 8: Journaling and Daily Reflection

**Status: built.**

Files: `user-app/lib/features/journal/*`, `user-app/lib/data/journal_*`, `api/app/topics.py`, `api/app/routers/journals.py`, `api/app/routers/voice.py`.

- **Entries:**
  - Title ≤ 120 and rich text: bold, colours, lists and inserted prompts (`rich/rich_doc.dart`, `rich_controller.dart`). Plain text ≤ 20,000.
  - Up to 5 photos, compressed on the phone (≤ 1600 px, ~850 KB; Firestore allows ≤ 900 KB), with thumbnails on the entry.
  - **Camera** (`journal_camera_screen.dart`): the app's own screen, with a cross to leave without a photo, switch camera, then "Retake" or "Use photo". If the camera isn't allowed it says so and offers "Open settings". The camera's file is deleted once the photo is read.
  - Bookmarks. Written directly to Firestore, so saves work offline.
- **Privacy notice:** the journal notice (naming Gemini) is accepted before the first entry. Without the consent, analysis is `skipped`.
- **Voice entry:**
  - The mic is streamed through the backend to Deepgram Nova-3, English, with live partial and final words.
  - The app stops at 10 min (backend cap 11 min). No audio is stored, and `source = voice`.
  - If `DEEPGRAM_API_KEY` is missing or unreachable, the socket closes with 4503 and the app shows "unavailable".
- **Topics (Gemini):**
  - After a save the app calls `/journals/{jid}/analyze`; a sweep every 5 minutes handles leftovers (20 per run).
  - Output is up to 5 stressors and 5 events, 1–4 words each (≤ 40 chars). Clinical words are filtered out (regex), and emotions are not extracted.
  - Topics record the entry version; after an edit they count as "from an earlier version" until re-analysed.
  - After 3 failures the status becomes `failed`. "Busy" (overload or rate limit) doesn't count as a failure; models are tried in order.
- **Generate prompt:** 2–3 short questions about the entry being written (title, text, photos). It needs the separate prompts consent; 503 when busy.
- **Insights** (`journal_insights_screen.dart`):
  - entries this year, current and longest streak, words written
  - per week: days written, topics (most frequent first) and "something that seemed to help"
  - The helped note is from Gemini, cached per week until an entry changes, ≤ 220 chars, filtered for clinical words.
- **Search** (`journal_search_screen.dart`) and filtered lists from Insights.
- **Select mode:** share/unshare, delete (deleting removes photos and shares too), and export.
- **Export** (`export_pdf.dart`, `journal_actions.dart`): one folder of PDFs, saved to the phone or shared.
- **Lock** (`pin_screen.dart`, `journal_lock_repo.dart`):
  - a 4–6 digit PIN, asked every time the journal opens
  - After 5 wrong tries the screen makes the client wait 30 seconds (`triesBeforeWait = 5`; the count lives in the PIN screen's state only).
  - **Forgot PIN:** a Firebase email sign-in link to the PIN-reset page (`firebase/pin-reset/index.html`), which signs in with the link and replaces `private/journalLock` with `{resetAt}`, turning the lock off.
- **Sharing:** entries are shared with every therapist the client can share with ("those who accepted them") (`journal_actions.dart shareEntries`), by writing `shares` docs. Revoking sets `revokedAt`. The rules only allow sharing with Verified therapists.

### 7.9 Module 9: Session Insights and Wellness Hub

**Status: not built.** There are no wellness activities, Insight Cards, Advice Cards or Emotional Footprint.

- **Insight Cards and trends:** the rules and backend accept `insightCards` and `trends` shares, but nothing creates them (7.11.1).
- **Journal Insights** belongs to the journal (7.8), not to this module.

#### 7.9.1 Mood tracking

- **No mood tracking exists.** No mood entry, scale or chart is in the app, the backend or the rules.
- The word `Mood` in `appointment_detail_screen.dart` and `session_bits.dart` is a UI tone enum (`Mood.wait/act/good/warm`) for status notices.
- The portal client page has an "Emotion trend" panel that shows **demo data** (section 11).

### 7.10 Module 10: Therapist Discovery, Booking, Appointments and Video Sessions

**Status: built,** with demo payments.

#### 7.10.1 Discover and profile (app)

- **Discover** (`user-app/lib/features/therapists/discover_screen.dart`):
  - lists published, Verified therapists from Firestore
  - filters: concern (specialty), language, gender (`Women` = female, `Men` = male)
  - sorts: Name (A to Z), Lowest fee, Most sessions kept (reliability), Soonest available
- **Profile** (`therapist_profile_screen.dart`, `therapist_bits.dart`): shows the photo, profile, badge, reliability and public reviews. Book is enabled only when the therapist is bookable.
- **Therapist photo** (`therapist_avatar.dart`): shown on the Discover cards, the profile, My sessions, the session page, the call (waiting room, camera off, end request) and the rating screen. The initials show when there is no photo, or when the profile is hidden.
- **Bookable** means (`therapists.py not_bookable`): Verified, published, `sessionFee` set, booking rules agreed at version 2, and no `bookingsPausedUntil` in the future.
- **Booking screen** (`booking_screen.dart`, `month_calendar.dart`): a month calendar of free slots for the next 4 weeks and a note (≤ 200). It also serves rescheduling (`?reschedule=<aid>`) and a pre-picked slot (`?slot=`).
- **Booking rules notice** (`booking_explainer.dart`, `booking_rules_screen.dart`): the client must accept it once per rules version before the first request. The API enforces this with 428.

#### 7.10.2 Profile, weekly hours and publishing (portal)

Files: `therapist-portal/src/pages/therapist/Profile.jsx`, `components/PhotoEditor.jsx`, `components/WeekHours.jsx`, `lib/photo.js`, `lib/hours.js`, `api/app/routers/profile.py`, `api/app/slots.py`.

- **Public profile card:** read-only, with the photo and every field. "Edit profile" opens the editor.
- **Edit profile window:** photo, title, gender, years, about, specialties, languages, fee, city. Full name is read-only. Closing the window keeps unsaved edits; "Discard changes" drops them.
- **Profile photo** (optional, not needed to publish):
  - choose or drop a JPG, PNG or WebP of up to 20 MB, at least 128 px on each side
  - move, zoom and turn it inside a single round frame, with previews of the app's Find a therapist card, the profile and a session
  - It is cropped square and re-saved as a JPEG of at most 512 px and 300 KB, then uploaded with "Save profile". Removing it also waits for the save.
  - The text is saved first, then the photo.
- **Weekly hours** (a summary card; "Edit availability" opens the editor):
  - per day up to 6 ranges in 5-minute steps
  - session length 30/45/50/60/90 (default 50), buffer 0/5/10/15/30 (default 10)
  - time off: ≤ 20 periods, past ones dropped
- **Validation** (backend and portal):
  - no equal start and end
  - each range must fit one session
  - no overlaps
  - **overnight ranges:** an end earlier than the start runs past midnight and must end before noon ("Check AM and PM")
  - the previous day's overnight hours can't overlap the next day's start
- **Slots:**
  - generated for 28 days ahead in Asia/Karachi; the slot id is the local start
  - booked slots are never touched
  - unbooked slots outside the pattern are deleted
  - new slots that would overlap a held slot are not created
  - extended daily at 00:15
- **Publishing:**
  - Requirements: Verified; title, gender, about ≥ 40 chars, ≥ 1 specialty and language, fee and weekly hours; booking rules agreed.
  - While published, an edit that would remove a requirement is refused.
  - Hiding is always allowed.
- **Profile page also shows** upcoming slots and recent reviews (Firestore listeners), and a preview of the profile as clients see it.

#### 7.10.3 Booking, offers, payment, rescheduling, cancellation

The rules are in `api/app/booking.py` and `api/app/booking_rules.py` (policy version 2). Times are UTC and labels are Asia/Karachi.

**Deadlines:**

| Rule | Value |
|---|---|
| Therapist's reply to a request | `min(asked + 24 h, start)` |
| Payment window after acceptance | `min(max(min(accepted + 12 h, start − 1 h), accepted + 30 min), start)` |
| Offer | 1–3 slots; each drops off when its start passes; the offer closes when none are left |
| Note / message / reason length | ≤ 200 |
| Reschedule reply (client's request) | `min(asked + 12 h, start − 2 h, wanted start)` |
| Client may ask to reschedule | Only if more than 2 h before the start |
| Each side may reschedule a session | Once (`userRescheduled` / `therapistRescheduled`); one open change at a time |
| Join window | 10 min before the start (`config/app joinWindowMin`) |
| No-show grace | 15 min after the start (`config/app graceMin`) |
| Auto-end | 15 min after the planned end |

**Status machine** (deadline effects are applied before every action, and by the ticker every minute):

| From | Event | To | Notes |
|---|---|---|---|
| (none) | Client requests a slot | Pending | Slot held; the client can't have an overlapping active booking |
| Pending | Therapist accepts | Accepted | `payBy` set |
| Pending | Therapist offers times | Offered | The requested slot is freed; offered slots are held |
| Pending | Therapist declines | Rejected | Optional message |
| Pending | Reply deadline passes | Cancelled (`no_answer`) | Both notified |
| Pending/Accepted | Client withdraws | Cancelled (`withdrawn`) | Free |
| Offered | Client picks a time | Accepted | |
| Offered | Client declines all | Cancelled (`none_fit`) | |
| Offered | Therapist withdraws | Cancelled (`offer_withdrawn`) | |
| Offered | All offered times pass | Cancelled (`offer_ended`) | |
| Accepted | Client pays the exact fee | Confirmed | Demo advance recorded; notebook and session page created |
| Accepted | Payment deadline passes | Cancelled (`unpaid`) | |
| Accepted | Therapist withdraws | Cancelled (`acceptance_withdrawn`) | |
| Confirmed | Join window opens | Ready | |
| Confirmed/Ready | Both have joined | In progress | |
| Ready | 15 min after the start, not both joined | No-show | See 7.10.5 |
| In progress | End / client agrees / auto-end / walk-out | Completed | See 7.10.5 |
| Confirmed/Ready | Cancel (either side, before the start) | Cancelled (`cancelled`) | See refunds |

**Reschedules of a booked session (`change`):**
- **Client asks** (`/reschedule`):
  - The new slot is held, `change.state=asked` and the refund percent at that moment is locked in.
  - The therapist can accept (the session moves; a `refundCap` is set when the locked percent < 100), decline, offer up to 3 other times (`state=offered`), or let it time out.
  - When the request is declined, times out or is withdrawn by the therapist side, `lockedRefund` keeps the client's rate for 2 h (or until the start).
  - When the therapist offers other times, the client can pick one or decline (keeping the original).
- **Therapist proposes** (`/propose`): 1–3 times (`state=offered`).
  - The client picks one: the session moves, counted as broken 0.5 if less than 24 h before the start, otherwise 0.
  - The client declines, or cancels: the session is cancelled with a 100 % refund, and the therapist gets a broken item weighted like a cancellation.
  - While the therapist's proposal is open, the client's cancellation refund is 100 %.
- A move resets the join and presence fields and the room. The session page moves with it and sessions are renumbered.

**Client refund on cancelling** (`refund_percent`), taking the best of these:

| Condition | Refund |
|---|---|
| More than 24 h before the start | 100 % |
| 2–24 h before | 50 % |
| Under 2 h | 0 % |
| Within the grace window after paying (paid ≤ 24 h before: 1 h if ≥ 2 h left, else 15 min, capped at the start) | 100 % |
| Rate locked by the client's own reschedule request | locked % |
| `refundCap` after an accepted client reschedule | never above the cap |
| The therapist's reschedule proposal is open | 100 % |

- The refund is split in whole rupees, and an odd rupee goes to the client.
- The refund is due within 5 working days (Mon–Fri), stored as `money.refundBy`.
- `/options` returns the exact refund and a timeline of how it changes, so the app can show "Why this amount?". Cancel and reschedule accept `expect` and are refused if the outcome has changed.

**Therapist cancellation:**
- always a 100 % refund to the client
- counts as broken: 0.25 if more than 3 days before, 0.5 from 24 h to 3 days, 1.0 under 24 h

**Suspensions closing bookings:**
- **Reliability suspension:** Pending and Offered close (`not_taking_bookings`); Accepted can still be paid; booked sessions go ahead.
- **Admin suspension:** everything open (Pending, Offered, Accepted, Confirmed, Ready) is cancelled with a 100 % refund, `uncounted`, reason "The therapist is no longer available on EmpathOS."

**Errors:** every refusal is a 409 with a human message, for example:
- "Someone just booked that time. Please pick another."
- "This request was already answered or withdrawn."
- "It's less than 2 hours to the session, so it can't be rescheduled."

#### 7.10.4 Payments (demo)

- **No real payment provider.** `api/app/payments.py` records `payments/{aid}-advance|refund|payout` with method `easypaisa_demo` and `demo: true`.
- The app's Pay screen (`user-app/lib/features/appointments/pay_screen.dart`) shows "Easypaisa" and "EmpathOS holds it until your session has taken place". It sends the fee to `/pay`.
- The fee is held (`money.held`) until settlement:

  | Outcome | Split |
  |---|---|
  | Completed (normal, agreed early end, or client gone) | Therapist paid in full |
  | Client cancels | Policy percent refunded |
  | Therapist cancels or reschedule declined | 100 % refund |
  | No-show by the client | Therapist paid |
  | No-show by the therapist, by both, or unknown | 100 % refund |
  | Walk-out | Missed share refunded |

- No money moves, there are no payout accounts, and no refund is processed.
- The portal shows the held amount (`heldFor` in `therapist-portal/src/lib/appointments.js`) and payouts.

#### 7.10.5 Video sessions

Files: `api/app/video.py`, `api/app/appointments.py`, `api/app/routers/appointments.py`, `therapist-portal/src/pages/therapist/SessionRoom.jsx`, `user-app/lib/features/call/*`.

- **Rooms:** one LiveKit room per appointment, `appt-<aid>`, with max 2 participants and a 30-minute empty/departure timeout. It is created on the first `join`.
- **Join rules:**
  - The therapist must be Verified.
  - The status must be Confirmed, Ready or In progress.
  - It must be no earlier than 10 min before the start (In progress can always rejoin).
  - Video must be configured (503 otherwise).
  - The first join moves Confirmed to Ready.
- **Attendance comes from LiveKit only:**
  - signed webhooks, idempotent per event id
  - polling: the ticker every minute, `/presence` and `/end`
  - Anyone in the room who isn't one of the two is removed.
  - Presence, joined and left times are written to the appointment, and events to `events`.
  - When the room closes while In progress, `roomClosedAt` is set and the therapist gets `session_room_closed`.
- **No-show** (ticker at start + 15 min, status still Ready):

  | Who joined | `noShowBy` | Money | Reliability |
  |---|---|---|---|
  | Therapist only | `user` | Therapist paid | none |
  | Client only | `therapist` | 100 % refund | broken weight 2.0 |
  | Nobody | `both` | 100 % refund | uncounted |
  | Our server was down during the window, or LiveKit unreachable for 60 min after the start | `unknown` | 100 % refund | uncounted |

  If both had joined by then, the session becomes In progress instead.
- **Early start** (`booking_rules.running`): if both were in the call before the booked start (the room opens 10 min before), the session runs from that moment and its full length ends that much sooner. "Planned end" and "first 15 minutes" below follow that. A late start changes nothing. No-shows, reminders, cancellation deadlines and the auto-end keep the booked time.
- **Ending (therapist presses End):**
  1. If it is within the last 5 minutes or past the planned end, it ends at once.
  2. During the first 15 minutes (graceMin) it is refused: "Sessions can't be ended in the first 15 minutes. You can end this one from …".
  3. If presence can't be checked (LiveKit down), it is refused: "We can't check who is in the call right now…".
  4. If the client is in the call, `endRequest` is set to `asked` with 1 minute to answer and the call returns `{status: "asked", until}`. Pressing End again while the request is open returns `asked` again.
  5. After a "no" or no answer, the therapist can ask again 2 minutes later. Until then the call is refused with "{client} would like to continue / didn't answer. You can ask again at …".
  6. If the client has been out of the call for 5 minutes or more, it ends with `earlyEnd.state = client_left`. Before that it is refused with the time when ending becomes possible.
  7. Ending settles payment: the therapist is paid in full, the room is closed and the client is notified (`session_ended`).
- **Client's answer** (`/end-answer`, app overlay "{name} would like to end the session now. Is that okay?" with "Yes, end it" / "No, continue" and a countdown):
  - **Yes:** Completed with `earlyEnd.state = agreed`, paid in full, room closed, `session_ended`.
  - **No:** `endRequest.state = declined`.
  - Answers after `until` + 15 s, or a second answer, are refused ("This question has closed, so the session goes on.").
- **Walk-out** (ticker, at or after the planned end):
  - It applies when the therapist left more than 5 min early, didn't come back, and the client stayed at least 5 min after.
  - It is completed at the time the therapist left, with `earlyEnd.state = walked_out`.
  - The missed share of the fee (ceil of percent) is refunded.
  - It counts as broken 0.5, or 1.0 if more than half was missed.
  - Notifications: the client gets `session_ended` (with refund); the therapist gets `walked_out`.
  - If our server had an outage in that period, the therapist is paid in full and nothing is counted.
- **Auto-end:** if nobody ends the session, it is completed at the booked end + 15 min (`endedBy: system`), the room is closed and the therapist is paid.
- **Legacy:** appointments still holding the old `earlyEnd.state == "asked"` are settled by the ticker with the therapist paid in full (`booking.py _old_question_open`).
- **Portal session room** (`SessionRoom.jsx`):
  - pre-call camera and microphone check
  - countdown until the room opens
  - video tiles; mute and camera toggles
  - a weak-connection hint
  - elapsed time and an auto-end notice
  - the End modal with the states above
  - a Leave warning ("Leave the call?", "Stay in the call", "Leave anyway", "Rejoin before …")
  - the session page editor (`PageEditor`), pinned summary, follow-ups and past session pages beside the call
- **App:**
  - **Pre-call screen** (`precall_screen.dart`): a camera preview box of about 3:4, capped at about half the screen height, `VideoViewFit.contain`; mic and camera toggles; the video-call notice consent per therapist.
  - **Call screen** (`call_screen.dart`): the end-request overlay, a Safety Hub button while the therapist isn't in the call (`safety_sheet.dart`: Rescue 1122 and other numbers, and Leave the call), wakelock. "Not recorded" is said before joining only, here and in the portal.
  - **Rating screen** (`rating_screen.dart`): 1–5 stars and optional text, shown after `session_ended`.
- **No chat, screen share or recording** exists (grep found none). The LiveKit token allows data messages (`can_publish_data`), but nothing uses them.

#### 7.10.6 Reviews and ratings

- One review per Completed appointment, from the client (`/rating`).
- It updates `therapists/{tid}.reviews` (a star histogram, count and average) and `rating`, and adds `therapists/{tid}/reviews/{random}` `{stars, text, month}`. The text is stored only there.
- The portal Profile page lists the last 20 reviews (`Profile.jsx`). The app profile shows public reviews.

#### 7.10.7 Reliability score and suspension

Files: `api/app/reliability.py`, `api/app/booking_rules.py`, portal `Reliability.jsx`.

- **Window:** the last 90 days.
- **Counted sessions:** paid appointments settled in the window and not `uncounted`, plus any with a broken item in the window.
- **Score:** `(sessions − broken) / sessions × 100`, rounded to 1 decimal place and shown only from 10 sessions. `broken` is the sum of the weights below, not a count of items.
- **Bands:**

  | Score | Band |
  |---|---|
  | ≥ 98 | green |
  | ≥ 95 | orange |
  | otherwise | red |
  | < 90 with a broken weight of 3.0 or more | suspend (shown as red) |

- **Broken weights:**

  | Event | Weight |
  |---|---|
  | Therapist cancels | 0.25 / 0.5 / 1.0 by notice (see 7.10.3) |
  | Client declines the therapist's reschedule | same as a cancellation |
  | Client accepts the therapist's reschedule | 0.5 under 24 h, else 0 |
  | Therapist no-show | 2.0 |
  | Walk-out | 0.5 / 1.0 |

- **Entering red:** notification `reliability_warning`.
- **Suspend:**
  - Suspensions are recorded on `identities/{cnicFingerprint}` and apply to every account with that CNIC.
  - The 1st lasts 30 days, the 2nd 90, the 3rd 365, and the 4th is permanent.
  - It sets `bookingsPausedUntil`, closes Pending and Offered requests and sends `reliability_suspended`.
  - Items from before a finished suspension's start stop counting.
- **Recalculation:** after every relevant change and daily at 00:30.
- **Effect:** the therapist can still sign in, and booked sessions go ahead. This is separate from an admin suspension.
- **Portal Reliability page:** "Your score" tab (score, items with when they leave the window, the suspension) and "Booking rules" tab (rules text and Agree). The AppShell shows banners when paused, when the rules aren't agreed or when the fee is missing.

#### 7.10.8 Appointment screens

**Portal:**

- **Appointments** (`Appointments.jsx`):
  - tabs Requests (New bookings, Reschedule requests, Waiting for payment), Upcoming, Past
  - actions: Accept, Offer times, Decline, Withdraw, Reschedule/Cancel (modals in `BookingModals.jsx`, which show the score effect from `/options`), open session room
  - declining a request or a reschedule can include a message, which the client sees

**App:**

- **My sessions** (`appointments_screen.dart`): upcoming and past.
- **Appointment detail** (`appointment_detail_screen.dart`, `session_bits.dart`, `change_sheets.dart`):
  - status notices, pay, join, reschedule and cancel sheets with the exact refund and timeline
  - answers to offers
  - the therapist's message when they declined a request (`rejectMessage`) or a reschedule (`moveRejectMessage`); a declined reschedule also says the session stays as booked
  - walk-out refund notice
  - "Other therapists free around then" (`/therapists/free-around`) after a therapist cancels or misses a session
  - the rate button

#### 7.10.9 Notifications

- **Storage:** written by the backend to `notifications` (in-app only).
- **App** (`user-app/lib/features/notifications/*`):
  - bell, list screen and unread count on Me
  - a banner when one arrives while the app is open; none for the page on screen and none during a call
  - tapping opens the appointment, or the rating screen for `session_ended`
  - text built in `notification_text.dart`
- **Portal** (`components/Bell.jsx`, `lib/notifications.js`): a bell in every page header of the therapist workspace with the unread count; the newest 30, live; opening one marks it read and goes to its page; "Mark all as read". Not shown in the admin console.

| Type | Recipient | Trigger |
|---|---|---|
| `booking_request` | therapist | new request |
| `booking_accepted`, `booking_rejected`, `booking_offer` | client | therapist answers |
| `appointment_expired` / `request_expired` | client / therapist | reply deadline passed |
| `payment_expired` | both | payment deadline passed |
| `booking_paid` | therapist | client paid |
| `offer_picked`, `offer_declined` | therapist | client answered an offer |
| `offer_ended` | both | offered times all passed |
| `offer_withdrawn`, `acceptance_withdrawn` | client | therapist withdrew |
| `request_withdrawn`, `move_withdrawn` | therapist | client withdrew |
| `move_requested` | therapist | client asked to reschedule |
| `move_accepted`, `move_rejected`, `move_offer`, `move_offer_withdrawn` | client | therapist side of a client reschedule |
| `therapist_move` | client | therapist proposed new times |
| `move_picked`, `move_declined` | therapist | client answered the therapist's proposal |
| `appointment_cancelled` | other side | cancellation (incl. `by: system`) |
| `appointment_reminder` | both | ~24 h (between 24 h and 2 h) and ≤ 15 min before |
| `appointment_no_show` | both | no-show recorded |
| `session_ended` | client | session ended (with refund when walked out) |
| `walked_out` | therapist | walk-out settled |
| `payout_released` | therapist | payout settled by the ticker |
| `session_room_closed` | therapist | room closed while In progress |
| `reliability_warning`, `reliability_suspended` | therapist | score band changes |
| `verification` | therapist | admin decision |
| `license_expiring`, `license_expired` | therapist | PMDC registration 30, 7 and 1 days before it runs out, and when it has |
| `license_renewed`, `license_declined` | therapist | admin decision on a renewal |
| `therapist_license` | client | a booked therapist's registration ran out; the session still goes ahead |

### 7.11 Module 11: Therapist Workspace and Shared Records

**Status: built.** Journal entries are the only records a client can share.

#### 7.11.1 Shared records (portal)

Clients share and stop sharing entries from the journal (7.8).

- **Clients list** (`Clients.jsx`): next session, sessions, client since, shared counts and the notebook link.
- **Client page** (`Client.jsx`):
  - **Overview:** "Emotion trend" (demo) and "Recently shared".
  - **Shared journals:** a read-only entry with formatted body, photos and topics. The 5 newest arrive with the page, so they open at once; each is still checked again when opened.
  - **Sessions:** the client's sessions.
- Therapists see the display name only, never the client's email or phone.
- **Dashboard** "Shared with you this week": `/clients/shares/recent`.
- The `insightCards` and `trends` share types are accepted by the rules and backend, but the app only ever creates `journal` shares (`journal_repo.dart`).

#### 7.11.2 Therapist notebooks (portal)

Files: `api/app/notebooks.py`, `api/app/routers/notebooks.py`, `therapist-portal/src/pages/therapist/Notebook(s).jsx`, `Templates.jsx`, `components/notebook/*`, `lib/notebooks.js`, `lib/autosave.js`.

- **Structure:**
  - One notebook per therapist and client, created when the first session is paid.
  - Each paid appointment gets a session page, titled "Session N · D Mon YYYY" and numbered by appointment time. Numbers are recomputed on cancel or move.
  - A cancelled session's page is deleted if it was never edited and has no follow-ups.
- **Session pages:**
  - draft → finalized (only after the session start)
  - after finalizing, corrections are dated addenda (≤ 4000)
  - titles are automatic
- **Free pages:** any title (suggestions: Background, Treatment plan, Things to follow up). Saves keep a version at most every 10 minutes.
- **Templates:** built-ins SOAP (default), DAP and Blank, plus custom templates (≤ 12 sections, name ≤ 60) stored in Firestore. Built-ins can be edited (stored copy) or hidden. A default template is set per therapist.
- **Editing:**
  - Autosave via `PUT` with `rev` for conflict detection ("This page was changed in another window…").
  - Tags ≤ 12 per page.
  - Content ≤ 200,000 chars.
- **Pinned summary:** ≤ 2000 chars, written by the therapist only, with versions every 10 min.
- **Follow-ups:**
  - therapist-written, ≤ 200 chars
  - open ones carry forward to later session pages
  - can be ticked on a page
- **Search** happens in the browser, over decrypted text from `/notebooks/search-text`. No server index.
- **Notebooks list:** filters by text, tag and days (`filterNotebooks`).

#### 7.11.3 Dashboard (portal)

- **Dashboard** (`Dashboard.jsx`):
  - greeting and date
  - KPIs: today, this week vs last, requests to answer (+ waiting for payment), completed this month
  - Today list
  - "Sessions per month" chart (scheduled vs completed, last 6 months, from the live appointments; with a table view)
  - "Needs your attention" (new and reschedule requests by reply deadline; sessions whose room closed while In progress)
  - "Shared with you this week"
  - a "profile hidden" alert

### 7.12 Module 12: Therapist Onboarding and Administrative Verification

**Status: built.**

#### 7.12.1 Therapist verification

- **Statuses:** `Draft → Submitted → Under review → Verified | Needs more information | Rejected`, plus `Suspended` (admin) and `Expired` (never set; see 7.12.4).
- **Required files** (`therapists.py`):

  | Profession | Required | Optional | Track and badge |
  |---|---|---|---|
  | psychiatrist | `cnic_front`, `cnic_back`, `selfie`, `qualification_certificate` | none | PMDC: "License verified with PMDC" |
  | clinical_psychologist | `cnic_front`, `cnic_back`, `selfie`, `attested_degree` | `experience_certificate` | HEC: "Degree verified with HEC" |

- **PMDC fields:** `pmdcNumber` 3–20, `nameOnPmdc` 3–80, `qualification` ∈ {FCPS Psychiatry, MCPS Psychiatry, MD Psychiatry}, `institution` 3–120, `year` 1960–current.
- **HEC fields:** `degree` ∈ {MS / MPhil / PhD Clinical Psychology, BS Psychology + ADCP, BS Psychology + PGD Clinical Psychology}, `university`, `year`, `attestationType` ∈ {Paper attestation (stamp), HEC e-attestation}, `hecStampNumber` 3–40.
- **CNIC:** format `12345-1234567-1`. It is stored encrypted, masked, and as a keyed HMAC fingerprint (`identities`) so a reliability suspension follows the person.
- **Editing:** only in `Draft` or `Needs more information`. Uploading a new file of a kind replaces the old one: an unsubmitted old file is deleted, and one attached to an earlier case is kept as `superseded`.
- **Decision** (admin):
  - A reason of at least 5 characters is required.
  - Verifying needs at least one evidence screenshot; psychiatrists also need a future PMDC validity date.
  - A `verification` notification is written for the therapist.
  - Verifying copies any running reliability suspension tied to the same CNIC (`reliability.inherit`).
- **The check itself is manual.** No code calls PMDC or HEC; the admin attaches a screenshot as evidence.

#### 7.12.2 Onboarding screens (portal)

- **Onboarding:**
  - `Credentials.jsx`: the upload and form.
  - `Status.jsx`: a timeline; Needs-info shows the reason and the credentials form inline; Rejected and Suspended show notices.

#### 7.12.3 Admin (portal)

- **Queue** (`pages/admin/Queue.jsx`): Waiting, Needs info, Renewals and Done, with counts.
- **Renewal** (`Renewal.jsx`): the renewed certificate, the PMDC number, the register check, the new validity date, approve or don't approve with a reason.
- **Case** (`Case.jsx`): details, the full CNIC, documents (inline view), the evidence upload, check toggles, and the decision with reason and PMDC validity date.
- **Therapists** (`Therapists.jsx`): the list with suspend/restore and a reason.
  - Suspend hides the profile, revokes sessions, cancels open appointments with full refunds and ends any `guidance` docs.
  - Restore returns the earlier status. It does **not** republish the profile.
- **Audit log** (`Audit.jsx`): paged at 50.
- **Not available to admins:** notebooks, journals or wellness data.

#### 7.12.4 PMDC registration expiry (`api/app/licenses.py`)

- **Who:** psychiatrists only. Psychologists are verified by degree, which has no expiry date.
- **Shown** in Account and security (`components/LicenseCard.jsx`) and in the admin's Therapists list.
- **Reminders:** 30, 7 and 1 days before. The stored date is the last valid day, in Pakistan time.
- **Once it has passed:**
  - the profile is hidden and can't be published, and new bookings stop (the booking check doesn't wait for the hourly job)
  - unanswered requests and offers close
  - booked sessions go ahead, and those clients are told
  - the account stays `Verified`, so the therapist keeps the workspace
- **Renewing:** from 60 days before, the therapist uploads the renewed certificate (`POST /therapists/me/renewal`, encrypted). An admin approves it with the new date, which shows a hidden profile again, or declines it with a reason the therapist sees.

### 7.13 Module 13: Community Support

**Status: not built.** No posts, comments, community spaces, reports or moderation exist. There is also no chat between client and therapist, in or out of calls.

---

## 8. Screens

### 8.1 Portal routes (`therapist-portal/src/App.jsx`)

| Route | Who | Main components |
|---|---|---|
| `/signin` | signed out (or non-staff) | `SignIn.jsx`: email/password (with show/hide), 5-try browser lock, Forgot link |
| `/join` | signed out | `Join.jsx`: name, email, phone, password ≥ 12 (with show/hide), profession |
| `/forgot` | signed out | `Forgot.jsx` |
| `/verify-email` | staff, email not verified | `VerifyEmail.jsx`: resend, check again |
| `/2fa` | staff, verified email, no `mfa` | `MfaVerify.jsx`: 6-digit code or backup code |
| `/2fa/setup` | same | `MfaSetup.jsx`: QR, secret, code, backup codes |
| `/onboarding/credentials` | therapist in `Draft` | `Credentials.jsx` (`CredentialsForm`) |
| `/onboarding/status` | any therapist | `Status.jsx` |
| `/settings` | any therapist | `Settings.jsx`, `LicenseCard.jsx` (psychiatrists) |
| `/profile` | any therapist | `Profile.jsx`, `PhotoEditor.jsx`, `WeekHours.jsx`, reviews |
| `/dashboard` | Verified therapist | `Dashboard.jsx`, `TrendChart.jsx` (sessions per month) |
| `/appointments` (`?tab=requests\|upcoming\|past&list=new\|move\|pay`) | Verified | `Appointments.jsx`, `BookingModals.jsx` |
| `/reliability` (`?tab=score\|rules`) | Verified | `Reliability.jsx`, `BookingRules.jsx` |
| `/session/:aid` | Verified | `SessionRoom.jsx` (lazy) |
| `/clients` | Verified | `Clients.jsx` (lazy) |
| `/clients/:uid` (`?tab=overview\|journals\|sessions&j=`) | Verified | `Client.jsx` (lazy) |
| `/notebooks` | Verified | `Notebooks.jsx` (lazy) |
| `/notebooks/templates` | Verified | `Templates.jsx` (lazy) |
| `/notebooks/:nid` (`?page=`) | Verified | `Notebook.jsx`, `PageEditor`, `NoteEditor` (TipTap) |
| `/admin` (`?tab=`) | admin | `Queue.jsx` |
| `/admin/cases/:tid` | admin | `Case.jsx` |
| `/admin/renewals/:tid` | admin | `Renewal.jsx` |
| `/admin/therapists` | admin | `Therapists.jsx` |
| `/admin/audit` | admin | `Audit.jsx` |
| `/admin/settings` | admin | `Settings.jsx` |
| `/account-problem` | therapist with 2FA but no therapist doc | inline `AccountProblem` |
| `*` | anyone | redirects to `homeFor(session)` |

- **Shell:** `AppShell.jsx`, a collapsible sidebar.
  - Therapist nav: Dashboard, Appointments (badge = requests), Clients, Notebooks, Reliability, Profile and availability, Account and security; plus a Verification link.
  - Admin nav: Review queue, Therapists, Audit log, Account and security.
  - The photo and name at the bottom open the therapist's profile (for an admin, Account and security).
  - Therapists have the notification bell in the page header (7.10.9).
- Unverified therapists see locked nav items: "available once you're verified".

### 8.2 App routes (`user-app/lib/router.dart`)

| Route | Who | Screen |
|---|---|---|
| `/splash` | loading | `SplashScreen` |
| `/welcome`, `/sign-in`, `/sign-up`, `/forgot` | signed out | `auth_screens.dart` |
| `/` | client | `HomeScreen` |
| `/me`, `/me/booking` | client | `MeScreen`, `BookingRulesScreen` |
| `/therapists` | client | `DiscoverScreen` |
| `/therapists/:tid` | client | `TherapistProfileScreen` |
| `/therapists/:tid/book` (`?reschedule=`, `?slot=`) | client | `BookingScreen` (+ `booking_explainer.dart`) |
| `/appointments` (`?tab=past`) | client | `AppointmentsScreen` |
| `/appointments/:aid` | client | `AppointmentDetailScreen` |
| `/appointments/:aid/pay` | client | `PayScreen` (demo Easypaisa) |
| `/appointments/:aid/precall` | client | `PreCallScreen` |
| `/appointments/:aid/call` | client | `CallScreen` (+ `safety_sheet.dart`) |
| `/appointments/:aid/rate` | client | `RatingScreen` |
| `/notifications` | client | `NotificationsScreen` |
| `/journal` | client | `JournalListScreen` (behind the PIN gate when locked) |
| `/journal/new`, `/journal/:jid/edit` | client | `EntryEditorScreen` (`editor_panels.dart`: photos, voice, prompts) |
| `/journal/:jid` | client | `EntryReadScreen` |
| `/journal/search` | client | `JournalSearchScreen` |
| `/journal/insights`, `/journal/insights/entries` | client | `JournalInsightsScreen`, filtered search |
| `/journal/lock/:mode` | client | `JournalGate` / `pin_screen.dart` (set, change, turn off) |

Signed-out people go to `/welcome`. Any account that is not a client is refused at sign-in.

### 8.3 Other pages

- `firebase/pin-reset/index.html` (Hosting `empathos-pin-reset`): signs in with the emailed link and turns the journal lock off.

---

## 9. Third-party integrations

| Service | Used for | Where | Notes |
|---|---|---|---|
| Firebase Auth | Accounts, email verification, password reset, custom-token 2FA, email-link sign-in (PIN reset) | `api/app/firebase.py`, portal `firebase.js`, app `auth_repo.dart`, `pin-reset` | Firebase sends all emails |
| Cloud Firestore | The only database; realtime listeners | everywhere | |
| Firebase Hosting | Portal and PIN-reset site | `firebase.json` | |
| LiveKit Cloud | Video rooms, tokens, webhooks, participant polling | `api/app/video.py`, portal `SessionRoom.jsx`, app `features/call/*` | max 2 per room |
| Google Gemini (`google-genai`) | Journal topics, writing prompts, "what seemed to help" (text + photos) | `api/app/topics.py` | Backend only; model fallback list |
| Deepgram (Nova-3, live WS) | Journal voice-to-text | `api/app/routers/voice.py`, app `speech/deepgram_engine.dart` | Through the backend; `mip_opt_out=true` |
| Easypaisa | **Named only.** Demo payments, no integration | `api/app/payments.py`, `pay_screen.dart` | |
| SMS | none | none | No SMS anywhere (2FA is TOTP) |
| Push notifications (FCM) | none | none | Not used |
| Transactional email (own) | none | none | Only Firebase Auth's built-in emails |
| Object storage (Cloud Storage) | none | none | Files are stored as encrypted Firestore chunks; journal photos and therapist profile photos as Firestore bytes |
| PMDC / HEC | none | none | Manual check; admin uploads a screenshot |

---

## 10. Background jobs, scheduled tasks, emails and notifications

The jobs are APScheduler `BackgroundScheduler` jobs in the API process, tz Asia/Karachi, enabled by `RUN_SCHEDULER` (default true) (`api/app/main.py`).

| Job | Schedule | Function | What it does |
|---|---|---|---|
| `appointment_ticker` | every 1 min | `appointments.tick` | heartbeat (records outages > 5 min); applies booking deadlines; Confirmed→Ready at the join window; syncs LiveKit presence; no-shows at start + 15 min; walk-outs at the planned end; auto-end at end + 15 min; settles legacy `earlyEnd.asked` |
| `reminders` | every 5 min | `appointments.send_reminders` | In-app reminders to both sides: "day" (24 h to 2 h before) and "soon" (≤ 15 min before), each once |
| `extend_slots` | daily 00:15 | `profile.extend_all_slots` | Rolls each schedule's 28-day slot window forward (skips Suspended, Rejected, Expired) |
| `licenses` | hourly, and 20 s after starting | `licenses.check_all` | PMDC registration reminders and expiry (7.12.4) |
| `reliability` | daily 00:30 | `reliability.refresh_all` | Recomputes scores for Verified therapists; warnings and suspensions |
| `journal_topics` | every 5 min (`JOURNAL_SWEEP_MINUTES`) | `topics.sweep` | Analyses up to 20 pending journal entries (collection-group query) |

**Emails:**
- **Firebase-sent only:**
  - email verification (portal Join, VerifyEmail)
  - password reset (portal and app)
  - the journal PIN-reset sign-in link (app)
- **The backend sends no email.**

**Notifications:**
- in-app Firestore documents (section 7.10.9)
- no push, SMS or email notifications
- shown in the app and, for therapists, in the portal (the bell)

**One-off scripts** (`api/scripts/`, run by hand):

| Script | Purpose |
|---|---|
| `create_admin` | Create an admin |
| `demo_practice` | Fill a therapist account with demo clients, sessions, notes, reviews and shares; remove them |
| `sim_client` | Scripted client for booking, joining and so on |
| `e2e_check` | Live end-to-end check |
| `live` | Helpers for the live tests |
| `migrate_slots`, `migrate_journal_topics`, `switch_to_booking_v2` | Data migrations |

---

## 11. Gaps: stubbed, mocked, hard-coded, half-built or not connected

| Module | Area | What the code does | Where |
|---|---|---|---|
| 1 | Safety Hub | Only an emergency-numbers sheet. The code says "Until the Safety Hub module (contacts, Anchor Cards) is built…". Rules mention contacts, anchor cards and activities, but no code. | `user-app/lib/features/call/safety_sheet.dart`, `firebase/firestore.rules` |
| 1 | Home dashboard | A simple three-card Home: "the full Home dashboard, M3, comes later" | `user-app/lib/features/home/home_screen.dart` |
| 1 | `recent_auth` | Re-authentication helper (5 min) defined, not used by any endpoint | `api/app/security.py` |
| 1 | Client email verification | Not required for clients anywhere | `api/app/security.py`, `user-app/lib/data/auth_repo.dart` |
| 2 | AI companion | Rules for `users/{uid}/sessions/{sid}/states\|turns` and `insightCards`; `users.prefs` (`avatarEnabled`, `voiceOutput`, `cameraAnalysis`) written at init; no companion code | `firebase/firestore.rules`, `api/app/routers/users.py` |
| 7 | Guidance | `guidance` collection (+ `rules`, `flags`) in the rules, and admin suspend ends them; nothing creates or shows guidance | `firebase/firestore.rules`, `api/app/routers/admin.py` |
| 8 | Journal encryption | Journal entries and photos are not encrypted beyond Firestore's own storage; protected by rules only | `firebase/firestore.rules`, `user-app/lib/data/journal_repo.dart` |
| 8 | Voice entry | Built; the live system test exists (`api/tests/system/test_06_voice_journal_on_device.py`); excluded from routine runs to save Deepgram credit | `api/app/routers/voice.py` |
| 9 | Emotion trend (portal) | Chart and "felt-better rating" are generated example values with a "Demo data" chip: "The companion's emotion analysis isn't live yet" | `therapist-portal/src/pages/therapist/Client.jsx` (`demoTrend`) |
| 9, 11 | `insightCards` / `trends` shares | Accepted by rules and backend and shown in the portal, but the app never creates them (journal shares only) | `firebase/firestore.rules`, `api/app/routers/clients.py`, `user-app/lib/data/journal_repo.dart` |
| 9 | Mood tracking | Not built | none |
| 10 | Payments | Demo only: no payment gateway, no real refunds or payouts; the "Easypaisa" label only; ledger marked `demo: true` | `api/app/payments.py`, `user-app/lib/features/appointments/pay_screen.dart` |
| 10 | Push notifications | None; "in-app for now; push notifications come later". Reminders: "push and email come with the app". | `notification_watcher.dart`, `notifications_repo.dart`, `api/app/appointments.py send_reminders` |
| 10 | Reject without verification | `/reject` uses `therapist` (not `verified_therapist`); accept/offer/propose need Verified | `api/app/routers/appointments.py` |
| 10 | Client cancel reason | API accepts `reason`, but the app sends only `expect` | `user-app/lib/data/appointments_repo.dart` |
| 10 | Legacy fields | `earlyEnd.state` `asked`/`settled` (old after-session question) still handled; slot `bookedBy` still counts as booked | `api/app/booking.py`, `api/app/slots.py` |
| 10 | Walk-out edge cases | A therapist whose connection drops, or who leaves an abusive client, is treated as a walk-out; there is no "report a client" feature | `api/app/booking.py walked_out` |
| 12 | `Expired` status | Defined and filtered on, but nothing ever sets it; an expired licence uses `licenseExpired` (7.12.4) | `api/app/security.py`, `api/app/routers/admin.py`, `api/app/routers/profile.py` |
| 12 | Admin restore | Restores the status but leaves `published` false (the therapist must republish) | `api/app/routers/admin.py restore` |
| 12 | Credential verification | Manual: no PMDC/HEC lookup; the admin attaches a screenshot | `api/app/routers/admin.py` |
| none | Chat | Not built | none |
| all | Security work left for a real launch | Listed in section 6.5 | section 6.5 |
| all | Backend hosting | No deploy configuration (Docker, CI, cloud) in the repo; runs locally. The scheduler must run in exactly one instance. | `api/app/main.py` |
| all | Hard-coded values | Firebase web config in `therapist-portal/src/firebase.js`; project id default `empathos-b9b6e`; time zone `Asia/Karachi`; currency "Rs"; join window 10 and grace 15 (overridable via `config/app`); policy numbers in `booking_rules.py`; Gemini model list default | as listed |
| all | Firebase emulators | Configured; **unclear** if used (unit tests use in-memory fakes) | `firebase.json` |
| all | Portal build | Production build warns about two chunks over 500 kB; ESLint reports 2 react-refresh errors in `src/lib/richBody.jsx` | `therapist-portal/` |
| all | Tests (last run) | 2026-12-17: backend unit 316 passed (29 of them security); portal Vitest 195 passed; Flutter 262 passed. Live system tests 2026-12-17: 15/15 of test_01 to test_03 in one run, after the security changes (on-device test_04/05 last run 2026-12-14; test_06 not run) | `api/tests`, `therapist-portal/src/**/*.test.*`, `user-app/test`, `files/claude_code_test_results.md` |

**Things marked unclear above:**
- The admin password rule in `create_admin.py`.
- Whether admins are meant to read availability and reviews of unpublished therapists (no rule allows it).
- Whether the Firebase emulators are used.
