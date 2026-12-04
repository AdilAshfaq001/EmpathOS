import 'package:empathos_app/data/api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  // Now is Thursday 3 December, 4:00 PM.
  final s1 = slot('s1', DateTime(2026, 12, 4, 17)); // Fri, video
  final s2 = slot('s2', DateTime(2026, 12, 4, 18), mode: 'both'); // Fri, video or in person
  final s3 = slot('s3', DateTime(2026, 12, 7, 10), mode: 'in_person'); // next Monday

  group('Find a therapist (M10.1)', () {
    TestApp app() => TestApp(therapists: const [ayesha, sara, bilal], slots: {'t1': [s1]});

    testWidgets('lists verified therapists with their badge and next time, and no star ratings', (tester) async {
      await app().open(tester, '/therapists');
      expect(find.text('3 therapists · all verified'), findsOneWidget);
      expect(find.text('Dr. Ayesha Khan'), findsOneWidget);
      expect(find.text('Consultant psychiatrist'), findsOneWidget);
      expect(find.text('License verified with PMDC'), findsOneWidget);
      expect(find.text('Degree verified with HEC'), findsNWidgets(2));
      expect(find.text('9 years · Rs 3,000 · Video or in person'), findsOneWidget);
      expect(find.text('Next: Tomorrow, 5 PM'), findsOneWidget);
      expect(find.text('No open times right now'), findsNWidgets(2));
      // v2: the backend keeps one rating per session and no average, so cards show none.
      expect(find.byIcon(Icons.star), findsNothing);
      expect(find.byIcon(Icons.star_rounded), findsNothing);
    });

    testWidgets('search and the concern chips narrow the list', (tester) async {
      await app().open(tester, '/therapists');
      await tester.enterText(find.byType(TextField), 'trauma');
      await tester.pump();
      expect(find.text('1 therapist · all verified'), findsOneWidget);
      expect(find.text('Sara Malik'), findsOneWidget);
      expect(find.text('Dr. Ayesha Khan'), findsNothing);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(find.text('3 therapists · all verified'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Urdu'));
      await tester.pump();
      expect(find.text('2 therapists · all verified'), findsOneWidget);
      expect(find.text('Sara Malik'), findsNothing);

      await tester.enterText(find.byType(TextField), 'nothing like this');
      await tester.pump();
      expect(find.text('No therapists match. Try another word.'), findsOneWidget);
    });

    testWidgets('with nobody published yet, says so', (tester) async {
      await TestApp(therapists: const []).open(tester, '/therapists');
      expect(find.textContaining('No therapists are taking bookings right now'), findsOneWidget);
    });

    testWidgets('a profile (A14) shows the badge, session details and where to meet, then the times',
        (tester) async {
      final a = app();
      await a.open(tester, '/therapists');
      await tester.tap(find.text('Dr. Ayesha Khan'));
      await tester.pumpAndSettle();
      expect(a.location(tester), '/therapists/t1');
      expect(find.text('Consultant psychiatrist · 9 years'), findsOneWidget);
      expect(find.text('License verified with PMDC'), findsOneWidget);
      expect(find.text('50 min'), findsOneWidget);
      expect(find.text('Rs 3,000'), findsOneWidget);
      expect(find.text('Video or in person'), findsOneWidget);
      expect(find.text('I help adults with anxiety and low mood.'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'Anxiety'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'Urdu'), findsOneWidget);
      expect(find.text('12 Main Boulevard, Gulberg, Lahore'), findsOneWidget);

      await tester.tap(button('See available times'));
      await tester.pumpAndSettle();
      expect(a.location(tester), '/therapists/t1/book');
    });

    testWidgets("a hidden profile says it isn't taking bookings", (tester) async {
      await TestApp(therapists: const []).open(tester, '/therapists/t9');
      expect(find.text("This therapist isn't taking bookings right now."), findsOneWidget);
    });
  });

  group('Booking (M10.2)', () {
    testWidgets('pick a time, choose how to meet, add a note, and request it', (tester) async {
      final app = TestApp(slots: {'t1': [s1, s2, s3]});
      app.appointmentsRepo.slotStarts['s2'] = s2.start;
      await app.open(tester, '/therapists/t1/book');
      expect(find.text('Choose a time'), findsOneWidget);
      expect(find.text('FRIDAY 4 DECEMBER'), findsOneWidget); // the first day with open times
      expect(find.text('5:00 PM'), findsOneWidget);
      expect(find.text('6:00 PM'), findsOneWidget);
      expect(enabled(tester, 'Request booking'), isFalse);

      await tester.tap(find.byKey(const ValueKey('slot-s2')));
      await tester.pumpAndSettle();
      expect(find.text('HOW WOULD YOU LIKE TO MEET?'), findsOneWidget);
      expect(find.text('Video call in the app'), findsOneWidget); // video unless they choose otherwise
      await tester.tap(find.text('In person'));
      await tester.pumpAndSettle();
      expect(find.text('Fri 4 Dec · 6:00 to 6:50 PM'), findsOneWidget);
      expect(find.text('In person at 12 Main Boulevard, Gulberg, Lahore'), findsOneWidget);
      expect(find.textContaining('You can change or cancel it until it starts.'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Exam stress');
      await tester.tap(button('Request booking'));
      await tester.pumpAndSettle();
      expect(app.appointmentsRepo.booked, {'therapistId': 't1', 'slotId': 's2', 'mode': 'in_person', 'note': 'Exam stress'});
      expect(app.location(tester), '/appointments/a-new');
      expect(find.textContaining('Waiting for Dr. Ayesha Khan to confirm'), findsOneWidget);
      expect(find.textContaining('Request sent.'), findsOneWidget);
    });

    testWidgets('a video-only time books as a video call, with no extra questions', (tester) async {
      final app = TestApp(slots: {'t1': [s1, s2]});
      await app.open(tester, '/therapists/t1/book');
      await tester.tap(find.byKey(const ValueKey('slot-s1')));
      await tester.pumpAndSettle();
      expect(find.text('HOW WOULD YOU LIKE TO MEET?'), findsNothing);
      await tester.tap(button('Request booking'));
      await tester.pumpAndSettle();
      expect(app.appointmentsRepo.booked, {'therapistId': 't1', 'slotId': 's1', 'mode': 'online', 'note': ''});
    });

    testWidgets("if the time was just taken, the backend's message shows and the choice clears", (tester) async {
      const msg = 'That time was just booked by someone else. Please pick another.';
      final app = TestApp(slots: {'t1': [s1, s2]});
      app.appointmentsRepo.failNext = const ApiError(409, msg);
      await app.open(tester, '/therapists/t1/book');
      await tester.tap(find.byKey(const ValueKey('slot-s1')));
      await tester.pumpAndSettle();
      await tester.tap(button('Request booking'));
      await tester.pumpAndSettle();
      expect(find.text(msg), findsOneWidget);
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('slot-s1'))).selected, isFalse);
      expect(enabled(tester, 'Request booking'), isFalse);
      expect(app.location(tester), '/therapists/t1/book');
    });

    testWidgets('a time someone else books disappears while you look', (tester) async {
      final app = TestApp(slots: {'t1': [s1, s2]});
      await app.open(tester, '/therapists/t1/book');
      await tester.tap(find.byKey(const ValueKey('slot-s1')));
      await tester.pumpAndSettle();
      app.therapistsRepo.setSlots('t1', [s2]);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('slot-s1')), findsNothing);
      expect(find.text('That time was just taken. Please pick another.'), findsOneWidget);
      expect(enabled(tester, 'Request booking'), isFalse);
    });

    testWidgets('the next week shows later times', (tester) async {
      final app = TestApp(slots: {'t1': [s1, s3]});
      await app.open(tester, '/therapists/t1/book');
      expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left)).onPressed, isNull);
      await tester.tap(find.byTooltip('Next week'));
      await tester.pumpAndSettle();
      expect(find.text('MONDAY 7 DECEMBER'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('slot-s3')));
      await tester.pumpAndSettle();
      expect(find.text('HOW WOULD YOU LIKE TO MEET?'), findsNothing); // in person only
      expect(find.text('In person at 12 Main Boulevard, Gulberg, Lahore'), findsOneWidget);
      await tester.tap(button('Request booking'));
      await tester.pumpAndSettle();
      expect(app.appointmentsRepo.booked?['mode'], 'in_person');
    });

    testWidgets('changing the time of an appointment', (tester) async {
      final a1 = appt('a1', start: DateTime(2026, 12, 4, 12));
      final app = TestApp(slots: {'t1': [s2, s3]}, appointments: [a1]);
      await app.open(tester, '/therapists/t1/book?reschedule=a1');
      expect(find.text('Choose a new time'), findsOneWidget);
      expect(find.text('Current time: Fri 4 Dec · 12:00 PM. Pick a new one below.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('slot-s2')));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing); // the note belongs to the original request
      await tester.tap(button('Change to this time'));
      await tester.pumpAndSettle();
      expect(app.appointmentsRepo.calls, ['reschedule a1 s2 online']);
      expect(app.location(tester), '/appointments/a1');
    });

    testWidgets('no open times', (tester) async {
      await TestApp().open(tester, '/therapists/t1/book');
      expect(find.text('No open times in the next four weeks. Please check again later.'), findsOneWidget);
    });
  });
}
