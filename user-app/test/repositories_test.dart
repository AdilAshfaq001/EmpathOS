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

Map<String, dynamic> _slot(DateTime start, {String mode = 'online', bool booked = false, String? legacyBookedBy}) => {
      'start': Timestamp.fromDate(start),
      'end': Timestamp.fromDate(start.add(const Duration(minutes: 50))),
      'mode': mode,
      'booked': booked,
      'bookedBy': ?legacyBookedBy,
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

    test('free slots leave out booked times, old bookedBy times and times already started', () async {
      final slots = db.collection('therapists/t1/availability');
      await slots.doc('past').set(_slot(testNow.subtract(const Duration(hours: 1))));
      await slots.doc('later').set(_slot(testNow.add(const Duration(days: 2))));
      await slots.doc('soon').set(_slot(testNow.add(const Duration(hours: 2)), mode: 'both'));
      await slots.doc('taken').set(_slot(testNow.add(const Duration(hours: 3)), booked: true));
      await slots.doc('legacy').set(_slot(testNow.add(const Duration(hours: 4)), legacyBookedBy: 'u9'));

      final free = await repo.watchFreeSlots('t1').first;
      expect(free.map((s) => s.id), ['soon', 'later']);
      expect(free.first.mode, 'both');
      expect((await repo.watchNextFree('t1').first)?.id, 'soon');
      expect(await repo.watchNextFree('t2').first, isNull);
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

    test('booking posts the slot, mode and note; mode is left out when the slot decides it', () async {
      expect(await repo.book(therapistId: 't1', slotId: 's1', mode: 'in_person', note: '  Exam stress  '), 'a9');
      expect(jsonDecode(sent.last.body), {'therapistId': 't1', 'slotId': 's1', 'mode': 'in_person', 'note': 'Exam stress'});
      await repo.book(therapistId: 't1', slotId: 's2');
      expect(jsonDecode(sent.last.body), {'therapistId': 't1', 'slotId': 's2', 'note': ''});
    });

    test('changes go to the backend, never straight to Firestore', () async {
      await repo.reschedule('a1', slotId: 's3', mode: 'online');
      await repo.cancel('a1', reason: ' Feeling unwell ');
      await repo.syncPresence('a1');
      await repo.rate('a1', 5);
      expect(sent.map((r) => r.url.path), [
        '/appointments/a1/reschedule',
        '/appointments/a1/cancel',
        '/appointments/a1/presence',
        '/appointments/a1/rating',
      ]);
      expect(jsonDecode(sent[1].body), {'reason': 'Feeling unwell'});
      expect(jsonDecode(sent[3].body), {'stars': 5});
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
