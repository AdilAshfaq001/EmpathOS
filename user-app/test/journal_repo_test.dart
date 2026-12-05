import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:empathos_app/data/api.dart';
import 'package:empathos_app/data/consents_repo.dart';
import 'package:empathos_app/data/journal_repo.dart';
import 'package:empathos_app/data/journal_lock_repo.dart';
import 'package:empathos_app/data/journal_photos.dart';
import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/features/journal/rich/rich_doc.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

/// What the Firestore rules allow the app to write on a new entry (firebase/firestore.rules).
const _ruleFields = {
  'title', 'text', 'body', 'source', 'clientId', 'createdAt', 'editedAt', 'version', 'analysisStatus', 'bookmarked', 'photos', //
};

void main() {
  late FakeFirebaseFirestore db;
  late List<String> analyzed;
  late List<Map<String, dynamic>> bodies;
  late FirestoreJournalRepository repo;

  setUp(() {
    db = FakeFirebaseFirestore();
    analyzed = [];
    bodies = [];
    final api = Api(
      baseUrl: 'http://api.test',
      token: () async => 'tok',
      client: MockClient((r) async {
        analyzed.add(r.url.path);
        if (r.body.isNotEmpty) bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
        return switch (r.url.path) {
          '/journals/prompts' => http.Response('{"prompts":["What helped?"," ",3]}', 200),
          '/journals/insights/helped' => http.Response('{"note":"Walks helped.","entryIds":["j1"]}', 200),
          _ => http.Response('{"status":"done"}', 200),
        };
      }),
    );
    repo = FirestoreJournalRepository(db, api);
  });

  Future<Map<String, dynamic>?> doc(String path) async => (await db.doc(path).get()).data();

  group('entries', () {
    test('a new entry has a phone-made id and only the fields the rules allow, then asks for topics', () async {
      final id = repo.newId('u1');
      expect(id, isNotEmpty);
      await repo.create('u1', id, title: ' After the mock exam ', doc: RichDoc.plain(' It went better. '), at: testNow);
      await pumpEventQueue();
      final d = (await doc('users/u1/journals/$id'))!;
      expect(d.keys.toSet(), _ruleFields);
      expect(d['title'], 'After the mock exam');
      expect(d['text'], 'It went better.');
      expect(d['source'], 'text');
      expect(d['clientId'], id);
      expect((d['createdAt'] as Timestamp).toDate(), testNow); // when it was written, not when it uploads
      expect(d['version'], 1);
      expect(d['analysisStatus'], 'pending');
      expect(d['body'], isNull); // no formatting: plain text only
      expect(d['bookmarked'], isFalse);
      expect(d['photos'], isEmpty);
      expect(analyzed, ['/journals/$id/analyze']);
    });

    test('formatting is stored as body, and the plain text keeps the list markers', () async {
      final doc0 = RichDoc([
        const Block(BlockKind.paragraph, [Run('Good ', CharStyle.plain), Run('day', CharStyle(bold: true))]),
        const Block(BlockKind.bullet, [Run('Walk', CharStyle.plain)]),
      ]);
      await repo.create('u1', 'j1', title: '', doc: doc0, at: testNow);
      await pumpEventQueue();
      final d = (await doc('users/u1/journals/j1'))!;
      expect(d['text'], 'Good day\n• Walk');
      final e = JournalEntry.fromMap('j1', d);
      expect(e.body, isNotNull);
      expect(e.doc.blocks[0].runs[1].style.bold, isTrue);
      expect(e.doc.blocks[1].kind, BlockKind.bullet);
    });

    test('photos go in their own documents, with a thumbnail on the entry', () async {
      PreparedPhoto photo(String id) => PreparedPhoto(
          id: id, bytes: Uint8List.fromList([1, 2, 3]), thumb: Uint8List.fromList([9]), width: 40, height: 30);
      await repo.create('u1', 'j1', title: 'Park', doc: RichDoc.plain('Sunny'), at: testNow,
          photos: [photo('p1'), photo('p2')]);
      await pumpEventQueue();
      var d = (await doc('users/u1/journals/j1'))!;
      expect([for (final p in d['photos'] as List) (p as Map)['id']], ['p1', 'p2']);
      expect(((await doc('users/u1/journals/j1/photos/p1'))!['data'] as Blob).bytes, [1, 2, 3]);
      expect(await repo.photo('u1', 'j1', 'p2'), [1, 2, 3]);

      final e = JournalEntry.fromMap('j1', d);
      expect(e.photos.first.thumb, [9]);
      await repo.edit('u1', e, title: 'Park', doc: RichDoc.plain('Sunny'), at: testNow,
          addPhotos: [photo('p3')], removePhotos: {'p1'});
      await pumpEventQueue();
      d = (await doc('users/u1/journals/j1'))!;
      expect([for (final p in d['photos'] as List) (p as Map)['id']], ['p2', 'p3']);
      expect(await doc('users/u1/journals/j1/photos/p1'), isNull);

      await repo.delete('u1', JournalEntry.fromMap('j1', d));
      await pumpEventQueue();
      expect(await doc('users/u1/journals/j1/photos/p2'), isNull);
      expect(await doc('users/u1/journals/j1/photos/p3'), isNull);
    });

    test('a bookmark is not an edit', () async {
      await repo.create('u1', 'j1', title: '', doc: RichDoc.plain('x'), at: testNow);
      await pumpEventQueue();
      await repo.setBookmarked('u1', 'j1', true);
      await pumpEventQueue();
      final d = (await doc('users/u1/journals/j1'))!;
      expect(d['bookmarked'], isTrue);
      expect(d['version'], 1);
      expect(d['editedAt'], isNull);
    });

    test('Generate prompt sends the title, text and photos, and keeps only real questions', () async {
      final r = await repo.prompts(title: 'T', text: 'Body', photos: [Uint8List.fromList([1, 2])]);
      expect(r.prompts, ['What helped?']);
      expect(analyzed.last, '/journals/prompts');
      expect(bodies.last, {
        'title': 'T',
        'text': 'Body',
        'photos': [base64Encode([1, 2])],
      });
    });

    test('the helped note asks for one local week', () async {
      final n = await repo.helpedNote(DateTime(2026, 11, 30));
      expect(n!.note, 'Walks helped.');
      expect(n.entryIds, ['j1']);
      final b = bodies.last;
      expect(DateTime.parse(b['start'] as String).toLocal(), DateTime(2026, 11, 30));
      expect(DateTime.parse(b['end'] as String).toLocal(), DateTime(2026, 12, 7));
    });

    test('a retried save is still one entry', () async {
      final id = repo.newId('u1');
      for (var i = 0; i < 3; i++) {
        await repo.create('u1', id, title: '', doc: RichDoc.plain('Offline draft'), at: testNow);
      }
      await pumpEventQueue();
      expect((await db.collection('users/u1/journals').get()).docs.map((d) => d.id), [id]);
    });

    test('an edit bumps the version and asks for fresh topics, keeping when it was written', () async {
      await repo.create('u1', 'j1', title: 'A', doc: RichDoc.plain('First'), at: testNow);
      await pumpEventQueue();
      final entry = JournalEntry.fromMap('j1', (await doc('users/u1/journals/j1'))!);
      final later = testNow.add(const Duration(hours: 2));
      await repo.edit('u1', entry, title: 'A', doc: RichDoc.plain('Second'), at: later);
      await pumpEventQueue();
      final d = (await doc('users/u1/journals/j1'))!;
      expect(d['text'], 'Second');
      expect(d['version'], 2);
      expect(d['analysisStatus'], 'pending');
      expect((d['editedAt'] as Timestamp).toDate(), later);
      expect((d['createdAt'] as Timestamp).toDate(), testNow);
      expect(analyzed, ['/journals/j1/analyze', '/journals/j1/analyze']);
    });

    test('entries arrive newest first, with their topics', () async {
      await db.doc('users/u1/journals/old').set({
        'text': 'Old',
        'createdAt': Timestamp.fromDate(testNow.subtract(const Duration(days: 3))),
      });
      await db.doc('users/u1/journals/new').set({
        'text': 'New',
        'createdAt': Timestamp.fromDate(testNow),
        'version': 2,
        'analysisStatus': 'done',
        'topics': {
          'stressors': ['Exams'],
          'events': ['Mock exam'],
          'version': 2,
        },
      });
      final list = await repo.watchEntries('u1').first;
      expect(list.map((e) => e.id), ['new', 'old']);
      expect(list.first.topicsCurrent, isTrue);
      expect(list.first.topics!.all, ['Exams', 'Mock exam']);
    });

    test('a topics request that fails is left to the backend sweep', () async {
      final failing = FirestoreJournalRepository(
        db,
        Api(
          baseUrl: 'http://api.test',
          token: () async => 'tok',
          client: MockClient((_) async => throw Exception('offline')),
        ),
      );
      await failing.create('u1', 'j1', title: '', doc: RichDoc.plain('Still saved'), at: testNow);
      await pumpEventQueue();
      expect((await doc('users/u1/journals/j1'))!['text'], 'Still saved');
    });
  });

  group('sharing', () {
    test('share, stop and share again write what the rules expect (as scripts/live.py)', () async {
      await repo.share('u1', 't1', 'j1');
      await pumpEventQueue();
      final id = JournalShare.idFor('u1', 't1', 'j1');
      expect(id, 'u1_t1_journal_j1');
      var d = (await doc('shares/$id'))!;
      expect(d.keys.toSet(), {'userId', 'therapistId', 'itemType', 'itemRef', 'sharedAt', 'revokedAt'});
      expect(
        [d['userId'], d['therapistId'], d['itemType'], d['itemRef'], d['revokedAt']],
        ['u1', 't1', 'journal', 'j1', null],
      );
      expect(d['sharedAt'], isA<Timestamp>());

      var share = (await repo.watchShares('u1').first).single;
      expect(share.active, isTrue);
      await repo.stopSharing(share);
      await pumpEventQueue();
      d = (await doc('shares/$id'))!;
      expect(d['revokedAt'], isA<Timestamp>());

      share = (await repo.watchShares('u1').first).single;
      expect(share.active, isFalse);
      await repo.share('u1', 't1', 'j1', previous: share);
      await pumpEventQueue();
      d = (await doc('shares/$id'))!;
      expect(d['revokedAt'], isNull);
      expect(d['userId'], 'u1');
    });

    test("only the client's own journal shares are listed", () async {
      await db.doc('shares/u1_t1_trends_all').set({
        'userId': 'u1',
        'therapistId': 't1',
        'itemType': 'trends',
        'itemRef': 'all',
      });
      await db.doc('shares/u2_t1_journal_j9').set({
        'userId': 'u2',
        'therapistId': 't1',
        'itemType': 'journal',
        'itemRef': 'j9',
      });
      await repo.share('u1', 't1', 'j1');
      await pumpEventQueue();
      expect((await repo.watchShares('u1').first).map((s) => s.id), ['u1_t1_journal_j1']);
    });

    test('deleting an entry stops every active share of it in the same write', () async {
      await repo.create('u1', 'j1', title: '', doc: RichDoc.plain('Shared then deleted'), at: testNow);
      await repo.share('u1', 't1', 'j1');
      await repo.share('u1', 't2', 'j1');
      await pumpEventQueue();
      final active = await repo.watchShares('u1').first;
      await repo.delete('u1', JournalEntry.fromMap('j1', (await doc('users/u1/journals/j1'))!), activeShares: active);
      await pumpEventQueue();
      expect(await doc('users/u1/journals/j1'), isNull);
      for (final s in active) {
        expect((await doc('shares/${s.id}'))!['revokedAt'], isA<Timestamp>()); // stopped, never deleted
      }
    });
  });

  test('the journal privacy notice is recorded once and read back', () async {
    final consents = FirestoreConsentsRepository(db);
    expect(await consents.watchJournalNotice('u1').first, isFalse);
    await consents.acceptJournalNotice('u1');
    await pumpEventQueue();
    final d = (await doc('users/u1/consents/journal'))!;
    expect(d['type'], 'journal');
    expect(d['granted'], isTrue);
    expect(d['noticeVersion'], FirestoreConsentsRepository.journalNoticeVersion);
    expect(await consents.watchJournalNotice('u1').first, isTrue);
  });

  test('the writing prompts notice and first use of voice are remembered', () async {
    final consents = FirestoreConsentsRepository(db);
    expect(await consents.watchPromptsNotice('u1').first, isFalse);
    await consents.acceptPromptsNotice('u1');
    await pumpEventQueue();
    expect((await doc('users/u1/consents/journalPrompts'))!['granted'], isTrue);
    expect(await consents.watchPromptsNotice('u1').first, isTrue);
    expect(await consents.watchUsedVoice('u1').first, isFalse);
    await consents.markUsedVoice('u1');
    await pumpEventQueue();
    expect(await consents.watchUsedVoice('u1').first, isTrue);
  });

  group('lock', () {
    test('PBKDF2-HMAC-SHA256 matches the RFC 7914 test vector', () {
      final out = pbkdf2(utf8.encode('passwd'), utf8.encode('salt'), 1, length: 64);
      expect(
        out.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc'
        '49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783',
      );
    });

    test('the PIN is stored only as a salted hash and checked on the phone', () async {
      final lock = FirestoreJournalLockRepository(db, _NoAuth());
      await lock.setPin('u1', '2468');
      await pumpEventQueue();
      final d = (await doc('users/u1/private/journalLock'))!;
      expect(d.values.whereType<String>().any((v) => v.contains('2468')), isFalse);
      expect(d['digits'], 4);
      final l = (await lock.watch('u1').first)!;
      expect(l.on, isTrue);
      expect(await lock.check(l, '2468'), isTrue);
      expect(await lock.check(l, '1357'), isFalse);
      await lock.turnOff('u1');
      await pumpEventQueue();
      expect(await lock.watch('u1').first, isNull);
    });

    test('a lock removed by the emailed link reads as reset', () {
      final l = JournalLock.fromMap({'resetAt': Timestamp.fromDate(testNow)})!;
      expect(l.on, isFalse);
      expect(l.wasReset, isTrue);
    });
  });

  group('models', () {
    JournalEntry entry({String title = '', String text = 'x', int version = 1, Map<String, dynamic>? topics}) =>
        JournalEntry.fromMap('j', {
          'title': title,
          'text': text,
          'createdAt': Timestamp.fromDate(testNow),
          'version': version,
          'topics': ?topics,
        });

    test('the title falls back to the first words, as the portal shows it', () {
      expect(entry(title: 'Sunday walk').displayTitle, 'Sunday walk');
      expect(entry(text: 'Went out with Hira for the first time').displayTitle, 'Went out with Hira for the…');
      expect(entry(text: 'Short one').displayTitle, 'Short one');
      expect(entry(text: '  ').displayTitle, 'Untitled entry');
    });

    test('topics made from an earlier version are marked as such (FR7.6)', () {
      final t = {
        'stressors': ['Exams'],
        'events': <String>[],
        'version': 1,
      };
      expect(entry(topics: t).topicsCurrent, isTrue);
      expect(entry(version: 2, topics: t).topicsCurrent, isFalse);
      expect(entry(version: 2, topics: t).topicsOutdated, isTrue);
      expect(entry().topicsOutdated, isFalse);
    });

    test('search looks at the title and the text', () {
      final e = entry(title: 'After the mock exam', text: 'Slept badly');
      expect(e.matches('MOCK'), isTrue);
      expect(e.matches('slept'), isTrue);
      expect(e.matches('walk'), isFalse);
      expect(e.matches(' '), isTrue);
    });
  });
}

/// Firebase Auth is only used to email the PIN reset link, which isn't tested here.
class _NoAuth implements FirebaseAuth {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
