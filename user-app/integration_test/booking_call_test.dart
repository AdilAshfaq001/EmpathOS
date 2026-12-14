// End to end on a real Android device: sign up, find the therapist, book,
// agree to how booking works, pay (demo) once the therapist accepts, pass the pre-call check, wait in the waiting
// room, see the therapist's video, agree in the call when they ask to end early, review the session, and
// find both updates (accepted, ended) in the notifications list.
//
// Run by api/tests/system/test_04_app_on_device.py, which starts the backend,
// creates the therapist and their open time, and plays the therapist (accepts
// the booking, joins the call as a LiveKit participant, ends the session).
// The test prints "E2E: <step>" lines that the Python side follows.
import 'package:empathos_app/firebase_options.dart';
import 'package:empathos_app/main.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:empathos_app/ui/format.dart';
import 'package:empathos_app/ui/widgets.dart';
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

/// Like [_until], for a row further down a page: pages build their rows
/// lazily, so on a short screen (a phone) a row below the fold isn't in the
/// tree until it's scrolled to. Scrolls the page down while it waits.
Future<void> _untilScrolled(WidgetTester tester, Finder finder, String what, {int seconds = 60}) async {
  final lists = find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical);
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
    if (lists.evaluate().isNotEmpty) {
      await tester.drag(lists.last, const Offset(0, -200), warnIfMissed: false);
    }
  }
  throw TestFailure('Waited ${seconds}s for $what');
}

Finder _button(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton && w.enabled),
    );

/// A banner (an in-app notification, such as a reminder from the backend's
/// scheduler) can sit over the top of a page for a few seconds; a person would
/// close it before tapping. Short messages at the bottom are cleared too.
Future<void> _clearBanners(WidgetTester tester) async {
  final close = find.byKey(const ValueKey('banner-close'));
  if (close.evaluate().isNotEmpty) {
    await tester.tap(close, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
  }
  for (final m in tester.stateList<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))) {
    m
      ..clearSnackBars()
      ..removeCurrentSnackBar();
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await _clearBanners(tester);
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
    final card = find.widgetWithText(InkWell, _therapist);
    await _until(tester, card, 'the therapist in the list');
    await _tap(tester, card);
    await _until(tester, _button('See available times'), 'the profile');
    await tester.pump(const Duration(seconds: 1)); // the page transition
    final badge = find.text('Degree verified with HEC');
    await tester.dragUntilVisible(badge, find.byType(Scrollable).last, const Offset(0, -200));
    expect(badge, findsOneWidget);
    await _tap(tester, _button('See available times'));

    // ---- the one open time (the test adds it once the app is running)
    final chip = find.byWidgetPredicate((w) => w is SlotButton && !w.slot.booked);
    await _until(tester, chip, 'the open time', seconds: 90);
    await _tap(tester, chip);
    await _tap(tester, find.textContaining('Request today,').evaluate().isEmpty
        ? find.textContaining('Request tomorrow,') // run just before midnight
        : find.textContaining('Request today,'));

    // ---- the first request explains how booking works
    await _until(tester, find.byKey(const ValueKey('understand')), 'how booking works');
    await _tap(tester, find.byKey(const ValueKey('understand')));
    await _until(tester, _button('Send request'), 'Send request');
    await _tap(tester, _button('Send request'));
    await _until(tester, find.text('Waiting for ${shortName(_therapist)}'), 'the request');
    _mark('requested');

    // ---- the therapist accepts: the open session updates live; pay, and Join opens
    // (the notification is checked in the list at the end)
    await _until(tester, find.text('${shortName(_therapist)} accepted your request'), 'the acceptance', seconds: 180);
    _mark('accepted');
    await _tap(tester, find.textContaining('Pay Rs'));
    await _until(tester, find.text('Demo payment, no real money'), 'the payment screen');
    await tester.pump(const Duration(seconds: 1)); // the page transition
    await _tap(tester, find.textContaining('Pay Rs').last);
    await _until(tester, _button('Join call'), 'the booked session (Join to open)');
    expect(find.text("You're booked"), findsOneWidget);
    _mark('booked');
    await _tap(tester, _button('Join call'));

    // ---- pre-call check: preview, mic, the not-recorded notice
    await _untilScrolled(tester, find.byKey(const ValueKey('call-notice')), 'the call notice');
    await _tap(tester, find.byKey(const ValueKey('call-notice')));
    await _until(tester, _button('Join call'), 'Join on the pre-call screen');
    await _tap(tester, _button('Join call'));
    _mark('joining');

    // ---- waiting room, then the therapist's video
    await _until(tester, find.text('$_therapist will join shortly'), 'the waiting room');
    _mark('waiting-room');
    await _until(tester, find.bySemanticsLabel("$_therapist's video"), "the therapist's video", seconds: 120);
    _mark('in-call');

    // ---- the therapist asks to end early: the call asks first; yes ends it, then the review
    await _until(tester, _button('Yes, end it'), 'the question about ending early', seconds: 180);
    expect(find.text('$_therapist would like to end the session now. Is that okay?'), findsOneWidget);
    _mark('end-asked');
    await _tap(tester, _button('Yes, end it'));
    await _until(tester, find.text('How did the session feel?'), 'the rating screen');
    _mark('rating');
    await _tap(tester, find.byTooltip('5 stars'));
    await _type(tester, find.byType(TextField), 'Listened with care.');
    await _tap(tester, _button('Submit'));
    await _until(tester, find.text('You gave it 5 stars.'), 'the saved review');
    _mark('rated');

    // ---- back to My sessions, then Home; the notifications list has the acceptance and the end of the session
    await _tap(tester, find.byTooltip('Back'));
    await tester.pump(const Duration(seconds: 1)); // the page transition
    await _tap(tester, find.descendant(of: find.byType(NavigationBar), matching: find.text('Home')));
    await _until(tester, find.text('Hello, App'), 'Home');
    await _tap(tester, find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith('Notifications')));
    await _until(tester, find.textContaining('$_therapist accepted your request'), 'the acceptance in Notifications');
    await _until(tester, find.text('Your session with $_therapist has ended. How did it go?'), 'the end in Notifications');
    _mark('notifications');

    await FirebaseAuth.instance.signOut();
    semantics.dispose();
  });
}
