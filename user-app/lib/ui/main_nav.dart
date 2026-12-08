import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../state/providers.dart';
import 'icons.dart';
import 'theme.dart';

enum MainTab {
  home('/', 'Home', Ic.home),
  journal('/journal', 'Journal', Ic.book),
  therapists('/therapists', 'Therapists', Ic.users),
  me('/me', 'Me', Ic.user);

  const MainTab(this.path, this.label, this.icon);

  final String path;
  final String label;
  final Ic icon;
}

/// The journal has its own theme; the bar looks the same on every tab.
final _theme = buildTheme();

/// The bottom bar. Therapists counts the bookings that wait for the client,
/// and opens on them when there are any.
class MainNav extends ConsumerWidget {
  const MainNav(this.current, {super.key, this.root = true});

  final MainTab current;

  /// False on a page inside the tab, where tapping the tab goes back to its start.
  final bool root;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = ref.watch(needsClientCountProvider);
    Color color(Set<WidgetState> s) => s.contains(WidgetState.selected) ? AppColors.deep : const Color(0xFF66737D);
    return Theme(
      data: _theme,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0xFFEBE6DE))),
        ),
        child: NavigationBarTheme(
          data: NavigationBarThemeData(
            iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(size: 22, color: color(s))),
            labelTextStyle: WidgetStateProperty.resolveWith(
              (s) => TextStyle(fontFamily: 'Nunito', fontSize: 12, fontWeight: FontWeight.w800, color: color(s)),
            ),
          ),
          child: NavigationBar(
            height: 68,
            backgroundColor: AppColors.card,
            indicatorColor: AppColors.tint,
            elevation: 0,
            selectedIndex: current.index,
            onDestinationSelected: (i) {
              final tab = MainTab.values[i];
              if (tab == current && root) return;
              context.go(tab == MainTab.therapists && waiting > 0 ? '/appointments' : tab.path);
            },
            destinations: [
              for (final t in MainTab.values)
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: t == MainTab.therapists && waiting > 0,
                    backgroundColor: AppColors.count,
                    textColor: AppColors.onCount,
                    label: Text('$waiting', style: const TextStyle(fontWeight: FontWeight.w800)),
                    child: AppIcon(t.icon),
                  ),
                  label: t.label,
                  tooltip: t == MainTab.therapists && waiting > 0 ? 'Therapists, $waiting waiting for you' : t.label,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
