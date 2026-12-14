# EmpathOS test results (SRS Chapter 5)

Run on 14 December 2026 on the code in `main` (commit `2165797` plus uncommitted portal styling), Windows 11 laptop and a Samsung Galaxy S24+ (Android 17).

How each case was checked:
- **Test:** an existing automated test covers it and passed in this run.
- **Probe:** the real function was called with the case's input and the output read back.
- **Code:** read from the code, with no test covering that exact path.

Where the code differs from the expected result, the row says what it actually does.

## Table 5.1: Automated test suites and their last recorded results

| Suite | Last recorded | This run | Pass/Fail |
|---|---|---|---|
| Backend unit tests (pytest 8, in-memory fakes) | 261 passed | **261 passed**, 0 failed (9.1 s) | Pass |
| Portal tests (Vitest 5) | 154 passed | **154 passed**, 0 failed, 16 files (50.9 s) | Pass |
| Android app tests (flutter test) | 250 passed | **250 passed**, 0 failed (1 min 45 s) | Pass |
| Live system tests (real Firebase, LiveKit, Edge) | 17 of 17 (test_06 excluded) | test_01–03: **15 passed**, 0 failed (19 min 54 s). test_04–05: on the Galaxy S24+: **test_04 passed** (9 min 26 s) and **test_05 passed** (7 min 5 s), both after fixing the test's scrolling on the phone's shorter screen. test_06 not run (uses Deepgram credit) | Pass (17 of 17 run passed; test_06 not run) |

## Table 5.2: Unit test: refund_percent()

Probe: `booking_rules.refund_percent()`. Also covered by `test_section_4_refunds`, `test_section_4_grace_period`, `test_client_cancels`, `test_refund_after_an_accepted_reschedule` and `test_therapist_reschedules`.

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Cancel well ahead | Start in 30 h; no grace, lock or proposal | Returns 100 | Returns `(100, "over_24h")` | Pass |
| 2 | Cancel inside 24 h | Start in 10 h | Returns 50 | Returns `(50, "24h_to_2h")` | Pass |
| 3 | Cancel inside 2 h | Start in 90 min | Returns 0 | Returns `(0, "under_2h")` | Pass |
| 4 | Cancel in grace window | Paid 20 min ago, start in 5 h, graceUntil in 40 min | Returns 100 | Returns `(100, "grace")`; `grace_until()` for that payment gives paid + 1 h, i.e. in 40 min | Pass |
| 5 | Therapist proposal open | Start in 1 h; change.by = therapist, state = offered | Returns 100 | Returns `(100, "therapist_asked")` | Pass |
| 6 | Refund cap applies | Start in 30 h; refundCap = 50 | Returns 50 | Returns `(50, "capped")` | Pass |

## Table 5.3: Unit test: pay_by()

Probe: `booking_rules.pay_by()`. Also covered by `test_section_1_payment_deadline`.

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Session far away | Accepted 10:00, start in 3 days | 22:00 the same day | 22:00 the same day | Pass |
| 2 | Session tomorrow morning | Accepted 20:00, start 06:00 next day | 05:00 (start − 1 h) | 05:00 next day | Pass |
| 3 | Session very close | Accepted 10:00, start 10:45 | 10:30 (accepted + 30 min) | 10:30 | Pass |
| 4 | Session closer than 30 min | Accepted 10:00, start 10:20 | 10:20 (capped at start) | 10:20 | Pass |

## Table 5.4: Unit test: reliability score

Probe: `booking_rules.score()`, `band()` and `suspension_until()`. Also covered by `test_section_8_score_and_bands`, `test_section_8_suspensions_get_longer`, `test_warning_then_suspension` and `test_suspensions_get_longer_and_follow_the_cnic`.

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Too few sessions | 9 sessions, 0 broken | Score null, band "new" | Score `None`, band `new` | Pass |
| 2 | Green band | 50 sessions, broken 0.5 | Score 99.0, green | Score 99.0, `green` | Pass |
| 3 | Orange band | 40 sessions, broken 1.5 | Score 96.25, orange | Score **96.2**, `orange`. The score is rounded to 1 decimal place (`round(…, 1)`), so 96.25 is stored and shown as 96.2. The band is right | Fail (value differs by rounding) |
| 4 | Suspension threshold | 20 sessions, 3 broken items weighing 2.5 | Score 87.5, red; first suspension 30 days | Score 87.5, band `red` (warning) but **no suspension**. Suspension needs the broken *weight* to reach 3.0 (`SUSPEND_BROKEN = 3.0`), not 3 items. With 20 sessions and weight 3.0 (score 85.0) the band is `suspend` and the first suspension is 30 days | Fail (rule is by weight, not item count) |
| 5 | Repeat suspension | Same CNIC already suspended once | Second suspension 90 days | `suspension_until(2)` = 90 days; then 365 days, then permanent. Suspensions are kept on the CNIC fingerprint (`identities/`) and a new account inherits them (`test_suspensions_get_longer_and_follow_the_cnic`) | Pass |

## Table 5.5: Unit test: TOTP and backup codes

Test: `test_totp_accepts_current_and_rejects_replay` and `test_totp_replay_backup_codes_and_lockout`. Also live test_01 (`e2e_check.py`).

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Valid current code | Code for the current 30 s step | Accepted; custom token with mfa: true | Accepted; `/auth/mfa/verify` returns a custom token created with claim `{"mfa": true}`; live test checks the session token carries mfa, role and email_verified | Pass |
| 2 | Reused code | Same code again in the same step | Rejected (step ≤ lastStep) | `match_totp(..., last_step=step)` returns `None`; API answers 400 | Pass |
| 3 | Backup code once | Valid backup code used twice | First accepted, second rejected | First use 200 (9 codes left), second 400 "That backup code has already been used" | Pass |
| 4 | Five wrong codes | 5 invalid codes in a row | HTTP 429; locked 5 minutes | 5th wrong code gives 429 "paused for 5 minutes"; even a right code then gets 429 | Pass |

## Table 5.6: Unit test: encrypt() and decrypt()

Probe: `crypto.encrypt_text()` and `crypto.decrypt_text()` (AES-256-GCM, context as associated data). Also covered by `test_encrypt_roundtrip_and_context_binding` and `test_wrap_unwrap_bound_to_owner`.

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Round trip | "Session notes", context notebooks/n1/pages/p1 | Same text back; stored value not plain text | Decrypts to "Session notes"; the ciphertext does not contain the plain text | Pass |
| 2 | Wrong context | Ciphertext of p1 decrypted with context of p2 | Authentication error | `CryptoError: decryption failed` | Pass |
| 3 | Different owners | Encrypted with therapist A's key, decrypted with B's | Decryption fails | `CryptoError: decryption failed`; a wrapped data key also can't be unwrapped for another owner | Pass |

## Table 5.7: Functional test: sign-in by role

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Client signs in to the app | Client email and valid password | Home screen | Flutter `a successful sign-in goes Home` passes; this session's phone run signed a client in and reached Home | Pass |
| 2 | Therapist signs in to the app | Therapist credentials in the app | Refused, told to use the portal | The app signs out any non-`user` role and shows a message naming the therapist portal (Flutter `a therapist account is sent to the portal`); `/users/me/init` returns 409 for a therapist (live test_01) | Pass |
| 3 | Therapist signs in to the portal | Password, then TOTP | Dashboard | Live test_03 signs in with password and authenticator code in Edge and lands on the dashboard | Pass |
| 4 | Therapist skips 2FA | Password only; direct call to /clients | API 403; portal shows 2FA page | `test_staff_routes_need_the_mfa_claim` and live test_01 ("therapist API refused without mfa (403)"); the portal guard routes to `/2fa` | Pass |
| 5 | Admin signs in | Admin credentials and TOTP | Admin review queue | Admin routes need role `admin` and the mfa claim (`test_only_admins_with_2fa`); the portal sends admins to `/admin` (review queue), as used for this session's admin screenshots | Pass |
| 6 | Wrong password 5 times | Same email, 5 wrong passwords | Browser waits 5 minutes; message doesn't say which credential | Vitest `warns as tries run out, then pauses sign-in for that email`: "Email or password is incorrect.", countdown of tries, then "Sign-in for this email is paused for 5 minutes" with Continue disabled | Pass |

## Table 5.8: Functional test: booking flow

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Request without rules | Booking rules not accepted | Rules notice; request refused until accepted | API returns 428 and the slot stays free (`test_client_reads_the_rules_before_the_first_request`, live test_01); the app shows "How booking works" first (Flutter tests, test_04 flow) | Pass |
| 2 | Request a free slot | Free slot, note "First session" | Pending; therapist sees it with reply deadline | Status Pending, `replyBy` = request + 24 h or start (`test_request_accept_pay`); portal Requests list shows "Reply by" with a countdown (live test_03, screenshot w-requests) | Pass |
| 3 | Therapist offers times | 2 other slots | Client sees both; status Offered | Status Offered, offered slots held (`test_offer_holds_slots_and_the_client_picks`); app lists the offered times (Flutter `other times offered: pick one…`) | Pass |
| 4 | Client picks an offered time | First offered slot | Accepted; Pay button with deadline | Status Accepted, `payBy` = pick + 12 h; app shows Pay with "Pay by" | Pass |
| 5 | Pay wrong amount | Fee − 100 | Refused; stays Accepted | `pay()` refuses any amount ≠ fee: "The fee for this session is Rs 3,000."; status stays Accepted (`test_request_accept_pay` uses a wrong amount) | Pass |
| 6 | Pay exact fee | Fee | Confirmed; notebook created | Confirmed, money held, `notebookId` and session page created (`test_request_accept_pay`, live test_01 "booking creates notebook + encrypted session page") | Pass |
| 7 | Cancel 10 h before | Confirmed booking | App shows 50% before confirming; Cancelled | API refund 50% (probe and `test_client_cancels` at 5 h); the app's cancel sheet shows "Rs 1,500 · 50% back · 24 to 2 hrs before" before "Cancel and get Rs 1,500 back" (Flutter appointments tests); status Cancelled | Pass |

## Table 5.9: Functional test: video session

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Join too early | 20 min before start | Countdown; join API 409 | Join window is 10 min (`config/app.joinWindowMin`); `/join` returns 409 "You can join from …" (`test_too_early_is_refused`, live test_02); the app shows when Join opens (Flutter `before the window: Join is off…`) | Pass |
| 2 | Join in window | 8 min before start | Pre-call check, then the call; status Ready | Ticker moves Confirmed → Ready at the window (live test_01); app goes to the pre-call check, then the call (Flutter tests; this session's phone run joined a real call) | Pass |
| 3 | Third account joins | Another client's token request | Refused (404) | 404 for another client and another therapist (`test_third_account_is_refused`, live test_02) | Pass |
| 4 | End in first 15 min | End at start + 5 min | Refused with the time it becomes possible | Probe: "Sessions can't be ended in the first 15 minutes. You can end this one from 3:15 PM." (`test_nobody_can_end_in_the_first_15_minutes`) | Pass |
| 5 | End with client present | Start + 30 min of 50 | Client asked; Yes → Completed; rating shown | End returns `asked`; client's Yes → Completed, therapist paid in full, room closed (`test_ending_early_asks_the_client_in_the_call_and_yes_ends_it`); app asks in the call, then shows the rating (Flutter `the client is asked in the call; yes ends it`) | Pass |
| 6 | Nobody ends | Both stay past end + 15 min | System completes and closes the room | Ticker ends it 15 min after the planned end and closes the room (`test_a_session_nobody_ends_closes_15_minutes_after_its_end`, `test_ticker_lets_a_call_overrun_15_minutes_then_ends_it`) | Pass |

## Table 5.10: Functional test: journal

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Save offline | Network off, 3 entries | Visible; each once in Firestore after reconnect | Flutter `written offline: saved on the phone, then uploaded once`; live test_05 turns the phone's network off, writes 3 entries and checks each appears once: passed on the phone: 3 entries written with the network off, each uploaded once after reconnecting | Pass |
| 2 | Combine filters | Bookmarked + Photos | Only entries matching both | Flutter `words and every filter that is on must match` and `filters combine with the words` | Pass |
| 3 | Voice entry | Speak 20 seconds | Live words; confirmed text inserted | With a scripted speech stream: words appear while speaking and go in at the cursor, saved as `source: voice` (Flutter). **Not run against real Deepgram** (test_06 skipped to save credit) | Pass (scripted engine only; live not run) |
| 4 | Voice entry offline | No connection | Message that voice is unavailable; typing works | Flutter `when voice can't connect (offline, for example) it says so`; the backend closes the socket with 4503 when Deepgram can't be reached | Pass |
| 5 | PIN lock | Set PIN, reopen; 5 wrong tries | PIN asked; 30 s wait after 5 wrong | PIN asked every time the journal opens (Flutter test). After 5 wrong PINs: "Too many tries. Wait 30 seconds, or use Forgot PIN." (`pin_screen.dart`, `triesBeforeWait = 5`). The 5-wrong path is code only; no test covers it | Pass (wait path from code) |
| 6 | Export selected | 3 selected entries | One folder with 3 PDFs named by title | Flutter `one PDF per entry, named by title; untitled by date and time; duplicates get the date` and `Save folder to phone asks where` | Pass |
| 7 | Share with therapist | Share 1 entry | Therapist sees it read-only; gone after unshare | Portal shows it "Read-only" (screenshot w-shared-journals); after unshare the API returns 404 and it leaves every view (`test_revoked_and_deleted_items_disappear_everywhere`, live test_02 m7 tests) | Pass |

## Table 5.11: Functional test: verification

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Submit without files | Missing selfie | Refused, missing file named | 400 "Upload all required documents first (selfie)." (`therapists.py`; live test_01 "HEC track needs attested_degree + CNIC + selfie") | Pass |
| 2 | Upload a renamed file | Text file renamed .pdf | Refused (magic bytes) | Probe: `FileRejected: Only PDF, JPG or PNG files are accepted.` (`test_filestore_magic_bytes`; live test_01 "non-image disguised as PNG rejected") | Pass |
| 3 | Decide without reason | Verified, reason "ok" | Refused (< 5 characters) | `reason` has `min_length=5`, so "ok" gets 422 (live test_01 "decision without reason refused") | Pass |
| 4 | Verify without evidence | Verified, no screenshot | Refused | 400 (live test_01 "verify without evidence refused") | Pass |
| 5 | Verify correctly | Reason + evidence + PMDC validity date | Verified, badge, audit entry | Verified with badge, audit entry written (`test_case_review_to_verified_with_evidence`, `test_psychiatrist_needs_license_expiry`, live test_01). Note: `licenseExpiry` is stored but never checked later, so nothing expires | Pass |
| 6 | Suspend | Verified therapist with 2 bookings | Hidden, bookings cancelled 100%, next API call fails | `published: false`, refresh tokens revoked, all open bookings closed with 100% refund (`close_for_admin`); next call 401/403 (`test_suspension_takes_effect_immediately_and_cancels_bookings`, live test_01) | Pass |

## Table 5.12: Decision table: client cancellation refund (FR12.5, FR49.1)

Probe: `refund_percent()` for R1–R5. Test: `test_therapist_cancels` for R6.

| Conditions / Actions | R1 | R2 | R3 | R4 | R5 | R6 |
|---|---|---|---|---|---|---|
| C1: More than 24 h before start | Y | N | N | N | N | – |
| C2: 2 to 24 h before start | N | Y | N | Y | N | – |
| C3: Within grace window after paying | N | N | N | Y | N | – |
| C4: Therapist's reschedule proposal open | N | N | N | N | Y | – |
| C5: Cancelled by therapist | N | N | N | N | N | Y |
| A1: Refund 100% | X |  |  | X | X | X |
| A2: Refund 50% |  | X |  |  |  |  |
| A3: Refund 0% |  |  | X |  |  |  |
| A4: Broken item on therapist reliability |  |  |  |  |  | X |
| Actual result | 100% (`over_24h`). **Pass** | 50% (`24h_to_2h`). **Pass** | 0% (`under_2h`). **Pass** | 100% (`grace`). **Pass** | 100% (`therapist_asked`; checked at 1 h before start). **Pass** | 100% refund plus a broken item of weight 0.25 / 0.5 / 1.0 by notice (`cancel_weight`). **Pass** |

## Table 5.13: Decision table: therapist ends a session (FR50.1)

Probe: `booking.end_check()` on a 50-minute session. Tests: `test_nobody_can_end_in_the_first_15_minutes`, `test_ending_early_asks_the_client_in_the_call_and_yes_ends_it`, `test_no_or_no_answer_keeps_the_session_going` and `test_ending_after_the_client_has_been_gone_5_minutes`.

| Conditions / Actions | R1 | R2 | R3 | R4 | R5 |
|---|---|---|---|---|---|
| C1: In the first 15 minutes | Y | N | N | N | N |
| C2: In the last 5 minutes or after planned end | N | Y | N | N | N |
| C3: Client in the call | – | – | Y | Y | N |
| C4: Client agrees within 1 minute | – | – | Y | N | – |
| C5: Client out of the call ≥ 5 minutes | – | – | – | – | Y |
| A1: Refuse and show when ending is possible | X |  |  |  |  |
| A2: Complete; pay therapist in full; close room |  | X | X |  | X |
| A3: Keep session; therapist may ask again after 2 min |  |  |  | X |  |
| Actual result | Refused: "…You can end this one from 3:15 PM." **Pass** | Ends at once (end − 3 min and end + 2 min both return `end`). **Pass** | Client asked; on Yes: Completed, payout 3000 of 3000, room closed. **Pass** | No (or no answer in 1 min) keeps it In progress; End again is refused until 2 min later ("You can ask again at 3:32 PM"). **Pass** | Gone 5 min: ends as `client_left`, paid in full; gone 4 min: refused with the time it becomes possible. **Pass** |

## Table 5.14: Decision table: reliability band and suspension (FR26.1, FR49.2)

Probe: `score()` and `band()`. Tests: `test_warning_then_suspension` and `test_suspensions_get_longer_and_follow_the_cnic`.

| Conditions / Actions | R1 | R2 | R3 | R4 | R5 |
|---|---|---|---|---|---|
| C1: At least 10 counted sessions | N | Y | Y | Y | Y |
| C2: Score ≥ 98 | – | Y | N | N | N |
| C3: Score ≥ 95 | – | – | Y | N | N |
| C4: Score < 90 and ≥ 3 broken items | – | N | N | N | Y |
| A1: Show "new" (no score) | X |  |  |  |  |
| A2: Green band |  | X |  |  |  |
| A3: Orange band |  |  | X |  |  |
| A4: Red band and warning |  |  |  | X | X |
| A5: Pause new bookings (30/90/365 days/permanent) |  |  |  |  | X |
| Actual result | 9 sessions → `new`, no score. **Pass** | 50 / 0.5 → 99.0 `green`. **Pass** | 40 / 1.5 → 96.2 `orange`. **Pass** | 20 / 2.5 → 87.5 `red`, warning notification sent once. **Pass** | Suspends only when the broken **weight** is ≥ 3.0 (20 / 3.0 → 85.0 `suspend`, shown as red; bookings paused 30, then 90, then 365 days, then permanent). Three broken items weighing under 3.0 stay red with no pause. **Fail** (condition is weight, not number of items) |

## Table 5.15: Integration test: booking, payment and notebook

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Pay for accepted booking (App ↔ API ↔ Firestore) | Accepted appointment, exact fee | Confirmed; payments/{aid}-advance with demo = true; notebook {tid}_{uid} with an encrypted session page | Confirmed; ledger entry `advance` (demo); notebook id `{tid}_{uid}`; session page stored as ciphertext (live test_01 "booking creates notebook + encrypted session page", `test_saved_page_is_ciphertext_in_firestore`; the app pays through the same API in test_04 and this session's phone run) | Pass |
| 2 | Cancel paid booking (API ↔ Payments ↔ Notifications) | Client cancels 30 h before | Refund 100%; slot free; therapist notified | Refund 100% in the ledger, slot freed (`test_client_cancels`, live test_01); the cancel sends the therapist an `appointment_cancelled` notification (`booking.cancel`) | Pass |
| 3 | Reschedule (API ↔ Slots ↔ Notebook) | Therapist accepts the client's new time | Old slot freed, new booked, page moved, sessions renumbered | Only the new time is held, payment carries over, the notebook page's `sessionStart` follows (`test_client_reschedule_accepted`, live test_01 "its notebook page moved along"); session numbers follow appointment time (`test_session_numbers_follow_appointment_time`) | Pass |

## Table 5.16: Integration test: video and attendance

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Both join (App, Portal ↔ LiveKit ↔ webhook) | Client and therapist join in window | In progress; join events stored with source webhook or poll | In progress once both are in the real LiveKit room (live test_02 `attendance_comes_from_livekit`, `signed_webhooks_drive_attendance`, test_03); events stored with `source` `webhook` or `poll` (`apply_attendance`) | Pass |
| 2 | Therapist no-show (Ticker ↔ LiveKit ↔ Reliability) | Only client joins; start + 15 min passes | No-show (therapist); 100% refund; weight 2.0 | `No-show`, `noShowBy: therapist`, refund 3000 of 3000, broken weight 2 (`test_no_shows`, live test_02 `no_show_recorded_by_the_clock`) | Pass |
| 3 | Webhook missing (Ticker polling) | Webhook endpoint disabled | Presence updated within 1 minute from polling | The ticker runs every minute and syncs who is in the room from LiveKit before acting (`test_ticker_syncs_attendance_before_deciding_no_show`; live test_02 counts attendance from LiveKit) | Pass |

## Table 5.17: Integration test: journal sharing

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Share entry (App ↔ Firestore rules ↔ Clients API) | Client shares one entry with a Verified therapist | On the client page and "Shared with you this week" | Live test_02 `journals_and_shares_follow_the_rules`, test_03 (dashboard "Shared with you this week", entry readable), `test_recent_shares_for_dashboard` | Pass |
| 2 | Other therapist reads it | Second therapist calls /clients/{uid}/journals/{jid} | 404; nothing returned | 404 (`test_share_is_for_one_therapist_and_one_client`, live test_02 `another_verified_therapist_is_walled_off`) | Pass |
| 3 | Revoke share | Client unshares | Removed everywhere; direct read 404 | Removed from list, detail and dashboard; direct read 404 (`test_revoked_and_deleted_items_disappear_everywhere`, live test_02 `revoke_reshare_and_delete`; test_05 on the phone passed) | Pass |

## Table 5.18: Integration test: verification and discovery

| # | Case | Input | Expected | Actual result | Pass/Fail |
|---|---|---|---|---|---|
| 1 | Verify and publish (Admin ↔ Therapist ↔ App) | Admin verifies; therapist sets fee, agrees rules, publishes | In app discovery with the right badge | Published profile is public and the app lists it with "Degree verified with HEC" (live test_01; this session's phone screenshots a-discover and a-profile; live test_04 on the phone found the profile, booked it and completed the call) | Pass |
| 2 | Suspend (Admin ↔ Booking ↔ Auth) | Admin suspends | Hidden; open bookings cancelled 100%; tokens revoked | Profile hidden from public reads, open bookings cancelled with full refund, refresh tokens revoked, next API call fails (live test_01, `test_suspension_takes_effect_immediately_and_cancels_bookings`) | Pass |
| 3 | Restore (Admin ↔ Therapist) | Admin restores | Verified; not listed until republished | Status back to Verified; `published` stays false until the therapist publishes again (live test_01 "restore therapist"; `admin.py restore`) | Pass |

## SRS modules: implementation status

The SRS document isn't in the repository, so I couldn't read its own list of 13 modules. The status below uses the 16 modules of the Product & Technical Design Document v2, which are built from the SRS and cite its requirement IDs. If you send the SRS module list, I'll re-map these rows onto its 13 modules.

| Module (design doc v2 §3) | Status | What exists |
|---|---|---|
| 3.1 Accounts, roles and consent | Implemented | Client sign-up and sign-in, roles (user, therapist, admin), therapist 2FA, booking-rules, journal, call-notice and prompts consents. Client email verification isn't required |
| 3.2 Profile, settings and Safety Hub | Partly implemented | Me screen and sign-out; the Safety Hub is only an emergency-numbers sheet (no contacts, no Anchor Cards) |
| 3.3 AI Companion voice session | Not started | Firestore rules and `users.prefs` fields only; no companion code |
| 3.4 Avatar: emotion and lip-sync | Not started | None |
| 3.5 Multimodal emotion analysis and fusion | Not started | None; the portal's emotion trend uses labelled demo data |
| 3.6 Dual-RAG memory and response engine | Not started | None |
| 3.7 Crisis detection and support-first pathway | Not started | None |
| 3.8 Therapist Guidance for the AI companion | Not started | `guidance` collection in the rules; nothing creates or shows guidance |
| 3.9 Journaling and daily reflection | Implemented | Text and rich entries, photos, offline save, voice entry (Deepgram), Gemini topics and writing prompts, PIN lock, export to PDF, insights, sharing. No text emotion model (Gemini topics only) |
| 3.10 Grounding and Wellness Hub | Not started | None |
| 3.11 Post-session insights and tracking | Partly implemented | Journal insights (streaks, weekly view, "what helped"); no post-session insight cards, no mood tracking |
| 3.12 Therapist discovery, booking and appointments | Implemented | Discovery with filters, booking policy v2, offers, demo payment, reschedule, cancel and refunds, reliability score and suspension |
| 3.13 Consent-based sharing and therapist dashboard | Implemented | Journal sharing and revoking, client pages, dashboard; `insightCards` and `trends` shares are accepted but the app never creates them |
| 3.14 Therapist authentication and credential verification | Implemented | Registration, TOTP and backup codes, encrypted credential files, admin review with evidence, audit log, suspend and restore. Verification is manual (no PMDC/HEC lookup) and licence expiry is never checked |
| 3.15 Video sessions (LiveKit) | Implemented | Join window, pre-call check, calls in app and portal, attendance from webhooks and polling, no-shows, ending rules, ratings |
| 3.16 Therapist notebook | Implemented | Encrypted pages, templates, finalize and addenda, follow-ups, pinned summary, search |

Count: 8 implemented, 2 partly implemented, 6 not started.

## AI features: measured evaluation results

| AI feature | Built | Measured evaluation results |
|---|---|---|
| Journal topics (stressors, life events) with Gemini | Yes | **None.** Unit tests use a fake Gemini; live tests check that topics arrive, not their quality |
| Writing prompts and "what helped" note (Gemini) | Yes | **None.** Unit tests only (clinical words dropped, caching) |
| Voice journal transcription (Deepgram) | Yes | **None.** test_06 would print the time to the first words, but it wasn't run and no word-error rate is measured |
| Face, voice and text emotion models, fusion, crisis detection, companion responses, guidance | No | None. The design doc's §5.9 has an evaluation plan (macro-F1, confusion matrices, crisis recall and false-positive rate, response-quality scores), but no results exist in the repo |

## Summary of differences from the expected results

1. **5.4 #3:** the score is rounded to one decimal place, so 96.25 is stored and shown as 96.2. The band is right.
2. **5.4 #4 and 5.14 R5:** suspension starts when the total broken *weight* reaches 3.0 (`SUSPEND_BROKEN`), not when there are 3 broken items. Three items weighing 2.5 give a red band and a warning, but no pause.
3. **Not run live:** voice entry against real Deepgram (5.10 #3, test_06), to save credit. It passes only with a scripted speech stream.
4. **Live test_04 (fixed in the test, not the app):** on the phone it first stopped on the pre-call screen, waiting for the "call is not recorded" tickbox. The page builds its rows lazily, and on the phone the tickbox sits below the camera preview and the microphone/camera card, so it wasn't in the widget tree. The test now scrolls down while it waits. Rerun on the phone: **passed** (9 min 26 s).
5. **Live test_05 (fixed in the test, not the app):** on the phone it first failed at the "Share to Therapist" switch. The switch sits low in a lazily built list, so on a short screen with the keyboard up it wasn't in the widget tree yet. The test's tap helper now closes the keyboard and scrolls until the widget is built. Rerun on the phone: **passed** (7 min 5 s).
