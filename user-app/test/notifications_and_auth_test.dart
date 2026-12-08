import 'package:empathos_app/data/auth_repo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  group('In-app notifications', () {
    const when = 'Fri 4 Dec · 5:00 PM';
    final accepted = note('n1', 'booking_accepted', {'appointmentId': 'a1', 'therapist': 'Dr. Ayesha Khan', 'when': when});
    final reminder =
        note('n2', 'appointment_reminder', {'appointmentId': 'a1', 'kind': 'day', 'with': 'Dr. Ayesha Khan', 'when': when});
    final oldOne = note('n3', 'booking_rejected', {'appointmentId': 'a0', 'when': 'Tue 1 Dec · 5:00 PM'}, read: true);
    final a1 = appt('a1', start: DateTime(2026, 12, 4, 17));

    testWidgets('the bell counts unread notifications', (tester) async {
      await TestApp(notifications: [accepted, reminder, oldOne]).open(tester, '/');
      expect(find.byTooltip('Notifications, 2 unread'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
    });

    testWidgets('the list shows each one; tapping marks it read and opens the appointment', (tester) async {
      final app = TestApp(appointments: [a1], notifications: [accepted, reminder, oldOne]);
      await app.open(tester, '/');
      await tester.tap(find.byTooltip('Notifications, 2 unread'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/notifications');
      expect(find.text('Dr. Ayesha Khan accepted your request on Fri 4 Dec · 5:00 PM. Pay to book it.'), findsOneWidget);
      expect(find.text('Reminder: your session with Dr. Ayesha Khan is on Fri 4 Dec · 5:00 PM.'), findsOneWidget);
      expect(find.text("Your therapist couldn't take your request on Tue 1 Dec · 5:00 PM. Nothing was charged."), findsOneWidget);
      expect(find.text('5 min ago'), findsNWidgets(3));

      await tester.tap(find.text('Dr. Ayesha Khan accepted your request on Fri 4 Dec · 5:00 PM. Pay to book it.'));
      await tester.pumpAndSettle();
      expect(app.notificationsRepo.read, ['n1']);
      expect(app.location(tester), '/appointments/a1');

      app.router(tester).go('/');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);
    });

    testWidgets('a read notification is not marked again', (tester) async {
      final app = TestApp(notifications: [oldOne]);
      await app.open(tester, '/notifications');
      await tester.tap(find.text("Your therapist couldn't take your request on Tue 1 Dec · 5:00 PM. Nothing was charged."));
      await tester.pumpAndSettle();
      expect(app.notificationsRepo.read, isEmpty);
      expect(app.location(tester), '/appointments/a0');
    });

    testWidgets('none yet', (tester) async {
      await TestApp().open(tester, '/notifications');
      expect(find.text('No notifications yet'), findsOneWidget);
      expect(find.byTooltip('Notifications'), findsNothing); // the bell is on Home
    });

    testWidgets('one that arrives while the app is open shows a banner; tapping opens it', (tester) async {
      final app = TestApp(appointments: [a1], notifications: [oldOne, reminder]);
      await app.open(tester, '/');
      expect(find.byKey(const ValueKey('banner')), findsNothing); // older ones never pop up

      app.notificationsRepo.arrive(accepted);
      await tester.pumpAndSettle();
      expect(find.text('Dr. Ayesha Khan accepted your request on Fri 4 Dec · 5:00 PM. Pay to book it.'),
          findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('banner')));
      await tester.pumpAndSettle();
      expect(app.notificationsRepo.read, ['n1']);
      expect(app.location(tester), '/appointments/a1');
    });

    testWidgets("no banner about the page on screen: the page already shows it, so it's counted as read",
        (tester) async {
      final app = TestApp(appointments: [a1], notifications: [oldOne]);
      await app.open(tester, '/appointments/a1');
      app.notificationsRepo.arrive(accepted);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('banner')), findsNothing);
      expect(app.notificationsRepo.read, ['n1']);
    });

    testWidgets("a banner sits at the top, can be closed, and goes away by itself", (tester) async {
      final app = TestApp(appointments: [a1], notifications: [oldOne]);
      await app.open(tester, '/therapists/t1');
      app.notificationsRepo.arrive(accepted);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const ValueKey('banner'))).bottom, lessThan(200));
      await tester.tap(find.byKey(const ValueKey('banner-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('banner')), findsNothing);
      expect(app.location(tester), '/therapists/t1');

      app.notificationsRepo.arrive(reminder);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('banner')), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      expect(find.byKey(const ValueKey('banner')), findsNothing);
    });
  });

  group('Sign up and sign in', () {
    testWidgets('signed out: the welcome screen', (tester) async {
      final app = TestApp(user: null);
      await app.open(tester, '/appointments');
      expect(app.location(tester), '/welcome');
      expect(find.text('Create an account'), findsOneWidget);
      expect(find.textContaining('not a medical or emergency service'), findsOneWidget);
    });

    testWidgets('sign up checks the form, creates a client account and lands on Home', (tester) async {
      final app = TestApp(user: null);
      await app.open(tester, '/');
      await tester.tap(find.text('Create an account'));
      await tester.pumpAndSettle();
      await tester.tap(button('Create account'));
      await tester.pump();
      expect(find.text('Enter a name.'), findsOneWidget);
      expect(find.text('Enter your email.'), findsOneWidget);
      expect(find.text('Use at least 8 characters.'), findsOneWidget);
      expect(app.auth.calls, isEmpty);

      await tester.enterText(find.widgetWithText(TextFormField, 'What should we call you?'), 'Sana');
      await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'sana@example');
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'longenough');
      await tester.tap(button('Create account'));
      await tester.pump();
      expect(find.text('Enter a valid email address.'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'sana@example.com');
      await tester.tap(button('Create account'));
      await tester.pumpAndSettle();
      expect(app.auth.calls, ['signUp Sana sana@example.com']);
      expect(app.location(tester), '/');
      expect(find.text('Hello, Sana'), findsOneWidget);
    });

    testWidgets("a failed sign-in shows one message that doesn't say which field was wrong", (tester) async {
      final app = TestApp(user: null);
      app.auth.failWith = FirebaseAuthRepository.signInMessage('wrong-password');
      await app.open(tester, '/sign-in');
      await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'sana@example.com');
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'not-it');
      await tester.tap(button('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text("That email and password don't match an account."), findsOneWidget);
      expect(app.location(tester), '/sign-in');
    });

    testWidgets('a therapist account is sent to the portal', (tester) async {
      final app = TestApp(user: null);
      app.auth.failWith = FirebaseAuthRepository.wrongApp;
      await app.open(tester, '/sign-in');
      await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'dr@example.com');
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'whatever1');
      await tester.tap(button('Sign in'));
      await tester.pumpAndSettle();
      expect(find.textContaining('therapist portal'), findsOneWidget);
    });

    testWidgets('a successful sign-in goes Home', (tester) async {
      final app = TestApp(user: null);
      await app.open(tester, '/sign-in');
      await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'sana@example.com');
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'right-one');
      await tester.tap(button('Sign in'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/');
    });

    testWidgets('password reset gives the same reply whether or not the email has an account', (tester) async {
      final app = TestApp(user: null);
      await app.open(tester, '/forgot');
      await tester.enterText(find.byType(TextFormField), 'nobody@example.com');
      await tester.tap(button('Send reset link'));
      await tester.pumpAndSettle();
      expect(find.text("If there's an account for that email, we've sent a link to reset the password."), findsOneWidget);
      expect(app.auth.calls, ['reset nobody@example.com']);
    });

    testWidgets('sign out returns to the welcome screen', (tester) async {
      final app = TestApp();
      await app.open(tester, '/');
      await tester.tap(find.text('Me'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(app.auth.calls, ['signOut']);
      expect(app.location(tester), '/welcome');
    });
  });
}
