# EmpathOS

**A mental-health platform that connects people in Pakistan with verified therapists.** Clients use an Android app to
find a psychiatrist or clinical psychologist, book a session, meet over video and keep a private journal. Therapists
use a web portal to manage their hours, hold sessions and write encrypted clinical notes beside the video.

EmpathOS is a final-year project. The design reference is the
[Product & Technical Design Document](files/EmpathOS%20Product%20%26%20Technical%20Design%20Document%20v2.md).
This first phase builds the platform: therapists, booking, video sessions, notes and journaling. The AI companion
comes in a later phase.

<p>
  <img src="docs/screenshots/portal-dashboard.png" alt="Therapist portal dashboard" width="49%">
  <img src="docs/screenshots/portal-session-room.png" alt="Video session with notes beside the video" width="49%">
</p>
<p>
  <img src="docs/screenshots/app-home.png" alt="App home screen" width="24%">
  <img src="docs/screenshots/app-journal.png" alt="Journal entries with photos, a bookmark and a shared entry" width="24%">
  <img src="docs/screenshots/app-journal-prompts.png" alt="Writing prompts from Gemini in the entry editor" width="24%">
  <img src="docs/screenshots/app-journal-insights.png" alt="Journal insights: streaks, words and weekly topics" width="24%">
</p>

## Features

### For clients (Android app)
- **Find a therapist:** only verified psychiatrists (PMDC) and clinical psychologists (HEC) who have published a
  profile. Search, concern and language filters, sorting, public reviews, and how many sessions each therapist keeps.
- **Book a video session:** request a time, then pay when the therapist accepts (a demo payment, no real money). The
  therapist can offer other times instead.
- **Cancel or reschedule:** the app shows the exact refund before you confirm. If a therapist cancels, you get a full
  refund and other therapists free around that time.
- **Video sessions:** a pre-call check, a waiting room, a two-person LiveKit call, and an optional review afterwards.
  Emergency numbers are one tap away during a call.
- **Journal:**
  - write, edit and delete entries, also offline (entries upload by themselves later, exactly once);
  - formatting (bold, italic, underline, strikethrough, 11 colours, bullet, dash and numbered lists) and up to 5 photos;
  - **Generate prompt:** Gemini suggests questions about what you wrote or photographed;
  - bookmarks, search with filters, and Select mode to delete, export or share several entries;
  - share any entry with a therapist who accepted you, and stop sharing at any time;
  - Insights: entries this year, streaks, words written, this week's topics and what seemed to help;
  - lock the journal with a PIN (reset by an emailed link), and export entries as PDFs.
- **Speak a journal entry:** speech is turned into text **while you talk** (Deepgram Nova-3, streamed through the
  backend, which holds the key). The audio is never saved, and you check and fix the text before anything is saved.
- **In-app notifications** for booking changes.

### For therapists (web portal)
- **Join and get verified:** email verification, an authenticator app (2FA) and uploaded credentials for an admin to
  review.
- **Profile and availability:** a public profile with one session length and one fee, weekly hours that become bookable times, and time off.
- **Appointments:** accept, decline or offer other times, with reply deadlines; reschedule or cancel, with the effect on
  the score shown first; and a dashboard of sessions per month.
- **Reliability:** the score clients see, what counted against it and when that drops off, and the booking rules.
- **Video sessions** in the browser, with the client's attendance read from LiveKit and automatic no-show handling.
- **Notebook:**
  - encrypted clinical notes (SOAP and other templates) that save as you type;
  - finalize a note, then add addenda;
  - follow-ups carried to the next session, and search across notebooks.
- **Shared records:** read the journal entries a client chose to share, with their topics.

### For admins
- Review credential evidence, verify or reject therapists, suspend and restore accounts, and read the audit log.

## Privacy and security

- **Two-factor sign-in** for therapists and admins (authenticator codes plus single-use backup codes). The backend
  checks the code and adds an `mfa` claim that the API and the Firestore rules require.
- **Encrypted notes and credentials:** AES-256-GCM with a separate key for each therapist. Those keys are themselves
  encrypted with a master key that lives only on the server.
- **The client decides what is shared.** Therapists see only the entries a client shares, and lose access as soon as
  sharing stops.
- **Voice recordings aren't kept.** Speech is streamed through the backend to Deepgram, and only the text is saved.
- **Firestore security rules:** the apps write only their own data (journal entries and shares). Bookings,
  statuses, verification and notes go through the backend.
- **Booked times stay private:** a booked time says only that it is taken, never who booked it.

## Architecture

```mermaid
flowchart LR
  app["Android app<br/>(Flutter)"] -->|REST + Firebase ID token| api["Backend<br/>(FastAPI)"]
  portal["Therapist portal<br/>(React + Vite)"] -->|REST + Firebase ID token| api
  app <-->|reads, own writes| fs[("Cloud Firestore<br/>+ security rules")]
  portal <-->|reads| fs
  api <-->|Admin SDK| fs
  app & portal -->|sign-in| auth["Firebase Auth"]
  api --> lk["LiveKit Cloud<br/>(video)"]
  app & portal <-->|WebRTC| lk
  api --> gem["Google Gemini<br/>(journal topics and prompts)"]
```

| Part | Folder | Technology |
|---|---|---|
| Android app | [`user-app/`](user-app) | Flutter, Riverpod, go_router, livekit_client, record, web_socket_channel |
| Therapist and admin portal | [`therapist-portal/`](therapist-portal) | React 19, Vite, React Router, TipTap, livekit-client |
| Backend | [`api/`](api) | Python, FastAPI, Firebase Admin, APScheduler, cryptography, pyotp, google-genai, websockets (Deepgram) |
| Database and sign-in | [`firebase/`](firebase) | Firebase Authentication, Cloud Firestore, security rules |

Everything runs on free tiers: the Firebase Spark plan, LiveKit Cloud and Google AI Studio.

## Repository layout

```
api/                FastAPI backend: routes, encryption, 2FA, LiveKit rooms, scheduled jobs, tests
therapist-portal/   React web portal for therapists and admins
user-app/           Flutter Android app for clients (models for speech-to-text in assets/speech)
firebase/           Firestore security rules and indexes
files/              Design documents, UI mockups and the list of deviations from the design
docs/screenshots/   Screenshots used in this README
```

## Getting started

You need Python 3.12+, Node.js, the Flutter SDK, the Firebase CLI, and your own Firebase project, LiveKit Cloud
project and (optionally) a Gemini API key.

1. Create a Firebase project with Email/Password sign-in and Firestore. Save a service-account key as
   `api/serviceAccount.json`.
2. Copy `api/.env.example` to `api/.env` and fill it in. It needs the LiveKit keys and a `MASTER_KEY`, and optionally
   `GEMINI_API_KEY`.
3. Deploy the rules: `firebase deploy --only firestore:rules,firestore:indexes`.
4. Start the backend and the portal:
   ```bash
   cd api && python -m venv .venv && .venv\Scripts\activate && pip install -r requirements.txt
   uvicorn app.main:app --reload --port 8000
   cd therapist-portal && npm install && npm run dev
   ```
5. Run the app on an Android device: `cd user-app && flutter run --dart-define=API_URL=http://localhost:8000`
   (after `adb reverse tcp:8000 tcp:8000`).

The full steps are in **[DEVELOPMENT.md](DEVELOPMENT.md)**:
- creating the first admin;
- the Android build settings;
- helper scripts that simulate clients;
- running the tests.

The Firebase settings in this repository point to the project's own Firebase project. Replace
`user-app/lib/firebase_options.dart`, `user-app/android/app/google-services.json`,
`therapist-portal/src/firebase.js` and `.firebaserc` with your own.

## Testing

| Suite | Tests |
|---|---|
| Backend unit tests (in-memory fakes for Firestore, Auth, LiveKit and Gemini) | 251 passing |
| Portal unit tests (Vitest + Testing Library) | 123 passing |
| App unit and widget tests (`flutter test`) | 250 passing |
| Live system tests: the real Firebase project, LiveKit and Gemini, the portal in Microsoft Edge (Playwright), and the app on a real Android tablet | 6 suites |

The live system tests cover the whole path:
- a therapist joins, is verified and publishes;
- a client requests a session from the app and pays (demo) once it is accepted;
- both hold a real video call while the therapist writes notes;
- journals with formatting and photos are written offline and upload once, shared and unshared, exported and locked;
- a spoken entry is turned into text while it plays.

See [DEVELOPMENT.md](DEVELOPMENT.md#tests).

## Status

| Area | Status |
|---|---|
| Therapist onboarding, admin review, profiles and availability | Done |
| Booking with offers, refunds, rescheduling, reliability score, reviews and in-app notifications | Done |
| Video sessions (LiveKit) with attendance and no-shows | Done |
| Encrypted notebook, templates, follow-ups | Done |
| Journal: formatting, photos, prompts, offline, sharing, insights, PIN lock, PDF export, voice | Done |
| AI companion (avatar, voice conversation, memory, emotion detection) | Planned |
| Real payments (paying is a demo now) | Planned |
| Therapist guidance for the companion, Wellness Hub, full Safety Hub, push notifications | Planned |

Details:
- [IMPLEMENTED.md](IMPLEMENTED.md): everything built so far, screen by screen.
- [files/DEVIATIONS.md](files/DEVIATIONS.md): where the build differs from the design document, and why.

## Acknowledgements

- Speech to text: [Deepgram](https://deepgram.com) (Nova-3, live streaming).
- Video: [LiveKit](https://livekit.io).
- Journal topics: Google Gemini.

> EmpathOS supports care by qualified professionals. It does not replace it. In an emergency in Pakistan, call
> Rescue 1122 or Police 15.
