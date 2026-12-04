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
    test('reads the public profile, session length and the modes in the weekly schedule', () {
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
          'clinicAddress': '12 Main Boulevard',
        },
        'schedule': {
          'sessionMinutes': 45,
          'weekly': {
            'mon': [
              {'start': '09:00', 'end': '12:00', 'mode': 'online'},
            ],
            'tue': [
              {'start': '09:00', 'end': '12:00', 'mode': 'in_person'},
            ],
          },
        },
      });
      expect(t.fullName, 'Dr. Ayesha Khan');
      expect(t.professionLabel, 'Psychiatrist');
      expect(t.badgeText, 'License verified with PMDC');
      expect(t.yearsExperience, 9);
      expect(t.sessionFee, 3000);
      expect(t.sessionMinutes, 45);
      expect(t.modes, {'online', 'in_person'});
      expect(t.offersOnline && t.offersInPerson, isTrue);
      expect(t.modesText, 'Video or in person');
      expect(t.place, '12 Main Boulevard, Lahore');
    });

    test('missing fields get safe defaults', () {
      final t = Therapist.fromMap('t2', {
        'profession': 'clinical_psychologist',
        'profile': {'fullName': 'Sara Malik'},
      });
      expect(t.professionLabel, 'Clinical psychologist');
      expect(t.badgeText, 'Degree verified with HEC'); // never "verified by EmpathOS"
      expect(t.sessionMinutes, 50);
      expect(t.modes, {'online'});
      expect(t.modesText, 'Video');
      expect(t.sessionFee, isNull);
      expect(t.place, '');
    });

    test('search needs every word, across name, title, specialties, languages and about', () {
      expect(ayesha.matches(''), isTrue);
      expect(ayesha.matches('ayesha'), isTrue);
      expect(ayesha.matches('ANXIETY urdu'), isTrue);
      expect(ayesha.matches('low mood'), isTrue);
      expect(ayesha.matches('psychiatrist lahore'), isTrue);
      expect(ayesha.matches('anxiety trauma'), isFalse);
      expect(sara.matches('trauma'), isTrue);
      expect(ayesha.tags, ['Anxiety', 'Depression', 'Urdu', 'English']);
    });
  });

  group('Slot', () {
    Map<String, dynamic> times() => {
          'start': Timestamp.fromDate(DateTime(2026, 12, 4, 17)),
          'end': Timestamp.fromDate(DateTime(2026, 12, 4, 17, 50)),
        };

    test('a booked slot says booked without naming anyone', () {
      final s = Slot.fromMap('s1', {...times(), 'mode': 'both', 'booked': true, 'appointmentId': 'a1'})!;
      expect(s.booked, isTrue);
      expect(s.online && s.inPerson, isTrue);
    });

    test('slots written before the privacy fix (bookedBy) still count as booked', () {
      expect(Slot.fromMap('s1', {...times(), 'bookedBy': 'u1'})!.booked, isTrue);
    });

    test('a free slot; mode defaults to online', () {
      final s = Slot.fromMap('s1', {...times(), 'booked': false})!;
      expect(s.booked, isFalse);
      expect(s.mode, 'online');
      expect(s.inPerson, isFalse);
      expect(s.end.difference(s.start), const Duration(minutes: 50));
    });

    test('a slot without times is skipped', () {
      expect(Slot.fromMap('s1', {'mode': 'online'}), isNull);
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
        'mode': 'in_person',
        'status': 'Cancelled',
        'cancelledBy': 'therapist',
        'cancelReason': 'Unwell',
        'note': 'Exam stress',
      })!;
      expect(a.online, isFalse);
      expect(a.status, ApptStatus.cancelled);
      expect(a.cancelledBy, 'therapist');
      expect(a.cancelReason, 'Unwell');
      expect(a.note, 'Exam stress');
      expect(a.isUpcoming, isFalse);
      expect(Appointment.fromMap('a2', {'status': 'Pending'}), isNull);
      expect(Appointment.fromMap('a3', {...{'start': DateTime(2026), 'end': DateTime(2026)}})!.therapistName,
          'Your therapist');
    });

    test('can be changed or cancelled until the start time, while Pending, Confirmed or Ready', () {
      final a = appt('a1', start: testNow.add(const Duration(hours: 1)));
      expect(a.canChange(testNow), isTrue);
      expect(copy(a, status: ApptStatus.pending).canChange(testNow), isTrue);
      expect(copy(a, status: ApptStatus.ready).canChange(testNow), isTrue);
      expect(a.canChange(a.start), isFalse);
      expect(a.canChange(a.start.add(const Duration(minutes: 1))), isFalse);
      for (final s in [
        ApptStatus.inProgress,
        ApptStatus.completed,
        ApptStatus.cancelled,
        ApptStatus.rejected,
        ApptStatus.noShow,
      ]) {
        expect(copy(a, status: s).canChange(testNow), isFalse, reason: s);
      }
    });

    test('a completed session can be rated once', () {
      final a = appt('a1', start: testNow, status: ApptStatus.completed);
      expect(a.canRate, isTrue);
      expect(copy(a, rating: 4).canRate, isFalse);
      expect(copy(a, status: ApptStatus.inProgress).canRate, isFalse);
    });

    test('upcoming means Pending, Confirmed, Ready or In progress', () {
      expect(ApptStatus.upcoming, {'Pending', 'Confirmed', 'Ready', 'In progress'});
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

    test('Pending is shown but cannot be joined yet', () {
      final s = joinStateFor(copy(a, status: ApptStatus.pending), start);
      expect(s.kind, JoinKind.notConfirmed);
      expect(s.canJoin, isFalse);
    });

    test('in-person and finished sessions have no join button', () {
      expect(joinStateFor(appt('a2', start: start, mode: 'in_person'), start).shown, isFalse);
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
