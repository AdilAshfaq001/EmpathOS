import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/providers.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../appointments/appointment_card.dart';
import '../notifications/notification_bell.dart';

/// For now Home holds the parts of the app that are built: finding a
/// therapist, appointments and the journal (the full Home dashboard, M3, comes later).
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
      actions: [
        const NotificationBell(),
        PopupMenuButton<String>(
          tooltip: 'Menu',
          onSelected: (v) {
            if (v == 'signout') ref.read(authRepoProvider).signOut();
          },
          itemBuilder: (_) => const [PopupMenuItem(value: 'signout', child: Text('Sign out'))],
        ),
      ],
      children: [
        Text(name.isEmpty ? 'Hello' : 'Hello, $name',
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.ink)),
        const SizedBox(height: 4),
        const Muted('Talk to a verified therapist when you need to.'),
        if (upcoming.isNotEmpty) ...[
          const SectionLabel('Next appointment'),
          AppointmentCard(upcoming.first),
        ],
        const SectionLabel('What would you like to do?'),
        _BigTile(
          icon: Icons.search,
          title: 'Find a therapist',
          subtitle: 'Psychiatrists and clinical psychologists, verified with PMDC or HEC',
          onTap: () => context.go('/therapists'),
        ),
        const SizedBox(height: 12),
        _BigTile(
          icon: Icons.event_note_outlined,
          title: 'My appointments',
          subtitle: switch (upcoming.length) {
            0 => 'Nothing booked yet',
            1 => '1 upcoming',
            final n => '$n upcoming',
          },
          onTap: () => context.go('/appointments'),
        ),
        const SizedBox(height: 12),
        _BigTile(
          icon: Icons.menu_book_outlined,
          title: 'Journal',
          subtitle: switch (thisWeek) {
            0 => "Write what's on your mind",
            1 => '1 entry this week',
            final n => '$n entries this week',
          },
          onTap: () => context.go('/journal'),
        ),
      ],
    );
  }
}

class _BigTile extends StatelessWidget {
  const _BigTile({required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TapCard(
        onTap: onTap,
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: const Color(0xFFCFE0EA), borderRadius: BorderRadius.circular(14)),
              child: Icon(icon, color: AppColors.primary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                  const SizedBox(height: 2),
                  Muted(subtitle),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppColors.muted),
          ],
        ),
      );
}
