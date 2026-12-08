import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';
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
              ? const [EmptyState(icon: Ic.bell, text: 'No notifications yet')]
              : [
                  RowCard([for (final n in items) _Item(n, now: now)]),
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
  Widget build(BuildContext context, WidgetRef ref) => ListRow(
        leading: IconTile(notificationIcon(n.type)),
        title: notificationText(n),
        subtitle: n.createdAt == null ? null : fmtAgo(n.createdAt!, now),
        bold: n.unread,
        trailing: n.unread
            ? Semantics(
                label: 'Unread',
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                ),
              )
            : const SizedBox(width: 10),
        onTap: () {
          if (n.unread) ref.read(notificationsRepoProvider).markRead(n.id).ignore();
          final target = notificationTarget(n);
          if (target != null) context.go(target);
        },
      );
}
