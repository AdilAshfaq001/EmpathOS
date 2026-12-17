import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../face/emotion_smoother.dart';
import '../../face/face_emotion_service.dart';
import '../../face/face_providers.dart';
import '../../state/providers.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Me > Face check (preview): the front camera reads the face on the phone and
/// shows the main emotion and a breakdown. Indicative only, never a diagnosis.
/// Consent first, then the camera permission.
class FaceCheckScreen extends ConsumerWidget {
  const FaceCheckScreen({super.key, this.preview});

  /// The camera picture; tests pass a plain box instead of the Android view.
  final WidgetBuilder? preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final consent = ref.watch(faceConsentProvider);
    return consent.when(
      loading: () => const AppPage(title: 'Face check', inner: true, children: [Loading()]),
      error: (_, _) => const AppPage(
        title: 'Face check',
        inner: true,
        children: [ErrorText('Couldn’t load your settings. Try again in a moment.')],
      ),
      data: (agreed) => agreed ? _Live(preview: preview) : const _Consent(),
    );
  }
}

class _PreviewPill extends StatelessWidget {
  const _PreviewPill();

  @override
  Widget build(BuildContext context) => const Align(
    alignment: Alignment.centerLeft,
    child: Pill('Preview', tone: Tone.wait),
  );
}

/// What the face check does, before the camera is ever opened.
class _Consent extends ConsumerStatefulWidget {
  const _Consent();

  @override
  ConsumerState<_Consent> createState() => _ConsentState();
}

class _ConsentState extends ConsumerState<_Consent> {
  bool _ticked = false;

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(clientUidProvider);
    return AppPage(
      title: 'Face check',
      inner: true,
      gap: 14,
      bottom: FilledButton(
        onPressed: !_ticked || uid == null ? null : () => ref.read(faceConsentRepoProvider).accept(uid),
        child: const Text('Agree and continue'),
      ),
      children: [
        const _PreviewPill(),
        const PageTitle('How are you looking right now?'),
        const Para(
          'The face check uses your front camera to guess the emotion your face shows, '
          'and how sure it is about each of seven: neutral, happy, sad, angry, afraid, disgusted and surprised.',
        ),
        const Notice(
          'Everything happens on this phone. The camera picture is never saved, '
          'and never sent to EmpathOS, your therapist or anyone else.',
          icon: Ic.lock,
          tone: Tone.ok,
        ),
        const Notice(
          'Indicative only, not a diagnosis. Faces don’t always show what we feel, '
          'and the check can be wrong, more often in poor light or with a turned head.',
          icon: Ic.info,
        ),
        const Muted('You can withdraw this at any time from this screen.'),
        CheckRow(
          'I understand, and I agree to use my camera for the face check.',
          value: _ticked,
          onChanged: (v) => setState(() => _ticked = v),
        ),
      ],
    );
  }
}

class _Live extends ConsumerStatefulWidget {
  const _Live({this.preview});

  final WidgetBuilder? preview;

  @override
  ConsumerState<_Live> createState() => _LiveState();
}

enum _Stage { asking, denied, blocked, failed, running }

class _LiveState extends ConsumerState<_Live> {
  _Stage _stage = _Stage.asking;
  final _smoother = EmotionSmoother();
  FaceView _view = const FaceView(status: FaceStatus.noFace, settling: true);
  StreamSubscription<FaceReading>? _sub;
  late final FaceEmotionService _service = ref.read(faceEmotionServiceProvider);

  @override
  void initState() {
    super.initState();
    _begin();
  }

  Future<void> _begin() async {
    setState(() => _stage = _Stage.asking);
    final access = await ref.read(cameraPermissionProvider).request();
    if (!mounted) return;
    if (access != CameraAccess.granted) {
      setState(() => _stage = access == CameraAccess.blocked ? _Stage.blocked : _Stage.denied);
      return;
    }
    _smoother.reset();
    _sub ??= _service.readings.listen((r) {
      if (mounted) setState(() => _view = _smoother.add(r));
    });
    try {
      await _service.start();
      if (mounted) setState(() => _stage = _Stage.running);
    } on PlatformException catch (e) {
      debugPrint('face check: ${e.code} ${e.message}');
      if (mounted) setState(() => _stage = _Stage.failed);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    unawaited(_service.stop().catchError((_) {}));
    super.dispose();
  }

  Future<void> _withdraw() async {
    final uid = ref.read(clientUidProvider);
    if (uid == null) return;
    await _service.stop().catchError((_) {});
    await ref.read(faceConsentRepoProvider).withdraw(uid);
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Face check',
      inner: true,
      gap: 14,
      children: [
        const _PreviewPill(),
        ...switch (_stage) {
          _Stage.asking => [const Loading()],
          _Stage.denied => [
            const Notice('The face check needs your camera. Nothing is saved or sent.', icon: Ic.videoOff),
            FilledButton(onPressed: _begin, child: const Text('Allow camera')),
          ],
          _Stage.blocked => [
            const Notice(
              'Camera access is turned off for EmpathOS. Turn it on in your phone’s settings, then come back.',
              icon: Ic.videoOff,
            ),
            FilledButton(
              onPressed: () => ref.read(cameraPermissionProvider).openSettings(),
              child: const Text('Open settings'),
            ),
            GhostButton('Try again', onPressed: _begin),
          ],
          _Stage.failed => [
            const Notice(
              'The front camera couldn’t be started. Close other apps using it and try again.',
              icon: Ic.alert,
              tone: Tone.danger,
            ),
            FilledButton(onPressed: _begin, child: const Text('Try again')),
          ],
          _Stage.running => [_CameraBox(child: (widget.preview ?? _androidPreview)(context)), _Result(_view)],
        },
        const Notice('Indicative only, not a diagnosis.', icon: Ic.info),
        LinkButton('Withdraw my consent', onPressed: _withdraw),
      ],
    );
  }
}

Widget _androidPreview(BuildContext context) => defaultTargetPlatform == TargetPlatform.android
    ? const AndroidView(viewType: 'empathos/face/preview')
    : const ColoredBox(color: AppColors.callBg);

/// The camera picture, 3:4 like the front camera, at most half the screen tall.
class _CameraBox extends StatelessWidget {
  const _CameraBox({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height * .45;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: h, maxWidth: h * 3 / 4),
        child: AspectRatio(
          aspectRatio: 3 / 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: ColoredBox(color: AppColors.callBg, child: child),
          ),
        ),
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result(this.view);

  final FaceView view;

  @override
  Widget build(BuildContext context) {
    final String headline;
    final String? line;
    if (view.status != FaceStatus.ok) {
      headline = 'Looking for your face…';
      line = view.status.advice;
    } else if (view.settling) {
      headline = 'Reading…';
      line = 'Hold still for a second.';
    } else if (view.main == null) {
      headline = 'Not sure';
      line = 'No emotion stands out clearly.';
    } else {
      headline = view.main!.label;
      line = 'The emotion your face shows most right now.';
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(liveRegion: true, child: PageTitle(headline, size: 24)),
            const SizedBox(height: 4),
            Muted(line),
            if (view.breakdown.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final e in Emotion.values) _Bar(emotion: e, value: view.breakdown[e] ?? 0, main: e == view.main),
            ],
          ],
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.emotion, required this.value, required this.main});

  final Emotion emotion;
  final double value;
  final bool main;

  @override
  Widget build(BuildContext context) {
    final pct = (value * 100).round();
    return Semantics(
      label: '${emotion.label} $pct percent',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 92,
              child: Text(
                emotion.label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: main ? FontWeight.w800 : FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: value.clamp(0, 1),
                  minHeight: 8,
                  backgroundColor: AppColors.rowLine,
                  color: main ? AppColors.primary : const Color(0xFFB9B1D9),
                ),
              ),
            ),
            SizedBox(
              width: 46,
              child: Text(
                '$pct%',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 13.5, color: AppColors.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
