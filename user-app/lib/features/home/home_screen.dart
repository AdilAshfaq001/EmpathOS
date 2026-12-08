import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/providers.dart';
import '../../ui/icons.dart';
import '../../ui/main_nav.dart';
import '../../ui/widgets.dart';
import '../appointments/appointment_card.dart';
import '../notifications/notification_bell.dart';

/// For now Home holds the parts of the app that are built: finding a
/// therapist, sessions and the journal (the full Home dashboard, M3, comes later).
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).valueOrNull;
    final upcoming = ref.watch(upcomingAppointmentsProvider);
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final weekStart = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    final thisWeek = (ref.watch(journalEntriesProvider).valueOrNull ?? const [])
        .where((e) => !e.createdAt.isBefore(weekStart))
        .length;
    final name = (user?.displayName ?? '').trim().split(RegExp(r'\s+')).first;
    return AppPage(
      title: 'EmpathOS',
      nav: MainTab.home,
      actions: const [NotificationBell()],
      gap: 18,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageTitle(name.isEmpty ? 'Hello' : 'Hello, $name'),
            const SizedBox(height: 4),
            const Para('Talk to a verified therapist when you need to.'),
          ],
        ),
        if (upcoming.isNotEmpty)
          Section(upcoming.first.needsClient(now) ? 'Waiting for you' : 'Next session', [AppointmentCard(upcoming.first)]),
        Section('What would you like to do?', [
          RowCard([
            ListRow(
              leading: const IconTile(Ic.search),
              title: 'Find a therapist',
              subtitle: 'Psychiatrists and clinical psychologists, verified with PMDC or HEC',
              onTap: () => context.go('/therapists'),
            ),
            ListRow(
              leading: const IconTile(Ic.calendar),
              title: 'My sessions',
              subtitle: switch (upcoming.where((a) => a.isUpcoming).length) {
                0 => 'Nothing booked yet',
                1 => '1 upcoming',
                final n => '$n upcoming',
              },
              onTap: () => context.go('/appointments'),
            ),
            ListRow(
              leading: const IconTile(Ic.book),
              title: 'Journal',
              subtitle: switch (thisWeek) {
                0 => "Write what's on your mind",
                1 => '1 entry this week',
                final n => '$n entries this week',
              },
              onTap: () => context.go('/journal'),
            ),
          ]),
        ]),
      ],
    );
  }
}
