import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../speech/speech_engine.dart';
import '../../speech/transcript.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import 'journal_ui.dart';
import 'rich/rich_controller.dart';
import 'rich/rich_doc.dart';

// ---------------------------------------------------------------- Aa
/// The Aa formatting panel (Journal spec): bold, italic, underline,
/// strikethrough, 11 font colours, and bulleted, dashed or numbered lists.
class FormatPanel extends StatelessWidget {
  const FormatPanel({super.key, required this.controller, required this.onClose});

  final RichTextController controller;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final s = controller.currentStyle;
      final list = controller.currentList;
      Widget style(String label, String semantic, bool on, VoidCallback onTap, TextStyle t) => Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Semantics(
            button: true,
            toggled: on,
            label: semantic,
            excludeSemantics: true,
            child: Material(
              color: on ? J.accent : J.key,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onTap,
                child: SizedBox(
                  height: 46,
                  child: Center(
                    child: Text(label, style: t.copyWith(color: on ? Colors.white : J.ink)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Widget listButton(BlockKind kind, String mark, String label) {
        final on = list == kind;
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Semantics(
              button: true,
              toggled: on,
              child: Material(
                color: on ? J.accentTint : J.key,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => controller.toggleList(kind),
                  child: SizedBox(
                    height: 44,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(mark, style: J.t(15, w: FontWeight.w800)),
                        const SizedBox(width: 6),
                        Text(label, style: J.t(14, w: FontWeight.w700)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      return Container(
        decoration: const BoxDecoration(
          color: J.card,
          border: Border(top: BorderSide(color: J.line)),
          boxShadow: [BoxShadow(color: Color(0x33141E28), blurRadius: 24, offset: Offset(0, -10), spreadRadius: -16)],
        ),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text('Format', style: J.t(16.5, w: FontWeight.w800)),
                  ),
                  JIconButton(icon: Icons.close, tooltip: 'Close formatting', onTap: onClose),
                ],
              ),
              Row(
                children: [
                  style('B', 'Bold', s.bold, () => controller.toggle(bold: true), J.t(19, w: FontWeight.w800)),
                  style(
                    'I',
                    'Italic',
                    s.italic,
                    () => controller.toggle(italic: true),
                    J.t(19, w: FontWeight.w700).copyWith(fontStyle: FontStyle.italic, fontFamily: 'serif'),
                  ),
                  style(
                    'U',
                    'Underline',
                    s.underline,
                    () => controller.toggle(underline: true),
                    J
                        .t(19, w: FontWeight.w800)
                        .copyWith(decoration: TextDecoration.underline, decorationThickness: 2.4),
                  ),
                  style(
                    'S',
                    'Strikethrough',
                    s.strike,
                    () => controller.toggle(strike: true),
                    J
                        .t(19, w: FontWeight.w800)
                        .copyWith(decoration: TextDecoration.lineThrough, decorationThickness: 2.4),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Padding(padding: EdgeInsets.only(left: 4), child: JLabel('Font colour', size: 12.5)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 0,
                runSpacing: 0,
                children: [
                  for (var i = 0; i < fontColours.length; i++)
                    Semantics(
                      button: true,
                      selected: s.colour == i,
                      label: '${fontColourNames[i]} text',
                      excludeSemantics: true,
                      // A 40 px target around a 30 px dot.
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => controller.setColour(i),
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: Center(
                            child: AnimatedContainer(
                              duration: J.motion(context, 140),
                              curve: Curves.easeOut,
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: Color(fontColours[i]),
                                shape: BoxShape.circle,
                                border: s.colour == i ? Border.all(color: Colors.white, width: 3) : null,
                                boxShadow: s.colour == i
                                    ? [BoxShadow(color: Color(fontColours[i]), spreadRadius: 2)]
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              const Padding(padding: EdgeInsets.only(left: 4), child: JLabel('Lists', size: 12.5)),
              const SizedBox(height: 10),
              Row(
                children: [
                  listButton(BlockKind.bullet, '•', 'Bullets'),
                  listButton(BlockKind.dash, '–', 'Dashes'),
                  listButton(BlockKind.numbered, '1.', 'Numbered'),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

// ---------------------------------------------------------------- Generate prompt
enum PromptState { notice, loading, suggestions, empty, nothing, offline }

/// The card above the toolbar for Generate prompt (Journal spec and mockups:
/// one-time notice, suggestions, empty entry, nothing to go on).
class PromptCard extends StatelessWidget {
  const PromptCard({
    super.key,
    required this.state,
    this.prompts = const [],
    this.message,
    required this.onAccept,
    required this.onNotNow,
    required this.onPick,
    required this.onClose,
  });

  final PromptState state;
  final List<String> prompts;
  final String? message;
  final VoidCallback onAccept;
  final VoidCallback onNotNow;
  final ValueChanged<String> onPick;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final Widget content = switch (state) {
      PromptState.notice => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _head('Before your first prompt', accent: true),
          const SizedBox(height: 10),
          Text(
            "To suggest questions, EmpathOS sends this entry's title, text and photos to Google's Gemini model. "
            "You'll only see this once.",
            style: J.t(14.5, c: J.body, height: 1.45),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: JButton(label: 'Not now', secondary: true, onPressed: onNotNow),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: JButton(label: 'Accept', onPressed: onAccept),
              ),
            ],
          ),
        ],
      ),
      PromptState.loading => Row(
        children: [
          const Icon(Icons.auto_awesome_outlined, color: J.bookmark, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Finding questions for you…', style: J.t(15.5, w: FontWeight.w700)),
          ),
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: J.accent)),
        ],
      ),
      PromptState.suggestions => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _head('Write more about…', accent: true, close: onClose),
          const SizedBox(height: 10),
          for (final p in prompts)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: J.paper,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: J.line),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => onPick(p),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                    child: Text(p, style: J.t(15, w: FontWeight.w600, height: 1.4)),
                  ),
                ),
              ),
            ),
          Text('Tap a question to add it to your entry.', style: J.t(12.5, c: J.muted)),
        ],
      ),
      PromptState.empty => _note('No writing prompt yet', 'To get personalized prompts, start writing or add a photo.'),
      PromptState.nothing => _note("Couldn't generate a prompt", 'Write more content or add a photo.'),
      PromptState.offline => _note("Couldn't get a prompt", message ?? 'Check your connection and try again.'),
    };
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: BoxDecoration(
        color: J.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: J.line),
        boxShadow: const [BoxShadow(color: Color(0x2E141E28), blurRadius: 24, offset: Offset(0, 8), spreadRadius: -8)],
      ),
      child: Semantics(liveRegion: true, child: content),
    );
  }

  Widget _head(String text, {bool accent = false, VoidCallback? close}) => Row(
    children: [
      Icon(Icons.auto_awesome_outlined, color: accent ? J.bookmark : J.faint, size: 22),
      const SizedBox(width: 10),
      Expanded(
        child: Text(text, style: J.t(16, w: FontWeight.w800)),
      ),
      if (close != null)
        SizedBox(
          width: 36,
          height: 36,
          child: IconButton(
            tooltip: 'Close',
            padding: EdgeInsets.zero,
            onPressed: close,
            icon: const Icon(Icons.close, size: 20, color: J.ink),
          ),
        ),
    ],
  );

  Widget _note(String title, String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 2),
        child: Icon(Icons.auto_awesome_outlined, color: J.faint, size: 22),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: J.t(15.5, w: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(text, style: J.t(14, c: J.body, height: 1.4)),
          ],
        ),
      ),
      SizedBox(
        width: 36,
        height: 36,
        child: IconButton(
          tooltip: 'Close',
          padding: EdgeInsets.zero,
          onPressed: onClose,
          icon: const Icon(Icons.close, size: 20, color: J.muted),
        ),
      ),
    ],
  );
}

// ---------------------------------------------------------------- Voice
enum _Voice { starting, denied, unavailable, listening, paused, finishing, nothing }

/// Voice entry (Journal spec; FR7.2–7.4): speech becomes text while the client
/// talks (streamed through the backend to Deepgram). Add to entry puts the words in the editor, where
/// they can be fixed; nothing is saved until Save. The audio is never kept.
class VoicePanel extends ConsumerStatefulWidget {
  const VoicePanel({super.key, required this.onWords, required this.onClose});

  /// The words heard, once the client taps Add to entry.
  final ValueChanged<String> onWords;

  /// Closed (with or without words).
  final VoidCallback onClose;

  @override
  ConsumerState<VoicePanel> createState() => _VoicePanelState();
}

class _VoicePanelState extends ConsumerState<VoicePanel> {
  static const limit = Duration(minutes: 10);

  late final SpeechEngine _engine = ref.read(speechEngineProvider);
  StreamSubscription<Transcript>? _sub;
  AppLifecycleListener? _lifecycle;
  Timer? _ticker;
  _Voice _phase = _Voice.starting;
  Transcript _heard = Transcript.empty;
  Duration _spoken = Duration.zero;

  @override
  void initState() {
    super.initState();
    _sub = _engine.transcripts.listen((t) {
      if (mounted) setState(() => _heard = t);
    });
    // Leaving the app pauses listening; the words so far are kept.
    _lifecycle = AppLifecycleListener(
      onHide: () {
        if (_phase == _Voice.listening) _pause();
      },
    );
    unawaited(_begin());
  }

  Future<void> _begin() async {
    _ticker?.cancel();
    setState(() {
      _phase = _Voice.starting;
      _heard = Transcript.empty;
    });
    if (!await ref.read(mediaGatewayProvider).requestMicrophone()) {
      if (mounted) setState(() => _phase = _Voice.denied);
      return;
    }
    if (!mounted) return;
    try {
      await _engine.start(); // listening at once, even while it connects
    } on Object catch (e) {
      debugPrint('microphone unavailable: $e');
      if (mounted) setState(() => _phase = _Voice.unavailable);
      return;
    }
    if (!mounted) {
      unawaited(_engine.cancel());
      return;
    }
    final uid = ref.read(clientUidProvider);
    if (uid != null) ref.read(consentsRepoProvider).markUsedVoice(uid);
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
            if (mounted) setState(() => _phase = _Voice.unavailable);
          },
        ),
      );
    }
    _spoken = Duration.zero;
    setState(() => _phase = _Voice.listening);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_phase != _Voice.listening || !mounted) return;
      setState(() => _spoken += const Duration(seconds: 1));
      if (_spoken >= limit) unawaited(_finish());
    });
  }

  Future<void> _pause() async {
    setState(() => _phase = _Voice.paused);
    await _engine.pause();
  }

  Future<void> _resume() async {
    await _engine.resume();
    if (mounted) setState(() => _phase = _Voice.listening);
  }

  Future<void> _finish() async {
    if (_phase == _Voice.finishing) return;
    setState(() => _phase = _Voice.finishing);
    _ticker?.cancel();
    final heard = await _engine.stop();
    if (!mounted) return;
    final text = heard.text.trim();
    if (text.isEmpty) {
      setState(() => _phase = _Voice.nothing);
      return;
    }
    widget.onWords(text);
    widget.onClose();
  }

  Future<void> _cancel() async {
    _ticker?.cancel();
    if (_phase == _Voice.listening || _phase == _Voice.paused || _phase == _Voice.finishing) {
      setState(() => _phase = _Voice.nothing);
      await _engine.cancel();
    }
    widget.onClose();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _lifecycle?.dispose();
    unawaited(_sub?.cancel());
    if (_phase == _Voice.listening || _phase == _Voice.paused) unawaited(_engine.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final listening = _phase == _Voice.listening;
    final Widget body = switch (_phase) {
      _Voice.starting => _line(Icons.mic_none, 'Starting the microphone…'),
      _Voice.denied => _problem(
        'EmpathOS needs the microphone to hear you',
        'Allow the microphone in your phone settings, then try again.',
        [
          Expanded(
            child: JButton(
              label: 'Open settings',
              secondary: true,
              onPressed: () => ref.read(mediaGatewayProvider).openSettings(),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: JButton(label: 'Try again', onPressed: _begin),
          ),
        ],
      ),
      _Voice.unavailable => _problem(
        "Voice isn't available right now",
        'Check your internet connection and try again, or type your entry instead.',
        const [],
      ),
      _Voice.nothing => _problem(
        "We didn't catch anything",
        'Try again a little closer to the phone, somewhere quieter if you can.',
        [
          Expanded(
            child: JButton(label: 'Try again', onPressed: _begin),
          ),
        ],
      ),
      _ => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _Pulse(on: listening),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(switch (_phase) {
                      _Voice.paused => 'Paused',
                      _Voice.finishing => 'One moment…',
                      _ => 'Listening',
                    }, style: J.t(16.5, w: FontWeight.w800)),
                    Text('${fmtElapsed(_spoken)} of 10:00', style: J.t(13, c: J.muted)),
                  ],
                ),
              ),
              SizedBox(
                width: 36,
                height: 36,
                child: IconButton(
                  tooltip: 'Stop and discard',
                  padding: EdgeInsets.zero,
                  onPressed: _cancel,
                  icon: const Icon(Icons.close, size: 20, color: J.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56, maxHeight: 150),
            child: SingleChildScrollView(
              reverse: true,
              child: SizedBox(
                width: double.infinity,
                child: _heard.isEmpty
                    ? Text(
                        _engine.isPrepared
                            ? 'Start talking. Your words appear here.'
                            : 'Getting voice ready… Keep talking: your words will appear in a moment.',
                        style: J.t(15.5, c: J.muted, height: 1.45),
                      )
                    : Text.rich(
                        key: const Key('spoken-words'),
                        TextSpan(
                          style: J.t(16, height: 1.5),
                          children: [
                            TextSpan(text: _heard.sentences.join(' ')),
                            if (_heard.partial.isNotEmpty)
                              TextSpan(
                                text: '${_heard.sentences.isEmpty ? '' : ' '}${_heard.partial}',
                                style: const TextStyle(color: J.muted),
                              ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text('Pause between sentences. You can fix any word before you save.', style: J.t(12.5, c: J.muted)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: JButton(
                  label: _phase == _Voice.paused ? 'Resume' : 'Pause',
                  icon: _phase == _Voice.paused ? Icons.mic_none : Icons.pause,
                  secondary: true,
                  onPressed: _phase == _Voice.finishing ? null : (_phase == _Voice.paused ? _resume : _pause),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: JButton(
                  label: _phase == _Voice.finishing ? 'One moment…' : 'Add to entry',
                  onPressed: _phase == _Voice.finishing ? null : _finish,
                ),
              ),
            ],
          ),
        ],
      ),
    };
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: BoxDecoration(
        color: J.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: J.line),
        boxShadow: const [BoxShadow(color: Color(0x2E141E28), blurRadius: 24, offset: Offset(0, 8), spreadRadius: -8)],
      ),
      child: Semantics(liveRegion: true, child: body),
    );
  }

  Widget _line(IconData icon, String text) => Row(
    children: [
      Icon(icon, color: J.accent),
      const SizedBox(width: 12),
      Expanded(
        child: Text(text, style: J.t(15.5, w: FontWeight.w700)),
      ),
    ],
  );

  Widget _problem(String title, String text, List<Widget> actions) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.mic_off_outlined, color: J.muted),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: J.t(15.5, w: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(text, style: J.t(14, c: J.body, height: 1.4)),
              ],
            ),
          ),
          SizedBox(
            width: 36,
            height: 36,
            child: IconButton(
              tooltip: 'Close',
              padding: EdgeInsets.zero,
              onPressed: widget.onClose,
              icon: const Icon(Icons.close, size: 20, color: J.muted),
            ),
          ),
        ],
      ),
      if (actions.isNotEmpty) ...[const SizedBox(height: 12), Row(children: actions)],
    ],
  );
}

/// The red dot that breathes while listening.
class _Pulse extends StatefulWidget {
  const _Pulse({required this.on});

  final bool on;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void initState() {
    super.initState();
    if (widget.on) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_Pulse old) {
    super.didUpdateWidget(old);
    if (widget.on && !_c.isAnimating) _c.repeat(reverse: true);
    if (!widget.on) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (_, _) => Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: J.accentTint,
        shape: BoxShape.circle,
        boxShadow: widget.on
            ? [
                BoxShadow(
                  color: J.accent.withValues(alpha: .25 * _c.value),
                  spreadRadius: 6 * _c.value,
                ),
              ]
            : null,
      ),
      child: Icon(widget.on ? Icons.mic : Icons.mic_none, color: J.accentDark, size: 22),
    ),
  );
}
