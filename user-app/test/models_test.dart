import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:empathos_app/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  test('asDate reads Timestamps, DateTimes and ISO strings as local time', () {
    final d = DateTime.utc(2026, 12, 4, 12);
    expect(asDate(Timestamp.fromDate(d)), d.toLocal());
    expect(asDate(d), d.toLocal());
    expect(asDate('2026-12-04T12:00:00Z'), d.toLocal());
    expect(asDate(null), isNull);
    expect(asDate('not a date'), isNull);
  });

  group('Therapist', () {
    test('reads the public profile, the session, the score and the reviews', () {
      final t = Therapist.fromMap('t1', {
        'profession': 'psychiatrist',
        'badge': 'License verified with PMDC',
        'verificationStatus': 'Verified',
        'profile': {
          'fullName': ' Dr. Ayesha Khan ',
          'title': 'Consultant psychiatrist',
          'yearsExperience': 9,
          'about': 'Adults with anxiety.',
          'specialties': ['Anxiety', 'Depression'],
          'languages': ['Urdu'],
          'sessionFee': 3000,
          'city': 'Lahore',
        },
        'schedule': {'sessionMinutes': 45},
        'bookingRules': {'version': 2},
        'reliability': {'sessions': 40, 'broken': 0.5, 'score': 98.8, 'band': 'green'},
        'reviews': {
          'stars': [0, 0, 1, 1, 4],
          'count': 6,
          'average': 4.5,
        },
      });
      expect(t.fullName, 'Dr. Ayesha Khan');
      expect(t.professionLabel, 'Psychiatrist');
      expect(t.badgeText, 'License verified with PMDC');
      expect(t.yearsExperience, 9);
      expect(t.sessionFee, 3000);
      expect(t.sessionMinutes, 45);
      expect(t.reliability.percent, 98);
      expect(t.reviews.count, 6);
      expect(t.reviews.average, 4.5);
      expect(t.takesBookings(testNow), isTrue);
    });

    test('missing fields get safe defaults', () {
      final t = Therapist.fromMap('t2', {
        'profession': 'clinical_psychologist',
        'profile': {'fullName': 'Sara Malik'},
      });
      expect(t.professionLabel, 'Clinical psychologist');
      expect(t.badgeText, 'Degree verified with HEC'); // never "verified by EmpathOS"
      expect(t.sessionMinutes, 50);
      expect(t.sessionFee, isNull);
      expect(t.reliability.percent, isNull);
      expect(t.reviews.count, 0);
      expect(t.takesBookings(testNow), isFalse); // no fee, hasn't agreed to the rules
    });

    test('takes bookings with a fee and the current rules, unless paused', () {
      Therapist t({int? fee = 3000, int rules = 2, DateTime? paused}) => Therapist.fromMap('t1', {
            'profile': {'fullName': 'Sara', 'sessionFee': fee},
            'bookingRules': {'version': rules},
            'bookingsPausedUntil': paused,
          });
      expect(t().takesBookings(testNow), isTrue);
      expect(t(fee: null).takesBookings(testNow), isFalse);
      expect(t(rules: 1).takesBookings(testNow), isFalse);
      expect(t(paused: testNow.add(const Duration(days: 1))).takesBookings(testNow), isFalse);
      expect(t(paused: testNow.subtract(const Duration(days: 1))).takesBookings(testNow), isTrue);
    });

    test('the score rounds down, so it never looks like a better band', () {
      expect(const Reliability(score: 97.9).percent, 97);
    });

    test('a review holds stars, words and the month', () {
      final r = Review.fromMap('r1', {'stars': 5, 'text': ' Kind ', 'month': '2026-11'});
      expect((r.stars, r.text, r.month), (5, 'Kind', DateTime(2026, 11)));
    });

    test('search needs every word, across name, title, specialties, languages and about', () {
      expect(ayesha.matches(''), isTrue);
      expect(ayesha.matches('ayesha'), isTrue);
      expect(ayesha.matches('ANXIETY urdu'), isTrue);
      expect(ayesha.matches('low mood'), isTrue);
      expect(ayesha.matches('psychiatrist lahore'), isTrue);
      expect(ayesha.matches('anxiety trauma'), isFalse);
      expect(sara.matches('trauma'), isTrue);
    });
  });

  group('Slot', () {
    Map<String, dynamic> times() => {
          'start': Timestamp.fromDate(DateTime(2026, 12, 4, 17)),
          'end': Timestamp.fromDate(DateTime(2026, 12, 4, 17, 50)),
        };

    test('a booked slot says booked without naming anyone', () {
      final s = Slot.fromMap('s1', {...times(), 'booked': true, 'appointmentId': 'a1'})!;
      expect(s.booked, isTrue);
    });

    test('a free slot', () {
      final s = Slot.fromMap('s1', {...times(), 'booked': false})!;
      expect(s.booked, isFalse);
      expect(s.end.difference(s.start), const Duration(minutes: 50));
    });

    test('a slot without times is skipped', () {
      expect(Slot.fromMap('s1', {'booked': false}), isNull);
    });
  });

  group('Appointment', () {
    test('reads what the backend writes', () {
      final a = Appointment.fromMap('a1', {
        'userId': 'u1',
        'therapistId': 't1',
        'therapistName': 'Dr. Ayesha Khan',
        'slotId': 's1',
        'start': Timestamp.fromDate(DateTime(2026, 12, 4, 17)),
        'end': Timestamp.fromDate(DateTime(2026, 12, 4, 17, 50)),
        'status': 'Cancelled',
        'closedReason': 'cancelled',
        'fee': 3000,
        'offer': null,
        'change': null,
        'lockedRefund': null,
        'money': {'paid': 3000, 'refund': 3000, 'payout': 0, 'refundBy': Timestamp.fromDate(DateTime(2026, 12, 10))},
        'cancelledBy': 'therapist',
        'cancelReason': 'Unwell',
        'note': 'Exam stress',
      })!;
      expect((a.fee, a.minutes, a.money!.refund), (3000, 50, 3000));
      expect(a.money!.refundBy, DateTime(2026, 12, 10));
      expect(a.status, ApptStatus.cancelled);
      expect(a.cancelledBy, 'therapist');
      expect(a.cancelReason, 'Unwell');
      expect(a.note, 'Exam stress');
      expect(a.isUpcoming, isFalse);
      expect(Appointment.fromMap('a2', {'status': 'Pending'}), isNull);
      expect(Appointment.fromMap('a3', {...{'start': DateTime(2026), 'end': DateTime(2026)}})!.therapistName,
          'Your therapist');
    });

    test('reads a walk-out refund and an open request to end early', () {
      final a = Appointment.fromMap('a1', {
        'start': DateTime(2026, 12, 4, 17),
        'end': DateTime(2026, 12, 4, 17, 50),
        'status': 'Completed',
        'earlyEnd': {'state': 'walked_out', 'minutes': 20, 'percent': 40, 'refund': 1200},
      })!;
      expect((a.earlyEnd!.minutes, a.earlyEnd!.refund, a.earlyEnd!.refunded), (20, 1200, true));
      expect(a.needsClient(DateTime(2026, 12, 4, 18)), isFalse); // nothing to answer after the session
      final agreed = Appointment.fromMap('a1', {
        'start': DateTime(2026, 12, 4, 17),
        'end': DateTime(2026, 12, 4, 17, 50),
        'status': 'Completed',
        'earlyEnd': {'state': 'agreed', 'minutes': 20},
      })!;
      expect(agreed.earlyEnd!.refunded, isFalse);

      final asked = Appointment.fromMap('a1', {
        'start': DateTime(2026, 12, 4, 17),
        'end': DateTime(2026, 12, 4, 17, 50),
        'status': 'In progress',
        'endRequest': {'state': 'asked', 'until': Timestamp.fromDate(DateTime(2026, 12, 4, 17, 31))},
      })!;
      expect(asked.endRequest!.open(DateTime(2026, 12, 4, 17, 30, 30)), isTrue);
      expect(asked.endRequest!.open(DateTime(2026, 12, 4, 17, 31)), isFalse); // no answer counts as no
    });

    test('reads offers, an open reschedule and a locked refund rate', () {
      Map<String, dynamic> s(String id, int day) => {
            'slotId': id,
            'start': Timestamp.fromDate(DateTime(2026, 12, day, 17)),
            'end': Timestamp.fromDate(DateTime(2026, 12, day, 17, 50)),
          };
      final base = {...s('s1', 4), 'status': 'Confirmed'};
      final offered = Appointment.fromMap('a1', {
        ...base,
        'status': 'Offered',
        'offer': {
          'slots': [s('s2', 5), s('s3', 6)],
          'note': 'An evening?',
        },
      })!;
      expect(offered.offer.map((x) => x.id), ['s2', 's3']);
      expect(offered.offerNote, 'An evening?');

      final asked = Appointment.fromMap('a1', {
        ...base,
        'change': {
          'by': 'user',
          'state': 'asked',
          'slots': [s('s4', 7)],
          'replyBy': Timestamp.fromDate(DateTime(2026, 12, 4)),
          'percent': 50,
        },
      })!;
      expect((asked.change!.byClient, asked.change!.offered, asked.change!.percent), (true, false, 50));
      expect(asked.needsClient(testNow), isFalse); // the therapist's turn

      final locked = Appointment.fromMap('a1', {
        ...base,
        'lockedRefund': {'percent': 100, 'until': Timestamp.fromDate(testNow.add(const Duration(hours: 1)))},
      })!;
      expect(locked.needsClient(testNow), isTrue);
      expect(locked.needsClient(testNow.add(const Duration(hours: 1))), isFalse);
    });

    test("what waits for the client: offers, payment and the therapist's new times", () {
      final a = appt('a1', start: testNow.add(const Duration(days: 1)));
      const theirs = Change(byClient: false, offered: true, slots: []);
      expect(a.needsClient(testNow), isFalse);
      expect(copy(a, status: ApptStatus.pending).needsClient(testNow), isFalse);
      expect(copy(a, status: ApptStatus.offered).needsClient(testNow), isTrue);
      expect(copy(a, status: ApptStatus.accepted).needsClient(testNow), isTrue);
      expect(copy(a, change: theirs).needsClient(testNow), isTrue);
      expect(copy(a, change: theirs).needsClient(a.start), isFalse); // it started: too late to choose
    });

    test('the outcome of cancelling, as the backend sends it', () {
      final o = ChangeOptions.fromJson({
        'canCancel': true,
        'canReschedule': false,
        'rescheduleBlocked': 'Once only.',
        'refund': 1500,
        'percent': 50,
        'why': '24h_to_2h',
        'timeline': [
          {'from': '2026-12-03T11:00:00Z', 'until': '2026-12-03T13:00:00Z', 'percent': 50, 'refund': 1500},
          {'from': '2026-12-03T13:00:00Z', 'until': '2026-12-03T15:00:00Z', 'percent': 0, 'refund': 0},
        ],
      });
      expect((o.canCancel, o.canReschedule, o.rescheduleBlocked, o.refund), (true, false, 'Once only.', 1500));
      expect(o.timeline.map((s) => s.percent), [50, 0]);
      expect(ChangeOptions.fromJson({'canCancel': false, 'rescheduleBlocked': null}).canCancel, isFalse);
    });

    test('a completed session can be rated once', () {
      final a = appt('a1', start: testNow, status: ApptStatus.completed);
      expect(a.canRate, isTrue);
      expect(copy(a, rating: 4).canRate, isFalse);
      expect(copy(a, status: ApptStatus.inProgress).canRate, isFalse);
    });

    test("upcoming means everything that isn't over", () {
      expect(ApptStatus.upcoming, {'Pending', 'Offered', 'Accepted', 'Confirmed', 'Ready', 'In progress'});
      expect(appt('a', start: testNow, status: ApptStatus.noShow).isUpcoming, isFalse);
    });
  });

  group('joinStateFor', () {
    final start = testNow.add(const Duration(minutes: 30));
    final a = appt('a1', start: start);

    test('Join opens 10 minutes before the start', () {
      final early = joinStateFor(a, start.subtract(const Duration(minutes: 11)));
      expect(early.kind, JoinKind.tooEarly);
      expect(early.opensAt, start.subtract(const Duration(minutes: 10)));
      expect(early.canJoin, isFalse);
      expect(early.shown, isTrue);
      expect(joinStateFor(a, start.subtract(const Duration(minutes: 10))).kind, JoinKind.open);
      expect(joinStateFor(copy(a, status: ApptStatus.ready), start).canJoin, isTrue);
    });

    test('the window comes from config', () {
      final s = joinStateFor(a, start.subtract(const Duration(minutes: 14)), windowMin: 15);
      expect(s.kind, JoinKind.open);
    });

    test('In progress means rejoin', () {
      final s = joinStateFor(copy(a, status: ApptStatus.inProgress), start.add(const Duration(minutes: 20)));
      expect(s.kind, JoinKind.rejoin);
      expect(s.canJoin, isTrue);
    });

    test('nothing to join before it is booked, or once it is over', () {
      for (final st in [ApptStatus.pending, ApptStatus.offered, ApptStatus.accepted]) {
        expect(joinStateFor(copy(a, status: st), start).shown, isFalse, reason: st);
      }
      for (final st in [ApptStatus.completed, ApptStatus.cancelled, ApptStatus.rejected, ApptStatus.noShow]) {
        expect(joinStateFor(copy(a, status: st), start).shown, isFalse, reason: st);
      }
    });
  });

  test('JoinInfo reads the backend reply', () {
    final j = JoinInfo.fromJson({
      'url': 'wss://lk.example',
      'token': 'tok',
      'identity': 'user-u1',
      'otherIdentity': 'therapist-t1',
      'otherName': '',
      'status': 'Ready',
    });
    expect(j.url, 'wss://lk.example');
    expect(j.otherIdentity, 'therapist-t1');
    expect(j.otherName, 'Your therapist');
  });

  test('a notification is unread until readAt is set, and points at its appointment', () {
    final n = AppNotification.fromMap('n1', {
      'type': 'booking_accepted',
      'payload': {'appointmentId': 'a1'},
      'createdAt': Timestamp.fromDate(testNow),
      'readAt': null,
    });
    expect(n.unread, isTrue);
    expect(n.appointmentId, 'a1');
    expect(n.createdAt, testNow);
    expect(AppNotification.fromMap('n2', {'type': 'x', 'readAt': Timestamp.fromDate(testNow)}).unread, isFalse);
  });
}
