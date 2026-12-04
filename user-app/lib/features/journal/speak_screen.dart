import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../speech/speech_engine.dart';
import '../../speech/transcript.dart';
import '../../state/providers.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'journal_widgets.dart';

/// What was said, handed to the entry editor to check and save (FR7.3, FR7.4).
class SpokenDraft {
  const SpokenDraft(this.text);

  final String text;
}

/// Speaking a journal entry (section 3.9, FR7.2–7.4). Speech becomes text on
/// the phone while the user talks; the audio is never saved or uploaded.
/// "Done speaking" opens the editor with the text, and nothing is saved until
/// the user checks it and taps Done there.
class SpeakScreen extends StatelessWidget {
  const SpeakScreen({super.key});

  @override
  Widget build(BuildContext context) => const JournalGate(child: _VoiceGate());
}

/// The notice about speaking an entry comes first, once (FR2.9).
class _VoiceGate extends ConsumerWidget {
  const _VoiceGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final read = ref.watch(voiceNoticeProvider);
    if (!read.hasValue) return const Scaffold(body: Loading());
    if (read.value!) return const _Speak();
    return AppPage(
      title: 'Speak an entry',
      bottom: FilledButton(
        onPressed: () {
          final uid = ref.read(clientUidProvider);
          if (uid != null) ref.read(consentsRepoProvider).acceptVoiceNotice(uid);
        },
        child: const Text('Continue'),
      ),
      children: [
        const SizedBox(height: 8),
        const Icon(Icons.mic_none, size: 44, color: AppColors.primary),
        const SizedBox(height: 16),
        const Text('Before you speak', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        const InfoRow(Icons.phone_android_outlined, 'Your voice is turned into text on this phone, while you speak.'),
        const InfoRow(
          Icons.cloud_off_outlined,
          "The recording never leaves your phone and isn't kept: only the text is, once you save it.",
        ),
        const InfoRow(
          Icons.edit_note_outlined,
          'You check the text and fix anything that came out wrong before anything is saved.',
        ),
        const SizedBox(height: 12),
        TextButton(onPressed: () => context.go('/journal/new'), child: const Text('Write instead')),
      ],
    );
  }
}

enum _Phase { preparing, denied, unavailable, listening, paused, finishing, nothing }

class _Speak extends ConsumerStatefulWidget {
  const _Speak();

  @override
  ConsumerState<_Speak> createState() => _SpeakState();
}

class _SpeakState extends ConsumerState<_Speak> {
  /// The longest one entry can be spoken for.
  static const limit = Duration(minutes: 10);

  late final SpeechEngine _engine = ref.read(speechEngineProvider);
  StreamSubscription<Transcript>? _sub;
  AppLifecycleListener? _lifecycle;
  Timer? _ticker;
  _Phase _phase = _Phase.preparing;
  Transcript _heard = Transcript.empty;
  Duration _spoken = Duration.zero;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _sub = _engine.transcripts.listen((t) {
      if (mounted) setState(() => _heard = t);
    });
    // Leaving the app pauses listening; the text so far is kept.
    _lifecycle = AppLifecycleListener(onHide: () {
      if (_phase == _Phase.listening) _pause();
    });
    unawaited(_begin());
  }

  Future<void> _begin() async {
    _ticker?.cancel();
    setState(() => _phase = _Phase.preparing);
    if (!await ref.read(mediaGatewayProvider).requestMicrophone()) {
      if (mounted) setState(() => _phase = _Phase.denied);
      return;
    }
    if (!mounted) return;
    try {
      await _engine.start(); // listening at once, even while the models load
    } on Object catch (e) {
      debugPrint('microphone unavailable: $e');
      if (mounted) setState(() => _phase = _Phase.unavailable);
      return;
    }
    if (!mounted) {
      unawaited(_engine.cancel());
      return;
    }
    if (!_engine.isPrepared) {
      unawaited(
        _engine.prepare().then(
          (_) {
            if (mounted) setState(() {}); // words start to appear
          },
          onError: (Object e) {
            debugPrint('speech unavailable: $e');
            unawaited(_engine.cancel());
            _ticker?.cancel();
            if (mounted) setState(() => _phase = _Phase.unavailable);
          },
        ),
      );
    }
    _spoken = Duration.zero;
    setState(() => _phase = _Phase.listening);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_phase != _Phase.listening || !mounted) return;
      setState(() => _spoken += const Duration(seconds: 1));
      if (_spoken >= limit) unawaited(_finish());
    });
  }

  Future<void> _pause() async {
    setState(() => _phase = _Phase.paused);
    await _engine.pause();
  }

  Future<void> _resume() async {
    await _engine.resume();
    if (mounted) setState(() => _phase = _Phase.listening);
  }

  Future<void> _finish() async {
    if (_phase == _Phase.finishing) return;
    setState(() => _phase = _Phase.finishing);
    _ticker?.cancel();
    final heard = await _engine.stop();
    if (!mounted) return;
    final text = heard.text.trim();
    if (text.isEmpty) {
      setState(() => _phase = _Phase.nothing);
      return;
    }
    _leaving = true;
    context.go('/journal/new', extra: SpokenDraft(text));
  }

  Future<void> _tryAgain() async {
    _heard = Transcript.empty;
    await _begin();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _lifecycle?.dispose();
    unawaited(_sub?.cancel());
    if (_phase == _Phase.listening || _phase == _Phase.paused) unawaited(_engine.cancel());
    super.dispose();
  }

  bool get _hasWords => !_heard.isEmpty;

  @override
  Widget build(BuildContext context) {
    final speaking = _phase == _Phase.listening || _phase == _Phase.paused || _phase == _Phase.finishing;
    return PopScope(
      canPop: _leaving || !_hasWords,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Discard what you said?'),
            content: const Text("It hasn't been saved."),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep going')),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Discard')),
            ],
          ),
        );
        if (discard == true && mounted) {
          setState(() => _leaving = true);
          _ticker?.cancel();
          await _engine.cancel();
          if (context.mounted) context.go('/journal');
        }
      },
      child: AppPage(
        title: 'Speak an entry',
        bottom: speaking ? _controls() : null,
        children: [
          if (_phase == _Phase.preparing)
            const _Centered(icon: Icons.mic_none, title: 'One moment…', text: 'Starting the microphone.', busy: true)
          else if (_phase == _Phase.denied)
            _Centered(
              icon: Icons.mic_off_outlined,
              title: 'EmpathOS needs the microphone to hear you',
              text: 'Allow the microphone in your phone settings, then try again. Or write your entry instead.',
              actions: [
                FilledButton(
                  onPressed: () => ref.read(mediaGatewayProvider).openSettings(),
                  child: const Text('Open settings'),
                ),
                OutlinedButton(onPressed: _tryAgain, child: const Text('Try again')),
                TextButton(onPressed: () => context.go('/journal/new'), child: const Text('Write instead')),
              ],
            )
          else if (_phase == _Phase.unavailable)
            _Centered(
              icon: Icons.mic_off_outlined,
              title: "Voice isn't available on this device",
              text: 'You can write your entry instead.',
              actions: [FilledButton(onPressed: () => context.go('/journal/new'), child: const Text('Write instead'))],
            )
          else if (_phase == _Phase.nothing)
            _Centered(
              icon: Icons.hearing_disabled_outlined,
              title: "We didn't catch anything",
              text: 'Try again a little closer to the phone, somewhere quieter if you can.',
              actions: [
                FilledButton(onPressed: _tryAgain, child: const Text('Try again')),
                TextButton(onPressed: () => context.go('/journal/new'), child: const Text('Write instead')),
              ],
            )
          else ...[
            _Status(phase: _phase, spoken: _spoken, onToggle: _phase == _Phase.paused ? _resume : _pause),
            const SizedBox(height: 16),
            _Words(_heard, loading: !_engine.isPrepared),
            const SizedBox(height: 12),
            const Muted('Pause for a moment between sentences. You can fix any word afterwards.', size: 13),
          ],
        ],
      ),
    );
  }

  Widget _controls() => Row(
    children: [
      Expanded(
        child: OutlinedButton.icon(
          onPressed: switch (_phase) {
            _Phase.listening => _pause,
            _Phase.paused => _resume,
            _ => null,
          },
          icon: Icon(_phase == _Phase.paused ? Icons.mic_none : Icons.pause),
          label: Text(_phase == _Phase.paused ? 'Resume' : 'Pause'),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: FilledButton(
          onPressed: _phase == _Phase.finishing ? null : _finish,
          child: Text(_phase == _Phase.finishing ? 'One moment…' : 'Done speaking'),
        ),
      ),
    ],
  );
}

/// The mic, "Listening" or "Paused", and the time spoken.
class _Status extends StatelessWidget {
  const _Status({required this.phase, required this.spoken, required this.onToggle});

  final _Phase phase;
  final Duration spoken;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final on = phase == _Phase.listening;
    final m = spoken.inMinutes, s = spoken.inSeconds % 60;
    return Row(
      children: [
        Semantics(
          button: true,
          label: on ? 'Pause' : 'Resume',
          child: InkResponse(
            onTap: phase == _Phase.finishing ? null : onToggle,
            radius: 40,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? AppColors.primary : AppColors.mutedBg,
                boxShadow: on
                    ? [BoxShadow(color: AppColors.primary.withValues(alpha: 0.25), blurRadius: 18, spreadRadius: 4)]
                    : null,
              ),
              child: Icon(on ? Icons.mic : Icons.mic_off_outlined, size: 34, color: on ? Colors.white : AppColors.muted),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                switch (phase) {
                  _Phase.listening => 'Listening',
                  _Phase.paused => 'Paused',
                  _ => 'Finishing…',
                },
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              Muted('$m:${s.toString().padLeft(2, '0')} of 10:00', size: 13),
            ],
          ),
        ),
      ],
    );
  }
}

/// What was heard: finished sentences, then the words still being spoken in grey.
class _Words extends StatelessWidget {
  const _Words(this.heard, {required this.loading});

  final Transcript heard;

  /// The speech models are still loading: what's said is kept, and its words
  /// appear once they're ready.
  final bool loading;

  @override
  Widget build(BuildContext context) => Card(
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 260),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: heard.isEmpty
            ? Muted(
                loading
                    ? 'Getting voice ready… Keep talking: your words will appear in a moment.'
                    : 'Start talking. Your words appear here.',
                size: 16,
              )
            : Text.rich(
                key: const Key('spoken-words'),
                TextSpan(
                  style: const TextStyle(fontSize: 17, height: 1.5, color: AppColors.ink),
                  children: [
                    TextSpan(text: heard.text),
                    if (heard.partial.isNotEmpty)
                      TextSpan(
                        text: '${heard.text.isEmpty ? '' : ' '}${heard.partial}',
                        style: const TextStyle(color: AppColors.muted),
                      ),
                  ],
                ),
              ),
      ),
    ),
  );
}

class _Centered extends StatelessWidget {
  const _Centered({required this.icon, required this.title, required this.text, this.actions = const [], this.busy = false});

  final IconData icon;
  final String title;
  final String text;
  final List<Widget> actions;
  final bool busy;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 48),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(icon, size: 44, color: AppColors.primary),
        const SizedBox(height: 16),
        Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Muted(text, align: TextAlign.center),
        if (busy) ...[const SizedBox(height: 24), const Center(child: CircularProgressIndicator())],
        for (final a in actions) ...[const SizedBox(height: 10), a],
      ],
    ),
  );
}
