import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import 'journal_list_screen.dart';
import 'journal_ui.dart';
import 'journal_widgets.dart';

enum JournalFilter { bookmarked, photos, shared }

/// Search (Journal spec): words in titles and entries, plus Bookmarked, Photos
/// and Shared with Therapist filters. An entry must match every filter that is
/// on, and the words.
class JournalSearchScreen extends StatelessWidget {
  const JournalSearchScreen({super.key, this.ids});

  /// Show just these entries ("See entries" from Insights).
  final List<String>? ids;

  @override
  Widget build(BuildContext context) => JournalGate(child: _Search(ids: ids));
}

/// Whether [e] passes the search words and every filter that is on.
bool matchesSearch(JournalEntry e, String words, Set<JournalFilter> filters, {required bool shared}) =>
    e.matches(words) &&
    (!filters.contains(JournalFilter.bookmarked) || e.bookmarked) &&
    (!filters.contains(JournalFilter.photos) || e.hasPhotos) &&
    (!filters.contains(JournalFilter.shared) || shared);

class _Search extends ConsumerStatefulWidget {
  const _Search({this.ids});

  final List<String>? ids;

  @override
  ConsumerState<_Search> createState() => _SearchState();
}

class _SearchState extends ConsumerState<_Search> {
  final _words = TextEditingController();
  final _filters = <JournalFilter>{};

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(journalEntriesProvider).valueOrNull ?? const <JournalEntry>[];
    final active = ref.watch(activeSharesByEntryProvider);
    final ids = widget.ids;
    if (ids != null) {
      final shown = entries.where((e) => ids.contains(e.id)).toList();
      return Scaffold(
        backgroundColor: J.paper,
        body: SafeArea(
          child: Column(
            children: [
              _bar(Text('Entries behind this note', style: J.barTitle)),
              Expanded(child: _results(shown, active)),
            ],
          ),
        ),
      );
    }
    final q = _words.text.trim();
    final searching = q.isNotEmpty || _filters.isNotEmpty;
    final shown = searching
        ? entries.where((e) => matchesSearch(e, q, _filters, shared: isShared(active, e.id))).toList()
        : const <JournalEntry>[];
    Widget chip(JournalFilter f, String label, IconData icon) {
      final on = _filters.contains(f);
      return Semantics(
        selected: on,
        button: true,
        child: Material(
          color: on ? J.accent : J.card,
          shape: StadiumBorder(side: BorderSide(color: on ? J.accent : J.chipLine)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => setState(() => on ? _filters.remove(f) : _filters.add(f)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), // a 44 px target
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(on ? Icons.check : icon, size: 17, color: on ? Colors.white : J.ink),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: J.t(14.5, w: FontWeight.w700, c: on ? Colors.white : J.ink),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final names = {
      JournalFilter.bookmarked: 'Bookmarked',
      JournalFilter.photos: 'Photos',
      JournalFilter.shared: 'Shared',
    };
    final summary = [
      '${shown.length == 1 ? '1 entry matches' : '${shown.length} entries match'}${q.isEmpty ? '' : ' “$q”'}',
      if (_filters.isNotEmpty)
        [
          for (final f in JournalFilter.values)
            if (_filters.contains(f)) names[f],
        ].join(' + '),
    ].join(' · ');

    return Scaffold(
      backgroundColor: J.paper,
      body: SafeArea(
        child: Column(
          children: [
            _bar(
              TextField(
                key: const Key('search-words'),
                controller: _words,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                style: J.t(17, w: FontWeight.w600),
                decoration: InputDecoration(
                  hintText: 'Search your journal',
                  hintStyle: J.t(17, c: J.faint),
                  prefixIcon: const Icon(Icons.search, color: J.muted),
                  suffixIcon: q.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear',
                          icon: const Icon(Icons.close, color: J.muted),
                          onPressed: () => setState(_words.clear),
                        ),
                  filled: true,
                  fillColor: J.card,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: J.chipLine),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: J.chipLine),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: J.accent, width: 1.6),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(J.hPad, 4, J.hPad, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    chip(JournalFilter.bookmarked, 'Bookmarked', Icons.bookmark_border_rounded),
                    chip(JournalFilter.photos, 'Photos', Icons.image_outlined),
                    chip(JournalFilter.shared, 'Shared with Therapist', Icons.share_outlined),
                  ],
                ),
              ),
            ),
            if (searching)
              Padding(
                padding: const EdgeInsets.fromLTRB(J.hPad, 14, J.hPad, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    summary,
                    style: J.t(14, w: FontWeight.w700, c: J.muted),
                  ),
                ),
              ),
            Expanded(
              child: searching
                  ? (shown.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(32),
                            child: Text(
                              'No entries match.',
                              style: J.t(15, c: J.muted),
                              textAlign: TextAlign.center,
                            ),
                          )
                        : _results(shown, active))
                  : const SizedBox.shrink(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(40, 8, 40, 16),
              child: Text(
                'You can turn on several filters at once. An entry must match all of them and your search words.',
                style: J.t(13.5, c: J.muted, height: 1.4),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bar(Widget middle) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 10, J.hPad, 10),
    child: Row(
      children: [
        JIconButton(
          icon: Icons.arrow_back,
          tooltip: 'Back',
          onTap: () =>
              context.canPop() ? context.pop() : context.go(widget.ids != null ? '/journal/insights' : '/journal'),
        ),
        const SizedBox(width: 6),
        Expanded(child: middle),
      ],
    ),
  );

  Widget _results(List<JournalEntry> shown, Map<String, List<JournalShare>> active) => ListView(
    padding: const EdgeInsets.fromLTRB(J.hPad, 8, J.hPad, 16),
    children: [
      for (final e in shown)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: EntryCard(e, shared: isShared(active, e.id), onTap: () => context.go('/journal/${e.id}')),
        ),
    ],
  );
}
