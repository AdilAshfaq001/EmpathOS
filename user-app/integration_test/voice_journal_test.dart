// End to end on a real Android device: speaking a journal entry (section 3.9,
// FR7.2–7.4) with the real speech engine (Deepgram, through the backend). A test can't
// talk into the microphone, so a recording plays through the same path
// instead: 100 ms of 16 kHz PCM at a time, in real time, then quiet.
//
// Run by api/tests/system/test_06_voice_journal_on_device.py, which creates the
// account, grants the microphone permission, pushes the recording to the app's
// folder, starts the backend and checks Firestore. The test prints
// "E2E: <step>" lines; the Python side answers in users/{uid}/e2e/{step}.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:empathos_app/firebase_options.dart';
import 'package:empathos_app/main.dart';
import 'package:empathos_app/config.dart';
import 'package:empathos_app/speech/deepgram_engine.dart';
import 'package:empathos_app/state/providers.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

const _email = String.fromEnvironment('E2E_EMAIL');
const _password = String.fromEnvironment('E2E_PASSWORD');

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

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await tester.pump(const Duration(milliseconds: 400));
}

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

/// The PCM samples of a 16 kHz mono 16-bit WAV file (its "data" chunk).
Uint8List _pcm(Uint8List wav) {
  final b = ByteData.sublistView(wav);
  var i = 12;
  while (i + 8 <= wav.length) {
    final id = String.fromCharCodes(wav.sublist(i, i + 4));
    final size = b.getUint32(i + 4, Endian.little);
    if (id == 'data') return Uint8List.sublistView(wav, i + 8, i + 8 + size);
    i += 8 + size + (size.isOdd ? 1 : 0);
  }
  throw StateError('no audio in the recording');
}

/// Plays [pcm] like a microphone: 100 ms every 100 ms, then quiet.
Stream<Uint8List> _speak(Uint8List pcm) async* {
  const chunk = 3200; // 100 ms
  for (var i = 0; i < pcm.length; i += chunk) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    yield Uint8List.sublistView(pcm, i, (i + chunk).clamp(0, pcm.length));
  }
  while (true) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    yield Uint8List(chunk);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a spoken entry: heard on the device, checked, saved as text', (tester) async {
    expect(_email, isNotEmpty, reason: 'run this through api/tests/system/test_06_voice_journal_on_device.py');
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    await FirebaseAuth.instance.signOut();
    await FirebaseFirestore.instance.terminate();
    await FirebaseFirestore.instance.clearPersistence();
    final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(email: _email, password: _password);
    final uid = cred.user!.uid;
    _mark('signed-in $uid');
    await _waitForTest(tester, uid, 'audio-ready'); // the recording is on the device, the microphone allowed

    final ext = await getExternalStorageDirectory();
    final pcm = _pcm(await File('${ext!.path}/e2e/spoken_entry.wav').readAsBytes());
    var played = DateTime.now();
    final engine = DeepgramSpeechEngine(
      url: DeepgramSpeechEngine.socketUrl(apiUrl),
      token: () async => FirebaseAuth.instance.currentUser?.getIdToken(),
      audioInput: () async {
        played = DateTime.now();
        return _speak(pcm);
      },
    );
    await bootstrap(overrides: [speechEngineProvider.overrideWithValue(engine)]);
    await _see(tester, find.text('Journal'), 'Home', seconds: 90);

    await _tap(tester, find.text('Journal'));
    await _see(tester, find.text('Before you start your journal'), 'the journal notice');
    await _tap(tester, find.widgetWithText(FilledButton, 'Continue'));
    await _see(tester, find.byKey(const Key('create-entry')), 'the journal');
    await _tap(tester, find.byKey(const Key('create-entry')));
    await _see(tester, find.byKey(const Key('voice-entry')), 'the editor');
    await _tap(tester, find.byKey(const Key('voice-entry')));
    await _see(tester, find.text('Listening'), 'listening');
    _mark('listening');

    // Words appear while it "speaks".
    await _see(tester, find.textContaining('mock exam', findRichText: true), 'the first words', seconds: 150);
    final firstWords = DateTime.now().difference(played);
    _mark('first-words ${firstWords.inMilliseconds}');
    final audioSeconds = pcm.length / 32000;
    // The recording ends with "canal"; its last stretch finishes after a pause.
    await _see(tester, find.textContaining('canal.', findRichText: true), 'the whole recording', seconds: 150);
    final caughtUp = DateTime.now().difference(played).inMilliseconds / 1000 - audioSeconds;
    _mark('caught-up ${caughtUp.toStringAsFixed(1)}');

    await _tap(tester, find.text('Add to entry'));
    final field = find.byKey(const Key('entry-text'));
    await _until(tester, () => tester.widget<TextField>(field).controller!.text.isNotEmpty, 'the words in the entry',
        seconds: 60);
    final heard = tester.widget<TextField>(field).controller!.text;
    _mark('heard $heard');
    // The client fixes what they want to, then saves.
    await tester.enterText(field, heard.replaceFirst('my friend', 'Hira'));
    await tester.pump(const Duration(milliseconds: 300));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(milliseconds: 300));
    await _tap(tester, find.byKey(const Key('save-entry')));
    await _see(tester, find.byKey(const Key('create-entry')), 'the journal list');
    _mark('saved');
    await _waitForTest(tester, uid, 'checked');
    await FirebaseAuth.instance.signOut();
  });
}
