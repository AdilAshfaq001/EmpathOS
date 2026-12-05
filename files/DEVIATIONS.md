# Deviations from the design document (v2)

What we built differently from `files/EmpathOS Product & Technical Design Document v2.md`, and why.

## Journal (section 3.9)

- **The journal follows the Journal Module Spec and its mockups (`files/Journal/`), not section 3.9's screens.**
  - Why: the spec came later and replaces them: photos, formatting, bookmarks, Generate prompt, Insights tiles, a PIN
    lock, PDF export and Select mode.
- **Inside the journal, the look is the mockups' (paper background, Nunito, steel blue), not the app's theme.**
  - Why: the spec and mockups define it; the rest of the app keeps its own theme and has no bottom navigation bar.
- **Photos are stored in Firestore, compressed on the phone (one document per photo, up to about 850 KB), not in
  Cloud Storage.**
  - Why: Cloud Storage needs a paid plan, and Firestore keeps photos working offline with their entry.
- **Forgot PIN uses a Firebase email sign-in link and a small page of its own (`empathos-pin-reset.web.app`).**
  - Why: the spec asks for an email reset; this needs no mail server, and the page is kept apart from the portal.
- **Voice is a panel inside the editor, with no separate Speak screen or voice notice.**
  - Why: the spec puts voice in the editor's toolbar. The journal privacy notice already says that audio never leaves
    the phone.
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

- **A booked slot stores `booked: true` and the appointment id, not `bookedBy` (the client's id)** (section 6).
  - Why: availability is publicly readable, so `bookedBy` would show anyone which client booked which therapist.

## Notifications

- **In-app notifications only, no FCM push yet** (the doc sends push reminders 24 h and 15 min before a session).
  - Why: this keeps the first build simple. Push can be added later without changing the data.

## Therapist portal

- **Trends are demo data for now** (section 3.13).
  - Why: trends come from companion sessions, and the companion isn't built yet.

## Sign-in

- **The backend accepts Firebase tokens up to 10 seconds early.**
  - Why: the development laptop's clock runs behind Google's, which made fresh tokens fail with "Please sign in again".
