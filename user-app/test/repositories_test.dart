import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:empathos_app/data/api.dart';
import 'package:empathos_app/data/appointments_repo.dart';
import 'package:empathos_app/data/consents_repo.dart';
import 'package:empathos_app/data/notifications_repo.dart';
import 'package:empathos_app/data/therapists_repo.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

Map<String, dynamic> _slot(DateTime start, {bool booked = false}) => {
      'start': Timestamp.fromDate(start),
      'end': Timestamp.fromDate(start.add(const Duration(minutes: 50))),
      'booked': booked,
    };

void main() {
  late FakeFirebaseFirestore db;

  setUp(() => db = FakeFirebaseFirestore());

  group('therapists', () {
    late FirestoreTherapistsRepository repo;

    setUp(() async {
      repo = FirestoreTherapistsRepository(db, now: () => testNow);
      Future<void> therapist(String id, String name, {String status = 'Verified', bool published = true}) =>
          db.doc('therapists/$id').set({
            'verificationStatus': status,
            'published': published,
            'profession': 'psychiatrist',
            'profile': {'fullName': name},
          });
      await therapist('t1', 'Dr. Zara Ali');
      await therapist('t2', 'Dr. Ayesha Khan');
      await therapist('t3', 'Dr. Hidden', published: false);
      await therapist('t4', 'Dr. Pending', status: 'Pending');
      await therapist('t5', ''); // no profile yet
    });

    test('only Verified therapists with a published profile, by name', () async {
      final list = await repo.watchPublished().first;
      expect(list.map((t) => t.fullName), ['Dr. Ayesha Khan', 'Dr. Zara Ali']);
    });

    test('slots say which are taken; times already started are left out', () async {
      final slots = db.collection('therapists/t1/availability');
      await slots.doc('past').set(_slot(testNow.subtract(const Duration(hours: 1))));
      await slots.doc('later').set(_slot(testNow.add(const Duration(days: 2))));
      await slots.doc('soon').set(_slot(testNow.add(const Duration(hours: 2))));
      await slots.doc('taken').set(_slot(testNow.add(const Duration(hours: 3)), booked: true));

      final list = await repo.watchSlots('t1').first;
      expect(list.map((s) => (s.id, s.booked)), [('soon', false), ('taken', true), ('later', false)]);
      expect((await repo.watchNextFree('t1').first)?.id, 'soon');
      expect(await repo.watchNextFree('t2').first, isNull);
    });

    test('written reviews, newest month first; star-only ones stay out of the list', () async {
      final r = db.collection('therapists/t1/reviews');
      await r.doc('a').set({'stars': 4, 'text': 'Good', 'month': '2026-10'});
      await r.doc('b').set({'stars': 5, 'text': 'Kind', 'month': '2026-11'});
      await r.doc('c').set({'stars': 5, 'text': '', 'month': '2026-12'});
      expect((await repo.watchReviews('t1').first).map((x) => x.text), ['Kind', 'Good']);
    });

    test('a profile that does not exist is null', () async {
      expect(await repo.watchOne('nobody').first, isNull);
      expect((await repo.watchOne('t2').first)?.fullName, 'Dr. Ayesha Khan');
    });
  });

  group('appointments', () {
    late List<http.Request> sent;
    late ApiAppointmentsRepository repo;

    setUp(() {
      sent = [];
      final api = Api(
        baseUrl: 'http://api.test',
        token: () async => 'tok',
        client: MockClient((r) async {
          sent.add(r);
          return http.Response(jsonEncode(r.url.path == '/appointments' ? {'appointmentId': 'a9'} : {}), 200);
        }),
      );
      repo = ApiAppointmentsRepository(db, api);
    });

    test("only the client's own appointments", () async {
      Map<String, dynamic> a(String uid) => {
            'userId': uid,
            'therapistId': 't1',
            'status': 'Pending',
            'start': Timestamp.fromDate(testNow),
            'end': Timestamp.fromDate(testNow.add(const Duration(minutes: 50))),
          };
      await db.doc('appointments/a1').set(a('u1'));
      await db.doc('appointments/a2').set(a('someone-else'));
      expect((await repo.watchMine('u1').first).map((x) => x.id), ['a1']);
    });

    test('booking posts the slot and the note', () async {
      expect(await repo.book(therapistId: 't1', slotId: 's1', note: '  Exam stress  '), 'a9');
      expect(jsonDecode(sent.last.body), {'therapistId': 't1', 'slotId': 's1', 'note': 'Exam stress'});
    });

    test('changes go to the backend, never straight to Firestore', () async {
      await repo.pick('a1', 's2');
      await repo.declineOffer('a1');
      await repo.pay('a1', 3000);
      await repo.reschedule('a1', 's3', percent: 50);
      await repo.withdraw('a1');
      await repo.cancel('a1', refund: 1500);
      await repo.syncPresence('a1');
      await repo.rate('a1', 5, text: ' Kind ');
      expect(sent.every((r) => r.method == 'POST'), isTrue);
      expect([for (final r in sent) (r.url.path.replaceFirst('/appointments/a1/', ''), jsonDecode(r.body))].toString(), [
        ('pick', {'slotId': 's2'}),
        ('decline-offer', {}),
        ('pay', {'amount': 3000}),
        ('reschedule', {'slotId': 's3', 'expect': 50}),
        ('withdraw', {}),
        ('cancel', {'expect': 1500}), // only if that is still the refund
        ('presence', {}),
        ('rating', {'stars': 5, 'text': 'Kind'}),
      ].toString());
    });

    test('what cancelling would do, and who else is free, are read from the backend', () async {
      expect((await repo.options('a1')).canCancel, isFalse);
      expect((sent.last.method, sent.last.url.path), ('GET', '/appointments/a1/options'));
      expect(await repo.freeAround(DateTime.utc(2026, 12, 4, 12), exclude: 't1'), isEmpty);
      expect(sent.last.url.path, '/therapists/free-around');
      expect(sent.last.url.queryParameters, {'at': '2026-12-04T12:00:00.000Z', 'exclude': 't1'});
    });

    test('the join window comes from config/app, 10 minutes when unset', () async {
      expect(await repo.watchJoinWindowMin().first, 10);
      await db.doc('config/app').set({'joinWindowMin': 15});
      expect(await repo.watchJoinWindowMin().first, 15);
    });
  });

  test('the call notice is saved once per therapist, as the rules expect', () async {
    final repo = FirestoreConsentsRepository(db);
    expect(await repo.hasCallNotice('u1', 't1'), isFalse);
    await repo.acceptCallNotice('u1', 't1');
    expect(await repo.hasCallNotice('u1', 't1'), isTrue);
    expect(await repo.hasCallNotice('u1', 't2'), isFalse);
    final doc = (await db.doc('users/u1/consents/callNotice_t1').get()).data()!;
    expect(doc['type'], 'callNotice');
    expect(doc['therapistId'], 't1');
    expect(doc['granted'], isTrue);
    expect(doc['revokedAt'], isNull);
    expect(doc['noticeVersion'], 1);
    expect(doc['grantedAt'], isA<Timestamp>());
  });

  test('"I understand" on the booking rules is saved for the version the backend asks for', () async {
    final repo = FirestoreConsentsRepository(db);
    expect(await repo.watchBookingRules('u1').first, isFalse);
    await db.doc('users/u1/consents/bookingRules').set({'granted': true, 'noticeVersion': 1});
    expect(await repo.watchBookingRules('u1').first, isFalse); // older rules: ask again
    await repo.acceptBookingRules('u1');
    expect(await repo.watchBookingRules('u1').first, isTrue);
    expect((await db.doc('users/u1/consents/bookingRules').get()).data()!['noticeVersion'], 2);
  });

  test("notifications: only mine, newest first; marking read sets readAt only", () async {
    final repo = FirestoreNotificationsRepository(db);
    Future<void> add(String id, String to, int minutesAgo) => db.doc('notifications/$id').set({
          'recipientId': to,
          'type': 'booking_accepted',
          'payload': {'appointmentId': 'a1'},
          'createdAt': Timestamp.fromDate(testNow.subtract(Duration(minutes: minutesAgo))),
          'readAt': null,
        });
    await add('old', 'u1', 60);
    await add('new', 'u1', 1);
    await add('theirs', 'u2', 2);
    final list = await repo.watch('u1').first;
    expect(list.map((n) => n.id), ['new', 'old']);
    expect(list.every((n) => n.unread), isTrue);

    await repo.markRead('new');
    final doc = (await db.doc('notifications/new').get()).data()!;
    expect(doc['readAt'], isA<Timestamp>());
    expect(doc['recipientId'], 'u1');
    expect(doc['type'], 'booking_accepted');
  });
}
