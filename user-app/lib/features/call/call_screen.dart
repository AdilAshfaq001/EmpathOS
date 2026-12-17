import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../therapists/therapist_avatar.dart';
import 'call_session.dart';
import 'safety_sheet.dart';

/// How the client chose to join on the pre-call screen.
class CallStart {
  const CallStart({this.mic = true, this.camera = true});
  final bool mic;
  final bool camera;
}

/// Waiting room (A18) and video call (M17): the therapist's video fills the
/// screen, your own sits in a corner; mute, camera, flip, leave. The Safety Hub
/// button shows while the client is alone, not while the therapist is there.
class CallScreen extends ConsumerStatefulWidget {
  const CallScreen({super.key, required this.appointmentId, this.start = const CallStart()});

  final String appointmentId;
  final CallStart start;

  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

/// How long "Session ended" shows before the rating screen.
const endedPause = Duration(milliseconds: 1500);

class _CallScreenState extends ConsumerState<CallScreen> {
  late final CallSession _call = ref.read(callSessionFactoryProvider)(widget.appointmentId);
  Timer? _clock;
  Timer? _exit;
  bool _leaving = false;
  bool _done = false;
  bool _answering = false;
  DateTime? _answered; // the request already answered here (its deadline)

  String get _aid => widget.appointmentId;

  /// The therapist, for their photo ('' until the appointment has loaded).
  String _tid = '';

  @override
  void initState() {
    super.initState();
    _call.addListener(_onChange);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _call.start(mic: widget.start.mic, camera: widget.start.camera);
    });
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && (_call.phase == CallPhase.inCall || _call.phase == CallPhase.waiting)) setState(() {});
    });
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
    if (_done) return;
    switch (_call.phase) {
      case CallPhase.ended:
        _done = true;
        // Show "Session ended" for a moment, then ask for a rating.
        _exit = Timer(endedPause, () {
          if (mounted) context.go('/appointments/$_aid/rate');
        });
      case CallPhase.left:
        _done = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) context.go('/appointments/$_aid');
        });
      case CallPhase.removed:
        _done = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _removed());
      default:
        break;
    }
  }

  Future<void> _removed() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('The call ended here'),
        content: Text(_call.message ?? 'You were removed from this call.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
    if (mounted) context.go('/appointments/$_aid');
  }

  @override
  void dispose() {
    _clock?.cancel();
    _exit?.cancel();
    _call.removeListener(_onChange);
    _call.dispose();
    super.dispose();
  }

  Future<void> _confirmLeave() async {
    if (_leaving) return;
    if (_call.phase == CallPhase.failed || _call.phase == CallPhase.connecting) {
      await _call.leave();
      if (mounted) context.go('/appointments/$_aid');
      return;
    }
    final inCall = _call.phase == CallPhase.inCall;
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(inCall ? 'Leave the call?' : 'Leave the waiting room?'),
        content: Text(
          inCall
              ? 'Your session keeps going. You can rejoin until ${_call.otherName} ends it.'
              : 'You can come back any time before the session ends.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.dangerFg),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (leave != true || !mounted) return;
    setState(() => _leaving = true);
    await _call.leave(); // -> CallPhase.left -> back to the appointment
  }

  /// The therapist asked to end early; yes ends the session for both.
  Future<void> _answer(EndRequest r, {required bool agreed}) async {
    setState(() => _answering = true);
    try {
      await ref.read(appointmentsRepoProvider).answerEndRequest(_aid, agreed: agreed);
      if (mounted) setState(() => _answered = r.until);
      if (agreed) _call.endedElsewhere();
    } on ApiError catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _answering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appt = ref.watch(appointmentProvider(_aid)).valueOrNull;
    final ask = appt?.endRequest;
    _tid = appt?.therapistId ?? _tid;
    final now = ref.read(clockProvider)();
    final asking = ask != null &&
        ask.open(now) &&
        ask.until != _answered &&
        (_call.phase == CallPhase.inCall || _call.phase == CallPhase.waiting);
    // A second signal that the therapist ended the session.
    ref.listen(appointmentProvider(_aid), (_, next) {
      if (next.valueOrNull?.status == ApptStatus.completed) _call.endedElsewhere();
    });
    final c = _call;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: AppColors.callBg,
        body: Stack(
          children: [
            Positioned.fill(child: _main(c)),
            SafeArea(
              child: Column(
                children: [
                  _TopBar(call: c, onSafety: () => showSafetySheet(context, onLeaveCall: _confirmLeave)),
                  ..._banners(c),
                ],
              ),
            ),
            if (c.phase == CallPhase.inCall || c.phase == CallPhase.waiting) ...[
              Positioned(right: 16, bottom: 150, child: SafeArea(child: _SelfView(call: c))),
              Positioned(left: 0, right: 0, bottom: 0, child: SafeArea(child: _Controls(call: c, onLeave: _confirmLeave))),
            ],
            if (asking)
              Positioned.fill(
                child: _EndAsk(
                  therapistId: _tid,
                  name: c.otherName,
                  left: ask.until!.difference(now),
                  busy: _answering,
                  onYes: () => _answer(ask, agreed: true),
                  onNo: () => _answer(ask, agreed: false),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _main(CallSession c) {
    switch (c.phase) {
      case CallPhase.connecting:
        return const _CenterMessage(spinner: true, text: 'Connecting…');
      case CallPhase.ended:
        return _CenterMessage(
          icon: Icons.check_circle_outline,
          text: 'Session ended',
          detail: ref.read(appointmentProvider(_aid)).valueOrNull?.endRequest?.state == 'agreed'
              ? 'You agreed to end the session early.'
              : '${c.otherName} ended the session.',
        );
      case CallPhase.left:
        return const _CenterMessage(spinner: true, text: 'Leaving…');
      case CallPhase.removed:
        return _CenterMessage(icon: Icons.call_end, text: c.message ?? 'The call ended here.');
      case CallPhase.failed:
        return _CenterMessage(
          icon: Icons.videocam_off_outlined,
          text: c.message ?? "Couldn't join the call.",
          action: FilledButton(onPressed: () => context.go('/appointments/$_aid'), child: const Text('Back to appointment')),
        );
      case CallPhase.waiting:
        return _WaitingRoom(call: c, therapistId: _tid);
      case CallPhase.inCall:
        final video = c.buildRemoteVideo();
        if (video != null) return Semantics(container: true, label: "${c.otherName}'s video", child: video);
        return _CenterMessage(
          avatar: c.otherName,
          therapistId: _tid,
          text: c.audioOnly ? 'Audio only' : "${c.otherName}'s camera is off",
        );
    }
  }

  List<Widget> _banners(CallSession c) => [
        if (c.reconnecting) const _Banner(icon: Icons.sync, text: 'Reconnecting…'),
        if (c.audioOnly)
          _Banner(
            icon: Icons.graphic_eq,
            text: 'Audio only',
            action: TextButton(onPressed: () => c.setAudioOnly(false), child: const Text('Turn video back on')),
          )
        else if (c.weakConnection && c.phase == CallPhase.inCall)
          _Banner(
            icon: Icons.network_check,
            text: 'Your connection is weak.',
            action: TextButton(onPressed: () => c.setAudioOnly(true), child: const Text('Switch to audio only')),
          ),
      ];
}

/// "Your therapist would like to end the session now. Is that okay?" over the
/// call. No answer before the time runs out counts as no.
class _EndAsk extends StatelessWidget {
  const _EndAsk({required this.therapistId, required this.name, required this.left, required this.busy, required this.onYes, required this.onNo});

  final String therapistId;
  final String name;
  final Duration left;
  final bool busy;
  final VoidCallback onYes;
  final VoidCallback onNo;

  @override
  Widget build(BuildContext context) {
    final secs = left.inSeconds.clamp(0, 600);
    return ColoredBox(
      color: Colors.black54,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 26, 24, 20),
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TherapistAvatar(therapistId, name, size: 64),
                      const SizedBox(height: 16),
                      Text(
                        '$name would like to end the session now. Is that okay?',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.ink, fontSize: 19, fontWeight: FontWeight.w800, height: 1.3),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "If you'd like to continue, the session goes on. No answer in $secs s counts as no.",
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.muted, fontSize: 14.5, height: 1.4),
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(onPressed: busy ? null : onYes, child: const Text('Yes, end it')),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(onPressed: busy ? null : onNo, child: const Text('No, continue')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.call, required this.onSafety});

  final CallSession call;
  final VoidCallback onSafety;

  @override
  Widget build(BuildContext context) {
    final started = call.startedAt;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Row(
        children: [
          if (call.phase == CallPhase.inCall && started != null)
            Text(
              fmtElapsed(DateTime.now().difference(started)),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
            ),
          const Spacer(),
          // With the therapist there, they are the help. Alone (waiting, or they
          // dropped out), the Safety Hub is one tap away.
          if (call.phase != CallPhase.inCall)
            TextButton.icon(
              onPressed: onSafety,
              style: TextButton.styleFrom(foregroundColor: Colors.white, backgroundColor: Colors.white12),
              icon: const Icon(Icons.health_and_safety_outlined),
              label: const Text('Safety Hub'),
            ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(color: Colors.white))),
            if (action != null)
              Theme(
                data: Theme.of(context).copyWith(
                  textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: const Color(0xFFCBC2F2))),
                ),
                child: action!,
              ),
          ],
        ),
      );
}

class _WaitingRoom extends StatelessWidget {
  const _WaitingRoom({required this.call, required this.therapistId});

  final CallSession call;
  final String therapistId;

  @override
  Widget build(BuildContext context) {
    final left = call.otherLeft;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 90, 24, 200),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            children: [
              _Pulse(child: TherapistAvatar(therapistId, call.otherName, size: 96)),
              const SizedBox(height: 26),
              Text(
                left ? '${call.otherName} left the call' : '${call.otherName} will join shortly',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                left
                    ? "Waiting for them to come back. You don't need to do anything."
                    : "You're all set. Take a slow breath while you wait.",
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 15.5, height: 1.4),
              ),
              const SizedBox(height: 22),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(16)),
                child: const Column(
                  children: [
                    _Tip(Icons.volume_up_outlined, 'Find a quiet spot'),
                    _Tip(Icons.battery_charging_full, 'Keep your device charged'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tip extends StatelessWidget {
  const _Tip(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Icon(icon, color: Colors.white70, size: 19),
            const SizedBox(width: 10),
            Text(text, style: const TextStyle(color: Colors.white)),
          ],
        ),
      );
}

/// Soft rings around the therapist's initials while waiting.
class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});

  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 2));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Respect the system setting to remove animations.
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 170,
        height: 170,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, child) => Stack(
            alignment: Alignment.center,
            children: [
              for (final shift in [0.0, 0.5])
                Builder(builder: (_) {
                  final t = (_c.value + shift) % 1.0;
                  return Container(
                    width: 96 + 74 * t,
                    height: 96 + 74 * t,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withValues(alpha: 0.35 * (1 - t)), width: 2),
                    ),
                  );
                }),
              child!,
            ],
          ),
          child: widget.child,
        ),
      );
}

class _SelfView extends StatelessWidget {
  const _SelfView({required this.call});

  final CallSession call;

  @override
  Widget build(BuildContext context) {
    final video = call.buildLocalVideo();
    final size = MediaQuery.sizeOf(context);
    final w = size.shortestSide >= 600 ? 180.0 : 110.0; // bigger on a tablet
    final landscape = size.width > size.height;
    return Semantics(
      container: true,
      label: 'Your video',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: landscape ? w * 4 / 3 : w,
          height: landscape ? w : w * 4 / 3,
          color: Colors.black45,
          child: video ??
              const Center(child: Icon(Icons.videocam_off_outlined, color: Colors.white54, size: 32)),
        ),
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.call, required this.onLeave});

  final CallSession call;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _RoundButton(
                  icon: call.micOn ? Icons.mic_none : Icons.mic_off_outlined,
                  label: call.micOn ? 'Mute' : 'Unmute',
                  onTap: () => call.setMic(!call.micOn),
                  active: call.micOn,
                ),
                _RoundButton(
                  icon: call.cameraOn ? Icons.videocam_outlined : Icons.videocam_off_outlined,
                  label: call.cameraOn ? 'Camera off' : 'Camera on',
                  onTap: call.audioOnly ? null : () => call.setCamera(!call.cameraOn),
                  active: call.cameraOn,
                ),
                _RoundButton(
                  icon: Icons.flip_camera_android_outlined,
                  label: 'Flip',
                  onTap: call.cameraOn ? call.flipCamera : null,
                ),
                _RoundButton(icon: Icons.call_end, label: 'Leave', onTap: onLeave, danger: true),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'You can leave and rejoin anytime. Your therapist ends the session.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60, fontSize: 12.5),
            ),
          ],
        ),
      );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, this.onTap, this.active = true, this.danger = false});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final bg = danger ? const Color(0xFFD9534F) : (active ? Colors.white24 : Colors.white);
    final fg = danger ? Colors.white : (active ? Colors.white : AppColors.ink);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: onTap == null ? Colors.white10 : bg,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Tooltip(
                message: label,
                child: SizedBox(width: 58, height: 58, child: Icon(icon, color: onTap == null ? Colors.white38 : fg)),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      ),
    );
  }
}

class _CenterMessage extends StatelessWidget {
  const _CenterMessage({required this.text, this.detail, this.icon, this.avatar, this.therapistId = '', this.spinner = false, this.action});

  final String text;
  final String? detail;
  final IconData? icon;
  final String? avatar;
  final String therapistId;
  final bool spinner;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (spinner) const CircularProgressIndicator(color: Colors.white),
              if (icon != null) Icon(icon, color: Colors.white54, size: 48),
              if (avatar != null) TherapistAvatar(therapistId, avatar!, size: 96),
              const SizedBox(height: 18),
              Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 17)),
              if (detail != null) ...[
                const SizedBox(height: 6),
                Text(detail!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 15)),
              ],
              if (action != null) ...[const SizedBox(height: 18), action!],
            ],
          ),
        ),
      );
}
