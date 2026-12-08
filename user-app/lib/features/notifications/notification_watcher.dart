import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import 'notification_text.dart';

/// Shows a banner at the top when a notification arrives while the app is open
/// (in-app for now; push notifications come later).
///
/// No banner for a notification about the page on screen: that page updates
/// live, so the banner would only cover it (it's counted as read). None during
/// a call either; those stay unread in the list.
class NotificationWatcher extends ConsumerStatefulWidget {
  const NotificationWatcher({super.key, required this.child, required this.onOpen, this.location});

  final Widget child;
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

  AppNotification? _shown;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _show(AppNotification? n) {
    _timer?.cancel();
    if (n != null) _timer = Timer(const Duration(seconds: 6), () => _show(null));
    if (mounted) setState(() => _shown = n);
  }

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
    _show(others.first);
  }

  void _open(AppNotification n) {
    _show(null);
    final target = notificationTarget(n);
    if (target == null) return;
    ref.read(notificationsRepoProvider).markRead(n.id).ignore();
    widget.onOpen(target);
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
    final n = uid == null ? null : _shown;
    return Stack(
      children: [
        widget.child,
        if (n != null)
          Positioned(
            left: 12,
            right: 12,
            top: MediaQuery.paddingOf(context).top + 6,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: _Banner(notificationText(n), onOpen: () => _open(n), onClose: () => _show(null)),
              ),
            ),
          ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner(this.text, {required this.onOpen, required this.onClose});

  final String text;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        container: true,
        child: Material(
          key: const ValueKey('banner'),
          color: AppColors.ink,
          elevation: 10,
          shadowColor: Colors.black54,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              child: Row(
                children: [
                  const AppIcon(Ic.bell, size: 20, color: Colors.white),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      text,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, height: 1.35, fontWeight: FontWeight.w700, color: Colors.white),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // No Tooltip: this sits above the app's Overlay.
                  Semantics(
                    button: true,
                    label: 'Dismiss',
                    excludeSemantics: true,
                    onTap: onClose,
                    child: InkResponse(
                      key: const ValueKey('banner-close'),
                      onTap: onClose,
                      radius: 24,
                      child: Container(
                        width: 44,
                        height: 44,
                        alignment: Alignment.center,
                        child: const CircleAvatar(
                          radius: 18,
                          backgroundColor: Color(0x1FFFFFFF),
                          child: AppIcon(Ic.close, size: 16, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
