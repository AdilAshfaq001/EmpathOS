// End to end on a real Android device: sign up, find the therapist, book,
// see the request confirmed, pass the pre-call check, wait in the waiting
// room, see the therapist's video, rate the session after they end it, and
// find both updates (confirmed, ended) in the notifications list.
//
// Run by api/tests/system/test_04_app_on_device.py, which starts the backend,
// creates the therapist and their open time, and plays the therapist (accepts
// the booking, joins the call as a LiveKit participant, ends the session).
// The test prints "E2E: <step>" lines that the Python side follows.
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

void _mark(String step) {
  // ignore: avoid_print
  print('E2E: $step');
}

/// Pumps frames (in real time on a device) until [finder] finds something.
Future<void> _until(WidgetTester tester, Finder finder, String what, {int seconds = 60}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  throw TestFailure('Waited ${seconds}s for $what');
}

Finder _button(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton && w.enabled),
    );

/// A banner (an in-app notification, such as a reminder from the backend's
/// scheduler) can sit over the lower part of a page for a few seconds; a
/// person would swipe it away before tapping.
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
  await tester.pump();
}

Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('book a therapist and hold the video session', (tester) async {
    expect(_email, isNotEmpty, reason: 'run this through api/tests/system/test_04_app_on_device.py');
    final semantics = tester.ensureSemantics();

    // A clean start, whoever used the app on this device before.
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    await FirebaseAuth.instance.signOut();
    await bootstrap();

    // ---- sign up
    await _until(tester, find.text('Create an account'), 'the welcome screen');
    await _tap(tester, find.text('Create an account'));
    await _until(tester, find.text('What should we call you?'), 'the sign-up form');
    await _type(tester, find.widgetWithText(TextFormField, 'What should we call you?'), 'App Tester');
    await _type(tester, find.widgetWithText(TextFormField, 'Email'), _email);
    await _type(tester, find.widgetWithText(TextFormField, 'Password'), _password);
    await _tap(tester, _button('Create account'));
    await _until(tester, find.text('Hello, App'), 'Home after sign-up');
    _mark('signed-up ${FirebaseAuth.instance.currentUser!.uid}');

    // ---- find the therapist (verified badge) and open their times
    await _tap(tester, find.text('Find a therapist'));
    await _until(tester, find.byType(TextField), 'the therapist list');
    await _type(tester, find.byType(TextField), _therapist);
    // find.text also matches the search box, which now holds the name: tap the card.
    final card = find.widgetWithText(Card, _therapist);
    await _until(tester, card, 'the therapist in the list');
    expect(find.descendant(of: card, matching: find.text('Degree verified with HEC')), findsOneWidget);
    await _tap(tester, card);
    await _until(tester, _button('See available times'), 'the profile');
    expect(find.text('Degree verified with HEC'), findsOneWidget);
    await _tap(tester, _button('See available times'));

    // ---- the one open time (the test adds it once the app is running)
    final chip = find.byWidgetPredicate((w) => w is ChoiceChip && '${w.key}'.contains('slot-'));
    await _until(tester, chip, 'the open time', seconds: 90);
    await _tap(tester, chip);
    await _tap(tester, _button('Request booking'));
    await _until(tester, find.textContaining('Waiting for $_therapist to confirm'), 'the Pending appointment');
    _mark('requested');

    // ---- the therapist accepts: the open appointment updates live and Join opens
    // (the notification is checked in the list at the end)
    await _until(tester, _button('Join call'), 'the confirmation (Join to open)', seconds: 180);
    expect(find.text('Confirmed'), findsOneWidget);
    _mark('confirmed');
    await _tap(tester, _button('Join call'));

    // ---- pre-call check: preview, mic, the not-recorded notice
    await _until(tester, find.byKey(const ValueKey('call-notice')), 'the call notice');
    await _tap(tester, find.byKey(const ValueKey('call-notice')));
    await _until(tester, _button('Join call'), 'Join on the pre-call screen');
    await _tap(tester, _button('Join call'));
    _mark('joining');

    // ---- waiting room, then the therapist's video
    await _until(tester, find.text('$_therapist will join shortly'), 'the waiting room');
    _mark('waiting-room');
    await _until(tester, find.bySemanticsLabel("$_therapist's video"), "the therapist's video", seconds: 120);
    _mark('in-call');

    // ---- the therapist ends the session: then the rating
    await _until(tester, find.text('How did the session feel?'), 'the rating screen', seconds: 180);
    _mark('rating');
    await _tap(tester, find.byTooltip('5 stars'));
    await _tap(tester, _button('Submit'));
    await _until(tester, find.text('Session completed. You rated it 5 stars.'), 'the saved rating');
    _mark('rated');

    // ---- back Home; the notifications list has the confirmation and the end of the session
    for (var i = 0; i < 3 && find.text('Hello, App').evaluate().isEmpty; i++) {
      await _tap(tester, find.byTooltip('Back'));
      await tester.pump(const Duration(seconds: 1)); // the page transition
    }
    await _until(tester, find.text('Hello, App'), 'Home');
    await _tap(tester, find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith('Notifications')));
    await _until(tester, find.textContaining('$_therapist confirmed your session'), 'the confirmation in Notifications');
    await _until(tester, find.text('Your session with $_therapist has ended. How did it go?'), 'the end in Notifications');
    _mark('notifications');

    await FirebaseAuth.instance.signOut();
    semantics.dispose();
  });
}
