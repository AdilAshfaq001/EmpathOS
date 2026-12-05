import 'dart:typed_data';

import 'package:empathos_app/data/journal_repo.dart';
import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/features/journal/export_pdf.dart';
import 'package:empathos_app/features/journal/journal_insights_screen.dart';
import 'package:empathos_app/features/journal/journal_search_screen.dart';
import 'package:empathos_app/features/journal/rich/rich_controller.dart';
import 'package:empathos_app/features/journal/rich/rich_doc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/fakes.dart';

JournalEntry entry(
  String id, {
  String title = '',
  String text = 'Some text',
  DateTime? at,
  int version = 1,
  String status = '',
  JournalTopics? topics,
  bool pending = false,
  bool bookmarked = false,
  List<JournalPhotoRef> photos = const [],
}) => JournalEntry(
  id: id,
  title: title,
  text: text,
  createdAt: at ?? testNow.subtract(const Duration(hours: 1)),
  version: version,
  analysisStatus: status,
  topics: topics,
  pendingUpload: pending,
  bookmarked: bookmarked,
  photos: photos,
);

JournalShare shared(String jid, {String tid = 't1', bool active = true}) => JournalShare(
  id: JournalShare.idFor('u1', tid, jid),
  therapistId: tid,
  itemType: 'journal',
  itemRef: jid,
  sharedAt: testNow.subtract(const Duration(days: 1)),
  revokedAt: active ? null : testNow,
);

/// Ayesha accepted the client (a confirmed appointment), so entries can be shared with her.
final _accepted = [appt('a1', start: testNow.add(const Duration(days: 1)))];

const _photo = JournalPhotoRef(id: 'p1', width: 4, height: 3);

/// A real (tiny) photo, so it can be decoded and compressed like a picked one.
final tinyJpeg = Uint8List.fromList(img.encodeJpg(img.Image(width: 8, height: 6)));

TextEditingController _textOf(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(Key(key))).controller!;

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(Key(key)), text);
  await tester.pump();
}

/// Lets a screen with a running animation (the listening pulse) catch up.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The "waiting to upload" mark on an entry card.
final _uploading = find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Waiting to upload');

/// A widget announced to screen readers as [label].
Finder _said(String label) => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);

Future<void> _tapPin(WidgetTester tester, String pin) async {
  for (final d in pin.split('')) {
    await tester.tap(find.bySemanticsLabel(d).last);
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  group('privacy notice', () {
    testWidgets('comes before the journal, names Gemini, and is shown once', (tester) async {
      final app = TestApp(journalNotice: false);
      await app.open(tester, '/journal');
      expect(find.text('Before you start your journal'), findsOneWidget);
      expect(find.textContaining('Gemini'), findsWidgets);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(app.consents.journalNotice.value, isTrue);
      expect(find.byKey(const Key('create-entry')), findsOneWidget);
    });

    testWidgets('a link to a new entry also shows it first', (tester) async {
      await TestApp(journalNotice: false).open(tester, '/journal/new');
      expect(find.text('Before you start your journal'), findsOneWidget);
    });
  });

  group('Home screen', () {
    testWidgets('Home opens the journal', (tester) async {
      await TestApp(journal: [entry('j1')]).open(tester, '/');
      await tester.tap(find.text('Journal'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('create-entry')), findsOneWidget);
    });

    testWidgets('empty journal', (tester) async {
      await TestApp().open(tester, '/journal');
      expect(find.textContaining('Your journal is private'), findsOneWidget);
    });

    testWidgets('newest first, by week then month, with bookmark, sharing and upload state', (tester) async {
      await TestApp(
        appointments: _accepted,
        journal: [
          entry('j1', title: 'After the mock exam', text: 'It went better than I thought.', pending: true),
          entry(
            'j2',
            text: 'Went out with Hira for the first time in a while.',
            at: DateTime(2026, 11, 26, 21),
            bookmarked: true,
          ),
          entry('j3', title: 'October', at: DateTime(2026, 10, 2, 9)),
        ],
        shares: [shared('j2')],
      ).open(tester, '/journal');
      expect(find.text('THIS WEEK'), findsOneWidget);
      expect(find.text('NOVEMBER'), findsOneWidget);
      expect(find.text('OCTOBER'), findsOneWidget);
      expect(find.text('After the mock exam'), findsOneWidget);
      expect(find.text('Shared with therapist'), findsOneWidget);
      expect(_uploading, findsOneWidget);
      expect(
        tester.getTopLeft(find.text('After the mock exam')).dy,
        lessThan(tester.getTopLeft(find.textContaining('Went out with Hira')).dy),
      );
    });

    testWidgets('tap opens the entry to read; the pencil edits it', (tester) async {
      final app = TestApp(
        journal: [entry('j1', title: 'Sunday walk', text: 'Out with Hira.')],
      );
      await app.open(tester, '/journal');
      await tester.tap(find.text('Sunday walk'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/journal/j1');
      expect(find.text('Out with Hira.'), findsOneWidget);
      expect(find.text('Only you can read this entry'), findsOneWidget);
      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/journal/j1/edit');
      expect(_textOf(tester, 'entry-text').text, 'Out with Hira.');
    });

    testWidgets('long press: bookmark, share and delete', (tester) async {
      final app = TestApp(
        appointments: _accepted,
        journal: [entry('j1', title: 'Sunday walk')],
      );
      await app.open(tester, '/journal');
      Future<void> menu(String item) async {
        await tester.longPress(find.text('Sunday walk'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(item));
        await tester.pumpAndSettle();
      }

      await menu('Add Bookmark');
      expect(app.journalRepo.entry('j1')!.bookmarked, isTrue);
      await menu('Share with Therapist');
      expect(app.journalRepo.calls, contains('share j1 t1'));
      expect(find.text('Shared with therapist'), findsOneWidget);
      await menu('Unshare with Therapist');
      expect(app.journalRepo.calls, contains('stop j1 t1'));
      await menu('Delete');
      expect(find.text('Delete this entry?'), findsOneWidget);
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(app.journalRepo.entries.value, isEmpty);
      expect(find.text('Entry deleted'), findsOneWidget);
    });

    testWidgets('with no therapist, sharing says how to get one', (tester) async {
      final app = TestApp(journal: [entry('j1', title: 'Sunday walk')]);
      await app.open(tester, '/journal');
      await tester.longPress(find.text('Sunday walk'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share with Therapist'));
      await tester.pumpAndSettle();
      expect(find.text('Connect with a therapist to share entries'), findsOneWidget);
      expect(app.journalRepo.calls, isEmpty);
    });
  });

  group('search', () {
    final list = [
      entry('a', title: 'Mock exam', text: 'Slept badly', bookmarked: true),
      entry('b', title: 'Park', text: 'A walk', photos: const [_photo]),
      entry('c', title: 'Exam results', text: 'Better', photos: const [_photo]),
    ];

    test('words and every filter that is on must match', () {
      Set<JournalFilter> f(List<JournalFilter> x) => x.toSet();
      bool m(JournalEntry e, String w, List<JournalFilter> x, {bool shared = false}) =>
          matchesSearch(e, w, f(x), shared: shared);
      expect(m(list[0], 'exam', []), isTrue);
      expect(m(list[0], 'exam', [JournalFilter.photos]), isFalse);
      expect(m(list[2], 'exam', [JournalFilter.photos]), isTrue);
      expect(m(list[2], '', [JournalFilter.photos, JournalFilter.bookmarked]), isFalse);
      expect(m(list[1], '', [JournalFilter.shared]), isFalse);
      expect(m(list[1], '', [JournalFilter.shared], shared: true), isTrue);
    });

    testWidgets('filters combine with the words', (tester) async {
      await TestApp(journal: list).open(tester, '/journal/search');
      await _type(tester, 'search-words', 'exam');
      expect(find.text('2 entries match “exam”'), findsOneWidget);
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(find.text('Exam results'), findsOneWidget);
      expect(find.text('Mock exam'), findsNothing);
      expect(find.textContaining('1 entry matches'), findsOneWidget);
    });
  });

  group('Select mode', () {
    Future<TestApp> selecting(
      WidgetTester tester, {
      List<JournalShare> shares = const [],
      bool therapist = true,
    }) async {
      final app = TestApp(
        appointments: therapist ? _accepted : const [],
        journal: [
          entry('a', title: 'First'),
          entry('b', title: 'Second'),
          entry('c', title: 'Third'),
        ],
        shares: shares,
      );
      await app.open(tester, '/journal');
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select Entries'));
      await tester.pumpAndSettle();
      return app;
    }

    Future<void> pick(WidgetTester tester, List<String> titles) async {
      for (final t in titles) {
        await tester.tap(find.text(t));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    testWidgets('none shared: Share shares them all', (tester) async {
      final app = await selecting(tester);
      await pick(tester, ['First', 'Second']);
      await tester.tap(find.byKey(const Key('select-share')));
      await tester.pumpAndSettle();
      expect(find.text('Share 2 entries with Dr. Ayesha?'), findsOneWidget);
      await tester.tap(find.text('Share 2 entries'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['share a t1', 'share b t1']);
      expect(find.text('2 entries shared with Dr. Ayesha'), findsOneWidget);
      expect(find.byKey(const Key('select-share')), findsNothing); // Select mode ends
    });

    testWidgets('all shared: the button unshares', (tester) async {
      final app = await selecting(tester, shares: [shared('a'), shared('b')]);
      await pick(tester, ['First', 'Second']);
      expect(find.text('Unshare with Therapist'), findsOneWidget);
      await tester.tap(find.byKey(const Key('select-share')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unshare 2 entries'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['stop a t1', 'stop b t1']);
    });

    testWidgets('mixed: lists which will be shared, or unshare all instead', (tester) async {
      final app = await selecting(tester, shares: [shared('a')]);
      await pick(tester, ['First', 'Second', 'Third']);
      await tester.tap(find.byKey(const Key('select-share')));
      await tester.pumpAndSettle();
      expect(find.text('Already shared'), findsOneWidget);
      expect(find.text('Will be shared'), findsNWidgets(2));
      expect(find.text('Unshare all 3 instead'), findsOneWidget);
      await tester.tap(find.text('Share 2 entries'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['share b t1', 'share c t1']);
    });

    testWidgets('cancelling the sheet stays in Select mode', (tester) async {
      await selecting(tester);
      await pick(tester, ['First']);
      await tester.tap(find.byKey(const Key('select-share')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(400, 40));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('select-share')), findsOneWidget);
    });

    testWidgets('no therapist: Share is greyed with a hint', (tester) async {
      await selecting(tester, therapist: false);
      await pick(tester, ['First']);
      expect(find.text('Connect with a therapist to share entries'), findsOneWidget);
    });

    testWidgets('delete asks once for all of them', (tester) async {
      final app = await selecting(tester);
      await pick(tester, ['First', 'Third']);
      await tester.tap(find.byKey(const Key('select-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete 2 entries?'), findsOneWidget);
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(app.journalRepo.entries.value.map((e) => e.id), ['b']);
      expect(find.text('2 entries deleted'), findsOneWidget);
    });
  });

  group('Create Entry', () {
    testWidgets('a new entry is saved in 3 taps or fewer from the journal (USE-3)', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal');
      await tester.tap(find.byKey(const Key('create-entry'))); // 1
      await tester.pumpAndSettle();
      await _type(tester, 'entry-title', 'Sunday walk');
      await _type(tester, 'entry-text', 'Out with Hira.');
      await tester.tap(find.byKey(const Key('save-entry'))); // 2
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['create new1']);
      final e = app.journalRepo.entry('new1')!;
      expect([e.title, e.text, e.source, e.body], ['Sunday walk', 'Out with Hira.', 'text', null]);
      expect(app.location(tester), '/journal');
    });

    testWidgets('written offline: saved on the phone, then uploaded once (FR7.8)', (tester) async {
      final app = TestApp();
      app.journalRepo.offline = true;
      await app.open(tester, '/journal/new');
      await _type(tester, 'entry-text', 'No signal on the bus.');
      await tester.tap(find.byKey(const Key('save-entry')));
      await tester.pumpAndSettle();
      expect(_uploading, findsOneWidget);
      app.journalRepo.reconnect();
      await tester.pumpAndSettle();
      expect(_uploading, findsNothing);
      expect(app.journalRepo.calls, ['create new1']);
    });

    testWidgets('Aa formats the text: bold, a colour and a bulleted list are saved', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal/new');
      await tester.tap(find.byKey(const Key('format-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('B'));
      await tester.pumpAndSettle();
      final c = _textOf(tester, 'entry-text') as RichTextController;
      c.value = const TextEditingValue(text: 'Calm', selection: TextSelection.collapsed(offset: 4));
      await tester.pump();
      await tester.tap(find.text('Bullets'));
      await tester.pumpAndSettle();
      expect(c.text, '• Calm');
      await tester.tap(find.byKey(const Key('save-entry')));
      await tester.pumpAndSettle();
      final e = app.journalRepo.entry('new1')!;
      expect(e.text, '• Calm');
      expect(e.body!.blocks.single.kind, BlockKind.bullet);
      expect(e.body!.blocks.single.runs.single.style.bold, isTrue);
    });

    testWidgets('editing: an unchanged entry is not saved again; a change is', (tester) async {
      final app = TestApp(
        journal: [entry('j1', title: 'Walk', text: 'First')],
      );
      await app.open(tester, '/journal/j1/edit');
      await tester.tap(find.byKey(const Key('save-entry')));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, isEmpty);
      expect(app.location(tester), '/journal/j1');
      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();
      await _type(tester, 'entry-text', 'Second');
      await tester.tap(find.byKey(const Key('save-entry')));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['edit j1']);
      expect(app.journalRepo.entry('j1')!.text, 'Second');
    });

    testWidgets('leaving with unsaved writing asks first', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal');
      await tester.tap(find.byKey(const Key('create-entry')));
      await tester.pumpAndSettle();
      await _type(tester, 'entry-text', 'Half a thought');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep writing'));
      await tester.pumpAndSettle();
      expect(_textOf(tester, 'entry-text').text, 'Half a thought');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/journal');
      expect(app.journalRepo.calls, isEmpty);
    });

    testWidgets('Share to Therapist on the entry shares it when saved', (tester) async {
      final app = TestApp(appointments: _accepted);
      await app.open(tester, '/journal/new');
      await _type(tester, 'entry-text', 'For my session.');
      await tester.tap(find.byKey(const Key('share-switch')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('save-entry')));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['create new1', 'share new1 t1']);
    });

    testWidgets('no therapist yet: the toggle explains', (tester) async {
      await TestApp().open(tester, '/journal/new');
      expect(find.textContaining('Once a therapist accepts your booking'), findsOneWidget);
    });

    testWidgets('pictures: picked from the gallery, at most 5', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal/new');
      app.photoPicker.gallery.addAll(List.generate(7, (_) => tinyJpeg));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('add-pictures')));
        for (var i = 0; i < 50 && find.bySemanticsLabel(RegExp('^Photo 5')).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(app.photoPicker.calls, ['gallery 5']);
      await tester.tap(find.byKey(const Key('save-entry')));
      await tester.pumpAndSettle();
      expect(app.journalRepo.entry('new1')!.photos, hasLength(5));
    });
  });

  group('Generate prompt', () {
    testWidgets('asks once first; Not now sends nothing', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal/new');
      await _type(tester, 'entry-text', 'Went for a walk.');
      await tester.tap(find.byKey(const Key('generate-prompt')));
      await tester.pumpAndSettle();
      expect(find.text('Before your first prompt'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.promptRequests, isEmpty);
      expect(app.consents.promptsNotice.value, isFalse);
    });

    testWidgets('Accept, then a question goes into the entry as a prompt line', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal/new');
      await _type(tester, 'entry-title', 'Park');
      await _type(tester, 'entry-text', 'Went for a walk.');
      await tester.tap(find.byKey(const Key('generate-prompt')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(app.consents.promptsNotice.value, isTrue);
      expect(app.journalRepo.promptRequests.single.title, 'Park');
      await tester.tap(find.text('What made the walk feel good?'));
      await tester.pumpAndSettle();
      final c = _textOf(tester, 'entry-text') as RichTextController;
      expect(c.text, contains('What made the walk feel good?'));
      expect(c.doc.blocks.any((b) => b.isPrompt), isTrue);
    });

    testWidgets('an empty entry asks for some writing first', (tester) async {
      final app = TestApp(promptsNotice: true);
      await app.open(tester, '/journal/new');
      await tester.tap(find.byKey(const Key('generate-prompt')));
      await tester.pumpAndSettle();
      expect(find.text('No writing prompt yet'), findsOneWidget);
      expect(find.text('To get personalized prompts, start writing or add a photo.'), findsOneWidget);
      expect(app.journalRepo.promptRequests, isEmpty);
    });

    testWidgets('nothing to go on', (tester) async {
      final app = TestApp(promptsNotice: true);
      app.journalRepo.promptAnswer = const <String>[];
      await app.open(tester, '/journal/new');
      await _type(tester, 'entry-text', 'asdf');
      await tester.tap(find.byKey(const Key('generate-prompt')));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't generate a prompt"), findsOneWidget);
      expect(find.text('Write more content or add a photo.'), findsOneWidget);
    });
  });

  group('Voice entry', () {
    testWidgets('words appear while speaking and go in at the cursor; saved as spoken', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal/new');
      await tester.tap(find.byKey(const Key('voice-entry')));
      await _frames(tester);
      expect(find.text('Start talking. Your words appear here.'), findsOneWidget);
      app.speech.say('I thought the mock exam would go worse.');
      app.speech.hear('then ammi called');
      await _frames(tester);
      final words = tester.widget<RichText>(
        find.descendant(of: find.byKey(const Key('spoken-words')), matching: find.byType(RichText)),
      );
      expect(words.text.toPlainText(), 'I thought the mock exam would go worse. then ammi called');
      await tester.tap(find.text('Add to entry'));
      await _frames(tester);
      expect(app.speech.log.last, 'stop');
      expect(_textOf(tester, 'entry-text').text, 'I thought the mock exam would go worse. Then ammi called.');
      expect(app.consents.usedVoice.value, isTrue);
      await tester.tap(find.byKey(const Key('save-entry')));
      await _frames(tester);
      expect(app.journalRepo.entry('new1')!.source, 'voice');
    });

    testWidgets('people who have spoken before get the speech models loaded as the editor opens', (tester) async {
      final app = TestApp(usedVoice: true);
      await app.open(tester, '/journal/new');
      expect(app.speech.log, ['prepare']);
    });

    testWidgets('pause and resume', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal/new');
      await tester.tap(find.byKey(const Key('voice-entry')));
      await _frames(tester);
      await tester.tap(find.text('Pause'));
      await _frames(tester);
      expect(find.text('Paused'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await _frames(tester);
      expect(find.text('Listening'), findsOneWidget);
    });

    testWidgets('microphone refused', (tester) async {
      await TestApp(microphone: false).open(tester, '/journal/new');
      await tester.tap(find.byKey(const Key('voice-entry')));
      await _frames(tester);
      expect(find.text('EmpathOS needs the microphone to hear you'), findsOneWidget);
    });

    testWidgets("a phone that can't run the speech models says so", (tester) async {
      await TestApp(speechAvailable: false).open(tester, '/journal/new');
      await tester.tap(find.byKey(const Key('voice-entry')));
      await _frames(tester);
      expect(find.text("Voice isn't available on this phone"), findsOneWidget);
    });
  });

  group('Lock Journal', () {
    testWidgets('choose a PIN twice; it is asked every time the journal opens', (tester) async {
      final app = TestApp(journal: [entry('j1', title: 'Private')]);
      await app.open(tester, '/journal');
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lock Journal'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a journal PIN'), findsOneWidget);
      await _tapPin(tester, '2468');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Type the PIN again'), findsOneWidget);
      await _tapPin(tester, '2468');
      expect(app.journalLock.pin, '2468');
      expect(find.text('Private'), findsOneWidget); // still open

      app.router(tester).go('/');
      await tester.pumpAndSettle();
      app.router(tester).go('/journal');
      await tester.pumpAndSettle();
      expect(find.text('Enter your journal PIN'), findsOneWidget);
      expect(find.text('Private'), findsNothing);
      await _tapPin(tester, '1111');
      expect(find.text("That PIN isn't right. Try again."), findsOneWidget);
      await _tapPin(tester, '2468');
      expect(find.text('Private'), findsOneWidget);
    });

    testWidgets('the lock covers Insights and links into an entry too', (tester) async {
      final app = TestApp(
        journalPin: '1234',
        journal: [entry('j1', title: 'Private')],
      );
      await app.open(tester, '/journal/insights');
      expect(find.text('Enter your journal PIN'), findsOneWidget);
      app.router(tester).go('/journal/j1');
      await tester.pumpAndSettle();
      expect(find.text('Enter your journal PIN'), findsOneWidget);
    });

    testWidgets('turn off the lock with the current PIN', (tester) async {
      final app = TestApp(journalPin: '1234');
      await app.open(tester, '/journal');
      await _tapPin(tester, '1234');
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Journal Lock'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn Off Lock'));
      await tester.pumpAndSettle();
      await _tapPin(tester, '1234');
      expect(app.journalLock.pin, isNull);
      expect(find.text('Journal lock turned off'), findsOneWidget);
    });

    testWidgets('Forgot PIN emails a link; once used, the app says the PIN was removed', (tester) async {
      final app = TestApp(journalPin: '1234');
      await app.open(tester, '/journal');
      await tester.tap(find.text('Forgot PIN?'));
      await tester.pumpAndSettle();
      expect(find.textContaining('s•••@example.com'), findsOneWidget);
      await tester.tap(find.text('Send link'));
      await tester.pumpAndSettle();
      expect(app.journalLock.resets, ['u1']);

      app.journalLock.resetByEmail();
      await tester.pumpAndSettle();
      expect(find.textContaining('Your journal PIN was removed'), findsOneWidget);
      expect(app.journalLock.lock.value, isNull); // the note is shown once
    });
  });

  group('Export', () {
    test('one PDF per entry, named by title; untitled by date and time; duplicates get the date', () {
      final names = exportFileNames([
        entry('a', title: 'Sunday walk', at: DateTime(2026, 12, 1, 9, 5)),
        entry('b', title: 'Sunday walk', at: DateTime(2026, 12, 2, 18, 30)),
        entry('c', at: DateTime(2026, 12, 3, 7, 0)),
        entry('d', title: 'What/why?', at: DateTime(2026, 12, 3, 8, 0)),
      ]);
      expect(names, [
        'Sunday walk 2026-12-01 09-05.pdf',
        'Sunday walk 2026-12-02 18-30.pdf',
        '2026-12-03 07-00.pdf',
        'What why.pdf',
      ]);
      expect(exportFolderName(testNow), 'EmpathOS Journal 2026-12-03');
    });

    testWidgets('Save folder to phone asks where; closing the picker saves nothing', (tester) async {
      final app = TestApp(
        journal: [
          entry('a', title: 'Sunday walk'),
          entry('b', title: 'Exam day'),
        ],
      );
      await app.open(tester, '/journal');
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();

      // Making the PDFs loads fonts from the assets: real I/O, so let it run.
      Future<void> save() async {
        await tester.tap(find.text('Save folder to phone'));
        await tester.pump();
        await tester.runAsync(() async {
          for (var i = 0; i < 100 && find.text('Making PDFs…').evaluate().isNotEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            await tester.pump();
          }
        });
        await tester.pumpAndSettle();
      }

      app.files.picks = false; // the person closes the folder picker
      await save();
      expect(app.files.saved, isEmpty);
      expect(find.text('Save folder to phone'), findsOneWidget); // still on the sheet, ready again

      app.files.picks = true;
      await save();
      expect(app.files.saved['EmpathOS Journal 2026-12-03']!.map((f) => f.name), ['Sunday walk.pdf', 'Exam day.pdf']);
      expect(find.text('Saved to Download/EmpathOS Journal 2026-12-03'), findsOneWidget);
    });
  });

  group('Insights', () {
    test('streaks count consecutive days; the current one survives until a day is missed', () {
      final d = [DateTime(2026, 11, 20), DateTime(2026, 11, 21), DateTime(2026, 11, 22), DateTime(2026, 12, 2)];
      expect(Streaks.of(d, testNow).current, 1); // yesterday counts, today not written yet
      expect(Streaks.of(d, testNow).longest, 3);
      expect(Streaks.of([...d, DateTime(2026, 12, 3, 9)], testNow).current, 2);
      expect(Streaks.of(d, DateTime(2026, 12, 5)).current, 0);
    });

    testWidgets('tiles, this week, what helped and earlier weeks', (tester) async {
      const exams = JournalTopics(stressors: ['Exams', 'Sleep'], version: 1);
      final app = TestApp(
        journal: [
          entry('a', text: 'one two three', at: DateTime(2026, 12, 3, 9), status: 'done', topics: exams), // Thursday
          entry(
            'b',
            text: 'four five',
            at: DateTime(2026, 12, 2, 21),
            status: 'done',
            topics: const JournalTopics(stressors: ['exams']),
          ), // Wednesday
          entry('c', text: 'six', at: DateTime(2026, 11, 24, 21)),
        ],
      );
      app.journalRepo.helped = const HelpedNote('Walks with Hira seemed to help.', ['a']);
      await app.open(tester, '/journal/insights');
      expect(_said('Entries this year: 3'), findsOneWidget);
      expect(_said('Current streak: 2 days'), findsOneWidget);
      expect(_said('Words written: 6'), findsOneWidget);
      expect(_said('Written on 2 of 7 days'), findsOneWidget);
      expect(find.text('Exams'), findsOneWidget); // counted once across entries, first spelling kept
      expect(find.textContaining('Walks with Hira seemed to help.', findRichText: true), findsOneWidget);
      expect(find.text('Only you see these unless you choose to share.'), findsOneWidget);
      expect(find.text('Last week'), findsOneWidget);
      await tester.tap(find.text('See entries'));
      await tester.pumpAndSettle();
      expect(find.text('Entries behind this note'), findsOneWidget);
    });
  });
}
