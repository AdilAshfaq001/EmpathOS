import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Asks before something ends. The safe choice is the main button. True only
/// when the client chose [go].
Future<bool> confirmSheet(
  BuildContext context, {
  required String title,
  required String text,
  required String keep,
  required String go,
}) async =>
    await showAppSheet<bool>(
      context,
      builder: (ctx) => SheetBody([
        SheetTitle(title),
        Para(text),
        FilledButton(onPressed: () => Navigator.pop(ctx, false), child: Text(keep)),
        GhostButton(go, danger: true, onPressed: () => Navigator.pop(ctx, true)),
      ]),
    ) ??
    false;

/// Cancel a booked session: the exact refund first, then the decision.
Future<void> showCancelSheet(BuildContext context, Appointment a, {required VoidCallback onReschedule}) async {
  final result = await showAppSheet<String>(context, builder: (_) => _CancelSheet(a));
  if (!context.mounted) return;
  if (result == 'reschedule') return onReschedule();
  if (result == 'cancelled') showMessage(context, 'Session cancelled.');
}

class _CancelSheet extends ConsumerStatefulWidget {
  const _CancelSheet(this.a);

  final Appointment a;

  @override
  ConsumerState<_CancelSheet> createState() => _CancelSheetState();
}

class _CancelSheetState extends ConsumerState<_CancelSheet> {
  ChangeOptions? _o;
  String? _error;
  bool _why = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final o = await ref.read(appointmentsRepoProvider).options(widget.a.id);
      if (mounted) setState(() => _o = o);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _cancel(int refund) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(appointmentsRepoProvider).cancel(widget.a.id, refund: refund);
      if (mounted) Navigator.pop(context, 'cancelled');
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
      if (e.isConflict) await _load(); // a deadline passed meanwhile: show the new amount
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _reason(String why) => switch (why) {
        'over_24h' => 'more than 24 hrs before',
        '24h_to_2h' => '24 to 2 hrs before',
        'under_2h' => 'less than 2 hrs before',
        'grace' => 'you paid only a short while ago',
        'locked' => 'the rate from when you asked to reschedule',
        'capped' => 'you rescheduled less than 24 hrs before',
        'therapist_asked' => 'your therapist asked to reschedule',
        _ => '',
      };

  static String _share(int percent) => switch (percent) { 100 => 'Full refund', 0 => 'No refund', _ => '$percent% back' };

  @override
  Widget build(BuildContext context) {
    final o = _o;
    return SheetBody([
      const SheetTitle('Cancel this session?'),
      if (_error != null) Notice(_error!, icon: Ic.alert, tone: Tone.danger),
      if (o == null && _error == null)
        const Loading()
      else if (o != null && !o.canCancel)
        const Para("This session can't be cancelled any more.")
      else if (o != null) ...[
        _RefundBox(o, '${_share(o.percent)} · ${_reason(o.why)}'),
        if (_why)
          _Timeline(o.timeline)
        else
          LinkButton('Why this amount?', icon: Ic.info, onPressed: () => setState(() => _why = true)),
      ],
      FilledButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Keep my session')),
      if (o != null && o.canCancel) ...[
        if (o.canReschedule)
          OutlinedButton(
            onPressed: _busy ? null : () => Navigator.pop(context, 'reschedule'),
            child: const Text('Reschedule instead, free'),
          ),
        GhostButton(
          o.refund > 0 ? 'Cancel and get ${fmtFee(o.refund)} back' : 'Cancel without refund',
          danger: true,
          onPressed: _busy ? null : () => _cancel(o.refund),
        ),
      ],
    ]);
  }
}

class _RefundBox extends StatelessWidget {
  const _RefundBox(this.o, this.why);

  final ChangeOptions o;
  final String why;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (o.percent) {
      100 => (const Color(0xFFE3F1E8), const Color(0xFF21553A)),
      0 => (const Color(0xFFF6E1DF), const Color(0xFF7D2C22)),
      _ => (const Color(0xFFFBEFDC), const Color(0xFF6A440D)),
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18)),
      child: Column(
        children: [
          Text("You'll get back", style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: fg)),
          Text(
            fmtFee(o.refund),
            style: const TextStyle(fontSize: 34, height: 1.25, fontWeight: FontWeight.w900, color: AppColors.ink),
          ),
          Text(
            why,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: fg),
          ),
        ],
      ),
    );
  }
}

/// How the refund changes until the session starts.
class _Timeline extends ConsumerWidget {
  const _Timeline(this.steps);

  final List<RefundStep> steps;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clock = ref.read(clockProvider)();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'How your refund changes',
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.muted),
        ),
        const SizedBox(height: 8),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, s) in steps.indexed) ...[
                if (i > 0) const Divider(height: 1),
                _step(s, first: i == 0, last: i == steps.length - 1, clock: clock),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _step(RefundStep s, {required bool first, required bool last, required DateTime clock}) {
    final (bar, fg) = switch (s.percent) {
      100 => (const Color(0xFF3F8A62), AppColors.okFg),
      0 => (const Color(0xFFC0584A), const Color(0xFF93352A)),
      _ => (const Color(0xFFE2A25F), AppColors.waitFg),
    };
    return Container(
      color: first ? const Color(0xFFF7F6FB) : null,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Container(width: 8, decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(4))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    last ? 'Until the session starts' : 'Until ${fmtAt(s.until, clock)}',
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    s.percent == 0 ? 'No refund' : '${_CancelSheetState._share(s.percent)} · ${fmtFee(s.refund)}',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: fg),
                  ),
                ],
              ),
            ),
            if (first) const Center(child: Pill('Now', tone: Tone.info)),
          ],
        ),
      ),
    );
  }
}
