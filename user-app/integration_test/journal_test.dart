// End to end on a real Android device: the journal (section 3.9) and sharing
// (section 3.13). The client reads the privacy notice, writes an entry shared
// with their therapist, sees its topics from Gemini, writes three entries with
// the network off and sees each upload once it's back, stops sharing, shares
// again and deletes the entry.
//
// Run by api/tests/system/test_05_journal_on_device.py, which creates the
// accounts and an accepted appointment, starts the backend, plays the
// therapist, turns the device's network off and on, and checks Firestore.
// The test prints "E2E: <step>" lines that the Python side follows; the Python
// side answers by writing users/{uid}/e2e/{step}, which this test waits for.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:empathos_app/features/journal/journal_widgets.dart';
import 'package:empathos_app/firebase_options.dart';
import 'package:empathos_app/main.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _email = String.fromEnvironment('E2E_EMAIL');
const _password = String.fromEnvironment('E2E_PASSWORD');
const _therapist = String.fromEnvironment('E2E_THERAPIST');
const _title = 'After the mock exam';

void _mark(String step) {
  // ignore: avoid_print
  print('E2E: $step');
}

Future<void> _until(WidgetTester tester, bool Function() done, String what, {int seconds = 60}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (done()) return;
  }
  throw TestFailure('Waited ${seconds}s for $what');
}

Future<void> _see(WidgetTester tester, Finder f, String what, {int seconds = 60}) =>
    _until(tester, () => f.evaluate().isNotEmpty, what, seconds: seconds);

void _clearBanners(WidgetTester tester) {
  for (final m in tester.stateList<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))) {
    m
      ..clearSnackBars()
      ..removeCurrentSnackBar();
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  _clearBanners(tester);
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pump(const Duration(milliseconds: 300));
}

/// Waits for the Python side to finish its checks for [step].
Future<void> _waitForTest(WidgetTester tester, String uid, String step, {int seconds = 180}) async {
  final ref = FirebaseFirestore.instance.doc('users/$uid/e2e/$step');
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    try {
      final d = await ref.get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 8));
      if (d.exists) return;
    } on Object {
      // not reachable yet
    }
    await tester.pump(const Duration(seconds: 1));
  }
  throw TestFailure('The test never confirmed $step');
}

Future<bool> _serverReachable(String uid) async {
  try {
    await FirebaseFirestore.instance
        .doc('users/$uid/e2e/ping')
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 6));
    return true;
  } on Object {
    return false;
  }
}

Future<void> _write(WidgetTester tester, {String title = '', required String text, bool share = false}) async {
  await _tap(tester, find.widgetWithText(FilledButton, 'Write'));
  await _see(tester, find.byKey(const Key('entry-text')), 'the editor');
  if (title.isNotEmpty) await _type(tester, find.byKey(const Key('entry-title')), title);
  await _type(tester, find.byKey(const Key('entry-text')), text);
  if (share) await _tap(tester, find.byType(Switch));
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 300));
  await _tap(tester, find.widgetWithText(TextButton, 'Done'));
  await _see(tester, find.widgetWithText(FilledButton, 'Write'), 'the journal list');
}

Future<void> _openEntry(WidgetTester tester) async {
  await _see(tester, find.text(_title), 'the entry in the list');
  await _tap(tester, find.text(_title));
  await _see(tester, find.byKey(const Key('entry-text')), 'the entry');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('journal: write, share, topics, offline, stop sharing, delete', (tester) async {
    expect(_email, isNotEmpty, reason: 'run this through api/tests/system/test_05_journal_on_device.py');
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    await FirebaseAuth.instance.signOut();
    // Start from an empty phone store: nothing from earlier runs may upload.
    await FirebaseFirestore.instance.terminate();
    await FirebaseFirestore.instance.clearPersistence();
    final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(email: _email, password: _password);
    final uid = cred.user!.uid;
    await bootstrap();
    await _see(tester, find.text('Journal'), 'Home', seconds: 90);
    _mark('signed-in $uid');

    // ---- the privacy notice comes first and names Gemini
    await _tap(tester, find.text('Journal'));
    await _see(tester, find.text('Before you start your journal'), 'the privacy notice');
    expect(find.textContaining('Gemini'), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilledButton, 'Continue'));
    await _see(tester, find.widgetWithText(FilledButton, 'Write'), 'the journal');
    _mark('notice');

    // ---- an entry shared with the therapist who accepted the booking
    await _tap(tester, find.widgetWithText(FilledButton, 'Write'));
    await _see(tester, find.text('Share with $_therapist'), 'the share switch for the therapist');
    await _tap(tester, find.byTooltip('Back'));
    await _see(tester, find.widgetWithText(FilledButton, 'Write'), 'the journal list');
    await _write(
      tester,
      title: _title,
      text: "I thought the mock exam would go worse than it did. I only slept four hours. "
          "Ammi called and I pretended everything was fine. Later I went for a walk with Hira.",
      share: true,
    );
    await _see(tester, find.text('Shared with $_therapist'), 'the shared tag');
    _mark('shared');

    // ---- Gemini's topics arrive on the entry
    await _openEntry(tester);
    await _see(tester, find.byType(TopicChips), 'the topics', seconds: 150);
    _mark('topics');
    await _tap(tester, find.widgetWithText(TextButton, 'Done'));
    await _see(tester, find.widgetWithText(FilledButton, 'Write'), 'the journal list');

    // ---- three entries with no connection: saved on the phone, uploaded once later
    _mark('ready-offline');
    final offlineBy = DateTime.now().add(const Duration(seconds: 90));
    while (await _serverReachable(uid)) {
      if (DateTime.now().isAfter(offlineBy)) throw TestFailure('the device never went offline');
      await tester.pump(const Duration(seconds: 2));
    }
    for (var i = 1; i <= 3; i++) {
      await _write(tester, title: 'Offline $i', text: 'Written with no connection, number $i.');
    }
    expect(find.text('Waiting to upload'), findsNWidgets(3));
    _mark('drafts-written');
    await _until(tester, () => find.text('Waiting to upload').evaluate().isEmpty, 'the uploads', seconds: 240);
    _mark('uploaded');

    // ---- stop sharing from the Sharing screen
    await _tap(tester, find.byTooltip('Sharing'));
    await _see(tester, find.text('You choose what $_therapist sees'), 'the sharing screen');
    await _tap(tester, find.widgetWithText(CheckboxListTile, _title));
    await _tap(tester, find.widgetWithText(FilledButton, 'Save choices'));
    await _see(tester, find.text('Your choices are saved.'), 'the saved choices');
    _mark('unshared');
    await _waitForTest(tester, uid, 'unshared');
    await _tap(tester, find.byTooltip('Back'));
    await _see(tester, find.widgetWithText(FilledButton, 'Write'), 'the journal list');

    // ---- share again from the entry, then delete it
    await _openEntry(tester);
    await _tap(tester, find.byType(Switch));
    await _tap(tester, find.widgetWithText(TextButton, 'Done'));
    await _see(tester, find.text('Shared with $_therapist'), 'the shared tag again');
    _mark('reshared');
    await _waitForTest(tester, uid, 'reshared');
    await _openEntry(tester);
    await _tap(tester, find.byTooltip('More'));
    await _tap(tester, find.text('Delete entry'));
    await _tap(tester, find.widgetWithText(TextButton, 'Delete'));
    await _see(tester, find.text('Entry deleted'), 'the deletion');
    expect(find.text(_title), findsNothing);
    _mark('deleted');
    await _waitForTest(tester, uid, 'deleted');

    await FirebaseAuth.instance.signOut();
  });
}
