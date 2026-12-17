import 'dart:convert';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:empathos_app/features/journal/journal_camera_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

class FakeCamera implements ShotCamera {
  final log = <String>[];
  CameraException? error;

  @override
  bool get canFlip => true;
  @override
  Future<void> open() async {
    log.add('open');
    if (error != null) throw error!;
  }

  @override
  Future<bool> allowed() async => error == null;
  @override
  Future<void> flip() async => log.add('flip');
  @override
  Future<Uint8List> take() async {
    log.add('take');
    return _png;
  }

  @override
  Widget preview() => const SizedBox.expand(key: Key('preview'));
  @override
  Future<void> close() async => log.add('close');
}

void main() {
  late FakeCamera cam;
  Object? result;

  Future<void> open(WidgetTester tester, {CameraException? error}) async {
    cam = FakeCamera()..error = error;
    result = 'open';
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await Navigator.of(context)
              .push<Uint8List>(MaterialPageRoute(builder: (_) => JournalCameraScreen(camera: cam))),
          child: const Text('Camera'),
        ),
      ),
    ));
    await tester.tap(find.text('Camera'));
    await tester.pumpAndSettle();
  }

  testWidgets('the cross leaves without a photo and closes the camera', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('preview')), findsOneWidget);
    await tester.tap(find.byTooltip('Close without a photo'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(cam.log, ['open', 'close']);
  });

  testWidgets('take, retake, then use the photo', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Switch camera'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shutter')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close without a photo'), findsOneWidget); // still a way out
    await tester.tap(find.text('Retake'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shutter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use photo'));
    await tester.pumpAndSettle();
    expect(result, _png);
    expect(cam.log, ['open', 'flip', 'take', 'take', 'close']);
  });

  testWidgets('without permission it says so, and the cross still works', (tester) async {
    await open(tester, error: CameraException('CameraAccessDenied', 'no'));
    expect(find.textContaining('Allow it in your phone settings'), findsOneWidget);
    expect(find.text('Open settings'), findsOneWidget);
    await tester.tap(find.byTooltip('Close without a photo'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('after "Don\'t allow" it does not ask again, until it is allowed in the settings', (tester) async {
    Future<void> awayAndBack() async {
      for (final s in const [
        AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, //
        AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pumpAndSettle();
    }

    await open(tester, error: CameraException('CameraAccessDenied', 'no'));
    // the question itself only makes the app inactive
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await awayAndBack();
    expect(cam.log, ['open']);
    cam.error = null;
    await awayAndBack();
    expect(cam.log, ['open', 'open']);
    expect(find.byKey(const Key('preview')), findsOneWidget);
  });

  testWidgets('the camera is released in the background and reopened after', (tester) async {
    await open(tester);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(cam.log, ['open', 'close', 'open']);
  });
}
