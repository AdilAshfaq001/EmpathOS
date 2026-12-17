// End to end on a real Android device: the Journal module (Journal spec). The
// client reads the privacy notice, writes a formatted entry with two photos and
// a Gemini writing prompt, shared with their therapist; sees Gemini's topics in
// Insights; writes three entries with the network off and sees each upload once
// it's back; bookmarks and searches; stops sharing and shares again from Select
// mode; exports PDFs to Downloads; locks the journal with a PIN, has it removed
// through the emailed link's page, and deletes the entry.
//
// Run by api/tests/system/test_05_journal_on_device.py, which creates the
// accounts and an accepted appointment, starts the backend, plays the
// therapist, turns the device's network off and on, opens the PIN reset link in
// a browser and checks Firestore. The test prints "E2E: <step>" lines that the
// Python side follows; the Python side answers by writing
// users/{uid}/e2e/{step}, which this test waits for.
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:empathos_app/data/photo_picker.dart';
import 'package:empathos_app/firebase_options.dart';
import 'package:empathos_app/main.dart';
import 'package:empathos_app/state/providers.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';

const _email = String.fromEnvironment('E2E_EMAIL');
const _password = String.fromEnvironment('E2E_PASSWORD');
const _title = 'After the mock exam';
const _text = 'I thought the mock exam would go worse than it did. I only slept four hours. '
    'Ammi called and I pretended everything was fine. Later I went for a walk with Hira by the canal.';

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
  final shown = find.byType(Text).evaluate().map((e) => (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText()).join(' | ');
  throw TestFailure('Waited ${seconds}s for $what. On screen: $shown');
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

/// Lists build their rows lazily: on a short screen (a phone, or with the
/// keyboard up) a row further down isn't in the tree until it's scrolled to.
/// Drags each vertical list on screen down, then back up, until [f] is built.
Future<void> _reveal(WidgetTester tester, Finder f) async {
  if (f.evaluate().isNotEmpty) return;
  FocusManager.instance.primaryFocus?.unfocus(); // the keyboard takes half a phone screen
  await tester.pump(const Duration(milliseconds: 400));
  if (f.evaluate().isNotEmpty) return;
  final lists = find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical);
  for (final step in [-300.0, 300.0]) {
    for (var i = lists.evaluate().length - 1; i >= 0; i--) {
      for (var n = 0; n < 25 && f.evaluate().isEmpty; n++) {
        await tester.drag(lists.at(i), Offset(0, step), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 200));
      }
      if (f.evaluate().isNotEmpty) return;
    }
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  _clearBanners(tester);
  await _reveal(tester, f);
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

/// Photos "picked" from the gallery: made here (a sky and a field), so the
/// test doesn't depend on what's in the device's gallery.
class _TestPhotos implements PhotoPicker {
  static Uint8List _photo(int hue) {
    final im = img.Image(width: 1200, height: 900);
    for (final p in im) {
      final sky = p.y < 520;
      p
        ..r = sky ? 120 + hue : 70 + hue ~/ 2
        ..g = sky ? 170 : 140 + (p.x % 40)
        ..b = sky ? 230 - p.y ~/ 8 : 60;
    }
    return Uint8List.fromList(img.encodeJpg(im, quality: 92));
  }

  @override
  Future<List<Uint8List>> fromGallery(int limit) async => [_photo(0), _photo(60)].take(limit).toList();

  @override
  Future<Uint8List?> fromCamera(BuildContext context) async => _photo(30);
}

/// The "waiting to upload" mark on an entry card.
final _uploading = find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Waiting to upload');

Future<void> _home(WidgetTester tester) =>
    _see(tester, find.byKey(const Key('create-entry')), 'the journal list');

Future<void> _menu(WidgetTester tester, String item) async {
  await _tap(tester, find.byTooltip('More options'));
  await _see(tester, find.text(item), item);
  await _tap(tester, find.text(item));
}

Future<void> _longPress(WidgetTester tester, String title, String item) async {
  _clearBanners(tester);
  await _see(tester, find.text(title), title);
  // Let any page transition finish, so the press lands on the list.
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  FocusManager.instance.primaryFocus?.unfocus(); // the keyboard from Search shrinks the list
  await tester.pump(const Duration(milliseconds: 600));
  await tester.ensureVisible(find.text(title).first);
  await tester.pump(const Duration(milliseconds: 400));
  // Press and hold for a second, in real time.
  final g = await tester.startGesture(tester.getCenter(find.text(title).first));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await g.up();

  await tester.pump(const Duration(milliseconds: 500));
  await _see(tester, find.text(item), item);
  await _tap(tester, find.text(item));
}

/// Opens [title] to read it, then picks [item] from its More menu.
Future<void> _openMenu(WidgetTester tester, String title, String item) async {
  _clearBanners(tester);
  await _see(tester, find.text(title), title);
  await _tap(tester, find.text(title));
  await _see(tester, find.textContaining('can read this entry'), 'the entry');
  await _tap(tester, find.byTooltip('More options'));
  await _see(tester, find.text(item), item);
  await _tap(tester, find.text(item).last);
}

Future<void> _pin(WidgetTester tester, String pin) async {
  for (final d in pin.split('')) {
    await tester.tap(find.bySemanticsLabel(d).last);
    await tester.pump(const Duration(milliseconds: 150));
  }
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _write(WidgetTester tester, {String title = '', required String text}) async {
  await _tap(tester, find.byKey(const Key('create-entry')));
  await _see(tester, find.byKey(const Key('entry-text')), 'the editor');
  if (title.isNotEmpty) await _type(tester, find.byKey(const Key('entry-title')), title);
  await _type(tester, find.byKey(const Key('entry-text')), text);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 300));
  await _tap(tester, find.byKey(const Key('save-entry')));
  await _home(tester);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('journal: write, photos, prompt, share, topics, offline, select, export, lock, delete', (tester) async {
    expect(_email, isNotEmpty, reason: 'run this through api/tests/system/test_05_journal_on_device.py');
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    await FirebaseAuth.instance.signOut();
    // Start from an empty phone store: nothing from earlier runs may upload.
    await FirebaseFirestore.instance.terminate();
    await FirebaseFirestore.instance.clearPersistence();
    final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(email: _email, password: _password);
    final uid = cred.user!.uid;
    await bootstrap(overrides: [photoPickerProvider.overrideWithValue(_TestPhotos())]);
    await _see(tester, find.text('Journal'), 'Home', seconds: 90);
    _mark('signed-in $uid');

    // ---- the privacy notice comes first and names Gemini
    await _tap(tester, find.text('Journal'));
    await _see(tester, find.text('Before you start your journal'), 'the privacy notice');
    expect(find.textContaining('Gemini'), findsWidgets);
    await _tap(tester, find.widgetWithText(FilledButton, 'Continue'));
    await _home(tester);
    _mark('notice');

    // ---- a formatted entry with two photos and a writing prompt, shared with the therapist
    await _tap(tester, find.byKey(const Key('create-entry')));
    await _see(tester, find.byKey(const Key('entry-text')), 'the editor');
    await _type(tester, find.byKey(const Key('entry-title')), _title);
    await _type(tester, find.byKey(const Key('entry-text')), _text);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(milliseconds: 300));
    // A bulleted line at the end, in bold.
    final field = tester.widget<TextField>(find.byKey(const Key('entry-text')));
    final c = field.controller!;
    c.selection = TextSelection.collapsed(offset: c.text.length);
    c.value = c.value.copyWith(
      text: '${c.text}\nWalk with Hira',
      selection: TextSelection.collapsed(offset: c.text.length + 15),
    );
    await tester.pump();
    await _tap(tester, find.byKey(const Key('format-button')));
    await _see(tester, find.text('Bullets'), 'the format panel');
    await _tap(tester, find.text('Bullets'));
    c.selection = TextSelection(baseOffset: c.text.length - 'Walk with Hira'.length, extentOffset: c.text.length);
    await tester.pump();
    await _tap(tester, find.text('B'));
    await _tap(tester, find.byTooltip('Close formatting'));
    // Two photos from the "gallery".
    await _tap(tester, find.byKey(const Key('add-pictures')));
    await _see(tester, find.bySemanticsLabel(RegExp(r'^Photo 2')), 'both photos', seconds: 60);
    // A writing prompt from Gemini (accepting the one-time notice).
    await _tap(tester, find.byKey(const Key('generate-prompt')));
    await _see(tester, find.text('Before your first prompt'), 'the prompts notice');
    await _tap(tester, find.text('Accept'));
    await _see(tester, find.text('Tap a question to add it to your entry.'), 'the prompts', seconds: 90);
    final question = tester
        .widgetList<Text>(find.descendant(of: find.byType(InkWell), matching: find.byType(Text)))
        .map((t) => t.data ?? '')
        .firstWhere((s) => s.endsWith('?'));
    await _tap(tester, find.text(question));
    _mark('prompt $question');
    await tester.pump(const Duration(milliseconds: 500));
    await _tap(tester, find.byKey(const Key('share-switch')));
    await _tap(tester, find.byKey(const Key('save-entry')));
    await _home(tester);
    await _see(tester, find.text('Shared with therapist'), 'the shared pill');
    _mark('shared');

    // ---- Gemini's topics reach Insights
    await _waitForTest(tester, uid, 'topics', seconds: 240);
    await _menu(tester, 'Insights');
    await _see(tester, find.text('Only you see these unless you choose to share.'), 'Insights');
    await _until(tester, () => find.textContaining('Topics appear').evaluate().isEmpty, 'the topics', seconds: 60);
    _mark('insights');
    await _tap(tester, find.byTooltip('Back'));
    await _home(tester);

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
    expect(_uploading, findsNWidgets(3));
    _mark('drafts-written');
    await _until(tester, () => _uploading.evaluate().isEmpty, 'the uploads',
        seconds: 240);
    _mark('uploaded');

    // ---- bookmark, then find it with the Bookmarked filter
    await _longPress(tester, _title, 'Add Bookmark');
    await _tap(tester, find.byTooltip('Search'));
    await _see(tester, find.text('Bookmarked'), 'search');
    await _tap(tester, find.text('Bookmarked'));
    await _see(tester, find.text('1 entry matches · Bookmarked'), 'the bookmarked entry');
    await _tap(tester, find.byTooltip('Back'));
    await _home(tester);
    _mark('bookmarked');
    // The test's synthetic hold leaves the list's gesture arena stuck (real
    // touches on the tablet are fine), so open the journal again for a fresh list.
    await _tap(tester, find.byTooltip('Back'));
    await _see(tester, find.text('Journal'), 'Home');
    await _tap(tester, find.text('Journal'));
    await _home(tester);

    // ---- stop sharing from the reading view's More menu
    await _openMenu(tester, _title, 'Unshare with Therapist');
    await _see(tester, find.text('Stopped sharing this entry'), 'unshared');
    _mark('unshared');
    await _waitForTest(tester, uid, 'unshared');
    await _tap(tester, find.byTooltip('Back'));
    await _home(tester);
    await tester.pump(const Duration(seconds: 1));

    // ---- Select mode: share two entries at once
    await _menu(tester, 'Select Entries');
    await _tap(tester, find.text(_title));
    await _tap(tester, find.text('Offline 1'));
    await _tap(tester, find.byKey(const Key('select-share')));
    await _see(tester, find.text('Share 2 entries'), 'the share sheet');
    await _tap(tester, find.text('Share 2 entries'));
    await _see(tester, find.textContaining('2 entries shared'), 'shared');
    _mark('reshared');
    await _waitForTest(tester, uid, 'reshared');

    // ---- export every entry as PDFs to Downloads
    await _menu(tester, 'Export');
    await _see(tester, find.text('Save folder to phone'), 'the export sheet');
    await _tap(tester, find.text('Save folder to phone'));
    // Android's folder picker opens; the Python side chooses a folder there.
    _mark('export-picker');
    await _see(tester, find.textContaining('Saved to'), 'the saved folder', seconds: 180);
    _mark('exported');
    await _waitForTest(tester, uid, 'exported');

    // ---- lock the journal with a PIN; it's asked when the journal opens again
    await _menu(tester, 'Lock Journal');
    await _see(tester, find.text('Choose a journal PIN'), 'the PIN screen');
    await _pin(tester, '1357');
    await _tap(tester, find.text('Next'));
    await _see(tester, find.text('Type the PIN again'), 'confirming the PIN');
    await _pin(tester, '1357');
    await _home(tester);
    await _tap(tester, find.byTooltip('Back'));
    await _see(tester, find.text('Journal'), 'Home');
    await _tap(tester, find.text('Journal'));
    await _see(tester, find.text('Enter your journal PIN'), 'the locked journal');
    await _pin(tester, '9999');
    await _see(tester, find.text("That PIN isn't right. Try again."), 'a wrong PIN');
    await _pin(tester, '1357');
    await _home(tester);
    _mark('locked');

    // ---- the emailed reset link removes the PIN (the Python side opens it in a browser)
    await _see(tester, find.textContaining('Your journal PIN was removed'), 'the reset notice', seconds: 180);
    _mark('reset-seen');

    // ---- delete the entry
    await _openMenu(tester, _title, 'Delete');
    await _see(tester, find.text('Delete this entry?'), 'the delete question');
    await _tap(tester, find.text('Delete').last);
    await _see(tester, find.text('Entry deleted'), 'the deletion');
    expect(find.text(_title), findsNothing);
    _mark('deleted');
    await _waitForTest(tester, uid, 'deleted');

    await FirebaseAuth.instance.signOut();
  });
}
