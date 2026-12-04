import 'dart:async';

import 'package:empathos_app/data/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
}) => JournalEntry(
  id: id,
  title: title,
  text: text,
  createdAt: at ?? testNow.subtract(const Duration(hours: 1)),
  version: version,
  analysisStatus: status,
  topics: topics,
  pendingUpload: pending,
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

void main() {
  group('Journal privacy notice (FR2.9)', () {
    testWidgets('comes before the first entry, names Gemini, and is shown once', (tester) async {
      final app = TestApp(journalNotice: false);
      await app.open(tester, '/journal');
      expect(find.text('Before you start your journal'), findsOneWidget);
      expect(find.textContaining('Gemini'), findsOneWidget);
      expect(find.text('Write'), findsNothing);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(app.consents.journalNotice.value, isTrue);
      expect(find.text('Write'), findsOneWidget);
    });

    testWidgets('a link to a new entry also shows it first', (tester) async {
      await TestApp(journalNotice: false).open(tester, '/journal/new');
      expect(find.text('Before you start your journal'), findsOneWidget);
    });
  });

  group('Journal list (A10)', () {
    testWidgets('Home opens the journal', (tester) async {
      await TestApp(journal: [entry('j1')]).open(tester, '/');
      expect(find.text('1 entry this week'), findsOneWidget);
      await tester.tap(find.text('Journal'));
      await tester.pumpAndSettle();
      expect(find.text('Write'), findsOneWidget);
    });

    testWidgets('empty journal', (tester) async {
      await TestApp().open(tester, '/journal');
      expect(find.textContaining('Your journal is private'), findsOneWidget);
    });

    testWidgets('entries by week and month, with sharing and upload state', (tester) async {
      await TestApp(
        appointments: _accepted,
        journal: [
          entry('j1', title: 'After the mock exam', text: 'It went better than I thought.', pending: true),
          entry('j2', text: 'Went out with Hira for the first time in a while.', at: DateTime(2026, 11, 26, 21)),
        ],
        shares: [shared('j2')],
      ).open(tester, '/journal');
      expect(find.text('THIS WEEK'), findsOneWidget);
      expect(find.text('NOVEMBER 2026'), findsOneWidget);
      expect(find.text('After the mock exam'), findsOneWidget);
      expect(find.text('It went better than I thought.'), findsOneWidget);
      expect(find.text('Went out with Hira for the…'), findsOneWidget); // no title: the first words
      expect(find.text('Waiting to upload'), findsOneWidget);
      expect(find.text('Shared with Dr. Ayesha Khan'), findsOneWidget);
    });

    testWidgets('search filters on the phone', (tester) async {
      await TestApp(
        journal: [
          entry('j1', title: 'Sunday walk'),
          entry('j2', title: 'Exam week'),
        ],
      ).open(tester, '/journal');
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'walk');
      await tester.pumpAndSettle();
      expect(find.text('Sunday walk'), findsOneWidget);
      expect(find.text('Exam week'), findsNothing);
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No entries match "zzz".'), findsOneWidget);
    });

  });

  group('Speaking an entry (FR7.2–7.4)', () {
    testWidgets('the notice about speaking comes first, once; Write instead is offered', (tester) async {
      final app = TestApp(voiceNotice: false);
      await app.open(tester, '/journal');
      await tester.tap(find.text('Speak'));
      await tester.pumpAndSettle();
      expect(find.text('Before you speak'), findsOneWidget);
      expect(find.textContaining('never leaves your phone'), findsOneWidget);
      expect(app.speech.log, isNot(contains('start'))); // nothing listens before the notice is read
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(app.consents.voiceNotice.value, isTrue);
      expect(find.text('Listening'), findsOneWidget);
      expect(app.speech.log, contains('start'));
    });

    testWidgets('words appear while speaking; the editor opens to check them; saved as spoken only on Done', (
      tester,
    ) async {
      final app = TestApp(appointments: _accepted);
      await app.open(tester, '/journal/speak');
      expect(find.text('Start talking. Your words appear here.'), findsOneWidget);
      app.speech.say('I thought the mock exam would go worse.');
      app.speech.hear('then amy called');
      await tester.pumpAndSettle();
      final words = tester.widget<RichText>(
        find.descendant(of: find.byKey(const Key('spoken-words')), matching: find.byType(RichText)),
      );
      expect(words.text.toPlainText(), 'I thought the mock exam would go worse. then amy called');

      await tester.tap(find.text('Done speaking'));
      await tester.pumpAndSettle();
      expect(app.speech.log.last, 'stop'); // the microphone is released
      expect(app.location(tester), '/journal/new');
      expect(find.textContaining('Check what we heard'), findsOneWidget);
      expect(app.journalRepo.calls, isEmpty); // nothing saved yet (FR7.4)
      final text = find.byKey(const Key('entry-text'));
      expect(
        tester.widget<TextField>(text).controller!.text,
        'I thought the mock exam would go worse. Then amy called.',
      );

      // The client fixes the misheard name and shares it, then saves.
      await tester.enterText(text, 'I thought the mock exam would go worse. Then Ammi called.');
      await tester.pump();
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['create new1', 'share new1 t1']);
      final saved = app.journalRepo.entry('new1')!;
      expect(saved.source, 'voice');
      expect(saved.text, 'I thought the mock exam would go worse. Then Ammi called.');
      expect(
        find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Spoken entry'),
        findsOneWidget,
      ); // marked on its card
    });

    testWidgets('people who speak entries get the speech models loaded when the journal opens', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal');
      expect(app.speech.log, ['prepare']);
    });

    testWidgets('it listens at once while the models load; the words come once they are ready', (tester) async {
      final app = TestApp(voiceNotice: false);
      app.speech.loading = Completer<void>();
      await app.open(tester, '/journal/speak');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Listening'), findsOneWidget);
      expect(find.textContaining('Getting voice ready'), findsOneWidget);
      app.speech.loading!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Start talking. Your words appear here.'), findsOneWidget);
    });

    testWidgets('pause and resume', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal/speak');
      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      expect(find.text('Paused'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(find.text('Listening'), findsOneWidget);
      expect(app.speech.log.where((l) => l != 'prepare'), ['start', 'pause', 'resume']);
    });

    testWidgets('nothing heard: try again', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal/speak');
      await tester.tap(find.text('Done speaking'));
      await tester.pumpAndSettle();
      expect(find.text("We didn't catch anything"), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Listening'), findsOneWidget);
    });

    testWidgets('microphone refused: open settings, or write instead', (tester) async {
      final app = TestApp(microphone: false);
      await app.open(tester, '/journal/speak');
      expect(find.text('EmpathOS needs the microphone to hear you'), findsOneWidget);
      expect(app.speech.log, isNot(contains('start')));
      await tester.tap(find.text('Open settings'));
      expect(app.media.settingsOpened, 1);
      await tester.tap(find.text('Write instead'));
      await tester.pumpAndSettle();
      expect(find.text('New entry'), findsOneWidget);
    });

    testWidgets("a device that can't run the speech models offers writing instead", (tester) async {
      await TestApp(speechAvailable: false).open(tester, '/journal/speak');
      expect(find.text("Voice isn't available on this device"), findsOneWidget);
      expect(find.text('Write instead'), findsOneWidget);
    });

    testWidgets('leaving with words asks first; the editor asks too before dropping them', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal');
      await tester.tap(find.text('Speak'));
      await tester.pumpAndSettle();
      app.speech.say('Half a thought.');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Discard what you said?'), findsOneWidget);
      await tester.tap(find.text('Keep going'));
      await tester.pumpAndSettle();
      expect(find.text('Listening'), findsOneWidget);

      await tester.tap(find.text('Done speaking'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text("What you said hasn't been saved."), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/journal');
      expect(app.journalRepo.calls, isEmpty);
    });
  });

  group('Entry editor (M7)', () {
    testWidgets('an entry is saved in 3 taps or fewer from the Journal screen (USE-3)', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal');
      var taps = 0;
      Future<void> tap(Finder f) async {
        taps++;
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Write'));
      // The text field has focus already: typing needs no tap.
      expect(tester.testTextInput.hasAnyClients, isTrue);
      tester.testTextInput.enterText('Tomorrow I want to sleep before midnight.');
      await tester.pumpAndSettle();
      await tap(find.text('Done'));
      expect(taps, lessThanOrEqualTo(3));
      expect(app.journalRepo.calls, ['create new1']);
      expect(app.location(tester), '/journal');
      expect(find.text('Tomorrow I want to sleep before…'), findsOneWidget);
    });

    testWidgets('written offline: saved on the phone, then uploaded once (FR7.8)', (tester) async {
      final app = TestApp();
      app.journalRepo.offline = true;
      await app.open(tester, '/journal');
      for (final text in ['One', 'Two', 'Three']) {
        await tester.tap(find.text('Write'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('entry-text')), 'Offline entry $text');
        await tester.pump();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Waiting to upload'), findsNWidgets(3));
      app.journalRepo.reconnect();
      await tester.pumpAndSettle();
      expect(find.text('Waiting to upload'), findsNothing);
      expect(app.journalRepo.entries.value.map((e) => e.text).toSet(), {
        'Offline entry One',
        'Offline entry Two',
        'Offline entry Three',
      });
      expect(app.journalRepo.entries.value, hasLength(3));
    });

    testWidgets('Done needs some text', (tester) async {
      await TestApp().open(tester, '/journal/new');
      await tester.enterText(find.byKey(const Key('entry-title')), 'Only a title');
      await tester.pump();
      expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Done')).onPressed, isNull);
    });

    testWidgets('editing: an unchanged entry is not saved again; a change is', (tester) async {
      final app = TestApp(
        journal: [entry('j1', title: 'Sunday walk', text: 'With Hira.')],
      );
      await app.open(tester, '/journal/j1');
      expect(find.textContaining('Saved'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, isEmpty);
      app.router(tester).go('/journal/j1');
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('entry-text')), 'With Hira, by the canal.');
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['edit j1']);
      final e = app.journalRepo.entry('j1')!;
      expect(e.version, 2);
      expect(e.text, 'With Hira, by the canal.');
    });

    testWidgets('leaving with unsaved writing asks first', (tester) async {
      final app = TestApp();
      await app.open(tester, '/journal');
      await tester.tap(find.text('Write'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('entry-text')), 'Half a thought');
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep writing'));
      await tester.pumpAndSettle();
      expect(find.text('Half a thought'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/journal');
      expect(app.journalRepo.calls, isEmpty);
    });

    testWidgets('delete removes the entry and stops its sharing (FR7.7)', (tester) async {
      final app = TestApp(
        appointments: _accepted,
        journal: [entry('j1', title: 'Shared one')],
        shares: [shared('j1')],
      );
      await app.open(tester, '/journal/j1');
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete entry'));
      await tester.pumpAndSettle();
      expect(find.textContaining('from anyone you shared it with'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['stop j1 t1', 'delete j1']);
      expect(app.location(tester), '/journal');
      expect(find.text('Shared one'), findsNothing);
      expect(find.text('Entry deleted'), findsOneWidget);
    });

    testWidgets('share with a therapist who accepted you, from the editor', (tester) async {
      final app = TestApp(appointments: _accepted);
      await app.open(tester, '/journal/new');
      expect(find.text('Share with Dr. Ayesha Khan'), findsOneWidget);
      expect(find.text('Only you can read this entry'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('entry-text')), 'For my session on Friday.');
      await tester.pump();
      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(find.text('Dr. Ayesha Khan will be able to read this entry'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['create new1', 'share new1 t1']);
      expect(find.text('Shared with Dr. Ayesha Khan'), findsOneWidget);
    });

    testWidgets('therapists who only have a pending request are not offered', (tester) async {
      await TestApp(
        appointments: [appt('a1', start: testNow.add(const Duration(days: 1)), status: ApptStatus.pending)],
      ).open(tester, '/journal/new');
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('Once a therapist accepts your booking'), findsOneWidget);
    });

    testWidgets('topics: found, being found, and from an earlier version (FR7.6)', (tester) async {
      const t = JournalTopics(stressors: ['Exams', 'Sleep'], events: ['Mock exam'], version: 1);
      final app = TestApp(
        journal: [
          entry('done', status: 'done', topics: t),
          entry('wait', status: 'pending'),
          entry('old', status: 'pending', version: 2, topics: t),
          entry('none'),
        ],
      );
      await app.open(tester, '/journal/done');
      expect(find.text('TOPICS IN THIS ENTRY'), findsOneWidget);
      for (final x in ['Exams', 'Sleep', 'Mock exam']) {
        expect(find.text(x), findsOneWidget);
      }
      expect(find.textContaining('earlier version'), findsNothing);

      app.router(tester).go('/journal/wait');
      await tester.pumpAndSettle();
      expect(find.text('Finding topics…'), findsOneWidget);

      app.router(tester).go('/journal/old');
      await tester.pumpAndSettle();
      expect(find.text('Exams'), findsOneWidget);
      expect(find.text('Based on an earlier version. Updating…'), findsOneWidget);

      app.router(tester).go('/journal/none');
      await tester.pumpAndSettle();
      expect(find.text('TOPICS IN THIS ENTRY'), findsNothing);
    });

    testWidgets('a deleted entry opened from an old link', (tester) async {
      await TestApp().open(tester, '/journal/gone');
      expect(find.text('This entry was deleted.'), findsOneWidget);
    });
  });

  group('Sharing (A16, section 3.13)', () {
    testWidgets('shows what is shared since when, and saves choices', (tester) async {
      final app = TestApp(
        appointments: _accepted,
        journal: [
          entry('j1', title: 'After the mock exam'),
          entry('j2', title: 'Sunday walk'),
        ],
        shares: [shared('j1'), shared('j2', active: false)],
      );
      await app.open(tester, '/journal/sharing');
      expect(find.text('You choose what Dr. Ayesha Khan sees'), findsOneWidget);
      expect(find.textContaining('Shared since Wed 2 Dec'), findsOneWidget);
      final boxes = find.byType(CheckboxListTile);
      expect(tester.widget<CheckboxListTile>(boxes.at(0)).value, isTrue);
      expect(tester.widget<CheckboxListTile>(boxes.at(1)).value, isFalse);
      await tester.tap(boxes.at(0));
      await tester.tap(boxes.at(1));
      await tester.pump();
      await tester.tap(find.text('Save choices'));
      await tester.pumpAndSettle();
      expect(app.journalRepo.calls, ['stop j1 t1', 'share j2 t1 again']);
      expect(find.text('Your choices are saved.'), findsOneWidget);
    });

    testWidgets('one therapist at a time', (tester) async {
      final app = TestApp(
        appointments: [
          ..._accepted,
          appt(
            'a2',
            start: testNow.subtract(const Duration(days: 9)),
            status: ApptStatus.completed,
            therapistId: 't2',
            therapistName: 'Sara Malik',
          ),
        ],
        journal: [entry('j1', title: 'After the mock exam')],
        shares: [shared('j1', tid: 't2')],
      );
      await app.open(tester, '/journal/sharing?therapist=t2');
      expect(find.text('You choose what Sara Malik sees'), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isTrue);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Dr. Ayesha Khan'));
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
    });

    testWidgets('nobody to share with yet', (tester) async {
      await TestApp().open(tester, '/journal/sharing');
      expect(find.textContaining('Once a therapist accepts your booking'), findsOneWidget);
    });

    testWidgets("an appointment shows what you're sharing with that therapist", (tester) async {
      await TestApp(
        appointments: _accepted,
        journal: [entry('j1')],
        shares: [shared('j1')],
      ).open(tester, '/appointments/a1');
      await tester.scrollUntilVisible(find.text("What you're sharing"), 200);
      expect(find.text('1 journal entry'), findsOneWidget);
      await tester.tap(find.text("What you're sharing"));
      await tester.pumpAndSettle();
      expect(find.text('You choose what Dr. Ayesha Khan sees'), findsOneWidget);
    });
  });

  group('Journal insights (A12)', () {
    testWidgets('how often you wrote each week and what about', (tester) async {
      const exams = JournalTopics(stressors: ['Exams', 'Sleep'], version: 1);
      await TestApp(
        journal: [
          entry('a', at: DateTime(2026, 12, 3, 9), status: 'done', topics: exams), // Thursday
          entry(
            'b',
            at: DateTime(2026, 11, 30, 21),
            status: 'done',
            topics: const JournalTopics(stressors: ['exams']),
          ), // Monday
          entry(
            'c',
            at: DateTime(2026, 12, 1, 22),
            version: 2,
            topics: const JournalTopics(events: ['Old topic']),
          ),
          entry(
            'd',
            at: DateTime(2026, 11, 26, 21),
            status: 'done',
            topics: const JournalTopics(events: ['Walk']),
          ),
        ],
      ).open(tester, '/journal/insights');
      expect(find.text('This week'), findsOneWidget);
      expect(find.text('You wrote 3 times'), findsOneWidget);
      expect(find.text('Last week'), findsOneWidget);
      expect(find.text('You wrote once'), findsOneWidget);
      expect(find.text('Exams'), findsOneWidget); // counted twice, shown once
      expect(find.text('Sleep'), findsOneWidget);
      expect(find.text('Old topic'), findsNothing); // from an earlier version of its entry
      expect(find.text('Walk'), findsOneWidget);
    });

    testWidgets('nothing yet', (tester) async {
      await TestApp().open(tester, '/journal/insights');
      expect(find.textContaining('Write a few entries'), findsOneWidget);
    });
  });
}
