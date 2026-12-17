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
      expect(fmtSoon(DateTime(2026, 12, 3, 18), testNow), 'Today, 6:00 PM');
      expect(fmtSoon(DateTime(2026, 12, 4, 17, 30), testNow), 'Tomorrow, 5:30 PM');
      expect(fmtSoon(DateTime(2026, 12, 7, 10), testNow), 'Mon 7 Dec, 10:00 AM');
    });

    test('inside a sentence', () {
      expect(fmtAt(DateTime(2026, 12, 3, 18), testNow), 'today, 6:00 PM');
      expect(fmtAt(DateTime(2026, 12, 4, 17, 30), testNow), 'tomorrow, 5:30 PM');
      expect(fmtAt(DateTime(2026, 12, 7, 10), testNow), 'Mon 7 Dec, 10:00 AM');
      expect(shortName('Dr. Ayesha Khan'), 'Dr. Khan');
      expect(shortName('Sara Malik'), 'Sara');
      expect(shortName('Your therapist'), 'Your therapist');
    });

    test('countdowns, elapsed time and "ago"', () {
      expect(fmtIn(const Duration(seconds: 20)), 'in less than a minute');
      expect(fmtIn(const Duration(minutes: 23)), 'in 23 min');
      expect(fmtIn(const Duration(hours: 2)), 'in 2 hrs');
      expect(fmtIn(const Duration(hours: 1, minutes: 50)), 'in 1 hr 50 min');
      expect(fmtIn(const Duration(hours: 26)), 'in 26 hrs');
      expect(fmtIn(const Duration(days: 3)), 'in 3 days');
      expect(fmtIn(const Duration(days: 3, hours: 7)), 'in 3 days 7 hrs');
      expect(fmtElapsed(const Duration(minutes: 12, seconds: 40)), '12:40');
      expect(fmtElapsed(const Duration(hours: 1, minutes: 2, seconds: 5)), '1:02:05');
      expect(fmtAgo(testNow.subtract(const Duration(seconds: 10)), testNow), 'just now');
      expect(fmtAgo(testNow.subtract(const Duration(minutes: 5)), testNow), '5 min ago');
      expect(fmtAgo(testNow.subtract(const Duration(hours: 3)), testNow), '3 hrs ago');
      expect(fmtAgo(DateTime(2026, 11, 30, 9), testNow), 'Mon 30 Nov');
    });

    test('fees and initials', () {
      expect(fmtFee(2500), 'Rs 2,500');
      expect(initials('Dr. Ayesha Khan'), 'AK');
      expect(initials('Sara'), 'S');
      expect(initials('Prof Imran Ali Shah'), 'IS');
      expect(initials(''), '?');
    });

    test('what a booking needs, in a few words', () {
      String label(Appointment a) => sessionStatus(a, testNow).$1;
      final a = appt('a1', start: DateTime(2026, 12, 5, 17), payBy: DateTime(2026, 12, 3, 20));
      expect(label(copy(a, status: ApptStatus.pending)), 'Waiting for reply');
      expect(label(copy(a, status: ApptStatus.offered)), 'Pick a time');
      expect(label(copy(a, status: ApptStatus.accepted)), 'Pay by 8:00 PM');
      expect(label(a), 'Booked');
      expect(label(copy(a, change: const Change(byClient: false, offered: true, slots: []))), 'New time needed');
      expect(label(copy(a, change: const Change(byClient: true, offered: true, slots: []))), 'Pick a time');
      expect(label(copy(a, change: const Change(byClient: true, offered: false, slots: []))), 'Reschedule requested');
      expect(label(copy(a, status: ApptStatus.rejected)), 'Not accepted');
      expect(label(copy(a, status: ApptStatus.cancelled, closedReason: 'unpaid')), 'Not paid in time');
      expect(label(copy(a, status: ApptStatus.cancelled, closedReason: 'cancelled', cancelledBy: 'therapist')),
          'Cancelled by therapist');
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
      const t = {'therapist': 'Dr. Ayesha Khan', 'when': when};
      for (final (type, p, text) in [
        ('booking_accepted', {...t, 'payBy': 'Fri 4 Dec · 4:00 AM'},
            'Dr. Ayesha Khan accepted your request on $when. Pay by Fri 4 Dec · 4:00 AM to book it.'),
        ('booking_rejected', {...t, 'message': 'I am away'},
            "Dr. Ayesha Khan couldn't take your request on $when. Nothing was charged. “I am away”"),
        ('booking_offer', {...t, 'count': 2, 'message': ''}, "Dr. Ayesha Khan can't do $when, but offered other times."),
        ('appointment_expired', t,
            "Dr. Ayesha Khan didn't reply in time, so your request on $when was closed. Nothing was charged."),
        ('payment_expired', t,
            "Your session on $when wasn't paid in time, so the time was released. Nothing was charged."),
        ('move_accepted', t, 'Dr. Ayesha Khan accepted your new time. Your session is now on $when.'),
        ('move_rejected', {...t, 'timeout': false, 'percent': 100, 'message': ''},
            "Dr. Ayesha Khan couldn't reschedule your session, so it stays on $when. You can cancel for a full refund in the next 2 hours."),
        ('therapist_license', t,
            "Dr. Ayesha Khan's registration is being renewed. Your session on Fri 4 Dec · 5:00 PM still goes ahead, and "
                'you can cancel or reschedule it as usual.'),
        ('move_rejected', {...t, 'timeout': true, 'percent': 50},
            "Dr. Ayesha Khan didn't answer your reschedule request, so it stays on $when. You can cancel for 50% back in the next 2 hours."),
        ('therapist_move', {...t, 'count': 3, 'message': ''},
            'Dr. Ayesha Khan needs to reschedule your session on $when. Pick a new time or get a full refund.'),
        ('appointment_cancelled', {...t, 'by': 'therapist', 'reason': 'Unwell', 'amount': 3000},
            'Dr. Ayesha Khan had to cancel your session on $when. Rs 3,000 is being refunded. “Unwell”'),
        ('appointment_cancelled', {...t, 'by': 'system', 'amount': 0}, 'Your session on $when was cancelled.'),
        ('appointment_reminder', {'kind': 'day', 'with': 'Dr. Ayesha Khan', 'when': when},
            'Reminder: your session with Dr. Ayesha Khan is on $when.'),
        ('appointment_reminder', {'kind': 'soon', 'with': 'Dr. Ayesha Khan', 'when': when},
            'Your session with Dr. Ayesha Khan starts soon ($when). You can join from the session page.'),
        ('appointment_no_show', {'noShowBy': 'user', 'when': when, 'amount': 0}, 'You missed your session on $when.'),
        ('appointment_no_show', {'noShowBy': 'therapist', 'when': when, 'amount': 3000},
            "Your therapist didn't join your session on $when. We're sorry. Rs 3,000 is being refunded."),
        ('appointment_no_show', {'noShowBy': 'both'}, 'Nobody joined the session.'),
        ('session_ended', t, 'Your session with Dr. Ayesha Khan has ended. How did it go?'),
        ('session_ended', {...t, 'early': 20, 'refund': 1200},
            'Dr. Ayesha Khan left your session 20 min early. Rs 1,200 is being refunded for the time you missed.'),
        ('something_new', t, "There's an update about your session."),
      ]) {
        expect(notificationText(n(type, p)), text, reason: type);
      }
    });

    test('every type the booking rules send has its own words', () {
      final generic = notificationText(n('something_new'));
      for (final type in [
        'booking_accepted', 'booking_rejected', 'booking_offer', 'appointment_expired', 'payment_expired', //
        'offer_ended', 'offer_withdrawn', 'acceptance_withdrawn', 'move_accepted', 'move_rejected', 'move_offer',
        'move_offer_withdrawn', 'therapist_move', 'appointment_cancelled', 'appointment_no_show', 'session_ended',
        'appointment_reminder',
      ]) {
        expect(notificationText(n(type)), isNot(generic), reason: type);
      }
    });

    test('tapping opens the appointment, or the rating after a session', () {
      expect(notificationTarget(n('booking_accepted')), '/appointments/a1');
      expect(notificationTarget(n('session_ended')), '/appointments/a1/rate');
      expect(notificationTarget(note('n2', 'booking_accepted', {})), isNull);
    });
  });
}
