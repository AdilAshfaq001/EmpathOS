import 'package:empathos_app/data/api.dart';
import 'package:empathos_app/data/models.dart';
import 'package:empathos_app/features/call/call_screen.dart';
import 'package:empathos_app/features/call/call_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  // Now is 4:00 PM; this session starts at 4:05, so Join is open.
  final ready = appt('a1', start: DateTime(2026, 12, 3, 16, 5), status: ApptStatus.ready);
  final live = appt('a1', start: DateTime(2026, 12, 3, 15, 30), status: ApptStatus.inProgress);

  group('Pre-call check (A17)', () {
    testWidgets('camera preview and mic start; the not-recorded notice must be accepted before joining',
        (tester) async {
      disableAnimations(tester);
      final app = TestApp(appointments: [ready]);
      await app.open(tester, '/appointments/a1/precall');
      expect(app.preview.log, ['camera true', 'mic true']);
      expect(find.byKey(const Key('preview-video')), findsOneWidget);
      expect(find.text('Camera on'), findsOneWidget);
      // The whole picture shows: the box has the camera's shape (3:4 upright), not a wide strip.
      final box = tester.getSize(find.byKey(const ValueKey('camera-preview')));
      expect(box.height / box.width, closeTo(4 / 3, 0.01));
      expect(find.text('This call is not recorded'), findsOneWidget);
      expect(enabled(tester, 'Join call'), isFalse);

      await tester.tap(find.byKey(const ValueKey('call-notice')));
      await tester.pump();
      expect(enabled(tester, 'Join call'), isTrue);
      await tester.tap(button('Join call'));
      await tester.pumpAndSettle();
      expect(app.consents.accepted, {'t1'});
      expect(app.preview.log.last, 'stop'); // the camera is freed for the call
      expect(app.location(tester), '/appointments/a1/call');
      expect(app.session.startedWith, (mic: true, camera: true));
    });

    testWidgets('the notice is asked once per therapist', (tester) async {
      await TestApp(appointments: [ready], noticeAcceptedFor: ['t1']).open(tester, '/appointments/a1/precall');
      expect(find.byKey(const ValueKey('call-notice')), findsNothing);
      expect(enabled(tester, 'Join call'), isTrue);
    });

    testWidgets('joining with the camera off', (tester) async {
      disableAnimations(tester);
      final app = TestApp(appointments: [ready], noticeAcceptedFor: ['t1']);
      await app.open(tester, '/appointments/a1/precall');
      await tester.tap(find.widgetWithText(SwitchListTile, 'Camera'));
      await tester.pumpAndSettle();
      expect(app.preview.log, contains('camera false'));
      expect(find.text('Join with the camera off'), findsOneWidget);
      expect(find.byKey(const Key('preview-video')), findsNothing);
      await tester.tap(button('Join call'));
      await tester.pumpAndSettle();
      expect(app.session.startedWith, (mic: true, camera: false));
    });

    testWidgets('without camera permission you can still join with audio', (tester) async {
      disableAnimations(tester);
      final app = TestApp(appointments: [ready], noticeAcceptedFor: ['t1'], camera: false);
      await app.open(tester, '/appointments/a1/precall');
      expect(app.preview.log, ['mic true']);
      expect(find.text('Camera access is off. You can still join with audio, or allow it in Settings.'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Camera')).onChanged, isNull);
      await tester.tap(find.text('Open settings'));
      expect(app.media.settingsOpened, 1);
      await tester.tap(button('Join call'));
      await tester.pumpAndSettle();
      expect(app.session.startedWith, (mic: true, camera: false));
    });

    testWidgets('too early to join', (tester) async {
      final app = TestApp(appointments: [appt('a1', start: DateTime(2026, 12, 3, 17))], noticeAcceptedFor: ['t1']);
      await app.open(tester, '/appointments/a1/precall');
      expect(enabled(tester, 'Join call'), isFalse);
      expect(find.text('You can join from 4:50 PM.'), findsOneWidget);
    });
  });

  group('Waiting room (A18) and call (M17)', () {
    Future<TestApp> openCall(
      WidgetTester tester, {
      Appointment? appointment,
      CallStart start = const CallStart(),
      void Function(FakeCallSession s)? onStart,
    }) async {
      disableAnimations(tester);
      final app = TestApp(appointments: [appointment ?? ready], onCallStart: onStart);
      await app.open(tester, '/appointments/a1/call', extra: start);
      return app;
    }

    void inCall(FakeCallSession s) => s
      ..phase = CallPhase.inCall
      ..startedAt = DateTime.now();

    testWidgets('waits for the therapist, then their video fills the screen with yours in the corner',
        (tester) async {
      final app = await openCall(tester, start: const CallStart(mic: false, camera: true));
      expect(app.session.startedWith, (mic: false, camera: true));
      expect(find.text('Dr. Ayesha Khan will join shortly'), findsOneWidget);
      expect(find.textContaining('ot recorded'), findsNothing); // said before joining, not in the call
      expect(find.text('Safety Hub'), findsOneWidget);
      expect(find.byTooltip('Unmute'), findsOneWidget); // joined muted
      expect(find.text('You can leave and rejoin anytime. Your therapist ends the session.'), findsOneWidget);

      app.session.therapistJoins();
      await tester.pump();
      expect(find.byKey(const Key('remote-video')), findsOneWidget);
      expect(find.byKey(const Key('local-video')), findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel("Dr. Ayesha Khan's video"), findsOneWidget);
      expect(find.bySemanticsLabel('Your video'), findsOneWidget);
      semantics.dispose();
      expect(find.textContaining(RegExp(r'^\d\d:\d\d$')), findsOneWidget); // the session timer
    });

    testWidgets("the therapist's camera off shows their initials", (tester) async {
      final app = await openCall(tester, onStart: inCall);
      app.session.emit((s) => s.otherVideoOn = false);
      await tester.pump();
      expect(find.text("Dr. Ayesha Khan's camera is off"), findsOneWidget);
      expect(find.byKey(const Key('remote-video')), findsNothing);
    });

    testWidgets('mute, camera and flip; flip needs the camera on', (tester) async {
      final app = await openCall(tester, onStart: inCall);
      await tester.tap(find.byTooltip('Mute'));
      await tester.pump();
      expect(find.byTooltip('Unmute'), findsOneWidget);
      await tester.tap(find.byTooltip('Camera off'));
      await tester.pump();
      expect(find.byKey(const Key('local-video')), findsNothing);
      await tester.tap(find.byTooltip('Flip'));
      await tester.pump();
      expect(app.session.log, ['mic false', 'camera false']); // flip did nothing
      await tester.tap(find.byTooltip('Camera on'));
      await tester.pump();
      await tester.tap(find.byTooltip('Flip'));
      await tester.pump();
      expect(app.session.log, ['mic false', 'camera false', 'camera true', 'flip']);
    });

    testWidgets('reconnecting and a weak connection show banners; audio only can be switched back',
        (tester) async {
      final app = await openCall(tester, onStart: inCall);
      app.session.emit((s) => s.reconnecting = true);
      await tester.pump();
      expect(find.text('Reconnecting…'), findsOneWidget);

      app.session.emit((s) => s
        ..reconnecting = false
        ..weakConnection = true);
      await tester.pump();
      expect(find.text('Reconnecting…'), findsNothing);
      expect(find.text('Your connection is weak.'), findsOneWidget);
      await tester.tap(find.text('Switch to audio only'));
      await tester.pump();
      expect(app.session.log, ['audioOnly true']);
      expect(find.text('Audio only'), findsWidgets);
      expect(find.byKey(const Key('remote-video')), findsNothing);

      await tester.tap(find.text('Turn video back on'));
      await tester.pump();
      expect(app.session.log, ['audioOnly true', 'audioOnly false']);
      expect(find.byKey(const Key('remote-video')), findsOneWidget);
    });

    testWidgets('no banners during the call: notifications wait, unread, in the list', (tester) async {
      final app = await openCall(tester, onStart: inCall);
      app.notificationsRepo.arrive(note('n1', 'appointment_reminder',
          {'appointmentId': 'a1', 'kind': 'soon', 'mode': 'online', 'with': 'Dr. Ayesha Khan', 'when': 'Thu 3 Dec · 4:05 PM'}));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('banner')), findsNothing);
      expect(app.notificationsRepo.read, isEmpty);
    });

    testWidgets('if the therapist drops out, the waiting room says they left', (tester) async {
      final app = await openCall(tester, onStart: inCall);
      app.session.emit((s) => s
        ..phase = CallPhase.waiting
        ..otherLeft = true);
      await tester.pumpAndSettle();
      expect(find.text('Dr. Ayesha Khan left the call'), findsOneWidget);
      expect(find.textContaining('Waiting for them to come back.'), findsOneWidget);
    });

    testWidgets('leaving asks first; afterwards the appointment offers Rejoin', (tester) async {
      final app = await openCall(tester, appointment: live, onStart: inCall);
      await tester.tap(find.byTooltip('Leave'));
      await tester.pumpAndSettle();
      expect(find.text('Leave the call?'), findsOneWidget);
      await tester.tap(find.text('Stay'));
      await tester.pumpAndSettle();
      expect(app.session.log, isEmpty);

      await tester.tap(find.byTooltip('Leave'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Leave'));
      await tester.pumpAndSettle();
      expect(app.session.log, ['leave']);
      expect(app.location(tester), '/appointments/a1');
      expect(enabled(tester, 'Rejoin call'), isTrue);
      expect(app.session.disposed, isTrue);
    });

    testWidgets('the back button asks before leaving', (tester) async {
      await openCall(tester, onStart: inCall);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Leave the call?'), findsOneWidget);
    });

    testWidgets('when the therapist ends the session: "Session ended", then the rating', (tester) async {
      final app = await openCall(tester, appointment: live, onStart: inCall);
      app.appointmentsRepo.put(copy(live, status: ApptStatus.completed));
      await tester.pump();
      expect(app.session.log, ['endedElsewhere']);
      expect(find.text('Session ended'), findsOneWidget);
      expect(find.text('Dr. Ayesha Khan ended the session.'), findsOneWidget);
      await tester.pump(endedPause);
      await tester.pumpAndSettle();
      expect(app.location(tester), '/appointments/a1/rate');
      expect(find.text('How did the session feel?'), findsOneWidget);
    });

    group('the therapist asks to end early', () {
      final asked = copy(live, endRequest: EndRequest(state: 'asked', until: testNow.add(const Duration(minutes: 1))));

      testWidgets('the client is asked in the call; yes ends it', (tester) async {
        final app = await openCall(tester, appointment: live, onStart: inCall);
        expect(find.textContaining('would like to end the session'), findsNothing);
        app.appointmentsRepo.put(asked);
        await tester.pump();
        expect(find.text('Dr. Ayesha Khan would like to end the session now. Is that okay?'), findsOneWidget);
        expect(find.textContaining('No answer in 60 s counts as no.'), findsOneWidget);
        await tester.tap(button('Yes, end it'));
        await tester.pump();
        expect(app.appointmentsRepo.calls, ['end-answer a1 true']);
        expect(find.text('Session ended'), findsOneWidget);
        expect(find.text('You agreed to end the session early.'), findsOneWidget);
        await tester.pump(endedPause);
        await tester.pumpAndSettle();
        expect(app.location(tester), '/appointments/a1/rate');
      });

      testWidgets('no keeps the call going', (tester) async {
        final app = await openCall(tester, appointment: live, onStart: inCall);
        app.appointmentsRepo.put(asked);
        await tester.pump();
        await tester.tap(button('No, continue'));
        await tester.pump();
        expect(app.appointmentsRepo.calls, ['end-answer a1 false']);
        expect(find.textContaining('would like to end the session'), findsNothing);
        expect(find.text('Session ended'), findsNothing);
        expect(app.session.log, isNot(contains('endedElsewhere')));
      });

      testWidgets('a request whose minute has passed is not shown', (tester) async {
        final app = await openCall(tester, appointment: live, onStart: inCall);
        app.appointmentsRepo.put(copy(live, endRequest: EndRequest(state: 'asked', until: testNow)));
        await tester.pump();
        expect(find.textContaining('would like to end the session'), findsNothing);
      });

      testWidgets('a refused answer says why and keeps the call', (tester) async {
        final app = await openCall(tester, appointment: live, onStart: inCall);
        app.appointmentsRepo.failNext = const ApiError(409, 'This request has already been answered.');
        app.appointmentsRepo.put(asked);
        await tester.pump();
        await tester.tap(button('Yes, end it'));
        await tester.pump();
        expect(find.text('This request has already been answered.'), findsOneWidget);
        expect(find.text('Session ended'), findsNothing);
      });
    });

    testWidgets('a closed room also ends it', (tester) async {
      final app = await openCall(tester, onStart: inCall);
      app.session.emit((s) => s.phase = CallPhase.ended);
      await tester.pump();
      expect(find.text('Session ended'), findsOneWidget);
      await tester.pump(endedPause);
      await tester.pumpAndSettle();
      expect(app.location(tester), '/appointments/a1/rate');
    });

    testWidgets('removed from the call: explained, then back to the appointment', (tester) async {
      const why = 'You joined this session from another device, so it ended here.';
      final app = await openCall(tester, onStart: inCall);
      app.session.emit((s) => s
        ..phase = CallPhase.removed
        ..message = why);
      await tester.pumpAndSettle();
      expect(find.text('The call ended here'), findsOneWidget);
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(why)), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/appointments/a1');
    });

    testWidgets('a join the backend refuses explains why', (tester) async {
      const why = 'You can join from 10 minutes before the start.';
      final app = await openCall(tester, onStart: (s) => s
        ..phase = CallPhase.failed
        ..message = why);
      expect(find.text(why), findsOneWidget);
      await tester.tap(find.text('Back to appointment'));
      await tester.pumpAndSettle();
      expect(app.location(tester), '/appointments/a1');
    });

    testWidgets('the Safety Hub shows only while the client is alone in the call', (tester) async {
      final app = await openCall(tester, onStart: inCall);
      expect(find.text('Safety Hub'), findsNothing);
      app.session.emit((s) => s.phase = CallPhase.waiting); // the therapist dropped out
      await tester.pump();
      await tester.tap(find.text('Safety Hub'));
      await tester.pumpAndSettle();
      expect(find.text('Rescue 1122'), findsOneWidget);
      expect(find.text('Police 15'), findsOneWidget);
      await tester.tap(find.text('Leave the call'));
      await tester.pumpAndSettle();
      expect(find.text('Leave the waiting room?'), findsOneWidget);
    });
  });

  group('Rating (A19)', () {
    final done = appt('a1', start: DateTime(2026, 12, 3, 14), status: ApptStatus.completed);

    testWidgets('pick stars and submit', (tester) async {
      final app = TestApp(appointments: [done]);
      await app.open(tester, '/appointments/a1/rate');
      expect(find.text('How did the session feel?'), findsOneWidget);
      expect(enabled(tester, 'Submit'), isFalse);
      expect(find.textContaining('Your name is never shown.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Listened with care.');
      await tester.tap(find.byTooltip('4 stars'));
      await tester.pump();
      expect(find.text('Very helpful'), findsOneWidget);
      await tester.tap(button('Submit'));
      await tester.pumpAndSettle();
      expect(app.appointmentsRepo.calls, ['rate a1 4 "Listened with care."']);
      expect(app.location(tester), '/appointments/a1');
      expect(find.text('Thanks for your review.'), findsOneWidget);
      expect(find.text('You gave it 4 stars.'), findsOneWidget);
    });

    testWidgets('nothing to answer after an early end; a walk-out refund shows on the session page', (tester) async {
      final early = copy(
        done,
        earlyEnd: const EarlyEnd(state: 'walked_out', minutes: 20, refund: 1200),
        money: Money(paid: 3000, refund: 1200, refundBy: testNow.add(const Duration(days: 7))),
      );
      final app = TestApp(appointments: [early]);
      await app.open(tester, '/appointments/a1/rate');
      expect(find.text('How did the session feel?'), findsOneWidget);
      expect(find.textContaining('agree'), findsNothing);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Dr. Khan left 20 min early. Rs 1,200 is refunded for the time you missed'), findsOneWidget);
      expect(app.appointmentsRepo.calls, isEmpty);
    });

    testWidgets('rating is optional', (tester) async {
      final app = TestApp(appointments: [done]);
      await app.open(tester, '/appointments/a1/rate');
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(app.appointmentsRepo.calls, isEmpty);
      expect(app.location(tester), '/appointments/a1');
      expect(find.text('Leave a review'), findsOneWidget);
    });

    testWidgets('a session already rated shows the rating', (tester) async {
      await TestApp(appointments: [copy(done, rating: 5)]).open(tester, '/appointments/a1/rate');
      expect(find.text('You gave it 5 stars.'), findsOneWidget);
      expect(find.byTooltip('5 stars'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets('a rating the backend refuses shows why', (tester) async {
      final app = TestApp(appointments: [done]);
      app.appointmentsRepo.failNext = const ApiError(409, 'This session was already rated.');
      await app.open(tester, '/appointments/a1/rate');
      await tester.tap(find.byTooltip('5 stars'));
      await tester.pump();
      await tester.tap(button('Submit'));
      await tester.pumpAndSettle();
      expect(find.text('This session was already rated.'), findsOneWidget);
      expect(app.location(tester), '/appointments/a1/rate');
    });
  });
}
