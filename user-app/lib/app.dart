import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'features/notifications/notification_watcher.dart';
import 'router.dart';
import 'ui/theme.dart';

final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

class EmpathosApp extends ConsumerWidget {
  const EmpathosApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'EmpathOS',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      routerConfig: router,
      scaffoldMessengerKey: scaffoldMessengerKey,
      builder: (context, child) => NotificationWatcher(
        messengerKey: scaffoldMessengerKey,
        onOpen: (location) => router.go(location),
        location: () => router.routerDelegate.currentConfiguration.uri.path,
        child: child ?? const SizedBox.shrink(),
      ),
    );
  }
}
