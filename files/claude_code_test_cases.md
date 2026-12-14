# EmpathOS test cases to run (SRS Chapter 5)

For each case, report: actual result (one short line) and Pass/Fail. Keep the table and case numbers.

## Table 5.1: Automated test suites and their last recorded results
- Backend unit tests (pytest 8 with in-memory fakes of Firestore, Auth and LiveKit): last recorded "261 passed"
- Portal tests (Vitest 5): last recorded "154 passed"
- Android app tests (flutter test): last recorded "250 passed"
- Live system tests (pytest + Playwright against the real Firebase project and LiveKit): last recorded "17 of 17 passed (test_06 voice journal excluded to save Deepgram credit)"

## Table 5.2: Unit test: refund_percent()
1. Cancel well ahead | Input: Start in 30 h; no grace, lock or proposal | Expected: Returns 100
2. Cancel inside 24 h | Input: Start in 10 h | Expected: Returns 50
3. Cancel inside 2 h | Input: Start in 90 min | Expected: Returns 0
4. Cancel in grace window | Input: Paid 20 min ago, start in 5 h, graceUntil in 40 min | Expected: Returns 100
5. Therapist proposal open | Input: Start in 1 h; change.by = therapist, state = offered | Expected: Returns 100
6. Refund cap applies | Input: Start in 30 h; refundCap = 50 | Expected: Returns 50

## Table 5.3: Unit test: pay_by()
1. Session far away | Input: Accepted 10:00, start in 3 days | Expected: 22:00 the same day (accepted + 12 h)
2. Session tomorrow morning | Input: Accepted 20:00, start 06:00 next day | Expected: 05:00 (start − 1 h)
3. Session very close | Input: Accepted 10:00, start 10:45 | Expected: 10:30 (accepted + 30 min)
4. Session closer than 30 min | Input: Accepted 10:00, start 10:20 | Expected: 10:20 (capped at start)

## Table 5.4: Unit test: reliability score
1. Too few sessions | Input: 9 sessions, 0 broken | Expected: Score null, band "new"
2. Green band | Input: 50 sessions, broken 0.5 | Expected: Score 99.0, band green
3. Orange band | Input: 40 sessions, broken 1.5 | Expected: Score 96.25, band orange
4. Suspension threshold | Input: 20 sessions, 3 broken items weighing 2.5 | Expected: Score 87.5, red; first suspension 30 days
5. Repeat suspension | Input: Same CNIC already suspended once | Expected: Second suspension 90 days

## Table 5.5: Unit test: TOTP and backup codes
1. Valid current code | Input: Code for the current 30 s step | Expected: Accepted; custom token with mfa: true
2. Reused code | Input: Same code again in the same step | Expected: Rejected (step ≤ lastStep)
3. Backup code once | Input: Valid backup code used twice | Expected: First use accepted, second rejected
4. Five wrong codes | Input: 5 invalid codes in a row | Expected: HTTP 429; locked for 5 minutes

## Table 5.6: Unit test: encrypt() and decrypt()
1. Round trip | Input: Plain text "Session notes", context notebooks/n1/pages/p1 | Expected: Decrypts to the same text; stored value is not plain text
2. Wrong context | Input: Ciphertext of p1 decrypted with context of p2 | Expected: Decryption fails (authentication error)
3. Different owners | Input: Text encrypted with therapist A's key, decrypted with B's | Expected: Decryption fails

## Table 5.7: Functional test: sign-in by role
1. Client signs in to the app | Input: Client email and valid password | Expected: Home screen of the app is shown
2. Therapist signs in to the app | Input: Therapist credentials in the Android app | Expected: Refused with a message to use the portal
3. Therapist signs in to the portal | Input: Valid password, then valid TOTP code | Expected: Therapist dashboard is shown
4. Therapist skips 2FA | Input: Valid password only; direct call to /clients | Expected: API returns 403; portal shows the 2FA page
5. Admin signs in | Input: Admin credentials and TOTP | Expected: Admin review queue is shown
6. Wrong password 5 times | Input: Same email, 5 wrong passwords | Expected: Browser waits 5 minutes; message does not say which credential was wrong

## Table 5.8: Functional test: booking flow
1. Request without rules | Input: Booking rules not accepted | Expected: Rules notice shown; request refused until accepted
2. Request a free slot | Input: Free slot, note "First session" | Expected: Appointment Pending; therapist sees it with reply deadline
3. Therapist offers times | Input: 2 other slots | Expected: Client sees both offered times; status Offered
4. Client picks an offered time | Input: First offered slot | Expected: Status Accepted; Pay button with deadline
5. Pay wrong amount | Input: Fee − 100 | Expected: Refused; status stays Accepted
6. Pay exact fee | Input: Fee | Expected: Status Confirmed; notebook created for the therapist
7. Cancel 10 h before | Input: Confirmed booking | Expected: App shows 50% refund before confirming; status Cancelled

## Table 5.9: Functional test: video session
1. Join too early | Input: 20 min before start | Expected: Countdown shown; join API returns 409
2. Join in window | Input: 8 min before start | Expected: Pre-call check, then the call; status Ready
3. Third account joins | Input: Another client's token request | Expected: Refused (404)
4. End in first 15 min | Input: Therapist presses End at start + 5 min | Expected: Refused with the time ending becomes possible
5. End with client present | Input: Start + 30 min of 50 | Expected: Client asked; on "Yes" status Completed; rating shown
6. Nobody ends | Input: Both stay past end + 15 min | Expected: System completes the session and closes the room

## Table 5.10: Functional test: journal
1. Save offline | Input: Airplane mode, 3 entries | Expected: Entries visible; after reconnect each appears once in Firestore
2. Combine filters | Input: Bookmarked + Photos | Expected: Only entries matching both are listed
3. Voice entry | Input: Speak 20 seconds | Expected: Live words appear; confirmed text inserted
4. Voice entry offline | Input: No connection | Expected: Message that voice entry is unavailable; typing still works
5. PIN lock | Input: Set PIN, close and reopen journal | Expected: PIN asked; 5 wrong tries cause a 30 s wait
6. Export selected | Input: 3 selected entries | Expected: One folder with 3 PDFs named by title
7. Share with therapist | Input: Share 1 entry | Expected: Therapist sees it read-only; after unshare it disappears

## Table 5.11: Functional test: verification
1. Submit without files | Input: Missing selfie | Expected: Submission refused, missing file named
2. Upload a renamed file | Input: Text file renamed .pdf | Expected: Refused (type checked by magic bytes)
3. Decide without reason | Input: Verified, reason "ok" | Expected: Refused (reason < 5 characters)
4. Verify without evidence | Input: Verified, no screenshot | Expected: Refused
5. Verify correctly | Input: Reason + evidence + PMDC validity date | Expected: Status Verified, badge set, audit entry written
6. Suspend | Input: Verified therapist with 2 bookings | Expected: Profile hidden, bookings cancelled with 100% refund, next API call fails

## Table 5.12: Decision table: client cancellation refund (FR12.5, FR49.1)
Decision table. For each rule column, confirm the system gives the marked actions.
| Conditions / Actions | R1 | R2 | R3 | R4 | R5 | R6 |
| C1: More than 24 h before start | Y | N | N | N | N | – |
| C2: 2 to 24 h before start | N | Y | N | Y | N | – |
| C3: Within grace window after paying | N | N | N | Y | N | – |
| C4: Therapist's reschedule proposal open | N | N | N | N | Y | – |
| C5: Cancelled by therapist | N | N | N | N | N | Y |
| A1: Refund 100% | X |  |  | X | X | X |
| A2: Refund 50% |  | X |  |  |  |  |
| A3: Refund 0% |  |  | X |  |  |  |
| A4: Broken item on therapist reliability |  |  |  |  |  | X |
| Actual result | To be recorded | To be recorded | To be recorded | To be recorded | To be recorded | To be recorded |

## Table 5.13: Decision table: therapist ends a session (FR50.1)
Decision table. For each rule column, confirm the system gives the marked actions.
| Conditions / Actions | R1 | R2 | R3 | R4 | R5 |
| C1: In the first 15 minutes | Y | N | N | N | N |
| C2: In the last 5 minutes or after planned end | N | Y | N | N | N |
| C3: Client in the call | – | – | Y | Y | N |
| C4: Client agrees within 1 minute | – | – | Y | N | – |
| C5: Client out of the call ≥ 5 minutes | – | – | – | – | Y |
| A1: Refuse and show when ending is possible | X |  |  |  |  |
| A2: Complete; pay therapist in full; close room |  | X | X |  | X |
| A3: Keep session; therapist may ask again after 2 min |  |  |  | X |  |
| Actual result | To be recorded | To be recorded | To be recorded | To be recorded | To be recorded |

## Table 5.14: Decision table: reliability band and suspension (FR26.1, FR49.2)
Decision table. For each rule column, confirm the system gives the marked actions.
| Conditions / Actions | R1 | R2 | R3 | R4 | R5 |
| C1: At least 10 counted sessions | N | Y | Y | Y | Y |
| C2: Score ≥ 98 | – | Y | N | N | N |
| C3: Score ≥ 95 | – | – | Y | N | N |
| C4: Score < 90 and ≥ 3 broken items | – | N | N | N | Y |
| A1: Show "new" (no score) | X |  |  |  |  |
| A2: Green band |  | X |  |  |  |
| A3: Orange band |  |  | X |  |  |
| A4: Red band and warning |  |  |  | X | X |
| A5: Pause new bookings (30/90/365 days/permanent) |  |  |  |  | X |
| Actual result | To be recorded | To be recorded | To be recorded | To be recorded | To be recorded |

## Table 5.15: Integration test: booking, payment and notebook
1. Pay for accepted booking (App ↔ API ↔ Firestore) | Input: Accepted appointment, exact fee | Expected: Appointment Confirmed; payments/{aid}-advance with demo = true; notebook {tid}_{uid} and an encrypted session page exist
2. Cancel paid booking (API ↔ Payments ↔ Notifications) | Input: Client cancels 30 h before | Expected: Refund 100% recorded; slot free again; therapist notified
3. Reschedule (API ↔ Slots ↔ Notebook) | Input: Therapist accepts the client's new time | Expected: Old slot freed, new slot booked, session page moved and sessions renumbered

## Table 5.16: Integration test: video and attendance
1. Both join (App, Portal ↔ LiveKit ↔ webhook) | Input: Client and therapist join in window | Expected: Status In progress; join events stored with source webhook or poll
2. Therapist no-show (Ticker ↔ LiveKit ↔ Reliability) | Input: Only client joins; start + 15 min passes | Expected: Status No-show (therapist); 100% refund; broken weight 2.0 on reliability
3. Webhook missing (Ticker polling) | Input: Webhook endpoint disabled | Expected: Presence still updated within 1 minute from polling

## Table 5.17: Integration test: journal sharing
1. Share entry (App ↔ Firestore rules ↔ Clients API) | Input: Client shares one entry with a Verified therapist | Expected: Entry appears in the therapist's client page and "Shared with you this week"
2. Other therapist reads it | Input: Second therapist calls /clients/{uid}/journals/{jid} | Expected: 404; nothing returned
3. Revoke share | Input: Client unshares | Expected: Entry removed from every portal view; direct API read returns 404

## Table 5.18: Integration test: verification and discovery
1. Verify and publish (Admin ↔ Therapist ↔ App) | Input: Admin verifies; therapist sets fee, agrees rules, publishes | Expected: Therapist appears in app discovery with the correct badge
2. Suspend (Admin ↔ Booking ↔ Auth) | Input: Admin suspends the therapist | Expected: Profile hidden; open bookings cancelled with 100% refund; tokens revoked
3. Restore (Admin ↔ Therapist) | Input: Admin restores | Expected: Status Verified; not listed until the therapist publishes again
