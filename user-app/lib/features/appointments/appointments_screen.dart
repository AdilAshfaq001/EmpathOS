import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/providers.dart';
import '../../ui/widgets.dart';
import 'appointment_card.dart';

/// My appointments (M10.3): Upcoming and Past, updated live.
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
      title: 'Appointments',
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Upcoming')),
            ButtonSegment(value: true, label: Text('Past')),
          ],
          selected: {_past},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _past = v.first),
        ),
        const SizedBox(height: 16),
        if (all.isLoading && !all.hasValue)
          const Loading()
        else if (all.hasError)
          ErrorText(errorText(all.error!), onRetry: () => ref.invalidate(myAppointmentsProvider))
        else if (list.isEmpty)
          EmptyState(
            icon: Icons.event_available_outlined,
            text: _past
                ? 'Past sessions will show here.'
                : "That's everything for now. You can book a time from a therapist's profile.",
            action: _past
                ? null
                : OutlinedButton(onPressed: () => context.go('/therapists'), child: const Text('Find a therapist')),
          )
        else
          for (final a in list) ...[AppointmentCard(a, key: ValueKey(a.id)), const SizedBox(height: 12)],
      ],
    );
  }
}
