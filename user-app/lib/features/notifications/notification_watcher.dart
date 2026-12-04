import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import 'notification_text.dart';

/// Shows a banner when a notification arrives while the app is open
/// (in-app for now; push notifications come later).
///
/// No banner for a notification about the page on screen: that page updates
/// live, so the banner would only cover it (it's counted as read). None during
/// a call either; those stay unread in the list.
class NotificationWatcher extends ConsumerStatefulWidget {
  const NotificationWatcher({
    super.key,
    required this.child,
    required this.messengerKey,
    required this.onOpen,
    this.location,
  });

  final Widget child;
  final GlobalKey<ScaffoldMessengerState> messengerKey;
  final void Function(String location) onOpen;

  /// Where the app is now (the router's path).
  final String Function()? location;

  @override
  ConsumerState<NotificationWatcher> createState() => _NotificationWatcherState();
}

class _NotificationWatcherState extends ConsumerState<NotificationWatcher> {
  /// Ids already seen, for [_seenFor]. The first list for a person only fills
  /// this, so older notifications never pop up as banners.
  String? _seenFor;
  Set<String> _seen = {};

  void _onList(String uid, List<AppNotification> list) {
    if (_seenFor != uid) {
      _seenFor = uid;
      _seen = list.map((n) => n.id).toSet();
      return;
    }
    final fresh = list.where((n) => n.unread && !_seen.contains(n.id)).toList();
    _seen.addAll(list.map((n) => n.id));
    if (fresh.isEmpty) return;
    final here = widget.location?.call();
    final repo = ref.read(notificationsRepoProvider);
    final others = <AppNotification>[];
    for (final n in fresh) {
      if (here != null && notificationTarget(n) == here) {
        repo.markRead(n.id).ignore();
      } else {
        others.add(n);
      }
    }
    if (others.isEmpty || (here != null && here.endsWith('/call'))) return;
    final n = others.first;
    final target = notificationTarget(n);
    widget.messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(notificationText(n)),
          duration: const Duration(seconds: 6),
          action: target == null
              ? null
              : SnackBarAction(
                  label: 'View',
                  onPressed: () {
                    repo.markRead(n.id).ignore();
                    widget.onOpen(target);
                  },
                ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(clientUidProvider);
    if (uid != null) {
      ref.listen(notificationsOfProvider(uid), (_, next) {
        final list = next.valueOrNull;
        if (list != null && !next.isLoading) _onList(uid, list);
      });
    }
    return widget.child;
  }
}
