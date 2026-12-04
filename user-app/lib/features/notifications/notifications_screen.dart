import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'notification_text.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(notificationsProvider);
    final now = ref.watch(nowProvider).valueOrNull ?? DateTime.now();
    return AppPage(
      title: 'Notifications',
      children: [
        ...list.when(
          loading: () => const [Loading()],
          error: (e, _) => [
            ErrorText(errorText(e), onRetry: () {
              final uid = ref.read(clientUidProvider);
              if (uid != null) ref.invalidate(notificationsOfProvider(uid));
            }),
          ],
          data: (items) => items.isEmpty
              ? const [EmptyState(icon: Icons.notifications_none, text: 'No notifications yet.')]
              : [
                  Card(
                    child: Column(
                      children: [
                        for (final (i, n) in items.indexed) ...[
                          if (i > 0) const Divider(height: 1),
                          _Item(n, now: now),
                        ],
                      ],
                    ),
                  ),
                ],
        ),
      ],
    );
  }
}

class _Item extends ConsumerWidget {
  const _Item(this.n, {required this.now});

  final AppNotification n;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
        leading: Icon(notificationIcon(n.type), color: AppColors.primary),
        title: Text(
          notificationText(n),
          style: TextStyle(fontWeight: n.unread ? FontWeight.w700 : FontWeight.w400, fontSize: 15),
        ),
        subtitle: n.createdAt == null ? null : Text(fmtAgo(n.createdAt!, now)),
        trailing: n.unread
            ? Semantics(
                label: 'Unread',
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                ),
              )
            : null,
        onTap: () {
          if (n.unread) ref.read(notificationsRepoProvider).markRead(n.id).ignore();
          final target = notificationTarget(n);
          if (target != null) context.go(target);
        },
      );
}
