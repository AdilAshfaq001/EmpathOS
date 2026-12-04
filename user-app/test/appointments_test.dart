import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/features/appointments/appointment_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  // Now is Thursday 3 December, 4:00 PM; Join opens 10 minutes before the start.
  final inFive = appt('a1', start: DateTime(2026, 12, 3, 16, 5)); // Confirmed, window open
  final pending = appt('a2', start: DateTime(2026, 12, 4, 17), status: ApptStatus.pending);
  final live = appt('a3', start: DateTime(2026, 12, 3, 15, 50), status: ApptStatus.inProgress);
  final done = appt('a4', start: DateTime(2026, 12, 2, 17), status: ApptStatus.completed);
  final cancelled = appt('a5', start: DateTime(2026, 12, 1, 17), status: ApptStatus.cancelled, cancelledBy: 'user');
  final inPerson = appt('a6', start: DateTime(2026, 12, 7, 10), mode: 'in_person');
  final someoneElses = appt('a7', start: DateTime(2026, 12, 4, 9), userId: 'u2');
  final all = [inFive, pending, live, done, cancelled, inPerson, someoneElses];

  List<String> shown(WidgetTester tester) =>
      tester.widgetList<AppointmentCard>(find.byType(AppointmentCard)).map((c) => c.appointment.id).toList();

  group('My appointments (M10.3)', () {
    testWidgets('Upcoming: soonest first, Join or Rejoin when open, a status otherwise', (tester) async {
      await TestApp(appointments: all).open(tester, '/appointments');
      expect(shown(tester), ['a3', 'a1', 'a2', 'a6']);
      expect(find.widgetWithText(FilledButton, 'Rejoin'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Join'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Confirmed'), findsOneWidget); // in person: no Join
      expect(find.text('Mon 7 Dec · 10:00 AM · In person'), findsOneWidget);
      expect(find.text('Fri 4 Dec · 5:00 PM · Video'), findsOneWidget);
    });

    testWidgets('Past: finished sessions, latest first', (tester) async {
      await TestApp(appointments: all).open(tester, '/appointments');
      await tester.tap(find.text('Past'));
      await tester.pumpAndSettle();
      expect(shown(tester), ['a4', 'a5']);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
    });

    testWidgets('the Past tab can be linked to', (tester) async {
      await TestApp(appointments: all).open(tester, '/appointments?tab=past');
      expect(shown(tester), ['a4', 'a5']);
    });

    testWidgets('Join on a card goes to the pre-call check; the card opens the details', (tester) async {
      final app = TestApp(appointments: all);
      await app.open(tester, '/appointments');
      await tester.tap(find.widgetWithText(FilledButton, 'Join'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/appointments/a1/precall');

      app.router(tester).go('/appointments');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fri 4 Dec · 5:00 PM · Video'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/appointments/a2');
    });

    testWidgets('an empty list says what to do next', (tester) async {
      final app = TestApp();
      await app.open(tester, '/appointments');
      expect(find.textContaining("That's everything for now"), findsOneWidget);
      await tester.tap(find.text('Find a therapist'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/therapists');
    });

    testWidgets('home shows the next appointment and the two ways in', (tester) async {
      final app = TestApp(appointments: [pending, done]);
      await app.open(tester, '/');
      expect(find.text('Hello, Sana'), findsOneWidget);
      expect(find.text('NEXT APPOINTMENT'), findsOneWidget);
      expect(find.text('1 upcoming'), findsOneWidget);
      await tester.tap(find.text('My appointments'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/appointments');
    });
  });

  group('Appointment details (A15)', () {
    Future<TestApp> open(WidgetTester tester, Appointment a) async {
      final app = TestApp(appointments: [a]);
      await app.open(tester, '/appointments/${a.id}');
      return app;
    }

    testWidgets('before the window: Join is off and says when it opens; change and cancel are offered',
        (tester) async {
      await open(tester, appt('a1', start: DateTime(2026, 12, 3, 18)));
      expect(find.text('Dr. Ayesha Khan'), findsOneWidget);
      expect(find.text('Confirmed'), findsOneWidget);
      expect(find.text('Thursday 3 December'), findsOneWidget);
      expect(find.text('6:00 to 6:50 PM'), findsOneWidget);
      expect(find.text('Video call in the app'), findsOneWidget);
      expect(enabled(tester, 'Join call'), isFalse);
      expect(find.text('You can join from 5:50 PM (in 1 h 50 min), 10 minutes before the start.'), findsOneWidget);
      expect(find.text('Change time'), findsOneWidget);
      expect(find.text('Cancel appointment'), findsOneWidget);
    });

    testWidgets('in the window: Join opens the pre-call check', (tester) async {
      final app = await open(tester, inFive);
      expect(enabled(tester, 'Join call'), isTrue);
      expect(find.text('This call is not recorded.'), findsOneWidget);
      await tester.tap(button('Join call'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/appointments/a1/precall');
    });

    testWidgets('In progress: Rejoin, and no more changes', (tester) async {
      await open(tester, live);
      expect(enabled(tester, 'Rejoin call'), isTrue);
      expect(find.text('Your session is still open. You can rejoin until your therapist ends it.'), findsOneWidget);
      expect(find.text('Change time'), findsNothing);
      expect(find.text('Cancel appointment'), findsNothing);
    });

    testWidgets('once the start time passes it can no longer be changed', (tester) async {
      await open(tester, appt('a1', start: DateTime(2026, 12, 3, 15, 55)));
      expect(enabled(tester, 'Join call'), isTrue);
      expect(find.text('Change time'), findsNothing);
      expect(find.text('Cancel appointment'), findsNothing);
    });

    testWidgets('Pending: waiting for the therapist; Join comes after they confirm', (tester) async {
      final app = await open(tester, pending);
      expect(find.textContaining('Waiting for Dr. Ayesha Khan to confirm.'), findsOneWidget);
      expect(enabled(tester, 'Join call'), isFalse);
      expect(find.text('You can join once the request is confirmed, 10 minutes before the start.'), findsOneWidget);
      await tester.tap(find.text('Change time'));
      await tester.pumpAndSettle();
      expect(app.router(tester).state.uri.toString(), '/therapists/t1/book?reschedule=a2');
    });

    testWidgets('in person: where to go, and no Join button', (tester) async {
      await open(tester, inPerson);
      expect(find.text('In person at 12 Main Boulevard, Gulberg, Lahore'), findsOneWidget);
      expect(find.text('Confirmed. Dr. Ayesha Khan will meet you in person.'), findsOneWidget);
      expect(find.text('Join call'), findsNothing);
    });

    testWidgets("declined: the therapist's message, and book another time", (tester) async {
      final app = await open(
        tester,
        appt('a1', start: DateTime(2026, 12, 4, 17), status: ApptStatus.rejected, rejectMessage: 'I am away that week'),
      );
      expect(find.text('Declined'), findsOneWidget);
      expect(find.text("Dr. Ayesha Khan couldn't take this time: “I am away that week”"), findsOneWidget);
      expect(find.text('Join call'), findsNothing);
      await tester.tap(find.text('Book another time'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/therapists/t1');
    });

    testWidgets('cancelled by the therapist shows why', (tester) async {
      await open(
        tester,
        appt('a1',
            start: DateTime(2026, 12, 4, 17),
            status: ApptStatus.cancelled,
            cancelledBy: 'therapist',
            cancelReason: 'Unwell'),
      );
      expect(find.text('Dr. Ayesha Khan cancelled this appointment: “Unwell”'), findsOneWidget);
    });

    testWidgets('missed', (tester) async {
      await open(tester, appt('a1', start: DateTime(2026, 12, 2, 17), status: ApptStatus.noShow, noShowBy: 'user'));
      expect(find.text('Missed'), findsOneWidget);
      expect(find.text("This session was marked as missed because you didn't join."), findsOneWidget);
    });

    testWidgets('a completed session without a rating offers one', (tester) async {
      final app = await open(tester, done);
      expect(find.text('Session completed.'), findsOneWidget);
      await tester.tap(button('Rate this session'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/appointments/a4/rate');
    });

    testWidgets('cancelling asks first and sends the reason', (tester) async {
      final app = await open(tester, appt('a1', start: DateTime(2026, 12, 3, 18)));
      await tester.tap(find.text('Cancel appointment'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel this appointment?'), findsOneWidget);
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(app.appointmentsRepo.calls, isEmpty);

      await tester.tap(find.text('Cancel appointment'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Feeling better');
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Cancel appointment')));
      await tester.pumpAndSettle();
      expect(app.appointmentsRepo.calls, ['cancel a1 "Feeling better"']);
      expect(find.text('You cancelled this appointment.'), findsOneWidget);
      expect(find.text('Appointment cancelled.'), findsOneWidget);
      expect(find.text('Cancel appointment'), findsNothing);
    });

    testWidgets("an appointment that isn't there", (tester) async {
      await TestApp().open(tester, '/appointments/nope');
      expect(find.text("This appointment couldn't be found."), findsOneWidget);
    });
  });
}
