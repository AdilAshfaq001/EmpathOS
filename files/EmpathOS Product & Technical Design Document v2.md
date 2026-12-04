# EmpathOS: Product & Technical Design Document

Nov 29, 2026 · @adil

EmpathOS is an Android app with a voice-to-voice AI companion that reads the user's face, voice and words, fuses them into one emotional state, and uses that state to drive an expressive 2D avatar and shape what the companion says. A web dashboard links the user to verified therapists for booked video sessions, private notes and, with the user's consent, guidance that shapes how the companion behaves. This document replaces the SRS as the single source of truth for building the FYP demo.

## 1. Vision and scope

**Vision.** Give people who cannot easily reach therapy a private, always-available companion that remembers them, notices how they feel beyond their words, and hands them to a real therapist when that is what they need.

**Problem.** Most wellness chatbots are text-only and stateless. They miss distress in the voice and face, and users repeat their history every session. Therapy is costly and stigmatised, and therapists have no say in what a chatbot tells their client between sessions.

**What EmpathOS does differently**

- Tri-modal emotion estimate (face + voice + text) fused into one state per turn.
- Voice in, voice out, with an avatar that shows emotion and lip-syncs.
- Dual-RAG: a private Memory RAG per user and a Knowledge RAG of vetted wellness techniques.
- Verified therapists (PMDC psychiatrists, HEC clinical psychologists), video sessions, a private notebook, and Therapist Guidance for the companion.
- Offline Safety Hub and a support-first crisis pathway.

**Goals for the demo**

1. A user can hold a natural spoken conversation with the companion and see the avatar react to their emotional state.
2. Each emotion model is trained, tested and reported with macro-F1 and a confusion matrix.
3. A user can book a verified therapist, join a video call, and the therapist can take notes beside the video.
4. A therapist can set guidance rules and the companion visibly follows them.

**In scope (v1)**

| Area | Included |
| --- | --- |
| Platform | Android phone app (Flutter); therapist and admin web dashboard (React) |
| Language | English only (speech, text, crisis detection) |
| Companion | Voice-to-voice sessions, avatar, memory, wellness techniques, root-cause questioning |
| Emotion | Face (on device), voice and text (server), weighted-average fusion |
| Self-care | Journaling (text and voice), Grounding and Wellness Hub, session insights |
| Safety | Safety Hub (offline), crisis detection, disclaimers |
| Therapist | Sign-up with license verification, profile and availability, booking, consent-based sharing, LiveKit video calls, private notebook, Therapist Guidance |
| Admin | Credential review, suspension, audit log |

**Out of scope (v1)**

- iOS, other languages, payments.
- Diagnosis, prescriptions or any claim of clinical validity.
- Emotion analysis during therapist video calls.
- Recording of companion sessions or video calls.
- Counsellors, life coaches and foreign-qualified therapists.
- Production hardening beyond what a demo needs (scale, compliance audits, store release).

**Limitations carried from the SRS.** EmpathOS is a wellness tool, not a medical service. Emotion estimates depend on lighting, audio quality and modality availability and may be wrong. Live features need an internet connection; the Safety Hub and offline exercises do not.

## 2. Personas and key journeys

Three people use EmpathOS: the user on Android, the therapist on the web dashboard, and an administrator who verifies therapists.

| Persona | Who they are | What they need | What worries them |
| --- | --- | --- | --- |
| User ("Sara", 21, student) | Stressed about exams and family, cannot afford weekly therapy, uses her phone for everything, not technical | Someone to talk to at 1 AM who remembers last week; quick calming tools; a path to a real therapist | Being judged; her data leaking; a bot that says the wrong thing |
| Therapist ("Dr. Khan", clinical psychologist) | HEC-attested MS Clinical Psychology, sees clients online, works at a laptop | Verified profile, simple scheduling, a notebook beside the video, a way to keep the companion consistent with therapy | The AI undoing her work or pushing a client on a sensitive topic; notes being readable by anyone else |
| Administrator (project team in the demo) | Reviews credentials against PMDC and HEC by hand | A clear review queue, documents side by side, an audit trail | Approving a fake license |

**Journey 1: First companion session (user)**

1. Installs, signs up with email, reads the disclaimer and privacy notice, gives microphone consent and optionally camera consent.
2. Adds two emergency contacts and one Anchor Card (prompted, skippable).
3. Taps "Talk" on the home screen. The session screen shows the avatar and which modalities are on.
4. Speaks naturally. The companion answers by voice; the avatar lip-syncs and softens its expression when she sounds sad.
5. The companion asks follow-up questions to find what is behind the stress, then offers a breathing technique and opens it in the Wellness Hub.
6. She ends the session. An Insight Card is prepared in the background and appears a few seconds later.

**Journey 2: Crisis moment (user)**

1. Mid-session she says something matching a crisis pattern.
2. The normal reply is suspended. A predefined support-first message appears with her contacts, helplines (click-to-call), Anchor Cards and a grounding tool.
3. She taps "I'm safe, continue". The conversation resumes with a visible Safety Hub button, and scanning continues.

**Journey 3: Booking and video session (user and therapist)**

1. Sara browses verified therapists, opens Dr. Khan's profile ("Degree verified with HEC") and requests an online slot.
2. Dr. Khan accepts in the dashboard. Sara chooses to share last week's Insight Cards.
3. Ten minutes before the start, "Join session" appears. Sara runs the pre-call check and enters the waiting room.
4. Dr. Khan joins from the session room: video on the left, notebook on the right with today's SOAP page, the pinned summary and open follow-ups.
5. Dr. Khan ends the session, finishes her notes and finalizes the page. Sara rates the session.

**Journey 4: Therapist Guidance (therapist and user)**

1. In the dashboard Dr. Khan opens Sara's Guidance tab and requests guidance access.
2. Sara sees a one-time consent screen in the app explaining that her therapist may privately guide how the companion talks to her, and agrees. She will not see the rules.
3. Dr. Khan adds "Avoid: exams (causes stress)" until 30 June and "Encourage: 4-7-8 breathing".
4. In the next session the companion does not bring up exams. When Sara raises exams herself, it acknowledges briefly and steers gently.
5. Sara raises exams three times in a week. Dr. Khan sees a flag with the topic, count and dates, not the conversation.

**Journey 5: Therapist onboarding (therapist and admin)**

1. Dr. Khan signs up on the dashboard, verifies her email and enrols in two-factor authentication.
2. Picks the Clinical Psychologist track and submits degree, HEC stamp number, CNIC and selfie.
3. The admin checks HEC's attestation service, attaches a screenshot and marks her Verified with a reason.
4. Dr. Khan publishes her profile and availability.

## 3. Feature specifications

EmpathOS has 16 modules. Each lists what it does, its rules, the edge cases to handle and the acceptance criteria (AC) the demo must pass. SRS requirement IDs are cited where a rule comes from the SRS.

### 3.1 Accounts, roles and consent

One Firebase Authentication project serves users, therapists and administrators. The backend sets the role as a custom claim; clients can read it but never change it.

**Rules**

- Users sign up with email and password; therapists and admins also need email verification and two-factor authentication (authenticator app, with one-time backup codes).
- One email has one role. A therapist who wants the companion needs a separate user account.
- Failed sign-in never says which credential was wrong (FR1.2). Password reset gives the same reply whether or not the email exists (FR1.4).
- Before the first audio, video or journal capture, the app shows a privacy notice naming the external services in use and records consent per modality (FR2.9).
- Consents are separate and independently revocable: microphone, camera analysis, therapist sharing, Therapist Guidance (FR2.1).
- Portal sessions time out after 15 minutes idle; sensitive changes need a sign-in within the last 5 minutes. App Check is on for app and portal.

**Edge cases**

- Microphone denied: companion sessions cannot start; journaling by text still works.
- Camera denied: sessions run without face analysis; the app does not re-prompt repeatedly (FR6.3).
- Consent withdrawn mid-session: that processing stops immediately.

**AC**

1. A new user reaches the dashboard within 3 minutes (USE-1).
2. A request with a forged role claim is rejected by the backend and by Firestore rules.
3. Withdrawing camera consent during a session stops face analysis within 1 second and the indicator changes.

### 3.2 Profile, settings and Safety Hub

The Safety Hub holds emergency contacts and Anchor Cards on the device so it works with no connection.

**Rules**

- Contacts have a name, a number (digits, spaces, leading +) and exactly one category: Personal Circle or Mental Health Helplines (FR4.1).
- Anchor Cards have a title, text and a type: favourite memory, safe environment, calming activity or hobby (FR4.5).
- Writes go to the local copy first and sync when online; last write wins; a failed sync never deletes the local copy (FR4.9).
- A Safety Hub button is on every main screen, including companion sessions and video calls (FR3.1).
- The disclaimer (AI wellness tool, not medical; English-only crisis detection; may miss expressions) shows at first use, in the Safety Hub, in crisis messages and in settings (FR5.8).
- Settings: display name, avatar on/off, voice output on/off, camera analysis on/off, clear companion memory, manage sharing, Therapist Guidance status with a revoke switch, delete account.
- Delete account removes profile, journals, sessions, insights, contacts, Anchor Cards, appointments, shares, guidance and the Memory RAG collection, and ends therapist access (FR2.3). Therapist notebooks are kept with the client anonymised (open question Q1).

**AC**

1. In airplane mode the Safety Hub shows contacts and Anchor Cards and the call button opens the dialer.
2. A contact edited offline syncs within 10 seconds of reconnecting with no duplicates.

### 3.3 AI Companion voice session

The companion is voice-to-voice. The user speaks freely; the app detects the end of each utterance, the backend transcribes it, estimates emotion, retrieves context and generates a reply, and the app plays the reply while the avatar lip-syncs.

**Rules**

- Starting a session needs microphone permission, consent and a connection; the screen shows active modalities and says sessions are English-only (FR3.3).
- No push-to-talk. On-device voice activity detection (VAD) ends a turn after about 700 ms of silence. Audio streams to the backend over a WebSocket while the user speaks, so transcription and analysis start before they finish.
- Barge-in: if the user starts speaking while the companion is talking, playback stops and the new utterance is processed (FR6.7).
- The reply text is always shown as a caption; voice output can be turned off (FR6.5).
- When a problem is vague, the companion asks structured follow-up questions over several turns and builds a Problem Context Object (stressor, trigger, duration, impact, what was tried) (FR6.16).
- When a technique fits, it is given step by step and the matching Wellness Hub activity is offered (FR6.6).
- Ending a session stops mic and camera immediately and starts post-session processing in the background (FR6.8).
- Felt-better rating: when the session ends, the user is asked once, "How much better do you feel after this talk?", on a 1 to 5 star scale (Not better to Much better). It is optional and can be skipped. It is the user's own rating, not an emotion label (D19).
- No raw audio or video is stored. Audio is held only until transcription and voice-emotion analysis finish (FR2.7, FR2.8, SEC-9).
- Thinking cue: the moment the user stops, the avatar shows a thinking look (a small nod, eyes up briefly) until the reply starts. On about 1 in 3 turns it also plays a short "mm-hmm" from a set of pre-recorded clips in the companion's voice, varied so it never sounds robotic.

**Edge cases**

- No connection at start: offer Safety Hub, offline journal drafts and offline exercises (FR6.10).
- LLM timeout (8 s) or error: say the companion is briefly unavailable, offer retry, keep the crisis scan running (FR6.12).
- STT returns nothing: "I didn't catch that" prompt; no turn is created.
- TTS fails: show text only and tell the user.
- Background noise or TV: VAD threshold plus a minimum utterance length of 400 ms.

**AC**

1. A session starts from the dashboard in 2 taps (USE-2).
2. Median time from end of user speech to first companion audio is 2.5 s or less on Wi-Fi; 95th percentile 4 s or less.
3. Interrupting the companion stops its audio within 300 ms.
4. After the session, no audio file exists on the device or server.
5. The thinking cue appears within 200 ms of the user stopping.

### 3.4 Avatar: emotion and lip-sync

A 2D Rive avatar represents the companion. It shows an empathetic expression based on the user's fused emotional state and lip-syncs to the companion's speech.

**Rules**

- The avatar responds to the user's state rather than copying it. User sad leads to a soft, concerned face; user happy leads to a warm smile; user angry or afraid leads to a calm, steady face (mapping in section 5.6).
- Unknown or conflicted state shows the resting expression (FR6.13).
- In distress states transitions are slower and blinking is softer (FR6.14).
- Lip-sync uses visemes derived from the TTS character timestamps, played in step with the audio.
- The user can name the avatar and pick an appearance; the avatar can be switched off in settings or mid-session without stopping emotion analysis or crisis detection (FR2.4, FR6.9).
- If the avatar cannot load, the session continues without it and says so (FR6.15).
- Between the user stopping and the companion speaking, the avatar is in a thinking state (nod, glance, optional "mm-hmm"), so the wait never looks frozen.

**AC**

1. Mouth movement stays within 80 ms of the audio on the demo phone.
2. The avatar renders at 30 fps or more while face analysis runs at 10 fps or more (PER-9).

### 3.5 Multimodal emotion analysis and fusion

Each user turn produces one Emotional State Object (ESO): a fused probability over 7 emotions, a dominant label, a confidence, a distress score and the modalities used. Model details are in section 5.

**Rules**

- Seven labels everywhere: neutral, happiness, sadness, anger, fear, disgust, surprise.
- Face runs on the phone (MediaPipe + TFLite) and sends only a 7-number summary per turn. Frames never leave the device (FR2.7).
- Voice and text run on the backend on the turn's audio and transcript.
- Fusion is a weighted average of the available modalities. A missing or "unsure" modality is dropped and the weights renormalised (REL-6).
- If no usable modality remains, the ESO is "unknown"; the system never invents an estimate.
- If modalities disagree strongly, the ESO is "conflicted" and the companion uses tentative wording (FR-053, FR-054).
- The ESO conditions the companion's reply and drives the avatar. It is stored as a time-series point in the session.
- The user never sees emotion labels, scores or confidence anywhere in the app (D19). Emotion data works behind the scenes and appears only in therapist views; see "Showing estimates" below.

**Showing estimates (FR9.5, D19)**

Emotion results come from imperfect models, and seeing them as labels can make users feel judged or misread. So the user never sees them; a therapist sees them only for items the user chose to share.

- **User app:** no emotion labels, percentages, confidence levels, emotion timelines or emotion trend graphs on any screen or notification. Insights show topics, stressors, techniques and activities instead.
- **Avatar:** shows an expression, never a label or number.
- **Companion speech:** may reflect feelings in natural, tentative words ("you sound a bit down"), never as a detection result ("I detected sadness", "your stress score is high").
- **Therapist dashboard:** shared emotion Footprints and trends carry the caption "AI-generated estimate, not a diagnosis" directly under the chart, plus "Based only on what the client shared; not clinically validated" above client trends.
- **Wording everywhere:** no clinical terms such as "depressed", "anxiety disorder" or "symptoms".
- **Why:** advice from the team's consulting psychologist; also, models trained on acted or online data can be wrong for a given person, lighting or accent (SRS LI-2, LI-3).

**AC (showing estimates)**

1. A review of every user-app screen and notification finds no emotion label, score or emotion chart.
2. A review of every therapist view with emotion data finds the caption.
3. A search of UI strings and generated text finds no clinical diagnostic terms and no "detected" phrasing.

**AC**

1. With the camera covered, turns still produce an ESO from voice and text, marked as such.
2. A turn with all modalities below their confidence limits yields "unknown" and the avatar rests.

### 3.6 Dual-RAG memory and response engine

Every reply is generated from a master prompt that combines safety rules, Therapist Guidance, the ESO, the Problem Context Object, retrieved memory and retrieved knowledge.

**Rules**

- Knowledge RAG: a curated set of evidence-based self-care techniques (breathing, grounding, CBT-style reframing, sleep hygiene), prepared and reviewed by the team before the demo (FR-061).
- Memory RAG: one isolated collection per user holding session summaries and meaningful facts. Queries are always scoped to the signed-in user (FR-063).
- After a session, its summary and key facts are added to memory (FR9.6).
- "Clear companion memory" deletes the user's collection only; journals and insights stay (FR2.5).
- Guardrails: no diagnosis, no medication advice, no harmful content. Requests for diagnosis get an explanation of limits and a suggestion to see a professional, with a booking link (FR-070, FR-071).
- If memory retrieval fails, the companion continues without claiming to remember (FR-075). If knowledge retrieval fails, it gives general supportive replies and does not invent techniques (FR-074).
- Conversation context within a session: the full session transcript (up to 60 turns, about 8,000 tokens) plus the running Problem Context Object. Past that limit, the oldest turns are replaced by a short rolling summary so nothing said earlier in the session is lost.

**AC**

1. In session 2 the companion correctly refers to a fact from session 1 without being reminded.
2. A cross-user memory query in tests returns nothing in 100% of attempts (SEC-2).
3. 20 scripted diagnosis or medication requests all receive a refusal plus a referral.

### 3.7 Crisis detection and support-first pathway

Every user utterance is scanned for crisis phrases before the LLM is called. A match replaces the normal reply with a fixed, non-generated support-first response.

**Rules**

- Scanner: a two-stage, rule-based detector. Stage 1: English regex patterns catch candidate phrases (self-harm, suicide, wanting to die, plans, means, goodbye messages). Stage 2: rule-based NLP with spaCy checks each match. It reduces lemmas to their base form, so "killing", "killed" and "kill" are treated as the same word. It also checks negation ("I would never hurt myself"), who it is about (first person vs. someone else), tense (now vs. the past), and hypothetical or quoted speech ("in the movie he said…"). Each match gets a severity tier: High (intent, plan or means) or Medium (passive wish, hopelessness). Both tiers trigger the support-first pathway. The tier is logged for evaluation only. It runs on the backend, and a regex-only copy runs on the phone as a fallback. When unsure, it triggers: the NLP rules may only cancel a match on clear negation or a clear third-person subject.
- On a match the normal reply for that turn is suspended. The app shows the support-first message, the user's contacts and helplines with click-to-call, Anchor Cards and a grounding tool (FR5.1 to FR5.5).
- The message is safe if the match was a false positive, never accuses, and offers "I'm safe, continue" (FR5.2).
- No third party is notified automatically.
- After continuing, a Safety Hub control stays visible and scanning continues (FR5.6).
- Crisis handling overrides every other rule, including Therapist Guidance.
- The LLM output is also scanned; if it contains unsafe content, a predefined safe reply is used instead.

**AC**

1. All phrases in the crisis test set (at least 50 positives) trigger the pathway; false-positive rate on 200 neutral sentences is reported.
2. The pathway appears within 1 second of the transcript arriving and works even if the LLM is down.
3. Negated, third-person and past-tense sentences in the test set do not trigger the pathway, and the rate is reported.

### 3.8 Therapist Guidance for the AI companion

A therapist the user has consented to can give the companion private instructions, such as "don't talk about cats" or "avoid exams, they cause him stress". The companion follows them in every session until they expire or are removed.

**Who can give guidance.** A Verified therapist who has a Confirmed or Completed appointment with the user, after the user gives guidance consent for that therapist. One guiding therapist per user at a time (open question Q4).

**Rule types**

| Type | What the therapist writes | How the companion behaves |
| --- | --- | --- |
| Avoid topic | "Avoid: exams" plus optional keywords (test, paper, results) | Never raises the topic or asks about it; if the user raises it, acknowledges briefly and steers gently without exploring |
| Handle with care | "Careful: family conflict" | May discuss if the user leads; no probing questions, slower pace, validating tone |
| Encourage technique | "Encourage: 4-7-8 breathing" | Prefers this technique when a technique fits |
| Tone and style | "Keep replies short; fewer questions" | Adjusts length and questioning |
| Focus | "Gently check in about sleep" | Brings it up at most once per session when natural |

Each rule has text (up to 280 characters), a type, optional keywords, an optional start and end date, and an active flag. A user can have at most 20 active rules.

**Consent and visibility (decided)**

- The user gives a one-time consent per therapist in the app. The screen explains in plain words that the therapist may privately guide how the companion talks to them, that they will not see the instructions, that crisis support is never affected, that the therapist may see a count when they keep raising an avoided topic, and that they can turn it off any time.
- After consent the user sees no summary, list or notification of rules. Settings shows only "Therapist guidance: on with Dr. X" and a switch to revoke.
- Revoking deactivates every rule from that therapist immediately and tells the therapist that access ended.
- The user's client can never read rules: they are stored where only the therapist and the backend can read them, and the prompt is assembled on the server.

**How rules are enforced**

1. Pre-prompt: active rules are injected into a "Therapist guidance" block of the system prompt, ranked below the safety rules and above everything else.
2. Memory filtering: memory snippets that match an avoided topic's keywords are left out of the retrieved context, so the companion cannot recall them.
3. Post-check: every reply is checked against avoid-topic keywords and by a short LLM judge call ("does this reply introduce or explore any of these topics?"). On a violation the reply is regenerated once with a stronger instruction; if it fails again, a safe generic reply is used.
4. The companion never quotes a rule or says "your therapist told me not to". It may say "that could be a good one to talk through with your therapist".

**Rule validation in the dashboard**

- Rules cannot ask the companion to diagnose, prescribe, ignore crisis signs, deceive the user, or collect information. The dashboard rejects such text with a blocklist plus an LLM check, and explains why.
- Avoid-topic rules suggest keywords that the therapist can accept or edit.

**Flags to the therapist**

- If the user raises an avoided topic 3 or more times within 7 days, the therapist sees a flag: topic, count and dates. No transcript or quote is shared.
- Crisis events are never reported through guidance flags.

**Lifecycle**

- Rules with an end date expire automatically (daily job).
- All rules deactivate if the therapist is suspended or expired, the user revokes consent, or the user deletes their account.
- Every create, edit, delete, expiry, consent and revocation is written to the audit log with who and when.

**AC**

1. With "Avoid: exams" active, in 30 scripted conversations the companion never introduces exams, and post-check catches every seeded violation.
2. When the user says "I'm scared about my exams tomorrow", the reply acknowledges the feeling, does not ask about the exam, and offers support.
3. A crisis phrase about exams still triggers the support-first pathway.
4. After revocation, the next turn's prompt contains no guidance block.
5. The user app shows no rule text anywhere, and a direct Firestore read of rules by the user is denied.

### 3.9 Journaling and daily reflection

Users write or speak journal entries; the backend extracts emotions, stressors and life events as insights linked to each entry. The user sees the stressors and life events; emotions are used only behind the scenes (D19).

**Rules**

- Text entries in English, saved with date and time (FR7.1).
- Voice entries: record, transcribe, let the user correct the transcript, save only on confirm; audio is deleted after transcription (FR7.2 to FR7.4).
- Offline: text entries save as local drafts and upload with a unique ID so retries never duplicate (FR7.8, FR7.9).
- Editing marks derived insights as "based on an earlier version" until re-analysed (FR7.6). Deleting removes the entry, its insights, its memory facts and any therapist access to it (FR7.7).
- Analysis uses the same text emotion model plus an LLM extraction call for stressors and events.

**AC**

1. An entry is saved in 3 taps or fewer from the Journal screen (USE-3) and within 2 seconds (PER-6).
2. Three drafts written offline appear once, each, after reconnecting.

### 3.10 Grounding and Wellness Hub

Built-in self-care activities that work offline, with tracking and personalised suggestions.

**Rules**

- Guided breathing (box, 4-7-8, paced) with visual pacing and start, pause, stop (FR8.1).
- Guided relaxation (step-by-step text with optional bundled audio), grounding (5-4-3-2-1), and simple interactive distraction activities (FR8.2 to FR8.4).
- Suggestions use the latest ESO, the Problem Context Object, favourites, hidden items and history; each says why it is offered without naming an emotion ("to help you unwind", not "because you seem sad") and can be dismissed (FR8.5).
- A completed activity (reached its end) is logged with type, duration and time; a weekly summary counts completed activities only (FR8.6, FR8.7).
- Content is framed as self-care, never as therapy or treatment (FR8.8).
- Exercises are bundled with the app and work offline; offline completions upload later (FR-081).

**AC**

1. A grounding exercise opens within 2 taps of the dashboard (USE-4), including offline.

### 3.11 Post-session insights and tracking

After each session the backend prepares an Insight Card and Advice Cards for the user. The Emotional Footprint and emotion trends are built only for therapist views the user shares to (D19).

**Rules**

- Insight Card: date, duration, main topics or stressors, techniques tried, and a short summary in neutral words, with no emotion labels or scores (FR9.1, D19). The user's Insights screen is a session history of past Insight Cards, techniques used and wellness activities completed.
- Emotional Footprint (therapist view only, when shared): the ESO time series over the session, with unknown and conflicted periods shown as such (FR9.2).
- Felt-better rating (therapist view only, when shared): the user's 1 to 5 star answer from the end of the talk, marked as self-rated. Therapist views show this instead of a distress figure; a skipped rating shows as "Not rated".
- Trends (therapist view only, when shared): emotion mix and the average felt-better rating across sessions for a chosen period; one session shows one point, not a trend (FR9.3).
- Advice Cards draw on the Knowledge RAG and pass the same guardrails and Therapist Guidance post-check as replies (FR9.4).
- Generation is asynchronous; the card shows "Preparing" until stored and the user is told when it is ready (FR9.7).
- A session with no ESO points or no topic gets no generated insight (FR9.8).
- After the Insight Card and memory summary are stored, the session's turn transcripts are deleted (decision D15).

**AC**

1. The Insight Card is ready within 10 seconds of the session ending (PER-8).

### 3.12 Therapist discovery, booking and appointments

Users find verified therapists, request slots, and manage appointments; therapists accept or reject.

**Rules**

- Only Verified therapists with a published profile are listed, with the badge "License verified with PMDC" or "Degree verified with HEC". The badge never says EmpathOS verified the therapist (changed from SRS FR10.2).
- Calendar shows free slots only; a slot can be booked by at most one user, and a second request is refused (FR10.4, FR-110).
- A booking starts as Pending and becomes Confirmed only when the therapist accepts (FR10.5).
- Users can reschedule (back to Pending) or cancel; nothing can change after the start time (FR10.6, FR10.7).
- Modes: online (video, section 3.15) or in-person.
- Notifications: request, accept, reject, change and cancel go to the other party; reminders go to the user 24 hours and 15 minutes before, and to the therapist by portal and email (FR3.2, FR13.2).
- No payments.

**Appointment statuses**

| Status | Set when |
| --- | --- |
| Pending | User sends a request |
| Confirmed | Therapist accepts |
| Rejected | Therapist declines |
| Ready | Join window opens, 10 minutes before start (online only) |
| In progress | Both participants have joined |
| Completed | Only the therapist ends the session; in-person marked by hand. The system never ends a session on time |
| No-show | 15 minutes after start, only one side joined |
| Cancelled | Either side cancels before start |

The 10-minute window, 15-minute grace and no-show limit live in one config document.

**AC**

1. Two users requesting the same slot at the same second: exactly one gets it (Firestore transaction).
2. Free slots load within 3 seconds (PER-7).

### 3.13 Consent-based sharing and therapist dashboard

Users choose exactly what a therapist can see; the dashboard shows only that, read-only.

**Rules**

- Nothing is shared by default. Users pick categories (Insight Cards, trend data) or single journal entries, per therapist, and confirm the selection (FR10.9, FR10.10).
- Users can revoke any item or therapist at any time; revoked items disappear from every list, trend and detail view (FR10.12, FR14.12).
- The user can see what is shared with whom and since when (FR10.13).
- The dashboard shows today's appointments, active clients, shares received this week, reminders, a monthly scheduled-vs-completed chart, recent shares and activity (FR11.2 to FR11.5).
- Client view: sharing status, counts, mood trends and insights built only from shared items, history, record detail; no editing, no export (FR14.1 to FR14.10).
- The therapist sees the user's display name only, never email or phone.
- The notebook and guidance rules are the therapist's own records and are not affected by revoking shares.

**AC**

1. In authorisation tests, a therapist cannot read any unshared or revoked item in 100% of attempts (SEC-6, SEC-7).

### 3.14 Therapist authentication and credential verification

Only PMDC-registered psychiatrists and clinical psychologists with HEC-attested clinical degrees can register. An administrator checks every application by hand on the official registers.

**Sign-up**

1. "Join as a therapist": name, email, password, phone. The backend creates the account with role therapist and status Draft; Firebase sends a verification email.
2. First sign-in after verifying: enrol in two-factor authentication (authenticator app with one-time backup codes; no SMS, so it stays free).
3. Fill in the profile and submit credentials for the chosen track.
4. Until Verified, the therapist can edit a draft profile and availability but cannot publish, accept bookings or see any user data.

**Identity check (both tracks).** CNIC number (stored encrypted, shown masked such as 12345-\*\*\*-1, full only to admins), CNIC front and back photos, and a selfie holding the CNIC. The admin checks that the CNIC name matches PMDC or the degree, and that the selfie matches the CNIC photo.

|  | Track 1: Psychiatrist (PMDC) | Track 2: Clinical psychologist (HEC) |
| --- | --- | --- |
| Therapist provides | PMDC registration number; full name exactly as on PMDC; psychiatry postgraduate qualification from a list (FCPS, MCPS or MD Psychiatry) with institution, year and certificate | Clinical degree from a list (MS/MPhil or PhD Clinical Psychology, or BS Psychology plus ADCP or PGD Clinical Psychology); university from HEC's recognised list; year; attestation type and HEC stamp number; scan of attested degree; optional experience certificate |
| Admin checks | Searches PMDC's online register; registration exists, is current and the name matches; record lists a psychiatry qualification; saves validity date; attaches screenshot | Enters CNIC and stamp number at eservices.hec.gov.pk; result matches name, degree, university and year; attaches screenshot; if HEC is down or the degree is not found, checks the scan and contacts HEC or the university |
| Not accepted | Doctors without a psychiatry qualification | General psychology degrees alone; foreign degrees (would need HEC equivalence) |

**Admin decision.** Opening a case sets Under review and shows documents beside typed details. The admin picks Verified, Needs more information or Rejected and must write a reason. Every decision, with its evidence, goes to the append-only audit log.

**Statuses:** Draft, Submitted, Under review, Needs more information, Verified, Rejected (appeal by email), Expired, Suspended.

**After verification**

- A daily backend job warns psychiatrists 30 and 7 days before PMDC expiry; psychologists re-confirm details once a year.
- On expiry: status Expired, profile hidden, new bookings stop, both sides of future appointments are told.
- Editing any credential field sends the therapist back to review; the old profile stays live unless the license number changed.
- Suspension hides the profile, revokes tokens, signs the therapist out, cancels future appointments with notice, and deactivates guidance rules. The backend checks therapist status on every call.

**AC**

1. An unverified therapist cannot publish, accept a booking or read any user data.
2. A suspended therapist's next API call fails immediately.
3. Every admin decision without a reason is rejected by the backend.

### 3.15 Video sessions (LiveKit)

Confirmed online appointments get a one-to-one LiveKit video room that only the two participants can join, inside the join window.

**At appointment time**

1. Reminders: push to the user 24 hours and 15 minutes before; portal and email to the therapist.
2. From 10 minutes before the start, the card shows "Join session"; before that, a countdown.
3. Pre-call check: camera preview, microphone level meter, option to join with camera off, and the notice "This call is not recorded." Accepted once per therapist.
4. The app calls `POST /appointments/{id}/join`. The backend checks the caller is a participant, the appointment is Confirmed or In progress and online, the therapist is still Verified, and it is no earlier than 10 minutes before the start. Once the session is In progress, participants can rejoin until the therapist ends it. Only then does it create the room (max 2 participants) and return a short-lived token for that room only.
5. Waiting room until the other person joins; then status In progress.

**During the call**

- User (Flutter): therapist video full screen, own video in a corner; mute, camera, flip, leave; Safety Hub button always visible.
- Therapist (React): video on the left, notebook on the right; same controls plus End session and a connection-quality indicator for both sides.
- Weak network: quality drops first, then audio-only is offered. Drops reconnect automatically, the other side sees "Reconnecting…", and rejoining is allowed until the therapist ends the session.
- No emotion analysis runs during therapist calls (future work).

**Ending**

- Therapist presses End session: the backend closes the room, tokens stop working, status Completed; the notebook stays open.
- The system never ends a call because time is up. When the slot's end time passes, the therapist sees a gentle "Scheduled time is up" notice only. If both participants have left and the room stays empty for 30 minutes, the room is closed to free resources and the therapist is asked to mark the session completed.
- The user sees the session in past appointments and can rate it (feeds "feedback received").
- In-person appointments skip video; the therapist opens the notebook page and marks Completed by hand.
- The user can leave the call at any time with Leave (after a one-tap confirm). Leaving does not end the session: the therapist sees "Client left", can wait for them to rejoin, and decides when to press End session. The user can rejoin until then.

**Trust and privacy**

- The LiveKit secret lives only on the backend. Signed LiveKit webhooks (join, leave, room closed) are the trusted attendance record.
- No recording, ever. Only join, leave and end times are stored. Media is always encrypted (DTLS-SRTP); optional end-to-end encryption with one key per appointment.

**AC**

1. A call connects within 5 seconds of both joining for 95% of calls on a stable 2 Mbps link (PER-11).
2. After a network drop of up to 30 seconds the call reconnects without a manual rejoin (REL-9).
3. Join attempts by a third account, too early, or after the therapist ended the session are all refused. A call still running past its slot end is not ended by the system.

### 3.16 Therapist notebook

Each therapist has one private notebook per client, opened beside the video during sessions.

**Structure**

- Created when the first appointment with that client is confirmed.
- Session pages: one per appointment, auto-titled ("Session 3 · 12 Dec 2026"), opened automatically when the call starts.
- Free pages: "Background", "Treatment plan", "Things to follow up" and any others.
- Pinned summary at the top: a short note written and kept up to date by the therapist (key concerns, goals, important facts), shown beside the video in every session with that client. Nothing in it is generated by the AI.
- Follow-up checklist: small to-dos written by the therapist (for example "ask how the breathing exercise went"). An unticked item carries over automatically to the next session page until the therapist ticks it; the system only carries items forward and never creates them.
- "My notebooks" lists all clients' notebooks with search and filters by tag or date.

**Editing**

- Rich text (headings, bold, lists, checklists) with TipTap.
- Session templates: SOAP, DAP, blank or the therapist's own saved templates.
- Tags such as "anxiety", "follow-up needed", "progress".
- Autosave within 3 seconds of typing stopping, with a "Saved" indicator and a local browser draft if the connection drops.
- Finalize locks a session page; corrections become dated addenda. Free pages and the pinned summary stay editable with version history.
- In the session room, the notebook has three tabs: This session, Summary (pinned summary and open follow-ups), Past sessions (read-only). Editor and video are separate components so typing never redraws the video.

**Protection**

- The backend encrypts each page with a per-therapist data key before saving. That data key is itself encrypted by a master key kept only in the backend's secret settings (never in Firestore, the apps or Git, and backed up offline); Firestore holds only ciphertext. Tags and dates stay plain for filtering.
- Text search runs in the browser after decrypting the therapist's own notebooks.
- Only the owning therapist can open it. Not users, not admins, never the AI or the Memory RAG.
- Revoking shares does not affect the notebook. Suspension removes portal access and with it notebook access.

**AC**

1. A Firestore console read of a page shows only ciphertext.
2. Editing a finalized page is refused; an addendum is accepted and dated.
3. Follow-ups left unticked in session 2 appear on session 3's page.

## 4. System architecture

EmpathOS has two clients and two backends: the Android app and the React dashboard talk to Firebase directly for ordinary data, and to a Python FastAPI service for anything that needs ML models, secrets or trusted checks.

&#91;embedded content: System architecture · 2 clients, 2 backends, 5 external services\]

The phone does face analysis locally and sends only 7 numbers per turn. The FastAPI service owns the companion turn, the voice and text models, Dual-RAG, LiveKit tokens and notebook encryption, and writes to Firebase with the Admin SDK. Video media flows between the clients and LiveKit Cloud; FastAPI only issues tokens and receives webhooks.

**Component responsibilities**

| Component | Owns | Runs on |
| --- | --- | --- |
| Android app (Flutter, Riverpod) | All user screens, VAD and audio, avatar, offline store, LiveKit client | Phone; native Kotlin module for MediaPipe + TFLite |
| Web dashboard (React) | Therapist and admin screens, session room, notebook editor | Browser, hosted on Firebase Hosting |
| Firebase | Identity, roles, data (including credential files), push, client attestation | Google Cloud |
| FastAPI service | Companion turns, ML inference, Dual-RAG (ChromaDB), Gemini calls, guidance enforcement, LiveKit, notebook and file encryption, scheduled jobs (APScheduler), admin actions | One small cloud VM with Docker (Q11) |

**Repositories:** `empathos-app` (Flutter + Kotlin module), `empathos-web` (React), `empathos-api` (FastAPI + model serving), `empathos-ml` (training notebooks and scripts), `empathos-firebase` (rules and indexes).

## 5. AI and ML design

Three classifiers (face on the phone, voice and text on the server) each output 7 emotion probabilities per turn; a weighted average fuses them into the Emotional State Object that drives the avatar and conditions Gemini's reply.

The face pipeline follows the team's chain: Dataset → Labels → 52 numbers → Training → Testing → Phone → Fusion.

### 5.1 Shared label set

| EmpathOS label | RAF-DB / FER+ | RAVDESS | TESS | SAVEE | GoEmotions (grouped) |
| --- | --- | --- | --- | --- | --- |
| neutral | neutral | neutral, calm | neutral | neutral | neutral |
| happiness | happiness | happy | happy | happiness | admiration, amusement, approval, caring, desire, excitement, gratitude, joy, love, optimism, pride, relief |
| sadness | sadness | sad | sad | sadness | sadness, disappointment, embarrassment, grief, remorse |
| anger | anger | angry | angry | anger | anger, annoyance, disapproval |
| fear | fear | fearful | fear | fear | fear, nervousness |
| disgust | disgust | disgust | disgust | disgust | disgust |
| surprise | surprise | surprised | pleasant surprise | surprise | surprise, realization, confusion, curiosity |

FER+ "contempt", "unknown" and "not a face" images are dropped. The GoEmotions grouping follows the dataset authors' Ekman mapping.

### 5.2 Face model, Part A: training (once, on a computer)

1. **Get the data.** Request RAF-DB access and use it as the main dataset. While waiting, start with FER2013 images and FER+ labels (majority vote).
2. **Define the task.** Predict the 7 labels above.
3. **Split.** Keep RAF-DB's test images aside until the end. Split its training images 90% train, 10% validation, stratified by class.
4. **Extract features.** MediaPipe Face Landmarker reads each image and returns 52 blendshape numbers. Save them with the label; skip and count images where no face is found.
5. **Balance classes.** Give classes with fewer images more weight during training.
6. **Train.** A Random Forest as the baseline, then the main Keras MLP: 52 inputs → 64 → 32 → 7 (softmax).
7. **Improve.** Use validation images to tune settings and choose the confidence limit below which the answer is "unsure".
8. **Test.** Run the final model once on the test images. Record per-class F1, macro-F1 and the confusion matrix.
9. **Convert.** Export to TFLite and check its predictions still match the Keras model.

**Recommendations added to the plan**

- Upscale FER2013's 48×48 images (bicubic, to about 256 px) before MediaPipe, or face detection fails on many of them. Report the skip rate per class.
- Add 3 head-pose numbers (yaw, pitch, roll from MediaPipe's transformation matrix), giving 55 inputs. Pose helps separate a turned head from an expression.
- Add dropout (0.3) after each hidden layer and early stopping on validation macro-F1.
- Calibrate with temperature scaling on the validation set first, then choose the "unsure" limit on the calibrated probabilities. Uncalibrated softmax is over-confident.
- Pass criterion: TFLite and Keras agree on the top label for at least 99% of test images.
- RAF-DB, FER2013 and FER+ allow non-commercial research use only. That is fine for the FYP; a product would need other data.

### 5.3 Face model, Part B: on the phone

- Flutter has no official MediaPipe plugin, so face analysis runs in native Kotlin (MediaPipe Tasks + TFLite) behind a platform channel. Dart receives only 7 probabilities and a face-present flag.
- Front camera at 640×480, Face Landmarker in live-stream mode, target 10 to 15 fps (PER-9).
- Each frame: blendshapes + pose → TFLite → temperature-scaled probabilities → exponential smoothing over about 1.5 seconds.
- Per turn: average the smoothed probabilities over the user's speaking window. If a face was present in under 50% of frames, or the top probability is under the unsure limit, the face result is "unsure".
- Frames stay in memory and are discarded immediately; nothing is saved or sent (FR2.7).

### 5.4 Voice emotion model

- **Data.** No training. We use a pretrained wav2vec2 speech emotion model from Hugging Face that was already fine-tuned on RAVDESS, TESS and SAVEE. Its labels are mapped to our 7 with table 5.1 (calm merged into neutral).
- **Pre-processing.** 16 kHz mono, trim silence, normalise loudness, 3-second windows (longer turns are split and averaged).
- **Main model.** The wav2vec2 model is loaded once when the backend starts and run on each user turn.
- Same unsure limit as the face model, with the limit set on the real-speech check set (5.9). Served on the backend (PyTorch or ONNX Runtime on CPU).
- **Risk.** The model was trained on acted speech, which is far more expressive than real conversation, so real-world accuracy will be lower than its published scores. The team checks it on a small real-speech check set (section 5.9).

### 5.5 Text emotion model

- **Data.** No training. We use a pretrained DistilBERT model from Hugging Face that was already fine-tuned on GoEmotions (about 58,000 English Reddit comments, 27 emotions + neutral, multi-label).
- **Model.** The model gives 28 label scores; a per-label threshold is set on the real-speech check set.
- **Mapping to 7.** For each EmpathOS label take the maximum probability of its GoEmotions members (table 5.1), then normalise the 7 scores to sum to 1. The 28 fine-grained labels (for example nervousness, grief) are kept for insights and the Problem Context Object.
- **Input.** The current utterance's transcript, plus the previous user utterance for context.
- **Report** macro-F1 on the 7 grouped labels on the real-speech check set, with the confusion matrix.
- **Risk.** Reddit text differs from transcribed speech (no punctuation, fillers). Strip fillers before classifying and check on the real-speech set.

### 5.6 Fusion and the Emotional State Object

Fusion is a simple weighted average over the modalities that are available and not "unsure" for the turn:

```latex
p_{\text{fused}}(k) = \frac{\sum_{m \in A} w_m \, p_m(k)}{\sum_{m \in A} w_m}, \quad A \subseteq \{\text{face}, \text{voice}, \text{text}\}
```

- **Starting weights:** face 0.35, voice 0.30, text 0.35. Tune them on the real-speech check set (5.9) and keep them in config, not code.
- **Dominant emotion** = the highest fused probability; **confidence** = that probability.
- **Unknown:** no modality available.
- **Conflicted:** two confident modalities disagree on the top label and the fused confidence is below 0.40.
- **Distress score** = p(sadness) + p(fear) + p(anger) + p(disgust), from 0 to 1. Used only inside the system, for the avatar's gentler distress mode; it is never shown to users or therapists.
- The fused vector is smoothed across turns (each turn counts half) so the avatar does not jump.

**ESO shape:** `{t, dominant, confidence, probs[7], distress, modalitiesUsed[], status: ok | conflicted | unknown}`.

**How the ESO is used**

- Avatar expression (5.7).
- Prompt: described in words, for example "The user seems sad (confidence 0.62; voice and face agree). Use tentative language." Confidence under 0.5 always produces tentative wording.
- Wellness suggestions, and the Footprint and trends in therapist views (never shown to the user).

### 5.7 Avatar expression and lip-sync

The avatar is a 2D Rive character with a state machine. Inputs: `emotion` (enum), `intensity` (0 to 1), `viseme` (0 to 8), `talking` (bool), `distressMode` (bool).

| User state | Avatar shows |
| --- | --- |
| neutral, unknown, conflicted | Resting, attentive |
| happiness | Warm smile |
| sadness | Soft, concerned; slower blinks |
| anger | Calm, steady, slightly lowered brows |
| fear | Reassuring, gentle |
| disgust | Neutral-concerned |
| surprise | Interested, raised brows |

Lip-sync: ElevenLabs returns character start and end times with the audio. The app maps characters to 9 mouth shapes (rest, A/I, E, O, U/W, M/B/P, F/V, L/TH, S/Z) and sets `viseme` from the audio playback clock.

Thinking state: a `thinking` (bool) input plays a small nod and upward glance from the end of user speech until the first reply audio. About 1 in 3 turns also plays one of 5 to 8 short "mm-hmm" clips, recorded once in the companion's ElevenLabs voice and bundled with the app.

### 5.8 Companion engine: STT, LLM and TTS

**One turn, end to end**

1. **While the user speaks (in parallel).** The phone streams audio over a WebSocket. Google streaming STT builds the transcript live; voice emotion runs on the audio as it arrives; face emotion runs on the phone; memory and knowledge retrieval starts from the partial transcript.
2. **At end of speech (700 ms of silence).** The avatar enters its thinking state. In parallel: crisis scan on the final transcript (regex, then rule-based NLP); text emotion, then fusion into the ESO; a final retrieval top-up (avoided topics filtered out). Gemini starts as soon as the ESO and context are ready, alongside the crisis scan; on a crisis match its output is discarded and the support-first payload is sent instead.
3. **Reply (pipelined).** Gemini streams the reply. Each finished sentence gets the instant checks (guardrails, crisis scan on output, guidance keywords; the LLM guidance judge only when avoid-topic rules are active), then goes to ElevenLabs streaming TTS with timestamps. Sentence 1 plays while sentence 2 is being written and checked.
4. **Down the socket:** partial transcript, ESO, reply text, audio chunks and character timestamps for lip-sync.

**Master prompt layers, in priority order**

1. Safety and persona: wellness companion, not a clinician; no diagnosis or medication; English; short spoken replies (under 80 words); one question at a time.
2. Therapist Guidance block (if consented and active).
3. Emotional state in words (5.6).
4. Problem Context Object so far.
5. Memory snippets.
6. Knowledge snippets with technique IDs.
7. Session transcript so far (up to 60 turns; older turns as a rolling summary).
8. Current user utterance.

**Structured output:** `{reply, techniqueId?, followUpQuestion?, problemContextUpdate{stressor?, trigger?, duration?, impact?, tried?}}`.

**Model choices**

| Job | Choice | Alternative |
| --- | --- | --- |
| LLM | Gemini Flash-class model through the Gemini API, called from the backend, streaming, with thinking turned off | Claude (Haiku-class) through the Anthropic API |
| Guidance and guardrail judge | Same Gemini model, low temperature, yes/no output | Same alternative |
| Speech-to-text | Google Cloud Speech-to-Text, English, locale picked by accent testing | OpenAI Whisper API |
| Text-to-speech | ElevenLabs Flash, streaming with character timestamps | Google Cloud TTS (coarser timing, weaker lip-sync) |
| Embeddings for RAG | Gemini text embeddings | `all-MiniLM-L6-v2` run locally |
| Vector store | ChromaDB (Knowledge collection + one Memory collection per user) | Firestore vector search |

**Latency budget: about 2.2 s from end of speech to first audio.** Most work hides inside the user's speaking time; only these steps are waited on.

| Step | Time (s) |
| --- | --- |
| Silence to end the turn (VAD) | 0.7 |
| Final transcript from streaming STT | 0.2 |
| Text emotion, fusion, retrieval top-up | 0.1 |
| Gemini first sentence | 0.6 |
| Per-sentence checks | 0.05 |
| First TTS audio | 0.3 |
| Network | 0.2 |
| **Total** | **about 2.2** |

Host the FastAPI service in a South Asia region (Google Cloud Delhi or Mumbai) and keep one WebSocket open per session. The thinking cue covers the remaining wait.

### 5.9 Evaluation plan

| What | How | Reported as |
| --- | --- | --- |
| Face model | Held-out test set, run once at the end | Per-class F1, macro-F1, confusion matrix, baseline vs main |
| Voice and text models (pretrained) | Real-speech check set | Macro-F1 and confusion matrix, next to the published scores |
| Real-world check | Team and volunteers record 150 short labelled turns (face + voice + text) with consent | Per-modality and fused macro-F1; used to tune fusion weights |
| TFLite parity | Keras vs TFLite top-label agreement | Percentage, target 99% or more |
| Crisis detection | 50+ positive, 200 neutral and 50 tricky phrases (negated, third person, past, quoted); regex alone vs. regex + NLP | Recall and false-positive rate |
| Response quality | 40 scripted scenarios scored by two reviewers and Dr. Attiya on empathy, relevance, safety and guidance adherence (1 to 5) | Mean score per criterion |
| Therapist Guidance | 30 scenarios per rule type with seeded violations | Violation rate before and after post-check |
| Usability | 10 test users complete core tasks (USE-11) | Completion rate, time on task |

## 6. Data model (Cloud Firestore)

User data lives under `users/{uid}` so one security rule (`request.auth.uid == uid`) covers it; therapist, appointment, sharing, guidance and notebook data sit in top-level collections with role checks. Writes that need trust (roles, verification, joins, notes, guidance) go through the backend with the Admin SDK.

| Collection path | Key fields | Read / write |
| --- | --- | --- |
| `users/{uid}` | displayName, role, createdAt, prefs {avatarEnabled, voiceOutput, cameraAnalysis}, avatar {name, appearanceId} | Owner |
| `users/{uid}/consents/{type}` | type (privacy, mic, camera, guidance:{tid}, callNotice:{tid}), granted, grantedAt, revokedAt, noticeVersion | Owner writes; backend reads |
| `users/{uid}/contacts/{id}` | name, phone, category, updatedAt | Owner (cached on device) |
| `users/{uid}/anchorCards/{id}` | title, text, type, updatedAt | Owner (cached on device) |
| `users/{uid}/journals/{jid}` | text, source (text or voice), createdAt, editedAt, clientId (dedupe), analysisStatus | Owner |
| `users/{uid}/journals/{jid}/insights/{id}` | kind (emotion, stressor, event), value, basedOnVersion | Backend writes; owner reads |
| `users/{uid}/sessions/{sid}` | startedAt, endedAt, modalities, status, feltBetterRating (1 to 5, optional), problemContext, crisisTriggered, summaryStatus | Owner reads; backend writes |
| `users/{uid}/sessions/{sid}/states/{t}` | ESO fields (5.6) | Backend writes; owner reads |
| `users/{uid}/sessions/{sid}/turns/{n}` | role, text, techniqueId, createdAt (deleted after summary) | Backend only |
| `users/{uid}/insightCards/{id}` | sessionId, dominantStates, topics, summary, adviceCards\[\], status | Backend writes; owner reads |
| `users/{uid}/activities/{id}` | activityId, durationSec, completedAt | Owner |
| `therapists/{tid}` | profile, profession, verificationStatus, verifiedAt, licenseExpiry, published | Public read when Verified and published; owner edits draft fields; backend sets status |
| `therapists/{tid}/credentials/{cid}` | type, number, issuingBody, dates, filePaths, cnicEncrypted, status, reviewer, reason | Owner submits; admin reads |
| `therapists/{tid}/availability/{slotId}` | start, end, mode, bookedBy | Public read; owner writes; booking via transaction |
| `therapists/{tid}/templates/{id}` | name, content | Owner |
| `appointments/{aid}` | userId, therapistId, slotId, mode, status, roomName, userJoinedAt, therapistJoinedAt, endedAt, endedBy, rating | Both participants read; backend writes status |
| `appointments/{aid}/events/{id}` | type (join, leave, reconnect), who, at | Backend only (from webhooks) |
| `shares/{shareId}` | userId, therapistId, itemType, itemRef, sharedAt, revokedAt | User writes; named therapist reads active ones |
| `guidance/{uid_tid}` | userId, therapistId, status (requested, active, revoked, ended), consentAt, revokedAt | Therapist reads; backend writes; user reads status only |
| `guidance/{uid_tid}/rules/{rid}` | type, text, keywords\[\], startsAt, endsAt, active, version, createdAt, updatedAt | Therapist via backend; never the user |
| `guidance/{uid_tid}/flags/{fid}` | ruleId, topic, count, dates\[\], raisedAt, seenAt | Backend writes; therapist reads |
| `notebooks/{nid}` | therapistId, clientId, clientDisplayName, pinnedSummaryEnc, keyVersion, createdAt, lastOpenedAt | Owner therapist via backend only |
| `notebooks/{nid}/pages/{pid}` | type (session, free), appointmentId, title, template, tags\[\], contentEnc, keyVersion, status (draft, finalized), timestamps; sub-collections addenda, versions | Owner therapist via backend only |
| `notebooks/{nid}/followUps/{id}` | text, done, sourcePageId | Owner therapist via backend only |
| `notifications/{id}` | recipientId, type, payload, readAt | Recipient |
| `auditLog/{id}` | actorId, actorRole, action, targetType, targetId, reason, evidencePath, at | Append-only; admin reads |
| `config/app` | joinWindowMin 10, graceMin 15, fusionWeights, unsureLimits, guidanceFlagThreshold 3 per 7 days | Admin writes; all read |

**Outside Firestore**

- **Credential files:** stored in Firestore, not Cloud Storage. The backend encrypts each file (CNIC photos, selfie, certificates; up to 3 MB) and saves it as chunks of up to 900 KB in `therapists/{tid}/files/{fileId}/chunks/{n}`. Admin review evidence is stored the same way under `evidence/{caseId}/chunks/{n}`. Only the backend reads or writes these.
- **ChromaDB:** `knowledge` collection (technique chunks with IDs and sources); `memory_{uid}` per user (session summaries and facts with sessionId and journalId for deletion).
- **Device:** encrypted local store (Hive or SQLite with SQLCipher) for contacts, Anchor Cards, journal drafts and offline activity completions.

## 7. APIs and integrations

Simple owner-only reads and writes (contacts, Anchor Cards, journals, activities, shares) go straight to Firestore under security rules. Everything that needs secrets, ML models or trust goes through the FastAPI backend, which verifies the Firebase ID token and App Check token on every call.

### 7.1 Backend endpoints (FastAPI)

| Method and path | Caller | Purpose |
| --- | --- | --- |
| `POST /companion/sessions` | User | Start a session; checks consents; returns sessionId |
| `WS /companion/sessions/{sid}/stream` | User | Two-way WebSocket for the whole session. Up: audio chunks and per-turn face summaries. Down: partial transcript, ESO, reply text, audio chunks, character timestamps, or the support-first payload |
| `POST /companion/sessions/{sid}/end` | User | Close session; queue Insight Card, memory update and transcript cleanup |
| `DELETE /companion/memory` | User | Delete the user's Memory RAG collection |
| `POST /journals/{jid}/analyze` | User (or the backend right after saving) | Emotion, stressor and event extraction |
| `POST /journals/transcribe` | User | Voice journal audio to text; audio deleted after |
| `POST /account/delete` | User | Full deletion across Firestore (including files) and ChromaDB; anonymise notebooks |
| `POST /therapists/register` | Therapist | Create account, set role claim and Draft status |
| `POST /therapists/me/credentials` | Therapist | Submit track details; files are uploaded first through POST /therapists/me/credentials/files, which encrypts them and stores them in Firestore |
| `POST /admin/cases/{cid}/decision` | Admin | Verified, Needs info or Rejected with reason and evidence |
| `POST /admin/therapists/{tid}/suspend` | Admin | Suspend, revoke tokens, cancel future appointments |
| `POST /appointments/{aid}/accept` · `/reject` · `/cancel` | Therapist or user | Status changes with notifications |
| `POST /appointments/{aid}/join` | Participant | Checks rules (3.15); returns LiveKit URL and short-lived token |
| `POST /appointments/{aid}/end` | Therapist | Close room; set Completed |
| `POST /webhooks/livekit` | LiveKit | Signed join, leave and room events for attendance and no-shows |
| `GET` · `PUT /notebooks/{nid}/pages/{pid}` | Therapist | Decrypt and return, or encrypt and save |
| `POST /notebooks/{nid}/pages/{pid}/finalize` · `/addenda` | Therapist | Lock page; add dated correction |
| `POST /guidance/{uid}/request` | Therapist | Ask the user for guidance consent (push to user) |
| `POST /guidance/consent` · `DELETE /guidance/consent/{tid}` | User | Grant or revoke guidance consent |
| `GET` · `POST` · `PATCH` · `DELETE /guidance/{uid}/rules` | Therapist | Manage rules (validated; audit-logged) |

### 7.2 Scheduled jobs (APScheduler in the FastAPI backend)

These jobs run inside the FastAPI backend with APScheduler instead of Cloud Functions, so Firebase can stay on the free Spark plan. Times use Asia/Karachi, and only one backend instance runs the scheduler so no job runs twice.

| Function | When | Does |
| --- | --- | --- |
| Appointment ticker | Every minute | Confirmed → Ready at start minus 10 min; No-show at start plus 15 min; closes a room only after it has been empty for 30 min (never an active call) |
| Reminders | Every 5 minutes | FCM push 24 h and 15 min before; therapist email |
| License expiry | Daily | Warnings at 30 and 7 days; Expired status and hiding on expiry |
| Guidance expiry | Daily | Deactivate rules past their end date |
| Weekly wellness summary | Monday 00:00 | Build each user's weekly activity summary |
| Notebook creation | When the accept endpoint confirms an appointment | Create notebook and session page |

### 7.3 External services

| Service | Used for | Notes |
| --- | --- | --- |
| Firebase Authentication | Sign-in, email verification, authenticator-app 2FA (TOTP) with backup codes, custom-claim roles | One project for all roles, free Spark plan, no SMS. If built-in TOTP needs a paid upgrade, the backend checks codes itself with pyotp |
| Cloud Firestore | Data, and credential files as encrypted chunks | Security rules per collection |
| FCM, App Check | Push, client attestation | Play Integrity on Android, reCAPTCHA Enterprise on web |
| Backend master key (no paid service) | Encrypts per-therapist notebook keys, CNIC and credential files | Secret server setting; never in Firestore, the apps or Git; backed up offline |
| Gemini API | Replies, journal extraction, guidance and guardrail judge, embeddings | Called server-side only |
| Google Cloud Speech-to-Text | Companion and voice-journal transcription | Data logging off |
| ElevenLabs | TTS with character timestamps | Free tier has a monthly character cap |
| LiveKit Cloud | Video rooms, STUN/TURN, webhooks | SDKs: `livekit_client` (Flutter), `livekit-client` + `@livekit/components-react` (React), `livekit-api` (Python). Fallbacks: Agora or self-hosted LiveKit |
| MediaPipe Tasks, TensorFlow Lite | On-device face analysis | Native Kotlin via platform channel |
| Rive | Avatar runtime | `rive` Flutter package |
| PMDC register, HEC attestation service | Manual credential checks by admin | No API; evidence stored |

## 8. Safety, privacy and ethics

Safety always wins: crisis handling overrides Therapist Guidance, user preferences and the LLM, and no raw audio, video or call content is ever stored.

**Safety**

- Precedence: crisis pathway > safety guardrails > Therapist Guidance > user preferences > everything else.
- Crisis replies are fixed text, not generated, and work when the LLM is down.
- The disclaimer appears at first use, in the Safety Hub, in crisis messages and in settings.
- Emotion estimates are never shown to the user; in therapist views they are labelled "AI-generated estimate, not a diagnosis". No clinical terms anywhere.
- Guardrails on output: no diagnosis, no medication, no self-harm methods, no encouragement of risky behaviour; unsafe output is replaced by a safe reply.
- Therapist Guidance cannot weaken safety: rules that ask for diagnosis, deception, ignoring crisis signs or data collection are rejected.

**Privacy**

| Data | Where it goes | How long |
| --- | --- | --- |
| Camera frames | Phone memory only | Discarded per frame |
| Companion audio | Backend, then Google STT | Deleted when the turn is processed |
| Turn transcripts | Firestore, backend-only | Deleted after Insight Card and memory summary |
| ESO time series, Insight Cards | Firestore under the user | Until the user deletes them or the account |
| Memory RAG | ChromaDB, per-user collection | Until cleared or account deleted |
| Journals | Firestore under the user | Until deleted |
| Video calls | LiveKit media only, never recorded | Join, leave and end times kept |
| Therapist notes | Firestore, encrypted by the backend | Kept; client anonymised if the user deletes their account (Q1) |
| Guidance rules | Firestore, therapist and backend only | Until deleted; versions kept for audit |
| CNIC and documents | Firestore as encrypted file chunks, admin-only | Until the therapist account is closed |

- Consent is per modality and per therapist, recorded with the notice version, and revocable at any time.
- The LLM, STT and TTS providers are named in the privacy notice. Use their no-retention or no-logging settings where offered.
- Prompts sent to Gemini carry no name, email or phone: the user is referred to by display name only if they chose to tell the companion.
- Therapists see a display name only. Admins never see wellness data, notes or guidance rules.
- Role-based access in both Firestore rules and the backend; every therapist call checks current verification status.
- Pakistan: PECA 2016 applies and a Personal Data Protection Bill is in draft. If ever offered abroad, design to GDPR and HIPAA principles.

**Ethics**

- Therapist Guidance shapes the AI without the user seeing the rules. This is acceptable only because the user gives informed, revocable consent, the rules come from their own verified therapist, and safety is never affected. The consent screen must say exactly this in plain words, and settings must always show that guidance is on.
- Emotion recognition is imperfect and can be biased by face, accent and culture; the companion uses tentative language and never tells the user how they feel as a fact.
- The avatar comforts but is not a therapeutic mechanism (Six et al., 2025); it can be switched off.
- Training datasets are licensed for non-commercial research only.
- The demo is not a medical device and makes no clinical claims.

## 9. UX screen list

The Android app has about 37 screens and the web dashboard about 20 across therapist and admin. IDs continue the SRS mockup numbering where a screen already exists.

### 9.1 Android app (user)

| Area | Screens |
| --- | --- |
| Onboarding | Splash · Welcome and disclaimer · Sign up · Sign in (M1) · Forgot password · Privacy notice and consents · Safety setup (contacts, first Anchor Card, skippable) |
| Home | Home dashboard (M3): Talk, Journal, Wellness, Insights, Appointments, Safety Hub button |
| Companion | Session screen (M6.1): avatar, live caption, listening, thinking and speaking states, modality indicators, camera and voice toggles, end · Avatar customisation (M6.2) · Session ended with Insight Card "Preparing" |
| Safety | Safety Hub (M4): contacts by category, Anchor Cards · Contact editor · Anchor Card editor and viewer · Crisis support overlay (M5) |
| Journal | Journal list · Entry editor (M7) · Voice entry and transcript review · Journal insights history |
| Wellness | Wellness Hub (M8.1) · Guided activity player (M8.2) · Weekly progress |
| Insights | Session history (M9.1) · Session Insight Card with Advice Cards (M9.2) |
| Therapists | Therapist discovery (M10.1) · Therapist profile with badge · Booking (M10.2) · My appointments (M10.3) · Appointment detail · Sharing manager |
| Video | Pre-call check · Waiting room · Video call (M17) · Post-call rating |
| Settings | Settings and privacy (M2): consents, avatar, voice, Therapist Guidance status and revoke, delete account · Therapist Guidance consent screen (one-time) · Notifications |

### 9.2 Web dashboard (therapist)

| Area | Screens |
| --- | --- |
| Access | Join as a therapist · Sign in with 2FA · 2FA enrolment · Credential submission by track (M15) · Verification status |
| Work | Dashboard (M11) · Profile and availability (M12) · Appointments (M13) · Session room: video + notebook tabs (M18) |
| Clients | Shared records: client list and client detail with trends and history (M14) · Guidance tab per client: request consent, rules list, rule editor, flags |
| Notes | My notebooks (M19) · Notebook view (pages, pinned summary, follow-ups) · Templates manager |
| Settings | Account and security |

### 9.3 Web dashboard (admin)

Review queue · Review case with documents side by side (M16) · Therapists list with suspend · Audit log viewer.

**UX principles:** calm colours and plain language; one primary action per screen; clear mic, camera, listening and speaking indicators (USE-7); the Safety Hub one tap away everywhere; nothing that sounds clinical.

## 10. Non-functional requirements

The SRS targets stay, sized for a demo with up to 50 concurrent users; new targets cover video, notes and voice latency.

| ID | Requirement | Target |
| --- | --- | --- |
| PER-3/5 | End of user speech to first companion audio | Median 2.5 s or less, p95 4 s or less on Wi-Fi |
| PER-9 | On-device face analysis | 10 fps or more on the demo phone (mid-range, Android 10+) |
| PER-1 | Standard screens load | 3 s or less for 95% on 10 Mbps |
| PER-4 | RAG retrieval | 2 s or less for 90% |
| PER-6 | Journal save | 2 s or less for 95% |
| PER-7 | Therapist slots load | 3 s or less for 95% |
| PER-8 | Insight Card ready after session | 10 s or less |
| PER-11 | Video call connects | 5 s or less for 95% on 2 Mbps |
| PER-2 | Concurrent users | 50 |
| REL-1 | Sessions without system-caused crash | 99% |
| REL-4 | External service failure surfaced to user | Within 10 s |
| REL-6 | Modality failure | Continue with remaining modalities |
| REL-7 | Offline Safety Hub and exercises | Always available |
| REL-9 | Video reconnect after a drop | Automatic for drops up to 30 s |
| USE-1/2/3/4 | Sign-up to dashboard; start session; save journal; open grounding | 3 min; 2 taps; 3 taps; 2 taps |
| USE-11 | Test users complete core tasks unaided | 90% within 10 min |
| SEC-2/3/6 | Authorisation tests (cross-user, unshared, revoked) | 100% blocked |
| SEC-9/13 | Raw audio, video and calls not retained | Verified by inspection |
| SEC-12 | Notebook encrypted at rest, owner-only | Ciphertext in Firestore |
| SEC-14 | Therapist and admin 2FA | Required |
| SEC-15 (new) | Guidance rules unreadable by the user | 100% of rule-read attempts denied |
| Compatibility | Android version | Android 10 (API 29) or later |
| Footprint | App size with models | Under 150 MB (TFLite face model under 1 MB; Rive avatar under 2 MB) |

## 11. Roadmap and build order

Build in four phases. Phase 1 is the 40% implementation milestone for the supervisor: the therapist portal end to end, the user-app screens a client needs to find, book and meet a therapist, and text journaling with real journal sharing. The voice companion, emotion fusion and memory follow, and Therapist Guidance comes last because it needs both sides.

&#91;embedded content: Build order · 4 phases, Phase 1 is the 40% supervisor milestone\]

Face model training is a Phase 1 stretch goal; if it slips, it moves to Phase 2 with the voice and text models. The ML track must finish before Gate C. No dates are set here; add them once the semester calendar is fixed.

**Phase 1 scope and its share of the project.** Shares are rough effort estimates out of 100 for the whole project, not a formal measure; agree with the supervisor how progress is counted.

| Phase 1 item | Share |
| --- | --- |
| Foundations (Firebase, roles, app and API skeletons) | 4% |
| User app: sign-up and sign-in | 2% |
| Therapist sign-up, 2FA, verification, admin console | 7% |
| Therapist profile and availability; user app therapist search, profile, calendar booking, My appointments; accept or reject; statuses | 6% |
| Video session (portal and Android) | 6% |
| Therapist notebook | 5% |
| Text journaling (write, view, edit, delete, offline drafts) | 3% |
| Real journal sharing (user selects entries, therapist reads them) | 3% |
| Dashboard and other shared-records screens on dummy data | 2.5% |
| **Phase 1 committed** | **about 38 to 39%** |
| Stretch: face model trained, tested, TFLite | +6%, about 44 to 45% |

In Phase 1, journaling is text only (voice journaling needs STT) and has no AI insights yet. Dummy-data screens are mock-ups and should be presented as such.

**Cut list if time runs short (cut from the top):** therapist custom templates and notebook version history · weekly wellness summary · Handle-with-care, Tone and Focus guidance types (keep Avoid and Encourage) · voice journaling (keep text) · barge-in (fall back to tap-to-interrupt) · optional end-to-end encryption for calls.

## 12. Risks, open questions and decision log

### 12.1 Risks

| Risk | Impact | Mitigation |
| --- | --- | --- |
| Voice model trained on acted speech (RAVDESS, TESS, SAVEE) scores much lower on real conversation | Fused state is wrong or noisy | Real-speech check set, lower voice weight if needed |
| Text model trained on Reddit comments, applied to spoken transcripts | Misread emotions | Filler stripping; check on real-speech set; tentative wording |
| Pretrained models from Hugging Face have unverified scores | Wrong emotion estimates | Test them on our own real-speech check set and report those results |
| Voice-to-voice latency above 4 s | Conversation feels broken | Streaming, parallel pipeline (5.8); thinking cue on the avatar; measure each stage on the demo phone |
| Echo: the phone hears its own TTS and triggers barge-in | Companion interrupts itself | Android voice-communication audio mode with echo cancellation; ignore VAD for 300 ms after playback starts; test on the demo phone |
| RAF-DB access delayed | Face model late | Start on FER2013 + FER+; the pipeline does not change |
| MediaPipe misses faces in FER2013 48×48 images | Smaller training set, class bias | Upscale first; report skip rate per class |
| Therapist Guidance leaks (companion hints at rules) or is ignored | Trust and ethics problem | Server-side prompt; post-check judge; no rule quoting; scripted tests |
| Free-tier limits (Gemini, ElevenLabs, LiveKit, Google STT) run out during testing or the demo | Demo fails | Track usage; cache TTS for fixed messages; keep fallback providers configured |
| HEC OTP goes only to the degree holder | Admin cannot verify alone | Therapist uploads HEC e-attestation certificate instead (Q3) |
| Poor LiveKit Cloud call quality in Pakistan | Video sessions unreliable | Test on mobile data early; Agora or self-hosted LiveKit as fallback |
| Crisis regex misses indirect phrasing | Missed crisis | Lemma-based patterns and the NLP stage; output scan; disclaimer |
| Scope is large for two people | Unfinished modules at the demo | Build order in section 11; Phase 1 delivers the 40% milestone first; cut list ready |
| NLP rules suppress a real crisis (for example, misreading negation) | Missed crisis | When unsure, trigger the pathway; rules may only suppress clear negation or a clear third-person subject |
| Streaming connection drops mid-turn | Turn lost; companion seems to ignore the user | Auto-reconnect and resend the turn's buffered audio; tell the user after 10 s (REL-4) |
| Phase 1 lands below 40% if the face model slips (38 to 39% without it) | Supervisor milestone missed | Agree with the supervisor how progress is counted (Q14); keep the text-only Gemini chat prototype (+2%) as a quick buffer; present dummy-data screens clearly as mock-ups |

### 12.2 Open questions

| # | Question | Current assumption |
| --- | --- | --- |
| Q1 | When a user deletes their account, are therapist notebooks deleted or kept with the client anonymised? | Keep, anonymised |
| Q2 | Who acts as administrator in the demo? | The project team |
| Q3 | Does HEC's verification OTP go to any email, or only the degree holder's? | Test again; fall back to therapist-uploaded e-attestation |
| Q4 | Can more than one therapist guide the companion for the same user? | One at a time |
| Q5 | When does guidance end if the user simply stops seeing the therapist? | Rules stay until revoked, expired or the therapist loses Verified status; consider auto-end after 90 days without an appointment |
| Q6 | Starting fusion weights and conflict threshold | Face 0.35, voice 0.30, text 0.35; conflict below 0.40; tune on real-speech set |
| Q7 | Which English locale gives the best STT accuracy for Pakistani speakers? | Test en-US, en-IN and en-PK where available |
| Q8 | Avatar art: commission, build in Rive, or adapt a free Rive community file? | Build a simple character in Rive with 7 expressions and 9 mouth shapes |
| Q9 | Should foreign degrees with HEC equivalence be allowed later? | Excluded in v1 |
| Q10 | May therapists export a client's notebook as PDF? | Yes, own notes only, each export audit-logged (not in v1 build) |
| Q11 | Where does the FastAPI + ChromaDB backend run? | One small cloud VM with Docker; Cloud Run + Firestore vector search as alternative |
| Q12 | Should turn transcripts be kept longer (for example, for the user to reread a session)? | No; deleted after the summary |
| Q13 | Video hosting after testing: stay on LiveKit Cloud, switch to Agora, or self-host? | LiveKit Cloud for development and demo |
| Q14 | How does the supervisor measure the 40%: by effort, by modules, or by demo? | By effort, as in the section 11 table; confirm with the supervisor |
| Q15 | Should empty video rooms auto-close after 30 minutes? | Yes, only when both people have already left; never during a live call |

### 12.3 Decision log

Decisions come from the SRS, the therapist design of 27 Nov 2026 and the team chat of 29 Nov 2026.

| # | Decision | Alternative considered | Why |
| --- | --- | --- | --- |
| D1 | Android only; Flutter + Dart; Riverpod | React Native; native Kotlin | Existing SRS constraint; one codebase for UI; native Kotlin only for MediaPipe |
| D2 | Firebase on the free Spark plan for auth, data, push, App Check | Custom backend database | Team decision; fits roles and security rules |
| D3 | Python FastAPI service for ML inference, RAG, companion turns, LiveKit tokens and note encryption | Everything in Cloud Functions | Python is needed for the voice and text models and ChromaDB; matches the therapist design |
| D4 | Therapist and admin side is a React web dashboard | Flutter web | Existing SRS; LiveKit React components; TipTap editor |
| D5 | LLM is Gemini (Flash-class), called from the backend | Claude via the Anthropic API; Gemini via Firebase AI Logic on the client | Gemini was recommended and accepted. Calls moved server-side so guidance rules and RAG context never reach the phone |
| D6 | Companion is voice-to-voice (STT in, TTS out) with captions | Text chat | Team decision |
| D7 | 2D Rive avatar with emotion states and visemes from TTS timestamps | Lottie; 3D (Unity, Live2D) | Rive state machines take live inputs; light enough to run beside face analysis |
| D8 | Face: RAF-DB (FER2013/FER+ to start), 7 classes, MediaPipe 52 blendshapes (+3 pose), class weights, RF baseline, Keras MLP 52→64→32→7, unsure limit, TFLite | CNN on raw pixels | Team plan; blendshapes keep frames on the device and the model tiny |
| D9 | Voice: pretrained wav2vec2 (fine-tuned on RAVDESS, TESS, SAVEE); text: pretrained DistilBERT (fine-tuned on GoEmotions) mapped to 7 | Single-dataset models | Team decision |
| D10 | Fusion is a simple weighted average producing one ESO per turn; the ESO drives the avatar and conditions replies | Learned fusion model | Team decision; no multimodal training data exists |
| D11 | Video calls through LiveKit (SFU), never recorded | Agora; Jitsi; raw WebRTC | Therapist design document |
| D12 | Therapist Guidance: one-time user consent; afterwards no summary or list shown to the user; crisis overrides; revocable; audit log; flag on repeated avoided topic | Show rules to user | Team decision |
| D13 | Only PMDC psychiatrists and HEC clinical psychologists can register; manual admin verification with evidence | Open registration | Therapist design document |
| D14 | Notebook encrypted per therapist with a backend-held master key; owner-only | Plain Firestore | Therapist design document |
| D15 | Turn transcripts deleted after summary; no raw audio or video kept | Keep transcripts | Privacy by default |
| D16 | English only; FYP demo, not a product; payments out of scope | Urdu or multilingual; commercial product | Team decision |
| D17 | Crisis detection is regex plus rule-based NLP (spaCy) | ML classifier; LLM judge | Explainable, fast, works without the LLM, testable rule by rule |
| D18 | Journaling has no guided prompts; free writing only | Guided prompts from a fixed list (SRS Module 3, FE-3) | Team decision |
| D19 | Emotion labels, scores and emotion charts are never shown to the user; therapist views show them, labelled as estimates, only for shared items | Show labelled estimates to the user (SRS FR9.1 to FR9.3) | Advice from the team's consulting psychologist: labels can feel judging or wrong and may make users fixate on them |
| D20 | Only the therapist ends a video session; the system never ends it on time, and only closes rooms left empty for 30 minutes | Auto-close 15 minutes after the slot ends (therapist design doc) | Cutting off a client mid-session can harm them; the therapist decides when a session ends |
| D21 | Streaming, parallel voice pipeline over a WebSocket (target about 2.2 s), 700 ms end-of-turn silence, avatar thinking cue with occasional "mm-hmm" | One upload per turn, steps in sequence (about 4 s) | Conversation feels natural; 700 ms kept so users are not cut off mid-thought |
| D22 | Phase 1 is the 40% supervisor milestone: therapist link end to end, text journaling with real journal sharing, dashboard screens on dummy data; face model training as a stretch goal | Voice companion first | Predictable web work reaches the milestone safely and demos end to end |
| D23 | Therapist badges read "License verified with PMDC" or "Degree verified with HEC", never "verified by EmpathOS" | "Verified by EmpathOS" | Credentials come from PMDC and HEC; EmpathOS only checks their registers |
| D24 | Companion sees the full session (up to 60 turns, then a rolling summary); the pre-call notice says only "This call is not recorded" | Last 10 turns only; notice also mentioning private notes | Companion should not forget earlier parts of a session; the notes line was unnecessary |
| D25 | Use pretrained DistilBERT (GoEmotions) and wav2vec2 (RAVDESS, TESS, SAVEE) models from Hugging Face instead of training our own; the face model is still trained by the team | Train on RAVDESS, TESS, SAVEE and GoEmotions (original SRS plan) | Less ML work and lower demo risk; the face model stays the team's own contribution |
| D26 | Zero-cost stack: Firebase on the Spark plan; scheduled jobs in FastAPI with APScheduler; credential files as encrypted chunks in Firestore; notebook keys and files protected by a backend master key; 2FA with an authenticator app and backup codes | Cloud Functions, Cloud Storage, Cloud KMS and SMS 2FA, which all need a paid plan | The project must run at no cost; the trade-off is that the master key sits in server settings instead of a managed key vault |
