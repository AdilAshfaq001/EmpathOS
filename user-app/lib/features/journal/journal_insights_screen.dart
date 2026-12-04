import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'journal_widgets.dart';

/// Journal insights (A12): for each week, how often the client wrote and the
/// topics that came up most (from Gemini's topics; no emotions, section 3.9).
class JournalInsightsScreen extends ConsumerWidget {
  const JournalInsightsScreen({super.key});

  static const weeksShown = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(journalEntriesProvider);
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final weeks = weeksOf(entries.valueOrNull ?? const [], now).take(weeksShown).toList();
    return AppPage(
      title: 'Journal insights',
      children: [
        const Muted('Patterns from what you wrote. Only you see this page.'),
        const SizedBox(height: 12),
        if (entries.isLoading && !entries.hasValue)
          const Loading()
        else if (weeks.isEmpty)
          const EmptyState(
            icon: Icons.insights_outlined,
            text: 'Write a few entries and the topics you write about will show here.',
          )
        else
          for (final w in weeks) Padding(padding: const EdgeInsets.only(bottom: 12), child: _WeekCard(w, now)),
      ],
    );
  }
}

/// One week of entries (Monday to Sunday).
class JournalWeek {
  JournalWeek(this.start, this.entries);

  final DateTime start;
  final List<JournalEntry> entries;

  /// Days of the week (0 = Monday) with at least one entry.
  Set<int> get days => {for (final e in entries) e.createdAt.weekday - 1};

  /// Topics from the entries' current text, most frequent first (ties: first seen).
  List<String> topTopics([int n = 5]) {
    final count = <String, int>{};
    final shown = <String, String>{};
    for (final e in entries) {
      if (!e.topicsCurrent) continue;
      for (final t in {...e.topics!.all.map((t) => t.toLowerCase())}) {
        count[t] = (count[t] ?? 0) + 1;
      }
      for (final t in e.topics!.all) {
        shown.putIfAbsent(t.toLowerCase(), () => t);
      }
    }
    final order = shown.keys.toList();
    final keys = count.keys.toList()
      ..sort(
        (a, b) => count[b] != count[a] ? count[b]!.compareTo(count[a]!) : order.indexOf(a).compareTo(order.indexOf(b)),
      );
    return keys.take(n).map((k) => shown[k]!).toList();
  }
}

/// Entries grouped by week, newest week first.
List<JournalWeek> weeksOf(List<JournalEntry> entries, DateTime now) {
  final byWeek = <DateTime, List<JournalEntry>>{};
  for (final e in entries) {
    (byWeek[weekStart(e.createdAt)] ??= []).add(e);
  }
  final starts = byWeek.keys.toList()..sort((a, b) => b.compareTo(a));
  return [for (final s in starts) JournalWeek(s, byWeek[s]!)];
}

class _WeekCard extends StatelessWidget {
  const _WeekCard(this.week, this.now);

  final JournalWeek week;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final thisWeek = weekStart(now);
    final label = week.start == thisWeek
        ? 'This week'
        : week.start == thisWeek.subtract(const Duration(days: 7))
        ? 'Last week'
        : 'Week of ${fmtDay(week.start)}';
    final n = week.entries.length;
    final topics = week.topTopics();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Muted(label, size: 13),
            const SizedBox(height: 2),
            Text(
              n == 1 ? 'You wrote once' : 'You wrote $n times',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Column(
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: week.days.contains(i) ? AppColors.primary : AppColors.mutedBg,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text('MTWTFSS'[i], style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                      ],
                    ),
                  ),
              ],
            ),
            const SectionLabel('Things you wrote about'),
            if (topics.isEmpty) const Muted('No topics yet.') else TopicChips(topics),
          ],
        ),
      ),
    );
  }
}
