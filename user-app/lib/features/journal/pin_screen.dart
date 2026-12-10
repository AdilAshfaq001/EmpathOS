import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/journal_lock_repo.dart';
import '../../state/providers.dart';
import 'journal_ui.dart';

enum PinMode {
  /// Opening a locked journal.
  unlock,

  /// Turning the lock on: choose a PIN, then type it again.
  set,

  /// Current PIN, then a new one twice.
  change,

  /// Current PIN, then the lock is off.
  off,
}

/// The journal PIN (Journal spec, "Lock Journal"): 4–6 digits.
class PinScreen extends ConsumerStatefulWidget {
  const PinScreen({super.key, required this.mode});

  final PinMode mode;

  @override
  ConsumerState<PinScreen> createState() => _PinScreenState();
}

enum _Step { current, choose, confirm }

class _PinScreenState extends ConsumerState<PinScreen> {
  static const minDigits = 4;
  static const maxDigits = 6;
  static const triesBeforeWait = 5;

  late _Step _step = widget.mode == PinMode.set ? _Step.choose : _Step.current;
  String _pin = '';
  String _chosen = '';
  String? _error;
  bool _checking = false;
  int _wrong = 0;
  DateTime? _waitUntil;
  Timer? _ticker;

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  int? get _lockDigits => ref.read(journalLockProvider).valueOrNull?.digits;

  String get _title => switch (_step) {
    _Step.current => widget.mode == PinMode.unlock ? 'Enter your journal PIN' : 'Enter your current PIN',
    _Step.choose => widget.mode == PinMode.change ? 'Choose a new PIN' : 'Choose a journal PIN',
    _Step.confirm => 'Type the PIN again',
  };

  String get _subtitle => switch (_step) {
    _Step.current when widget.mode == PinMode.unlock => 'Your journal is locked. Enter your 4–6 digit PIN to open it.',
    _Step.current => 'To change the lock, enter the PIN you use now.',
    _Step.choose => 'Use 4 to 6 digits. You’ll need it every time you open your journal.',
    _Step.confirm => 'So we know it’s the one you meant.',
  };

  bool get _waiting => _waitUntil != null && DateTime.now().isBefore(_waitUntil!);

  void _press(String d) {
    if (_checking || _waiting || _pin.length >= maxDigits) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += d;
      _error = null;
    });
    // A known length checks itself; choosing a PIN needs Next.
    final target = switch (_step) {
      _Step.current => _lockDigits,
      _Step.confirm => _chosen.length,
      _Step.choose => null,
    };
    if (target != null && target > 0 && _pin.length == target) _submit();
    if (_step == _Step.choose && _pin.length == maxDigits) _submit();
  }

  void _delete() {
    if (_pin.isEmpty || _checking) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submit() async {
    final uid = ref.read(clientUidProvider);
    if (uid == null) return;
    final repo = ref.read(journalLockRepoProvider);
    switch (_step) {
      case _Step.current:
        final lock = ref.read(journalLockProvider).valueOrNull;
        if (lock == null || !lock.on) return _done();
        setState(() => _checking = true);
        final ok = await repo.check(lock, _pin);
        if (!mounted) return;
        setState(() => _checking = false);
        if (!ok) return _wrongPin();
        _wrong = 0;
        if (widget.mode == PinMode.unlock) {
          ref.read(journalUnlockedProvider.notifier).state = true;
          return;
        }
        if (widget.mode == PinMode.off) {
          await repo.turnOff(uid);
          ref.read(journalUnlockedProvider.notifier).state = true;
          if (mounted) showJournalMessage(context, 'Journal lock turned off');
          return _done();
        }
        setState(() {
          _step = _Step.choose;
          _pin = '';
        });
      case _Step.choose:
        if (_pin.length < minDigits) return;
        setState(() {
          _chosen = _pin;
          _pin = '';
          _step = _Step.confirm;
        });
      case _Step.confirm:
        if (_pin != _chosen) {
          HapticFeedback.heavyImpact();
          setState(() {
            _error = "Those PINs don't match. Choose one again.";
            _pin = '';
            _chosen = '';
            _step = _Step.choose;
          });
          return;
        }
        setState(() => _checking = true);
        await repo.setPin(uid, _chosen);
        ref.read(journalUnlockedProvider.notifier).state = true;
        if (!mounted) return;
        showJournalMessage(context, widget.mode == PinMode.change ? 'PIN changed' : 'Journal locked with your PIN');
        _done();
    }
  }

  void _wrongPin() {
    HapticFeedback.heavyImpact();
    _wrong++;
    setState(() {
      _pin = '';
      if (_wrong >= triesBeforeWait) {
        _waitUntil = DateTime.now().add(const Duration(seconds: 30));
        _error = 'Too many tries. Wait 30 seconds, or use Forgot PIN.';
        _ticker?.cancel();
        _ticker = Timer.periodic(const Duration(seconds: 1), (t) {
          if (!mounted) return t.cancel();
          if (!_waiting) {
            t.cancel();
            setState(() {
              _wrong = 0;
              _error = null;
            });
          } else {
            setState(() {});
          }
        });
      } else {
        _error = "That PIN isn't right. Try again.";
      }
    });
  }

  void _done() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/journal');
    }
  }

  Future<void> _forgot() async {
    final uid = ref.read(clientUidProvider);
    final email = ref.read(sessionProvider).valueOrNull?.email ?? '';
    if (uid == null) return;
    final go = await confirmJournal(
      context,
      title: 'Reset your PIN?',
      body:
          'We’ll email a link to ${_masked(email)}. Open it on any phone or computer and your journal PIN is removed. '
          'Then you can open your journal and choose a new one.',
      yes: 'Send link',
    );
    if (!go || !mounted) return;
    try {
      await ref.read(journalLockRepoProvider).sendReset(uid);
      if (mounted) showJournalMessage(context, 'Link sent to ${_masked(email)}');
    } on LockError catch (e) {
      if (mounted) showJournalMessage(context, e.message);
    }
  }

  static String _masked(String email) {
    final at = email.indexOf('@');
    if (at <= 1) return email.isEmpty ? 'your email' : email;
    return '${email[0]}${'•' * (at - 1).clamp(1, 6)}${email.substring(at)}';
  }

  @override
  Widget build(BuildContext context) {
    final unlocking = widget.mode == PinMode.unlock;
    final dots = switch (_step) {
      _Step.current => (_lockDigits ?? 0) > 0 ? _lockDigits! : maxDigits,
      _Step.confirm => _chosen.length,
      _Step.choose => maxDigits,
    };
    final wait = _waiting ? _waitUntil!.difference(DateTime.now()).inSeconds + 1 : 0;
    return Scaffold(
      backgroundColor: J.paper,
      appBar: AppBar(
        backgroundColor: J.paper,
        automaticallyImplyLeading: false,
        leading: JIconButton(
          icon: unlocking ? Icons.close : Icons.arrow_back,
          tooltip: unlocking ? 'Close' : 'Back',
          onTap: () => unlocking ? context.go('/') : _done(),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 4),
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: J.accentTint, borderRadius: BorderRadius.circular(20)),
              child: const Icon(Icons.lock_outline, color: J.accentDark, size: 28),
            ),
            const SizedBox(height: 20),
            Text(
              _title,
              style: J.t(23, w: FontWeight.w800),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 36),
              child: Text(
                _subtitle,
                style: J.t(15, c: J.muted, height: 1.4),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 26),
            Semantics(
              label: '${_pin.length} of $dots digits entered',
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < dots; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      margin: const EdgeInsets.symmetric(horizontal: 7),
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < _pin.length ? J.accent : Colors.transparent,
                        border: Border.all(color: i < _pin.length ? J.accent : J.faint, width: 2),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(
              height: 44,
              child: Center(
                child: Text(
                  _waiting ? 'Too many tries. Try again in $wait s, or use Forgot PIN.' : (_error ?? ''),
                  style: J.t(14, w: FontWeight.w700, c: J.danger),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            _Keypad(
              onDigit: _press,
              onDelete: _delete,
              onNext: _step == _Step.choose && _pin.length >= minDigits && !_checking ? _submit : null,
              showNext: _step == _Step.choose,
            ),
            const Spacer(),
            if (_step == _Step.current) ...[
              TextButton(
                onPressed: _forgot,
                style: TextButton.styleFrom(
                  foregroundColor: J.accentDark,
                  textStyle: J.t(16, w: FontWeight.w800),
                ),
                child: const Text('Forgot PIN?', style: TextStyle(decoration: TextDecoration.underline)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 0, 32, 18),
                child: Text(
                  "We'll email a reset link to the address you log in with.",
                  style: J.t(13.5, c: J.muted),
                  textAlign: TextAlign.center,
                ),
              ),
            ] else
              const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({required this.onDigit, required this.onDelete, required this.onNext, required this.showNext});

  final ValueChanged<String> onDigit;
  final VoidCallback onDelete;
  final VoidCallback? onNext;
  final bool showNext;

  @override
  Widget build(BuildContext context) {
    Widget key(String d) => _Key(
      label: d,
      onTap: () => onDigit(d),
      child: Text(d, style: J.t(28, w: FontWeight.w800)),
    );
    Widget row(List<Widget> keys) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: keys),
    );
    return Column(
      children: [
        row([key('1'), key('2'), key('3')]),
        row([key('4'), key('5'), key('6')]),
        row([key('7'), key('8'), key('9')]),
        row([
          showNext
              ? _Key(
                  label: 'Next',
                  onTap: onNext,
                  plain: true,
                  child: Text(
                    'Next',
                    style: J.t(17, w: FontWeight.w800, c: onNext == null ? J.faint : J.accent),
                  ),
                )
              : const SizedBox(width: 64 + 2 * 20),
          key('0'),
          _Key(
            label: 'Delete',
            onTap: onDelete,
            plain: true,
            child: const Icon(Icons.backspace_outlined, color: J.ink, size: 24),
          ),
        ]),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.label, required this.onTap, required this.child, this.plain = false});

  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final bool plain;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: plain ? Colors.transparent : J.card,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 64, height: 64, child: Center(child: child)),
        ),
      ),
    ),
  );
}
