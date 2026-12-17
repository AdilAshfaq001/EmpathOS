import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/providers.dart';
import '../../ui/icons.dart';
import '../../ui/main_nav.dart';
import '../../ui/widgets.dart';

/// The account, how booking works, notifications and sign out.
class MeScreen extends ConsumerWidget {
  const MeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).valueOrNull;
    final name = (user?.displayName ?? '').trim();
    final email = user?.email ?? '';
    final unread = ref.watch(unreadCountProvider);
    return AppPage(
      title: 'Me',
      nav: MainTab.me,
      gap: 14,
      children: [
        Row(
          children: [
            InitialsAvatar(name.isEmpty ? email : name, size: 60),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (name.isNotEmpty) PageTitle(name, size: 21),
                  Muted(email),
                ],
              ),
            ),
          ],
        ),
        RowCard([
          ListRow(
            leading: const IconTile(Ic.doc),
            title: 'How booking works',
            onTap: () => context.go('/me/booking'),
          ),
          ListRow(
            leading: const IconTile(Ic.face),
            title: 'Face check',
            subtitle: 'Preview · how your face looks right now',
            onTap: () => context.go('/me/face'),
          ),
          ListRow(
            leading: const IconTile(Ic.bell),
            title: 'Notifications',
            subtitle: unread == 0 ? null : '$unread unread',
            onTap: () => context.go('/notifications'),
          ),
          ListRow(
            leading: const IconTile(Ic.logout),
            title: 'Sign out',
            trailing: const SizedBox.shrink(),
            onTap: () => ref.read(authRepoProvider).signOut(),
          ),
        ]),
      ],
    );
  }
}
