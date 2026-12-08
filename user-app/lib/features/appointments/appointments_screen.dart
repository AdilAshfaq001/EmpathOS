import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/providers.dart';
import '../../ui/icons.dart';
import '../../ui/main_nav.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../therapists/therapist_bits.dart';
import 'appointment_card.dart';

/// My sessions (M10.3): Upcoming and Past, updated live. Bookings that wait
/// for the client come first.
class AppointmentsScreen extends ConsumerStatefulWidget {
  const AppointmentsScreen({super.key, this.showPast = false});

  final bool showPast;

  @override
  ConsumerState<AppointmentsScreen> createState() => _AppointmentsScreenState();
}

class _AppointmentsScreenState extends ConsumerState<AppointmentsScreen> {
  late bool _past = widget.showPast;

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(myAppointmentsProvider);
    final list = _past ? ref.watch(pastAppointmentsProvider) : ref.watch(upcomingAppointmentsProvider);
    return AppPage(
      title: 'Therapists',
      nav: MainTab.therapists,
      gap: 14,
      children: [
        const TherapistsTabs(mine: true),
        DecoratedBox(
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFE6E0D7)))),
          child: Row(children: [_tab('Upcoming', false), const SizedBox(width: 18), _tab('Past', true)]),
        ),
        if (all.isLoading && !all.hasValue)
          const Loading()
        else if (all.hasError)
          ErrorText(errorText(all.error!), onRetry: () => ref.invalidate(myAppointmentsProvider))
        else if (list.isEmpty)
          EmptyState(
            icon: Ic.calendar,
            text: _past ? 'Nothing here yet' : 'No upcoming sessions',
            action: _past
                ? null
                : OutlinedButton(onPressed: () => context.go('/therapists'), child: const Text('Find a therapist')),
          )
        else
          for (final a in list) AppointmentCard(a, key: ValueKey(a.id)),
      ],
    );
  }

  Widget _tab(String label, bool past) {
    final on = _past == past;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        onTap: () => setState(() => _past = past),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: on ? AppColors.primary : Colors.transparent, width: 2.5)),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: on ? AppColors.ink : const Color(0xFF6D7A84),
            ),
          ),
        ),
      ),
    );
  }
}
