import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Sharing manager (A16, section 3.13): per therapist, which entries they can
/// read and since when. Nothing is shared unless the client turns it on, and
/// they can stop at any time.
class SharingScreen extends ConsumerStatefulWidget {
  const SharingScreen({super.key, this.therapistId});

  /// Open on this therapist (from an appointment).
  final String? therapistId;

  @override
  ConsumerState<SharingScreen> createState() => _SharingScreenState();
}

class _SharingScreenState extends ConsumerState<SharingScreen> {
  String? _tid;

  /// Entries the client ticked or unticked (entry id -> shared).
  final _choice = <String, bool>{};

  @override
  Widget build(BuildContext context) {
    final targets = ref.watch(shareTargetsProvider);
    final entries = ref.watch(journalEntriesProvider);
    if (targets.isEmpty) {
      return AppPage(
        title: 'Sharing',
        children: const [
          EmptyState(
            icon: Icons.people_outline,
            text: 'Once a therapist accepts your booking, you can choose journal entries to share with them here.',
          ),
        ],
      );
    }
    final tid = targets.any((t) => t.id == _tid)
        ? _tid!
        : (targets.any((t) => t.id == widget.therapistId) ? widget.therapistId! : targets.first.id);
    final therapist = targets.firstWhere((t) => t.id == tid);
    final active = <String, JournalShare>{
      for (final list in ref.watch(activeSharesByEntryProvider).values)
        for (final s in list)
          if (s.therapistId == tid) s.itemRef: s,
    };
    bool on(String jid) => _choice[jid] ?? active.containsKey(jid);
    final changed = _choice.entries.any((c) => c.value != active.containsKey(c.key));
    final list = entries.valueOrNull ?? const <JournalEntry>[];

    return AppPage(
      title: 'Sharing',
      bottom: FilledButton(onPressed: changed ? () => _save(tid, active) : null, child: const Text('Save choices')),
      children: [
        Text(
          'You choose what ${therapist.name} sees',
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink),
        ),
        const SizedBox(height: 6),
        const Muted('Nothing is shared unless you turn it on. You can stop anytime.'),
        if (targets.length > 1) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in targets)
                ChoiceChip(
                  label: Text(t.name),
                  selected: t.id == tid,
                  onSelected: (_) => setState(() {
                    _tid = t.id;
                    _choice.clear();
                  }),
                ),
            ],
          ),
        ],
        const SectionLabel('Journal entries'),
        if (entries.isLoading && !entries.hasValue)
          const Loading()
        else if (list.isEmpty)
          const Muted('You have no journal entries yet.')
        else
          Card(
            child: Column(
              children: [
                for (final e in list)
                  CheckboxListTile(
                    value: on(e.id),
                    onChanged: (v) => setState(() => _choice[e.id] = v ?? false),
                    title: Text(e.displayTitle, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(_subtitle(e, active[e.id])),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  String _subtitle(JournalEntry e, JournalShare? s) {
    final day = fmtDay(e.createdAt);
    return s?.sharedAt != null ? '$day · Shared since ${fmtDay(s!.sharedAt!)}' : day;
  }

  void _save(String tid, Map<String, JournalShare> active) {
    final uid = ref.read(clientUidProvider);
    if (uid == null) return;
    final repo = ref.read(journalRepoProvider);
    final all = ref.read(journalSharesProvider).valueOrNull ?? const <JournalShare>[];
    for (final MapEntry(key: jid, value: want) in _choice.entries) {
      final current = active[jid];
      if (want && current == null) {
        repo.share(uid, tid, jid, previous: all.where((s) => s.id == JournalShare.idFor(uid, tid, jid)).firstOrNull);
      } else if (!want && current != null) {
        repo.stopSharing(current);
      }
    }
    setState(_choice.clear);
    showMessage(context, 'Your choices are saved.');
  }
}
