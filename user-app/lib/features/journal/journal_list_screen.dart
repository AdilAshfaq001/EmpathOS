import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'journal_widgets.dart';

/// Journal list (A10): write or speak an entry; entries by week and month,
/// with what's shared and what's still waiting to upload.
class JournalListScreen extends ConsumerStatefulWidget {
  const JournalListScreen({super.key});

  @override
  ConsumerState<JournalListScreen> createState() => _JournalListScreenState();
}

class _JournalListScreenState extends ConsumerState<JournalListScreen> {
  bool _searching = false;
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    // For people who speak entries: load the speech models now (it takes a
    // while on a slow phone), so Speak is quick.
    ref.listenManual(voiceNoticeProvider, (_, next) {
      if (next.valueOrNull == true) _warmUpSpeech();
    }, fireImmediately: true);
  }

  void _warmUpSpeech() => unawaited(ref.read(speechEngineProvider).prepare().catchError((Object _) {}));

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => JournalGate(child: _page(context));

  Widget _page(BuildContext context) {
    final entries = ref.watch(journalEntriesProvider);
    final shares = ref.watch(activeSharesByEntryProvider);
    final targets = ref.watch(shareTargetsProvider);
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final shown = (entries.valueOrNull ?? const <JournalEntry>[]).where((e) => e.matches(_query.text)).toList();

    final groups = <String, List<JournalEntry>>{};
    final thisWeek = weekStart(now);
    for (final e in shown) {
      final label = !e.createdAt.isBefore(thisWeek) ? 'This week' : fmtMonth(e.createdAt);
      (groups[label] ??= []).add(e);
    }

    return AppPage(
      title: 'Journal',
      actions: [
        IconButton(
          tooltip: _searching ? 'Close search' : 'Search',
          icon: Icon(_searching ? Icons.close : Icons.search),
          onPressed: () => setState(() {
            _searching = !_searching;
            if (!_searching) _query.clear();
          }),
        ),
        IconButton(
          tooltip: 'Journal insights',
          icon: const Icon(Icons.insights_outlined),
          onPressed: () => context.go('/journal/insights'),
        ),
        IconButton(
          tooltip: 'Sharing',
          icon: const Icon(Icons.people_outline),
          onPressed: () => context.go('/journal/sharing'),
        ),
      ],
      children: [
        if (_searching) ...[
          TextField(
            controller: _query,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Search your entries', prefixIcon: Icon(Icons.search)),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => context.go('/journal/new'),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Write'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  _warmUpSpeech();
                  context.go('/journal/speak');
                },
                icon: const Icon(Icons.mic_none),
                label: const Text('Speak'),
              ),
            ),
          ],
        ),
        if (entries.isLoading && !entries.hasValue)
          const Loading()
        else if (entries.hasError && !entries.hasValue)
          ErrorText(errorText(entries.error!))
        else if (shown.isEmpty)
          _query.text.trim().isNotEmpty
              ? Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: Muted('No entries match "${_query.text.trim()}".', align: TextAlign.center),
                )
              : const EmptyState(
                  icon: Icons.menu_book_outlined,
                  text: 'Your journal is private. Write about your day, or whatever is on your mind.',
                )
        else
          for (final MapEntry(key: label, value: list) in groups.entries) ...[
            SectionLabel(label),
            for (final e in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _EntryCard(e, sharedWith: sharedWithLabel(shares[e.id], targets)),
              ),
          ],
      ],
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard(this.entry, {this.sharedWith});

  final JournalEntry entry;
  final String? sharedWith;

  @override
  Widget build(BuildContext context) => TapCard(
    onTap: () => context.go('/journal/${entry.id}'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (entry.spoken) ...[
                  const Icon(Icons.mic_none, size: 15, color: AppColors.muted, semanticLabel: 'Spoken entry'),
                  const SizedBox(width: 4),
                ],
                Muted('${fmtDay(entry.createdAt)} · ${fmtTime(entry.createdAt)}', size: 13),
              ],
            ),
            if (sharedWith != null) Pill(sharedWith!, tone: Tone.ok, icon: Icons.people_outline),
            if (entry.pendingUpload)
              const Pill('Waiting to upload', tone: Tone.wait, icon: Icons.cloud_upload_outlined),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          entry.displayTitle,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink),
        ),
        if (entry.title.isNotEmpty || entry.excerpt.length > entry.displayTitle.length) ...[
          const SizedBox(height: 4),
          Text(
            entry.excerpt,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppColors.muted, fontSize: 14.5, height: 1.4),
          ),
        ],
      ],
    ),
  );
}
