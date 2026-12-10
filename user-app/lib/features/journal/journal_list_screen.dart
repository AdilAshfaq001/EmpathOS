import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/main_nav.dart';
import '../../ui/format.dart';
import '../../ui/widgets.dart';
import 'journal_actions.dart';
import 'journal_ui.dart';
import 'journal_widgets.dart';

/// Journal home (Journal spec, "Journal home"): every entry, newest first, with
/// search, the three-dot menu, a long-press menu on each entry, Select mode and
/// the + button.
/// The dim layer behind the journal's menus.
const _scrim = Color(0x8C1F2A33);

class JournalListScreen extends StatelessWidget {
  const JournalListScreen({super.key});

  @override
  Widget build(BuildContext context) => const JournalGate(child: _Home());
}

class _Home extends ConsumerStatefulWidget {
  const _Home();

  @override
  ConsumerState<_Home> createState() => _HomeState();
}

class _HomeState extends ConsumerState<_Home> {
  /// Select mode: the ids picked (null when not selecting).
  Set<String>? _picked;

  bool get _selecting => _picked != null;

  /// True while the More menu is open.
  bool _dim = false;

  @override
  void initState() {
    super.initState();
    // A lock removed through the emailed link: say so once, then forget it.
    ref.listenManual(journalLockProvider, (_, next) {
      final lock = next.valueOrNull;
      final uid = ref.read(clientUidProvider);
      if (lock != null && lock.wasReset && uid != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ref.read(journalLockRepoProvider).turnOff(uid);
          if (mounted) {
            showJournalMessage(context, 'Your journal PIN was removed. Turn the lock on again from the menu.');
          }
        });
      }
    }, fireImmediately: true);
  }

  void _togglePick(JournalEntry e) => setState(() {
    final p = _picked!;
    p.contains(e.id) ? p.remove(e.id) : p.add(e.id);
  });

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(journalEntriesProvider);
    final active = ref.watch(activeSharesByEntryProvider);
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final list = entries.valueOrNull ?? const <JournalEntry>[];
    final thisWeek = weekStart(now);
    final groups = <String, List<JournalEntry>>{};
    for (final e in list) {
      final label = !e.createdAt.isBefore(thisWeek)
          ? 'This week'
          : (e.createdAt.year == now.year ? fmtMonthOnly(e.createdAt) : fmtMonth(e.createdAt));
      (groups[label] ??= []).add(e);
    }

    final body = entries.isLoading && !entries.hasValue
        ? const _ListSkeleton()
        : entries.hasError && !entries.hasValue
        ? Center(
            child: Padding(padding: const EdgeInsets.all(24), child: ErrorText(errorText(entries.error!))),
          )
        : list.isEmpty
        ? const _Empty()
        : ListView(
            padding: EdgeInsets.fromLTRB(J.hPad, 4, J.hPad, _selecting ? 24 : 110),
            children: [
              for (final MapEntry(key: label, value: group) in groups.entries) ...[
                Padding(padding: const EdgeInsets.only(top: 6, bottom: 10), child: JLabel(label)),
                for (final e in group)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: EntryCard(
                      e,
                      shared: isShared(active, e.id),
                      picked: _selecting ? _picked!.contains(e.id) : null,
                      onTap: () => _selecting ? _togglePick(e) : context.go('/journal/${e.id}'),
                      onLongPress: _selecting ? null : (rect) => _longPress(e, rect),
                    ),
                  ),
              ],
            ],
          );

    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) setState(() => _picked = null);
      },
      child: Stack(
        children: [
          Scaffold(
            backgroundColor: J.paper,
            body: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  _selecting ? _selectBar(list) : _topBar(list),
                  // Placeholder cards cross-fade into the entries (or the empty page).
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: J.motion(context, 220),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      child: KeyedSubtree(key: ValueKey(body.runtimeType), child: body),
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: _selecting
                ? _SelectActions(
                    picked: [
                      for (final e in list)
                        if (_picked!.contains(e.id)) e,
                    ],
                    onDone: () => setState(() => _picked = null),
                  )
                : const MainNav(MainTab.journal),
            floatingActionButton: _selecting
                ? null
                : Semantics(
                    button: true,
                    label: 'Create entry',
                    excludeSemantics: true,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: const [
                          BoxShadow(color: Color(0x6B1E3C50), blurRadius: 24, offset: Offset(0, 10), spreadRadius: -10),
                        ],
                      ),
                      child: Material(
                        color: J.accent,
                        borderRadius: BorderRadius.circular(20),
                        child: InkWell(
                          key: const Key('create-entry'),
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => context.go('/journal/new'),
                          child: const SizedBox(
                            width: 60,
                            height: 60,
                            child: Icon(Icons.add, color: Colors.white, size: 30),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          // Dims the page while the More menu is open (the menu's route sits above this page).
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _dim ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: const ColoredBox(color: _scrim),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _topBar(List<JournalEntry> list) => SizedBox(
    height: 64,
    child: Row(
      children: [
        const SizedBox(width: 4),
        JIconButton(icon: Icons.arrow_back, tooltip: 'Back', onTap: () => context.go('/')),
        Expanded(child: Text('Journal', style: J.pageTitle)),
        JIconButton(icon: Icons.search, tooltip: 'Search', onTap: () => context.go('/journal/search')),
        Builder(
          builder: (btn) => JIconButton(icon: Icons.more_vert, tooltip: 'More options', onTap: () => _menu(btn, list)),
        ),
        const SizedBox(width: 8),
      ],
    ),
  );

  Widget _selectBar(List<JournalEntry> list) {
    final n = _picked!.length;
    final all = n == list.length && list.isNotEmpty;
    return SizedBox(
      height: 64,
      child: Row(
        children: [
          const SizedBox(width: 6),
          JIconButton(icon: Icons.close, tooltip: 'Stop selecting', onTap: () => setState(() => _picked = null)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(n == 0 ? 'Select entries' : '$n selected', style: J.t(22, w: FontWeight.w800)),
          ),
          TextButton(
            onPressed: () => setState(() => _picked = all ? {} : {for (final e in list) e.id}),
            style: TextButton.styleFrom(
              foregroundColor: J.accentDark,
              textStyle: J.t(16, w: FontWeight.w800),
            ),
            child: Text(all ? 'Select none' : 'Select all'),
          ),
          const SizedBox(width: 10),
        ],
      ),
    );
  }

  Future<void> _menu(BuildContext btn, List<JournalEntry> list) async {
    final box = btn.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset(box.size.width, box.size.height), ancestor: overlay);
    final locked = ref.read(journalLockProvider).valueOrNull?.on ?? false;
    PopupMenuItem<String> item(String value, IconData icon, String title, String sub) => PopupMenuItem<String>(
      value: value,
      height: 64,
      child: Row(
        children: [
          Icon(icon, color: J.accentDark, size: 22),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: J.t(16.5, w: FontWeight.w800)),
                Text(sub, style: J.t(13, c: J.muted)),
              ],
            ),
          ),
        ],
      ),
    );
    // showMenu has no barrier colour, so the page dims itself underneath.
    setState(() => _dim = true);
    final String? r;
    try {
      r = await showMenu<String>(
        context: context,
        position: RelativeRect.fromLTRB(at.dx - 262, at.dy - 6, overlay.size.width - at.dx + 10, 0),
        color: J.card,
        elevation: 12,
        shadowColor: const Color(0x66141E28),
        menuPadding: const EdgeInsets.symmetric(vertical: 8),
        constraints: const BoxConstraints(minWidth: 262, maxWidth: 262),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        items: [
          item('insights', Icons.bar_chart_rounded, 'Insights', 'Entries, streaks and words'),
          item(
            'lock',
            Icons.lock_outline,
            locked ? 'Journal Lock' : 'Lock Journal',
            locked ? 'Change PIN or turn off' : 'Ask for a PIN every time',
          ),
          item('export', Icons.ios_share, 'Export', 'Save all entries to your phone'),
          item('select', Icons.check_box_outlined, 'Select Entries', 'Delete, export or share some'),
        ],
      );
    } finally {
      if (mounted) setState(() => _dim = false);
    }
    if (!mounted || r == null) return;
    switch (r) {
      case 'insights':
        context.go('/journal/insights');
      case 'lock':
        if (locked) {
          await _lockOptions();
        } else {
          context.go('/journal/lock/set');
        }
      case 'export':
        if (list.isEmpty) return showJournalMessage(context, 'There are no entries to export yet.');
        await showExportSheet(context, ref, list);
      case 'select':
        setState(() => _picked = {});
    }
  }

  Future<void> _lockOptions() async {
    final r = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => JournalTheme(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SheetHandle(),
                Text('Journal lock is on', style: J.t(22, w: FontWeight.w800)),
                const SizedBox(height: 6),
                Text('Your PIN is asked every time you open your journal.', style: J.t(15, c: J.body)),
                const SizedBox(height: 20),
                JButton(label: 'Change PIN', icon: Icons.pin_outlined, onPressed: () => Navigator.pop(ctx, 'change')),
                const SizedBox(height: 12),
                JButton(
                  label: 'Turn Off Lock',
                  icon: Icons.lock_open_outlined,
                  secondary: true,
                  onPressed: () => Navigator.pop(ctx, 'off'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && r != null) context.go('/journal/lock/$r');
  }

  Future<void> _longPress(JournalEntry e, Rect rect) async {
    HapticFeedback.mediumImpact();
    final shared = isShared(ref.read(activeSharesByEntryProvider), e.id);
    final r = await Navigator.of(context).push<String>(
      PageRouteBuilder(
        opaque: false,
        barrierDismissible: true,
        barrierColor: _scrim,
        barrierLabel: 'Close menu',
        transitionDuration: const Duration(milliseconds: 160),
        reverseTransitionDuration: const Duration(milliseconds: 120),
        pageBuilder: (_, a, _) => FadeTransition(
          opacity: a,
          child: JournalTheme(
            child: _LongPressMenu(entry: e, rect: rect, shared: shared),
          ),
        ),
      ),
    );
    if (!mounted || r == null) return;
    final uid = ref.read(clientUidProvider);
    switch (r) {
      case 'edit':
        context.go('/journal/${e.id}/edit');
      case 'bookmark':
        if (uid != null) ref.read(journalRepoProvider).setBookmarked(uid, e.id, !e.bookmarked);
        showJournalMessage(context, e.bookmarked ? 'Bookmark removed' : 'Bookmarked');
      case 'share':
        final targets = ref.read(shareTargetsProvider);
        if (targets.isEmpty) return showJournalMessage(context, 'Connect with a therapist to share entries');
        shareEntries(ref, [e]);
        showJournalMessage(context, 'Shared with ${therapistName(targets)}');
      case 'unshare':
        unshareEntries(ref, [e]);
        showJournalMessage(context, 'Stopped sharing this entry');
      case 'delete':
        if (await confirmDelete(context, 1)) {
          deleteEntries(ref, [e]);
          if (mounted) showJournalMessage(context, 'Entry deleted');
        }
    }
  }
}

/// Card-shaped placeholders while the entries load, gently pulsing (still when
/// the phone asks for less motion).
class _ListSkeleton extends StatefulWidget {
  const _ListSkeleton();

  @override
  State<_ListSkeleton> createState() => _ListSkeletonState();
}

class _ListSkeletonState extends State<_ListSkeleton> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _pulse.value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: J.key, borderRadius: BorderRadius.circular(6)),
    );
    Widget card(bool photos) => Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      decoration: BoxDecoration(
        color: J.card,
        border: Border.all(color: J.line),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bar(110, 11),
          const SizedBox(height: 12),
          bar(190, 16),
          const SizedBox(height: 10),
          bar(double.infinity, 12),
          const SizedBox(height: 8),
          bar(220, 12),
          if (photos) ...[
            const SizedBox(height: 14),
            Row(children: [bar(54, 54), const SizedBox(width: 6), bar(54, 54)]),
          ],
        ],
      ),
    );
    return Semantics(
      label: 'Loading your entries',
      child: ExcludeSemantics(
        child: FadeTransition(
          opacity: Tween(begin: .55, end: 1.0).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut)),
          child: ListView(
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(J.hPad, 4, J.hPad, 24),
            children: [
              Padding(padding: const EdgeInsets.only(top: 8, bottom: 12), child: bar(84, 11)),
              card(false),
              card(true),
              card(false),
            ],
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(40, 0, 40, 80),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: J.accentTint, borderRadius: BorderRadius.circular(22)),
            child: const Icon(Icons.menu_book_outlined, color: J.accentDark, size: 32),
          ),
          const SizedBox(height: 18),
          Text(
            'Your journal is private',
            style: J.t(20, w: FontWeight.w800),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'Write about your day, or whatever is on your mind. Tap + to start your first entry.',
            style: J.t(15, c: J.body, height: 1.45),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}

/// An entry on the journal home (Journal spec: date and time, the first
/// lines, photo thumbnails, a bookmark marker; mockup: "Shared with therapist").
class EntryCard extends StatelessWidget {
  const EntryCard(this.entry, {super.key, required this.shared, required this.onTap, this.onLongPress, this.picked});

  final JournalEntry entry;
  final bool shared;
  final VoidCallback onTap;
  final void Function(Rect rect)? onLongPress;

  /// In Select mode: whether it's picked (null outside Select mode).
  final bool? picked;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final on = picked == true;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(cardDate(e.createdAt), style: J.cardDate)),
            if (e.pendingUpload)
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Tooltip(
                  message: 'Saved on this phone. Uploads when you’re online.',
                  child: Icon(
                    Icons.cloud_upload_outlined,
                    size: 16,
                    color: J.muted,
                    semanticLabel: 'Waiting to upload',
                  ),
                ),
              ),
            if (e.bookmarked)
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Icon(Icons.bookmark_border_rounded, size: 18, color: J.bookmark, semanticLabel: 'Bookmarked'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        // Untitled: the words themselves, not their first few twice.
        if (e.title.isNotEmpty) ...[
          Text(e.title, style: J.cardTitle, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (e.excerpt.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(e.excerpt, style: J.cardBody, maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ] else if (e.excerpt.isNotEmpty)
          Text(
            e.excerpt,
            style: J.cardBody.copyWith(color: J.ink),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          )
        else if (!e.hasPhotos)
          Text(e.displayTitle, style: J.cardTitle),
        if (e.hasPhotos) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 0; i < e.photos.length && i < 4; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: PhotoTile(bytes: e.photos[i].thumb, index: i, semanticLabel: 'Photo ${i + 1}'),
                ),
              if (e.photos.length > 4)
                Container(
                  width: 54,
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: J.key, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    '+${e.photos.length - 4}',
                    style: J.t(15, w: FontWeight.w800, c: J.muted),
                  ),
                ),
            ],
          ),
        ],
        if (shared) ...[const SizedBox(height: 10), const SharedPill()],
      ],
    );
    return Builder(
      builder: (cardContext) => Material(
        color: on ? J.selectTint : J.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: on ? J.accent : J.line, width: on ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress == null
              ? null
              : () {
                  final box = cardContext.findRenderObject()! as RenderBox;
                  onLongPress!(box.localToGlobal(Offset.zero) & box.size);
                },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: picked == null
                ? content
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 12, top: 2),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: on ? J.accent : J.card,
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(color: on ? J.accent : J.faint, width: 2),
                          ),
                          child: on ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
                        ),
                      ),
                      Expanded(child: content),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// The long-press menu: the entry lifted above a dimmed list, the menu under it.
class _LongPressMenu extends ConsumerWidget {
  const _LongPressMenu({required this.entry, required this.rect, required this.shared});

  final JournalEntry entry;
  final Rect rect;
  final bool shared;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = MediaQuery.sizeOf(context);
    const menuHeight = 4 * 52.0 + 16;
    final below = rect.bottom + 12 + menuHeight < size.height - 24;
    final cardTop = below ? rect.top : (size.height - 24 - menuHeight - 12 - rect.height).clamp(24.0, rect.top);
    final menuTop = below ? rect.bottom + 12 : cardTop + rect.height + 12;
    Widget item(String value, IconData icon, String label, {bool danger = false}) => InkWell(
      onTap: () => Navigator.pop(context, value),
      child: SizedBox(
        height: 52,
        child: Row(
          children: [
            const SizedBox(width: 20),
            Icon(icon, size: 21, color: danger ? J.danger : J.ink),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: J.t(16.5, w: FontWeight.w700, c: danger ? J.danger : J.ink),
              ),
            ),
          ],
        ),
      ),
    );
    return Stack(
      children: [
        Positioned.fill(child: GestureDetector(onTap: () => Navigator.pop(context))),
        Positioned(
          left: rect.left,
          top: cardTop,
          width: rect.width,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: const [BoxShadow(color: Color(0x40141E28), blurRadius: 24, offset: Offset(0, 8))],
              ),
              child: EntryCard(entry, shared: shared, onTap: () {}),
            ),
          ),
        ),
        Positioned(
          left: rect.left,
          top: menuTop,
          width: (rect.width * .62).clamp(220.0, 300.0),
          child: Material(
            color: J.card,
            elevation: 10,
            shadowColor: const Color(0x66141E28),
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  item('edit', Icons.edit_outlined, 'Edit'),
                  item(
                    'bookmark',
                    entry.bookmarked ? Icons.bookmark_remove_outlined : Icons.bookmark_border_rounded,
                    entry.bookmarked ? 'Remove Bookmark' : 'Add Bookmark',
                  ),
                  item(
                    '${shared ? 'un' : ''}share',
                    Icons.share_outlined,
                    shared ? 'Unshare with Therapist' : 'Share with Therapist',
                  ),
                  item('delete', Icons.delete_outline, 'Delete', danger: true),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Select mode's bottom bar: Delete, Export and the adaptive Share button.
class _SelectActions extends ConsumerWidget {
  const _SelectActions({required this.picked, required this.onDone});

  final List<JournalEntry> picked;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final targets = ref.watch(shareTargetsProvider);
    final active = ref.watch(activeSharesByEntryProvider);
    final allShared = picked.isNotEmpty && picked.every((e) => isShared(active, e.id));
    final none = picked.isEmpty;
    Widget action(String label, IconData icon, VoidCallback? onTap, {Color color = J.ink, String? key}) => Expanded(
      child: InkWell(
        key: key == null ? null : Key(key),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: onTap == null ? J.faint.withValues(alpha: .6) : color, size: 23),
              const SizedBox(height: 4),
              Text(
                label,
                style: J.t(13.5, w: FontWeight.w800, c: onTap == null ? J.faint.withValues(alpha: .8) : color),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
    return Container(
      decoration: const BoxDecoration(
        color: J.card,
        border: Border(top: BorderSide(color: J.line)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (targets.isEmpty && !none)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Connect with a therapist to share entries', style: J.t(12.5, c: J.muted)),
              ),
            Row(
              children: [
                action(
                  'Delete',
                  Icons.delete_outline,
                  none
                      ? null
                      : () async {
                          if (!await confirmDelete(context, picked.length)) return;
                          deleteEntries(ref, picked);
                          onDone();
                          if (context.mounted) showJournalMessage(context, '${entriesWord(picked.length)} deleted');
                        },
                  color: J.danger,
                  key: 'select-delete',
                ),
                action(
                  'Export',
                  Icons.ios_share,
                  none ? null : () => showExportSheet(context, ref, picked),
                  key: 'select-export',
                ),
                action(
                  allShared ? 'Unshare with Therapist' : 'Share to Therapist',
                  Icons.share_outlined,
                  none || targets.isEmpty
                      ? null
                      : () async {
                          if (await showShareSheet(context, ref, picked)) onDone();
                        },
                  key: 'select-share',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
