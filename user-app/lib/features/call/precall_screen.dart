import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'call_screen.dart';
import 'media.dart';

/// Pre-call check (A17, section 3.15 step 3): camera preview, microphone
/// level, joining with the camera off, and "This call is not recorded",
/// accepted once per therapist.
class PreCallScreen extends ConsumerStatefulWidget {
  const PreCallScreen({super.key, required this.appointmentId});

  final String appointmentId;

  @override
  ConsumerState<PreCallScreen> createState() => _PreCallScreenState();
}

class _PreCallScreenState extends ConsumerState<PreCallScreen> {
  late final MediaPreview _preview = ref.read(mediaPreviewFactoryProvider)();
  MediaAccess? _access;
  bool _camera = true;
  bool _mic = true;
  bool? _noticeAccepted; // null while loading
  String? _noticeFor;
  bool _ack = false;
  bool _joining = false;
  String? _mediaError;

  @override
  void initState() {
    super.initState();
    _preview.addListener(_refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) => _startMedia());
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _startMedia() async {
    final access = await ref.read(mediaGatewayProvider).request();
    if (!mounted) return;
    setState(() {
      _access = access;
      _camera = access.camera;
      _mic = access.microphone;
    });
    try {
      if (_camera) await _preview.setCamera(true);
      if (_mic) await _preview.setMicrophone(true);
    } catch (_) {
      if (mounted) setState(() => _mediaError = "Couldn't start your camera or microphone. You can still try to join.");
    }
  }

  Future<void> _loadNotice(Appointment a) async {
    if (_noticeFor == a.therapistId) return;
    _noticeFor = a.therapistId;
    await Future<void>.delayed(Duration.zero); // called from build: never setState synchronously
    final uid = ref.read(clientUidProvider);
    final ok = uid != null && await ref.read(consentsRepoProvider).hasCallNotice(uid, a.therapistId);
    if (mounted) setState(() => _noticeAccepted = ok);
  }

  @override
  void dispose() {
    _preview.removeListener(_refresh);
    _preview.dispose();
    super.dispose();
  }

  Future<void> _setCamera(bool on) async {
    setState(() => _camera = on);
    try {
      await _preview.setCamera(on);
    } catch (_) {
      if (mounted) setState(() => _camera = false);
    }
  }

  Future<void> _setMic(bool on) async {
    setState(() => _mic = on);
    try {
      await _preview.setMicrophone(on);
    } catch (_) {
      if (mounted) setState(() => _mic = false);
    }
  }

  Future<void> _join(Appointment a) async {
    setState(() => _joining = true);
    final uid = ref.read(clientUidProvider);
    if (_noticeAccepted != true && uid != null) {
      try {
        await ref.read(consentsRepoProvider).acceptCallNotice(uid, a.therapistId);
      } catch (_) {
        // The notice was shown and ticked; not being able to save it doesn't block the call.
      }
    }
    await _preview.stop(); // free the camera for the call
    if (!mounted) return;
    context.go('/appointments/${a.id}/call', extra: CallStart(mic: _mic, camera: _camera));
  }

  @override
  Widget build(BuildContext context) {
    final appt = ref.watch(appointmentProvider(widget.appointmentId));
    final a = appt.valueOrNull;
    if (a == null) {
      return AppPage(
        title: 'Get ready',
        children: [appt.isLoading ? const Loading() : const ErrorText("This appointment couldn't be found.")],
      );
    }
    _loadNotice(a);
    final join = watchJoinState(ref, a);
    final noticeOk = _noticeAccepted == true || _ack;
    final camDenied = _access != null && !_access!.camera;
    final micDenied = _access != null && !_access!.microphone;
    final video = _camera ? _preview.buildVideo() : null;

    return AppPage(
      title: 'Get ready',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton.icon(
            onPressed: join.canJoin && noticeOk && _noticeAccepted != null && !_joining ? () => _join(a) : null,
            icon: const AppIcon(Ic.video, size: 18),
            label: Text(join.kind == JoinKind.rejoin ? 'Rejoin call' : 'Join call'),
          ),
          const SizedBox(height: 6),
          Muted('Session with ${a.therapistName} · ${fmtTime(a.start)}', size: 13),
        ],
      ),
      children: [
        _PreviewBox(
          child: Container(
            color: AppColors.callBg,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (video != null)
                  Semantics(container: true, label: 'Camera preview', child: video)
                else
                  const Center(child: Icon(Icons.person_outline, size: 90, color: Colors.white38)),
                Positioned(
                  left: 12,
                  bottom: 12,
                  child: Pill(
                    _camera ? 'Camera on' : 'Camera off',
                    icon: _camera ? Ic.video : Ic.videoOff,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                secondary: Icon(_mic ? Icons.mic_none : Icons.mic_off_outlined),
                title: const Text('Microphone', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                subtitle: _mic ? _LevelMeter(level: _preview.level) : const Text('Off'),
                value: _mic,
                onChanged: micDenied ? null : _setMic,
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: AppIcon(_camera ? Ic.video : Ic.videoOff),
                title: const Text('Camera', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                subtitle: Text(_camera ? 'Front camera' : 'Join with the camera off'),
                value: _camera,
                onChanged: camDenied ? null : _setCamera,
              ),
            ],
          ),
        ),
        if (micDenied || camDenied) ...[
          const SizedBox(height: 12),
          Notice(
            micDenied
                ? "Microphone access is off, so your therapist won't hear you. You can allow it in Settings."
                : 'Camera access is off. You can still join with audio, or allow it in Settings.',
            tone: Tone.wait,
          ),
          TextButton(onPressed: () => ref.read(mediaGatewayProvider).openSettings(), child: const Text('Open settings')),
        ],
        if (_mediaError != null) ...[const SizedBox(height: 12), Notice(_mediaError!, tone: Tone.wait)],
        const SizedBox(height: 16),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(Ic.lock, size: 18, color: AppColors.okFg),
            SizedBox(width: 6),
            Text('This call is not recorded', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.okFg)),
          ],
        ),
        if (_noticeAccepted == false)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: CheckRow(
              'I understand this call is not recorded. Only the times we join and leave are kept.',
              key: const ValueKey('call-notice'),
              value: _ack,
              onChanged: (v) => setState(() => _ack = v),
            ),
          ),
        if (!join.canJoin) ...[
          const SizedBox(height: 10),
          Notice(
            join.kind == JoinKind.tooEarly
                ? 'You can join from ${fmtTime(join.opensAt!)}.'
                : "This session can't be joined right now.",
            tone: Tone.wait,
          ),
        ],
      ],
    );
  }
}

class _LevelMeter extends StatelessWidget {
  const _LevelMeter({required this.level});

  final double level;

  @override
  Widget build(BuildContext context) {
    final lit = (level * 5).ceil().clamp(0, 5);
    return Semantics(
      label: 'Microphone level',
      value: '$lit of 5',
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          children: [
            for (var i = 0; i < 5; i++)
              Container(
                width: 18,
                height: 6 + i * 3.0,
                margin: const EdgeInsets.only(right: 4),
                decoration: BoxDecoration(
                  color: i < lit ? AppColors.okFg : AppColors.line,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The camera preview at the camera's own shape (3:4 upright, 4:3 sideways),
/// at most about half the screen tall and centred, so the whole picture shows.
class _PreviewBox extends StatelessWidget {
  const _PreviewBox({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final aspect = screen.height >= screen.width ? 3 / 4 : 4 / 3;
    final maxH = math.max(240.0, screen.height * 0.5);
    return LayoutBuilder(
      builder: (context, c) {
        final w = math.min(c.maxWidth, maxH * aspect);
        return Center(
          child: ClipRRect(
            key: const ValueKey('camera-preview'),
            borderRadius: BorderRadius.circular(18),
            child: SizedBox(width: w, height: w / aspect, child: child),
          ),
        );
      },
    );
  }
}
