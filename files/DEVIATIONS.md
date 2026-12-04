# Deviations from the design document (v2)

What we built differently from `files/EmpathOS Product & Technical Design Document v2.md`, and why.

## Journal (section 3.9)

- **No emotion detection on journal entries** (the doc uses DistilBERT on each entry).
  - Why: emotions from journals are not shown anywhere, in the app or in the therapist portal, so the model added work and risk for no visible result.
- **Topics are saved on the entry itself, not in an `insights` sub-collection** (section 6).
  - Why: deleting an entry then removes its topics in the same write, even offline (FR7.7). It also needs fewer Firestore reads on the free plan.
- **Offline entries use Firestore's own offline storage, not an encrypted Hive/SQLCipher store** (section 6, "Device").
  - Why: Firestore already saves writes on the phone and uploads them later. Entry ids are made on the phone, so a retry never creates a duplicate (FR7.8, FR7.9). This needs no extra package or sync code.
- **Voice entries are turned into text on the phone (sherpa-onnx), not by Google Cloud Speech-to-Text through `POST /journals/transcribe`** (sections 3.9, 5.8, 7.1).
  - Why: the audio never leaves the phone and is never saved, which is stronger than "deleted after transcription" (FR7.4). It also costs nothing and works offline.
  - Trade-off: it is less accurate with accents and Urdu names, so the client always checks and fixes the text before saving (FR7.3). The model takes about 20 s to load on the test tablet, so it loads once, ahead of time.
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
