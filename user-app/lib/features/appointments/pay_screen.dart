import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// The demo payment (booking policy, section 10): no real money moves.
class PayScreen extends ConsumerStatefulWidget {
  const PayScreen({super.key, required this.appointmentId});

  final String appointmentId;

  @override
  ConsumerState<PayScreen> createState() => _PayScreenState();
}

class _PayScreenState extends ConsumerState<PayScreen> {
  bool _busy = false;
  String? _error;

  void _back() => context.go('/appointments/${widget.appointmentId}');

  Future<void> _pay(Appointment a) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(appointmentsRepoProvider).pay(a.id, a.fee);
      if (!mounted) return;
      showMessage(context, "Paid. You're booked.");
      _back();
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appt = ref.watch(appointmentProvider(widget.appointmentId));
    final a = appt.valueOrNull;
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    if (a == null || (a.status != ApptStatus.accepted && !_busy)) {
      return AppPage(
        title: 'Payment',
        children: [
          if (appt.isLoading)
            const Loading()
          else ...[
            if (_error != null) Notice(_error!, icon: Ic.alert, tone: Tone.danger),
            EmptyState(
              icon: Ic.wallet,
              text: 'There is nothing to pay here.',
              action: OutlinedButton(onPressed: _back, child: const Text('Back to the session')),
            ),
          ],
        ],
      );
    }
    return AppPage(
      title: 'Payment',
      maxWidth: 560,
      gap: 14,
      bottom: Foot([
        FilledButton.icon(
          onPressed: _busy ? null : () => _pay(a),
          icon: _busy ? const ButtonSpinner() : const AppIcon(Ic.lock, size: 18),
          label: Text(_busy ? 'Processing' : 'Pay ${fmtFee(a.fee)}'),
        ),
        if (a.payBy != null) Hint('Pay by ${fmtAt(a.payBy!, now)}, or the time is released'),
      ]),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 10),
          child: Column(
            children: [
              Muted('${shortName(a.therapistName)} · ${fmtAt(a.start, now)}', align: TextAlign.center),
              const SizedBox(height: 4),
              Text(
                fmtFee(a.fee),
                style: const TextStyle(fontSize: 38, height: 1.1, fontWeight: FontWeight.w900, color: AppColors.ink),
              ),
            ],
          ),
        ),
        RowCard([
          ListRow(
            leading: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: const Color(0xFFE3F3E6), borderRadius: BorderRadius.circular(12)),
              child: const Text(
                'e',
                textScaler: TextScaler.noScaling,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Color(0xFF2F7A45)),
              ),
            ),
            title: 'Easypaisa',
            subtitle: 'EmpathOS holds it until your session has taken place',
          ),
        ]),
        const DashedBox(
          color: Color(0xFFF2C48F),
          background: Color(0xFFFFF6E8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AppIcon(Ic.info, size: 16, color: AppColors.waitFg),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Demo payment, no real money',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.waitFg),
                ),
              ),
            ],
          ),
        ),
        if (_error != null) Notice(_error!, icon: Ic.alert, tone: Tone.danger),
      ],
    );
  }
}
