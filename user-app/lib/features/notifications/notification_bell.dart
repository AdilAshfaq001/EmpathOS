import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/providers.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';

class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(unreadCountProvider);
    return IconButton(
      tooltip: count == 0 ? 'Notifications' : 'Notifications, $count unread',
      onPressed: () => context.go('/notifications'),
      icon: Badge(
        isLabelVisible: count > 0,
        label: Text(count > 9 ? '9+' : '$count'),
        backgroundColor: AppColors.count,
        textColor: AppColors.onCount,
        child: const AppIcon(Ic.bell),
      ),
    );
  }
}
