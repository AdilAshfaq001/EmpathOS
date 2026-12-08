import 'package:empathos_app/data/api.dart';
import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/features/therapists/discover_screen.dart';
import 'package:empathos_app/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  // Now is Thursday 3 December, 4:00 PM.
  final s1 = slot('s1', DateTime(2026, 12, 4, 17)); // Fri
  final s2 = slot('s2', DateTime(2026, 12, 4, 18));
  final s3 = slot('s3', DateTime(2026, 12, 7, 10)); // Mon
  final jan = slot('s4', DateTime(2027, 1, 2, 10));

  Future<void> tap(WidgetTester tester, Finder f) async {
    if (f.evaluate().isEmpty) await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  List<String> cards(WidgetTester tester) =>
      tester.widgetList<TherapistCard>(find.byType(TherapistCard)).map((c) => c.therapist.id).toList();

  group('Find a therapist (M10.1)', () {
    TestApp app({Size size = const Size(800, 1280)}) => TestApp(
          therapists: const [ayesha, bilal, sara],
          slots: {
            't1': [s2],
            't2': [s1],
          },
          size: size,
        );

    testWidgets('cards show the badge, rating, fee and next time; who takes no bookings comes last', (tester) async {
      await app().open(tester, '/therapists');
      expect(find.text('3 therapists · all verified'), findsOneWidget);
      expect(cards(tester), ['t1', 't2', 't3']);
      expect(find.bySemanticsLabel(RegExp('License verified with PMDC. Rated 4.5 from 6 reviews')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Degree verified with HEC')), findsNWidgets(2));
      expect(find.text('New'), findsNWidgets(2));
      expect(find.text('Anxiety · Depression'), findsOneWidget);
      expect(find.text('4.5'), findsOneWidget); // only Ayesha has reviews
      expect(find.text('Rs 3,000'), findsOneWidget);
      expect(find.text('Tomorrow, 6:00 PM'), findsOneWidget);
      expect(find.text('Not taking bookings'), findsOneWidget);
    });

    testWidgets('search, then filter by concern and language', (tester) async {
      await app().open(tester, '/therapists');
      await tester.enterText(find.byType(TextField), 'trauma');
      await tester.pump();
      expect(cards(tester), ['t2']);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(cards(tester), hasLength(3));

      await tap(tester, find.text('Language'));
      await tap(tester, find.text('Urdu'));
      expect(cards(tester), ['t1', 't3']);
      await tap(tester, find.text('Concern'));
      await tap(tester, find.text('Trauma'));
      expect(find.text('No therapists match. Try another word or filter.'), findsOneWidget);
      await tap(tester, find.text('Clear filters'));
      expect(cards(tester), hasLength(3));
    });

    testWidgets('filter by gender', (tester) async {
      await app().open(tester, '/therapists');
      await tap(tester, find.text('Gender'));
      await tap(tester, find.text('Women'));
      expect(cards(tester), ['t1']);
      await tap(tester, find.text('Women'));
      await tap(tester, find.text('Men'));
      expect(cards(tester), ['t3']);
      await tap(tester, find.text('Clear'));
      expect(cards(tester), hasLength(3));
    });

    testWidgets('sort by fee, sessions kept and soonest', (tester) async {
      await app().open(tester, '/therapists');
      Future<void> sort(String from, String to) async {
        await tap(tester, find.text(from));
        await tap(tester, find.text(to).last);
      }

      await sort('Name', 'Lowest fee');
      expect(cards(tester), ['t2', 't1', 't3']);
      await sort('Lowest fee', 'Most sessions kept');
      expect(cards(tester), ['t1', 't2', 't3']);
      await sort('Most sessions kept', 'Soonest available');
      expect(cards(tester), ['t2', 't1', 't3']);
    });

    testWidgets('with nobody published yet, says so', (tester) async {
      await TestApp(therapists: const []).open(tester, '/therapists');
      expect(find.textContaining('No therapists are taking bookings right now'), findsOneWidget);
    });

    testWidgets('a profile (A14): badge, session, sessions kept; then the times', (tester) async {
      final a = app();
      await a.open(tester, '/therapists');
      await tap(tester, find.text('Dr. Ayesha Khan'));
      expect(a.location(tester), '/therapists/t1');
      expect(find.text('Consultant psychiatrist'), findsOneWidget);
      expect(find.text('9 years of practice'), findsOneWidget);
      expect(find.text('License verified with PMDC'), findsOneWidget);
      expect(find.text('50 minutes'), findsOneWidget);
      expect(find.text('Rs 3,000'), findsOneWidget);
      expect(find.text('Video call'), findsOneWidget);
      expect(find.text('I help adults with anxiety and low mood.'), findsOneWidget);
      expect(find.textContaining('settled with'), findsNothing);

      await tap(tester, find.text('Keeps 98% of sessions'));
      expect(find.text('Dr. Khan kept 39.5 of 40 sessions as booked in the last 90 days.'), findsOneWidget);
      await tap(tester, find.text('Got it'));

      expect(find.text('Earliest available: tomorrow at 6:00 PM'), findsOneWidget);
      await tap(tester, button('See available times'));
      expect(a.location(tester), '/therapists/t1/book');
    });

    testWidgets('reviews: average, breakdown and the written ones, without names', (tester) async {
      final a = app();
      a.therapistsRepo.reviews = [Review(id: 'r1', stars: 5, text: 'Listened with care.', month: DateTime(2026, 11))];
      await a.open(tester, '/therapists/t1');
      expect(find.text('6 reviews from clients'), findsOneWidget);
      await tap(tester, find.text('See all'));
      expect(find.bySemanticsLabel('5 stars: 4'), findsOneWidget);
      expect(find.text('Listened with care.'), findsOneWidget);
      expect(find.text('November 2026'), findsOneWidget);
      expect(find.text('Verified client · name hidden'), findsOneWidget);
    });

    testWidgets('a new therapist has no score and no reviews yet', (tester) async {
      await app().open(tester, '/therapists/t2');
      expect(find.text('New on EmpathOS'), findsOneWidget);
      expect(find.text('No reviews yet.'), findsOneWidget);
    });

    testWidgets("someone who takes no bookings can be read about, but not booked", (tester) async {
      final a = app();
      await a.open(tester, '/therapists/t3');
      expect(enabled(tester, 'Not taking bookings'), isFalse);
      a.router(tester).go('/therapists/t3/book');
      await tester.pumpAndSettle();
      expect(find.text("This therapist isn't taking bookings right now."), findsOneWidget);
    });

    testWidgets("a hidden profile says it isn't taking bookings", (tester) async {
      await TestApp(therapists: const []).open(tester, '/therapists/t9');
      expect(find.text("This therapist isn't taking bookings right now."), findsOneWidget);
    });

    testWidgets('the list, profile and calendar fit a small phone', (tester) async {
      await tester.runAsync(loadRealFonts);
      final a = app(size: const Size(340, 640));
      await a.open(tester, '/therapists');
      a.router(tester).go('/therapists/t1');
      await tester.pumpAndSettle();
      await tap(tester, find.text('See all'));
      a.router(tester).go('/therapists/t1/book');
      await tester.pumpAndSettle();
      expect(find.text('December 2026'), findsOneWidget);
    });
  });

  group('Booking (M10.2)', () {
    testWidgets('pick a day and time, add a note, and request it', (tester) async {
      final app = TestApp(slots: {
        't1': [s1, s2, s3],
      });
      app.appointmentsRepo.slotStarts['s3'] = s3.start;
      await app.open(tester, '/therapists/t1/book');
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.text('Tomorrow · Fri 4 Dec'), findsOneWidget); // the first day with open times
      expect(enabled(tester, 'Pick a time'), isFalse);

      await tap(tester, find.byKey(const ValueKey('day-12-7')));
      expect(find.text('Mon 7 Dec'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('slot-s3')));
      expect(find.text('50 min video · nothing to pay until Dr. Khan accepts'), findsOneWidget);
      await tap(tester, find.text('Add a note (optional)'));
      await tester.enterText(find.byType(TextField), 'Exam stress');
      await tap(tester, button('Request Mon 7 Dec, 10:00 AM'));
      expect(app.appointmentsRepo.booked, {'therapistId': 't1', 'slotId': 's3', 'note': 'Exam stress'});
      expect(app.location(tester), '/appointments/a-new');
      expect(find.text('Waiting for Dr. Khan'), findsOneWidget);
      expect(find.textContaining('Request sent.'), findsOneWidget);
    });

    testWidgets('the first request explains how booking works; nothing is sent without "I understand"', (tester) async {
      final app = TestApp(bookingRules: false, slots: {
        't1': [s1],
      });
      await app.open(tester, '/therapists/t1/book');
      await tap(tester, find.byKey(const ValueKey('slot-s1')));
      await tap(tester, button('Request tomorrow, 5:00 PM'));
      expect(find.text('You pay to confirm'), findsOneWidget);
      expect(enabled(tester, 'Send request'), isFalse);
      await tap(tester, find.byTooltip('Back'));
      expect(app.appointmentsRepo.calls, isEmpty);
      expect(app.consents.bookingRules.value, isFalse);

      await tap(tester, button('Request tomorrow, 5:00 PM'));
      await tap(tester, find.byKey(const ValueKey('understand')));
      await tap(tester, button('Send request'));
      expect(app.consents.bookingRules.value, isTrue);
      expect(app.appointmentsRepo.calls, ['book s1']);
      expect(app.location(tester), '/appointments/a-new');
    });

    testWidgets("if the time was just taken, the backend's message shows and the choice clears", (tester) async {
      const msg = 'Someone just booked that time. Please pick another.';
      final app = TestApp(slots: {
        't1': [s1, s2],
      });
      app.appointmentsRepo.failNext = const ApiError(409, msg);
      await app.open(tester, '/therapists/t1/book');
      await tap(tester, find.byKey(const ValueKey('slot-s1')));
      await tap(tester, button('Request tomorrow, 5:00 PM'));
      expect(find.text(msg), findsOneWidget);
      expect(tester.widget<SlotButton>(find.byKey(const ValueKey('slot-s1'))).selected, isFalse);
      expect(enabled(tester, 'Pick a time'), isFalse);
      expect(app.location(tester), '/therapists/t1/book');
    });

    testWidgets('a time someone else books is crossed out while you look', (tester) async {
      final app = TestApp(slots: {
        't1': [s1, s2],
      });
      await app.open(tester, '/therapists/t1/book');
      await tap(tester, find.byKey(const ValueKey('slot-s1')));
      app.therapistsRepo.setSlots('t1', [slot('s1', s1.start, booked: true), s2]);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('5:00 PM, taken'), findsOneWidget);
      expect(find.text('That time was just taken. Please pick another.'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('slot-s1')));
      expect(enabled(tester, 'Pick a time'), isFalse);
    });

    testWidgets('months: forward while there are open times, back to this one', (tester) async {
      bool on(String tip) =>
          tester.widget<IconButton>(find.ancestor(of: find.byTooltip(tip), matching: find.byType(IconButton))).onPressed != null;
      await TestApp(slots: {
        't1': [s1, jan],
      }).open(tester, '/therapists/t1/book');
      expect(on('Previous month'), isFalse);
      await tap(tester, find.byTooltip('Next month'));
      expect(find.text('January 2027'), findsOneWidget);
      expect(on('Next month'), isFalse);
      await tap(tester, find.byKey(const ValueKey('day-1-2')));
      expect(find.byKey(const ValueKey('slot-s4')), findsOneWidget);
    });

    testWidgets('asking to reschedule: the booking stays until the therapist agrees', (tester) async {
      final a1 = appt('a1', start: DateTime(2026, 12, 4, 12));
      final app = TestApp(slots: {
        't1': [s2, s3],
      }, appointments: [
        a1,
      ]);
      app.appointmentsRepo.slotStarts['s2'] = s2.start;
      await app.open(tester, '/therapists/t1/book?reschedule=a1');
      expect(
        find.textContaining(findRichText: true, 'Now: tomorrow, 12:00 PM. It stays booked until Dr. Khan agrees to the new time.'),
        findsOneWidget,
      );
      await tap(tester, find.byKey(const ValueKey('slot-s2')));
      expect(find.text('Add a note (optional)'), findsNothing);
      expect(find.text('Free · you can reschedule a booking once'), findsOneWidget);
      expect(find.textContaining('at most'), findsNothing);
      await tap(tester, button('Ask for tomorrow, 6:00 PM'));
      expect(app.appointmentsRepo.calls, ['reschedule a1 s2 100%']);
      expect(app.location(tester), '/appointments/a1');
      expect(find.text('Reschedule to tomorrow, 6:00 PM requested'), findsOneWidget);
    });

    testWidgets('rescheduling late: the refund limit shows before asking, also when it changed meanwhile', (tester) async {
      final app = TestApp(slots: {
        't1': [s2, s3],
      }, appointments: [
        appt('a1', start: DateTime(2026, 12, 4, 12)),
      ]);
      app.appointmentsRepo.slotStarts['s2'] = s2.start;
      app.appointmentsRepo.nextOptions = const [
        ChangeOptions(canCancel: true, canReschedule: true, refund: 3000, percent: 100, why: 'over_24h'),
        ChangeOptions(canCancel: true, canReschedule: true, refund: 1500, percent: 50, why: '24h_to_2h'),
      ];
      await app.open(tester, '/therapists/t1/book?reschedule=a1');
      final limit = find.text("It's less than 24 hours to your session. If Dr. Khan agrees and you cancel the new time "
          "later, you'll get back 50% at most.");
      expect(limit, findsNothing);
      await tap(tester, find.byKey(const ValueKey('slot-s2')));
      app.appointmentsRepo.failNext = const ApiError(409, 'Your refund has changed.');
      await tap(tester, button('Ask for tomorrow, 6:00 PM'));
      expect(find.text('Your refund has changed.'), findsOneWidget);
      expect(limit, findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('slot-s2')));
      await tap(tester, button('Ask for tomorrow, 6:00 PM'));
      expect(app.appointmentsRepo.calls, ['reschedule a1 s2 100%', 'reschedule a1 s2 50%']);
    });

    testWidgets("rescheduling when the refund didn't load: nothing is sent until the limit was shown", (tester) async {
      final app = TestApp(slots: {
        't1': [s2, s3],
      }, appointments: [
        appt('a1', start: DateTime(2026, 12, 4, 12)),
      ]);
      app.appointmentsRepo.slotStarts['s2'] = s2.start;
      app.appointmentsRepo.nextOptions = const [
        ChangeOptions(canCancel: true, canReschedule: true, refund: 1500, percent: 50, why: '24h_to_2h'),
      ];
      app.appointmentsRepo.failNext = const ApiError(500, 'Something went wrong.');
      await app.open(tester, '/therapists/t1/book?reschedule=a1');
      await tap(tester, find.byKey(const ValueKey('slot-s2')));
      await tap(tester, button('Ask for tomorrow, 6:00 PM'));
      expect(app.appointmentsRepo.calls, isEmpty);
      expect(find.textContaining('50% at most'), findsOneWidget);
      await tap(tester, button('Ask for tomorrow, 6:00 PM'));
      expect(app.appointmentsRepo.calls, ['reschedule a1 s2 50%']);
    });

    testWidgets('no open times', (tester) async {
      await TestApp().open(tester, '/therapists/t1/book');
      expect(find.text('No open times in the next four weeks. Please check again later.'), findsOneWidget);
    });
  });
}
