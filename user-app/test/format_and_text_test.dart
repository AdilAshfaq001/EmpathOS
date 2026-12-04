import 'package:empathos_app/data/auth_repo.dart';
import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/features/notifications/notification_text.dart';
import 'package:empathos_app/router.dart';
import 'package:empathos_app/ui/format.dart';
import 'package:empathos_app/ui/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  group('format', () {
    test('a time range drops the repeated AM/PM', () {
      expect(fmtRange(DateTime(2026, 12, 4, 17), DateTime(2026, 12, 4, 17, 50)), '5:00 to 5:50 PM');
      expect(fmtRange(DateTime(2026, 12, 4, 11, 30), DateTime(2026, 12, 4, 12, 20)), '11:30 AM to 12:20 PM');
    });

    test('dates', () {
      expect(fmtDay(DateTime(2026, 12, 3)), 'Thu 3 Dec');
      expect(fmtLongDay(DateTime(2026, 12, 3)), 'Thursday 3 December');
      expect(fmtWhen(DateTime(2026, 12, 4, 17)), 'Fri 4 Dec · 5:00 PM');
    });

    test('soon: today, tomorrow, then the date', () {
      expect(fmtSoon(DateTime(2026, 12, 3, 18), testNow), 'Today, 6 PM');
      expect(fmtSoon(DateTime(2026, 12, 4, 17, 30), testNow), 'Tomorrow, 5:30 PM');
      expect(fmtSoon(DateTime(2026, 12, 7, 10), testNow), 'Mon 7 Dec, 10 AM');
    });

    test('countdowns, elapsed time and "ago"', () {
      expect(fmtIn(const Duration(seconds: 20)), 'in less than a minute');
      expect(fmtIn(const Duration(minutes: 23)), 'in 23 min');
      expect(fmtIn(const Duration(hours: 2)), 'in 2 h');
      expect(fmtIn(const Duration(hours: 1, minutes: 50)), 'in 1 h 50 min');
      expect(fmtIn(const Duration(days: 3)), 'in 3 days');
      expect(fmtElapsed(const Duration(minutes: 12, seconds: 40)), '12:40');
      expect(fmtElapsed(const Duration(hours: 1, minutes: 2, seconds: 5)), '1:02:05');
      expect(fmtAgo(testNow.subtract(const Duration(seconds: 10)), testNow), 'just now');
      expect(fmtAgo(testNow.subtract(const Duration(minutes: 5)), testNow), '5 min ago');
      expect(fmtAgo(testNow.subtract(const Duration(hours: 3)), testNow), '3 h ago');
      expect(fmtAgo(DateTime(2026, 11, 30, 9), testNow), 'Mon 30 Nov');
    });

    test('fees and initials', () {
      expect(fmtFee(2500), 'Rs 2,500');
      expect(initials('Dr. Ayesha Khan'), 'AK');
      expect(initials('Sara'), 'S');
      expect(initials('Prof Imran Ali Shah'), 'IS');
      expect(initials(''), '?');
    });

    test('plain-language status labels', () {
      expect(statusLabel(ApptStatus.ready), 'Ready to join');
      expect(statusLabel(ApptStatus.noShow), 'Missed');
      expect(statusLabel(ApptStatus.rejected), 'Declined');
      expect(statusLabel(ApptStatus.pending), 'Pending');
    });
  });

  group('sign-in messages', () {
    test('never say whether the email or the password was wrong (FR1.2)', () {
      final msgs = {
        for (final code in ['wrong-password', 'user-not-found', 'invalid-credential', 'invalid-email'])
          FirebaseAuthRepository.signInMessage(code),
      };
      expect(msgs, hasLength(1));
      expect(msgs.single, "That email and password don't match an account.");
    });

    test('sign-up problems are explained', () {
      expect(FirebaseAuthRepository.signUpMessage('email-already-in-use'), contains('already exists'));
      expect(FirebaseAuthRepository.signUpMessage('weak-password'), contains('8 characters'));
      expect(FirebaseAuthRepository.signUpMessage('something-else'), contains("couldn't create"));
    });
  });

  group('router redirect', () {
    const therapistAccount = AppUser(uid: 't1', email: 't@example.com', role: 'therapist');

    test('waits on the splash screen while the session loads', () {
      expect(redirectFor(const AsyncLoading(), '/therapists'), '/splash');
      expect(redirectFor(const AsyncLoading(), '/splash'), isNull);
    });

    test('signed out: only the welcome and sign-in screens', () {
      const out = AsyncData<AppUser?>(null);
      expect(redirectFor(out, '/'), '/welcome');
      expect(redirectFor(out, '/appointments/a1/call'), '/welcome');
      expect(redirectFor(out, '/splash'), '/welcome');
      for (final r in ['/welcome', '/sign-in', '/sign-up', '/forgot']) {
        expect(redirectFor(out, r), isNull, reason: r);
      }
    });

    test('therapist and admin accounts are treated as signed out', () {
      expect(redirectFor(const AsyncData(therapistAccount), '/'), '/welcome');
    });

    test('signed in: auth screens lead home, everything else stays', () {
      const signedIn = AsyncData<AppUser?>(testClient);
      expect(redirectFor(signedIn, '/sign-in'), '/');
      expect(redirectFor(signedIn, '/splash'), '/');
      expect(redirectFor(signedIn, '/appointments/a1/call'), isNull);
    });

    test('a session error counts as signed out', () {
      expect(redirectFor(AsyncError<AppUser?>('offline', StackTrace.empty), '/'), '/welcome');
    });
  });

  group('notification text', () {
    const when = 'Fri 4 Dec · 5:00 PM';
    AppNotification n(String type, [Map<String, dynamic> p = const {}]) =>
        note('n1', type, {'appointmentId': 'a1', ...p});

    test('each backend type reads as a plain sentence', () {
      expect(notificationText(n('booking_accepted', {'therapist': 'Dr. Ayesha Khan', 'when': when})),
          'Dr. Ayesha Khan confirmed your session on Fri 4 Dec · 5:00 PM.');
      expect(notificationText(n('booking_rejected', {'when': when, 'message': 'I am away that week'})),
          "Your request on Fri 4 Dec · 5:00 PM wasn't accepted. “I am away that week”");
      expect(notificationText(n('booking_rejected', {'when': when, 'message': ''})),
          "Your request on Fri 4 Dec · 5:00 PM wasn't accepted.");
      expect(notificationText(n('appointment_cancelled', {'by': 'therapist', 'when': when, 'reason': 'Unwell'})),
          'Your therapist cancelled the session on Fri 4 Dec · 5:00 PM: “Unwell”');
      expect(notificationText(n('appointment_cancelled')), 'Your session was cancelled.');
      expect(notificationText(n('appointment_expired', {'when': when})), contains("didn't reply in time"));
      expect(notificationText(n('appointment_reminder', {'kind': 'day', 'with': 'Dr. Ayesha Khan', 'when': when})),
          'Reminder: your session with Dr. Ayesha Khan is on Fri 4 Dec · 5:00 PM.');
      expect(
          notificationText(
              n('appointment_reminder', {'kind': 'soon', 'with': 'Dr. Ayesha Khan', 'when': when, 'mode': 'online'})),
          'Your video session with Dr. Ayesha Khan starts soon (Fri 4 Dec · 5:00 PM). You can join from the appointment.');
      expect(
          notificationText(
              n('appointment_reminder', {'kind': 'soon', 'with': 'Dr. Ayesha Khan', 'when': when, 'mode': 'in_person'})),
          'Your in-person session with Dr. Ayesha Khan starts soon (Fri 4 Dec · 5:00 PM).');
      expect(notificationText(n('appointment_no_show', {'noShowBy': 'user', 'when': when})), contains('missed'));
      expect(notificationText(n('appointment_no_show', {'noShowBy': 'therapist', 'when': when})),
          contains("Your therapist didn't join"));
      expect(notificationText(n('appointment_no_show', {'noShowBy': 'both'})), 'Nobody joined the session.');
      expect(notificationText(n('session_ended', {'therapist': 'Dr. Ayesha Khan'})),
          'Your session with Dr. Ayesha Khan has ended. How did it go?');
      expect(notificationText(n('something_new')), "There's an update about your appointment.");
    });

    test('tapping opens the appointment, or the rating after a session', () {
      expect(notificationTarget(n('booking_accepted')), '/appointments/a1');
      expect(notificationTarget(n('session_ended')), '/appointments/a1/rate');
      expect(notificationTarget(note('n2', 'booking_accepted', {})), isNull);
    });
  });
}
