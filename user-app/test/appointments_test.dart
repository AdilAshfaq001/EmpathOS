import 'package:empathos_app/data/api.dart';
import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/features/appointments/appointment_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// Now is Thursday 3 December, 4:00 PM. Sessions are with Dr. Ayesha Khan for Rs 3,000.
void main() {
  final fri = DateTime(2026, 12, 4, 18); // 26 hours away
  final sat = slot('s5', DateTime(2026, 12, 5, 17));
  final sun = slot('s6', DateTime(2026, 12, 6, 11, 30));

  final inFive = appt('a1', start: testNow.add(const Duration(minutes: 5)));
  final pending = appt('a2', start: fri, status: ApptStatus.pending, replyBy: DateTime(2026, 12, 4, 16));
  final accepted = appt('a3', start: DateTime(2026, 12, 6, 18), status: ApptStatus.accepted, payBy: DateTime(2026, 12, 4, 4));
  final offered =
      appt('a4', start: fri, status: ApptStatus.offered, offer: [sat, sun], offerNote: 'Could we do the weekend?');
  final booked = appt('a5', start: fri);
  final done = appt('a6', start: DateTime(2026, 12, 1, 17), status: ApptStatus.completed);
  final cancelled = appt(
    'a7',
    start: DateTime(2026, 11, 20, 17),
    status: ApptStatus.cancelled,
    closedReason: 'cancelled',
    cancelledBy: 'user',
  );

  List<String> shown(WidgetTester tester) =>
      tester.widgetList<AppointmentCard>(find.byType(AppointmentCard)).map((c) => c.appointment.id).toList();

  Future<TestApp> open(WidgetTester tester, Appointment a, {Size size = const Size(800, 1280)}) async {
    final app = TestApp(appointments: [a], size: size);
    await app.open(tester, '/appointments/${a.id}');
    return app;
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  group('My sessions', () {
    final all = [done, booked, pending, cancelled, accepted, inFive];

    testWidgets('what waits for the client comes first, then soonest; each says where it stands', (tester) async {
      await TestApp(appointments: all).open(tester, '/appointments');
      expect(shown(tester), ['a3', 'a1', 'a5', 'a2']);
      expect(find.text('Pay by 4:00 AM'), findsOneWidget);
      expect(find.text('Waiting for reply'), findsOneWidget);
      expect(find.text('Booked'), findsOneWidget);
      expect(find.byTooltip('Therapists, 1 waiting for you'), findsOneWidget);
    });

    testWidgets('Past: latest first; it can be linked to', (tester) async {
      await TestApp(appointments: all).open(tester, '/appointments?tab=past');
      expect(shown(tester), ['a6', 'a7']);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('You cancelled'), findsOneWidget);
      await tap(tester, find.text('Upcoming'));
      expect(shown(tester), hasLength(4));
    });

    testWidgets('Join on a card goes to the pre-call check; the card opens the session', (tester) async {
      final app = TestApp(appointments: all);
      await app.open(tester, '/appointments');
      await tap(tester, find.widgetWithText(FilledButton, 'Join'));
      expect(app.location(tester), '/appointments/a1/precall');
      app.router(tester).go('/appointments');
      await tester.pumpAndSettle();
      await tap(tester, find.text('Sun 6 Dec, 6:00 PM'));
      expect(app.location(tester), '/appointments/a3');
    });

    testWidgets('an empty list leads to the therapists', (tester) async {
      final app = TestApp();
      await app.open(tester, '/appointments');
      expect(find.text('No upcoming sessions'), findsOneWidget);
      await tap(tester, find.widgetWithText(OutlinedButton, 'Find a therapist'));
      expect(app.location(tester), '/therapists');
    });
  });

  group('the bottom bar', () {
    testWidgets('switches between Home, Journal, Therapists and Me', (tester) async {
      final app = TestApp();
      await app.open(tester, '/');
      for (final (label, path) in [('Journal', '/journal'), ('Therapists', '/therapists'), ('Me', '/me'), ('Home', '/')]) {
        await tap(tester, find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
        expect(app.location(tester), path);
        expect(find.byType(NavigationBar), findsOneWidget);
      }
    });

    testWidgets('Therapists opens on My sessions when something waits for the client', (tester) async {
      final app = TestApp(appointments: [accepted]);
      await app.open(tester, '/');
      expect(find.text('Waiting for you'), findsOneWidget);
      await tap(tester, find.descendant(of: find.byType(NavigationBar), matching: find.text('Therapists')));
      expect(app.location(tester), '/appointments');
    });

    testWidgets('Home shows the next session', (tester) async {
      final app = TestApp(appointments: [booked, done]);
      await app.open(tester, '/');
      expect(find.text('Hello, Sana'), findsOneWidget);
      expect(find.text('Next session'), findsOneWidget);
      expect(find.text('1 upcoming'), findsOneWidget);
      await tap(tester, find.text('My sessions'));
      expect(app.location(tester), '/appointments');
    });

    testWidgets('Me has how booking works', (tester) async {
      final app = TestApp();
      await app.open(tester, '/me');
      expect(find.text('Sana Ali'), findsOneWidget);
      await tap(tester, find.text('How booking works'));
      expect(app.location(tester), '/me/booking');
      await tap(tester, find.text('Cancelling'));
      expect(find.text('24 to 2 hrs before'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
    });
  });

  group('a new booking', () {
    testWidgets('waiting: reply by when, and it can be withdrawn after asking', (tester) async {
      final app = await open(tester, pending);
      expect(find.text('Waiting for Dr. Khan'), findsOneWidget);
      expect(find.text('Reply by tomorrow, 4:00 PM'), findsOneWidget);
      expect(find.text('Join call'), findsNothing);
      await tap(tester, find.text('Withdraw request'));
      await tap(tester, find.text('Keep request'));
      expect(app.appointmentsRepo.calls, isEmpty);
      await tap(tester, find.text('Withdraw request'));
      await tap(tester, find.text('Withdraw'));
      expect(app.appointmentsRepo.calls, ['withdraw a2']);
      expect(find.text('You withdrew this request'), findsOneWidget);
      expect(find.text('Nothing was charged.'), findsOneWidget);
    });

    testWidgets('other times offered: pick one, then it waits for payment', (tester) async {
      final app = await open(tester, offered);
      expect(find.text('Dr. Khan suggested other times'), findsOneWidget);
      expect(find.text('Could we do the weekend?'), findsOneWidget);
      expect(enabled(tester, 'Pick a time'), isFalse);
      expect(find.text('Evening · 50 min video'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('choice-s5')));
      await tap(tester, button('Choose Sat 5 Dec, 5:00 PM'));
      expect(app.appointmentsRepo.calls, ['pick a4 s5']);
      expect(find.text('Dr. Khan accepted your request'), findsOneWidget);
      expect(find.text('Pay Rs 3,000'), findsOneWidget);
    });

    testWidgets('none of the offered times work', (tester) async {
      final app = await open(tester, offered);
      await tap(tester, find.text('None of these work'));
      await tap(tester, find.text('Close request'));
      expect(app.appointmentsRepo.calls, ['decline a4']);
      expect(find.text('Request closed'), findsOneWidget);
    });

    testWidgets('accepted: pay in the demo screen, then it is booked', (tester) async {
      final app = await open(tester, accepted);
      expect(find.text('Pay by tomorrow, 4:00 AM to lock in your session.'), findsOneWidget);
      expect(find.text('12 hrs left'), findsOneWidget);
      await tap(tester, button('Pay Rs 3,000'));
      expect(app.location(tester), '/appointments/a3/pay');
      expect(find.text('Demo payment, no real money'), findsOneWidget);
      await tap(tester, button('Pay Rs 3,000'));
      expect(app.appointmentsRepo.calls, ['pay a3 3000']);
      expect(app.location(tester), '/appointments/a3');
      expect(find.text("You're booked"), findsOneWidget);
    });

    testWidgets('a payment the backend refuses shows why', (tester) async {
      final app = await open(tester, accepted);
      app.appointmentsRepo.failNext = const ApiError(409, 'The time to pay has passed.');
      await tap(tester, button('Pay Rs 3,000'));
      await tap(tester, button('Pay Rs 3,000'));
      expect(find.text('The time to pay has passed.'), findsOneWidget);
    });
  });

  group('a booked session', () {
    testWidgets('before the window: Join is off and says when it opens', (tester) async {
      await open(tester, appt('a1', start: DateTime(2026, 12, 3, 18), note: 'Exam stress'));
      expect(find.text('Today, 6:00 PM'), findsOneWidget);
      expect(find.text('Dr. Ayesha Khan · Video session'), findsOneWidget);
      expect(find.text('In 2 hrs'), findsOneWidget);
      expect(enabled(tester, 'Join call'), isFalse);
      expect(find.text('Opens at 5:50 PM'), findsOneWidget);
    });

    testWidgets('a demo booking can be joined long before it starts', (tester) async {
      await open(tester, appt('a1', start: DateTime(2026, 12, 5, 18), joinAnytime: true));
      expect(enabled(tester, 'Join call'), isTrue);
    });

    testWidgets('the card on top opens the therapist and this booking, then the full profile', (tester) async {
      final app = await open(
        tester,
        appt('a1', start: DateTime(2026, 12, 3, 18), note: 'Exam stress', bookedAt: DateTime(2026, 12, 1, 9)),
      );
      await tap(tester, find.text('Today, 6:00 PM'));
      expect(find.text('Your therapist'), findsOneWidget);
      expect(find.text('Tue 1 Dec'), findsOneWidget);
      expect(find.text('Paid Rs 3,000'), findsOneWidget);
      expect(find.text('Your note: “Exam stress”'), findsOneWidget);
      expect(find.text('License verified with PMDC'), findsOneWidget);
      await tap(tester, find.text('Open full profile'));
      expect(find.text('Session details'), findsOneWidget);
      await tap(tester, find.byTooltip('Back'));
      expect(app.location(tester), '/appointments/a1');
    });

    testWidgets('the Safety Hub is one tap away', (tester) async {
      await open(tester, booked);
      await tap(tester, find.byTooltip('Safety Hub'));
      expect(find.text('Rescue 1122'), findsOneWidget);
    });

    testWidgets('in the window: Join opens the pre-call check', (tester) async {
      final app = await open(tester, inFive);
      expect(find.text('This call is not recorded.'), findsOneWidget);
      await tap(tester, button('Join call'));
      expect(app.location(tester), '/appointments/a1/precall');
    });

    testWidgets('once it has started it can only be joined', (tester) async {
      await open(tester, appt('a1', start: DateTime(2026, 12, 3, 15, 55)));
      expect(find.text('Your session is on now'), findsOneWidget);
      expect(enabled(tester, 'Join call'), isTrue);
      expect(find.text('Reschedule'), findsNothing);
      expect(find.text('Cancel'), findsNothing);
    });

    testWidgets('In progress: Rejoin', (tester) async {
      await open(tester, appt('a1', start: DateTime(2026, 12, 3, 15, 40), status: ApptStatus.inProgress));
      expect(enabled(tester, 'Rejoin call'), isTrue);
      expect(find.text('Cancel'), findsNothing);
    });

    testWidgets('cancelling shows the exact amount and why before anything happens', (tester) async {
      final app = await open(tester, booked);
      app.appointmentsRepo.nextOptions = [
        ChangeOptions(
          canCancel: true,
          canReschedule: true,
          refund: 1500,
          percent: 50,
          why: '24h_to_2h',
          timeline: [
            RefundStep(until: DateTime(2026, 12, 4, 16), percent: 50, refund: 1500),
            RefundStep(until: fri, percent: 0, refund: 0),
          ],
        ),
      ];
      await tap(tester, find.text('Cancel'));
      expect(find.text('Rs 1,500'), findsOneWidget);
      expect(find.text('50% back · 24 to 2 hrs before'), findsOneWidget);
      await tap(tester, find.text('Why this amount?'));
      expect(find.text('Until tomorrow, 4:00 PM'), findsOneWidget);
      expect(find.text('Until the session starts'), findsOneWidget);
      await tap(tester, find.text('Keep my session'));
      expect(app.appointmentsRepo.calls, isEmpty);

      await tap(tester, find.text('Cancel'));
      await tap(tester, find.text('Cancel and get Rs 1,500 back'));
      expect(app.appointmentsRepo.calls, ['cancel a5 1500']);
      expect(find.text('You cancelled'), findsOneWidget);
      expect(
        find.text('Your Rs 1,500 refund is on its way back to your Easypaisa. It arrives by Thu 10 Dec.'),
        findsOneWidget,
      );
    });

    testWidgets('if the amount changed meanwhile, nothing is cancelled and the new amount shows', (tester) async {
      final app = await open(tester, booked);
      app.appointmentsRepo.nextOptions = const [
        ChangeOptions(canCancel: true, refund: 3000, percent: 100, why: 'over_24h'),
        ChangeOptions(canCancel: true, refund: 1500, percent: 50, why: '24h_to_2h'),
      ];
      await tap(tester, find.text('Cancel'));
      app.appointmentsRepo.failNext = const ApiError(409, "The amount has changed: you'd now get Rs 1,500 back.");
      await tester.tap(find.text('Cancel and get Rs 3,000 back'));
      // the refusal, then the reload
      await tester.pumpAndSettle();
      expect(find.text("The amount has changed: you'd now get Rs 1,500 back."), findsOneWidget);
      expect(find.text('Cancel and get Rs 1,500 back'), findsOneWidget);
      expect(app.appointmentsRepo['a5']!.status, ApptStatus.confirmed);
    });

    testWidgets('after a late reschedule, the cancel sheet says why it is 50%', (tester) async {
      final app = await open(tester, booked);
      app.appointmentsRepo.nextOptions = const [ChangeOptions(canCancel: true, refund: 1500, percent: 50, why: 'capped')];
      await tap(tester, find.text('Cancel'));
      expect(find.text('50% back · you rescheduled less than 24 hrs before'), findsOneWidget);
    });

    testWidgets('cancelling late is without a refund, and says so on the button', (tester) async {
      final app = await open(tester, booked);
      app.appointmentsRepo.nextOptions = const [ChangeOptions(canCancel: true, why: 'under_2h')];
      await tap(tester, find.text('Cancel'));
      expect(find.text('Reschedule instead, free'), findsNothing);
      await tap(tester, find.text('Cancel without refund'));
      expect(find.text('No refund for this one.'), findsOneWidget);
    });

    testWidgets('reschedule instead of cancelling', (tester) async {
      final app = await open(tester, booked);
      await tap(tester, find.text('Cancel'));
      await tap(tester, find.text('Reschedule instead, free'));
      expect(app.router(tester).state.uri.toString(), '/therapists/t1/book?reschedule=a5');
    });

    testWidgets("when it can't be rescheduled, the backend's reason shows, with cancel as the way out", (tester) async {
      final app = await open(tester, booked);
      app.appointmentsRepo.nextOptions = const [
        ChangeOptions(canCancel: true, rescheduleBlocked: "You've already rescheduled this session once."),
      ];
      await tap(tester, find.text('Reschedule'));
      expect(find.text("You've already rescheduled this session once."), findsOneWidget);
      await tap(tester, find.text('Cancel instead'));
      expect(find.text('Cancel this session?'), findsOneWidget);
    });
  });

  group('an open reschedule', () {
    final asked = copy(
      booked,
      change: Change(byClient: true, offered: false, slots: [sat], replyBy: DateTime(2026, 12, 4, 4), percent: 100),
    );

    testWidgets("the client's request: the booking stays, and it can be withdrawn", (tester) async {
      final app = await open(tester, asked);
      expect(find.text('Reschedule to Sat 5 Dec, 5:00 PM requested'), findsOneWidget);
      expect(
        find.text('Dr. Khan replies by tomorrow, 4:00 AM. Until then, your current time stays.'),
        findsOneWidget,
      );
      await tap(tester, find.text('Withdraw request'));
      expect(app.appointmentsRepo.calls, ['withdraw a5']);
      expect(find.text("You're booked"), findsOneWidget);
    });

    testWidgets('the therapist counters: pick a time or keep the original', (tester) async {
      final counter = copy(booked, change: Change(byClient: true, offered: true, slots: [sat, sun], percent: 100));
      final app = await open(tester, counter);
      expect(find.textContaining('Your session stays at tomorrow, 6:00 PM until you pick one.'), findsOneWidget);
      await tap(tester, find.text('Keep my original time'));
      expect(app.appointmentsRepo.calls, ['decline a5']);
      expect(find.text("You're booked"), findsOneWidget);
    });

    final moving = copy(
      booked,
      change: Change(byClient: false, offered: true, slots: [sat, sun], note: 'A hospital duty came up.'),
    );

    testWidgets('the therapist needs to move it: pick a new time', (tester) async {
      final app = await open(tester, moving);
      expect(find.text('Dr. Khan needs to reschedule this session'), findsOneWidget);
      expect(find.text('A hospital duty came up.'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('choice-s6')));
      await tap(tester, button('Reschedule to Sun 6 Dec, 11:30 AM'));
      expect(app.appointmentsRepo.calls, ['pick a5 s6']);
      expect(find.text('Session rescheduled.'), findsOneWidget);
    });

    testWidgets('or take a full refund', (tester) async {
      final app = await open(tester, moving);
      await tap(tester, find.text('None work, refund me'));
      expect(find.text("You'll get your full Rs 3,000 back within 5 working days."), findsOneWidget);
      await tap(tester, find.text('Cancel and refund me'));
      expect(app.appointmentsRepo.calls, ['decline a5']);
      expect(find.text('Session cancelled'), findsOneWidget);
    });

    testWidgets("after the therapist couldn't move it, the locked rate and its deadline show", (tester) async {
      await open(tester, appt('a5', start: fri, lockedPercent: 100, lockedUntil: DateTime(2026, 12, 3, 18)));
      expect(find.text("Dr. Khan couldn't reschedule it"), findsOneWidget);
      await tap(tester, find.text('Cancel instead (full refund until 6:00 PM)'));
      expect(find.text('Cancel this session?'), findsOneWidget);
    });

    testWidgets("why the therapist couldn't move it stays on the page, also after the locked rate ends", (tester) async {
      await open(tester, appt('a5', start: fri, moveRejectMessage: "I'm away that week"));
      expect(find.text("Dr. Khan couldn't reschedule it"), findsOneWidget);
      expect(find.text("I'm away that week"), findsOneWidget);
    });

    testWidgets('moved: the new time, and what it was', (tester) async {
      await open(tester, appt('a5', start: sat.start, previousStart: fri, movedBy: 'user'));
      expect(find.textContaining('Dr. Khan accepted your new time.'), findsOneWidget);
      expect(find.text('Was tomorrow, 6:00 PM'), findsOneWidget);
    });
  });

  group('how it ended', () {
    final refunded = Money(paid: 3000, refund: 3000, refundBy: DateTime(2026, 12, 10));

    testWidgets('the therapist cancelled: refund, who else is free with one-tap rebooking, and the Safety Hub',
        (tester) async {
      final app = TestApp(
        therapists: const [ayesha, sara],
        slots: {
          't2': [slot('x1', DateTime(2026, 12, 4, 19)), slot('x2', DateTime(2026, 12, 7, 9))],
        },
        appointments: [
          appt(
            'a1',
            start: fri,
            status: ApptStatus.cancelled,
            closedReason: 'cancelled',
            cancelledBy: 'therapist',
            cancelReason: 'Unwell',
            money: refunded,
          ),
        ],
      );
      app.appointmentsRepo.free = [
        FreeAround(
          therapistId: 't2',
          name: 'Sara Malik',
          title: '',
          fee: 2500,
          slotId: 'x1',
          start: DateTime(2026, 12, 4, 19),
        ),
      ];
      await app.open(tester, '/appointments/a1');
      expect(find.text("Dr. Khan had to cancel. We're sorry."), findsOneWidget);
      expect(find.text('Unwell'), findsOneWidget);
      expect(find.text('Your Rs 3,000 is on its way back to your Easypaisa. It arrives by Thu 10 Dec.'), findsOneWidget);
      expect(find.text('Free around the same time'), findsOneWidget);
      await tap(tester, find.text('Need support right now?'));
      expect(find.text('Rescue 1122'), findsOneWidget);
      await tester.tapAt(const Offset(400, 20));
      await tester.pumpAndSettle();

      await tap(tester, find.byKey(const ValueKey('rebook-t2')));
      expect(app.location(tester), '/therapists/t2/book');
      await tap(tester, button('Request tomorrow, 7:00 PM')); // already picked
      expect(app.appointmentsRepo.booked, {'therapistId': 't2', 'slotId': 'x1', 'note': ''});
    });

    for (final (name, a, title, text) in [
      (
        'declined',
        appt('a1', start: fri, status: ApptStatus.rejected, closedReason: 'declined', rejectMessage: 'I am away'),
        "Dr. Khan couldn't take this time",
        'Nothing was charged.',
      ),
      (
        'no answer',
        appt('a1', start: fri, status: ApptStatus.cancelled, closedReason: 'no_answer', cancelledBy: 'system'),
        'No reply in time',
        'Nothing was charged.',
      ),
      (
        'not paid',
        appt('a1', start: fri, status: ApptStatus.cancelled, closedReason: 'unpaid', cancelledBy: 'system'),
        'Not paid in time',
        'The time was released. Nothing was charged.',
      ),
      (
        'missed by the client',
        appt('a1', start: fri, status: ApptStatus.noShow, noShowBy: 'user', money: const Money(paid: 3000)),
        'You missed this session',
        "Missed sessions aren't refunded.",
      ),
      (
        'missed by the therapist',
        appt('a1', start: fri, status: ApptStatus.noShow, noShowBy: 'therapist', money: refunded),
        "Dr. Khan didn't join. We're sorry.",
        'Your Rs 3,000 is on its way back to your Easypaisa. It arrives by Thu 10 Dec.',
      ),
      (
        'nobody came',
        appt('a1', start: fri, status: ApptStatus.noShow, noShowBy: 'both', money: refunded),
        'Nobody joined this session',
        'Your Rs 3,000 is on its way back to your Easypaisa. It arrives by Thu 10 Dec.',
      ),
    ]) {
      testWidgets('$name: what happened to the booking and the money', (tester) async {
        final app = await open(tester, a);
        expect(find.text(title), findsOneWidget);
        expect(find.text(text), findsOneWidget);
        expect(find.text('Join call'), findsNothing);
        await tap(tester, find.text('Book another time'));
        expect(app.location(tester), '/therapists/t1');
      });
    }

    testWidgets('completed: leave a review, or book again', (tester) async {
      final app = await open(tester, done);
      expect(find.text('Session completed'), findsOneWidget);
      expect(find.text('Book again'), findsOneWidget);
      await tap(tester, button('Leave a review'));
      expect(app.location(tester), '/appointments/a6/rate');
    });

    testWidgets("a session that isn't there", (tester) async {
      await TestApp().open(tester, '/appointments/nope');
      expect(find.text("This session couldn't be found."), findsOneWidget);
    });
  });

  // A layout overflow fails a widget test by itself.
  testWidgets('every state fits a small phone', (tester) async {
    await tester.runAsync(loadRealFonts);
    for (final a in [
      pending,
      offered,
      accepted,
      booked,
      inFive,
      done,
      copy(booked, change: Change(byClient: false, offered: true, slots: [sat, sun], note: 'A hospital duty came up.')),
      copy(booked, change: Change(byClient: true, offered: false, slots: [sat], replyBy: fri, percent: 50)),
    ]) {
      final app = await open(tester, a, size: const Size(340, 640));
      if (a.status == ApptStatus.accepted) {
        app.router(tester).go('/appointments/${a.id}/pay');
        await tester.pumpAndSettle();
      }
      if (a.id == 'a5' && a.change == null) {
        await tap(tester, find.text('Cancel'));
        expect(find.text('Keep my session'), findsOneWidget);
      }
      app.router(tester).go('/appointments');
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }
  });
}
