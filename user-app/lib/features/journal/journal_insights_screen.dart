import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../data/journal_repo.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/widgets.dart';
import 'journal_ui.dart';
import 'journal_widgets.dart';

/// Insights (Journal spec, three-dot menu): entries this year, the current
/// and longest streak, words written; then this week: the days written, the
/// things written about, and one thing that seemed to help. Earlier weeks
/// follow (FR7.10).
class JournalInsightsScreen extends StatelessWidget {
  const JournalInsightsScreen({super.key});

  @override
  Widget build(BuildContext context) => const JournalGate(child: _Insights());
}

/// Streaks: consecutive calendar days with at least one entry.
class Streaks {
  const Streaks(this.current, this.longest);

  final int current;
  final int longest;

  /// The current streak counts today, or yesterday if today has no entry yet;
  /// a missed day resets it to zero.
  static Streaks of(Iterable<DateTime> times, DateTime now) {
    final days = {for (final t in times) dateOnly(t)}.toList()..sort();
    var longest = 0;
    var run = 0;
    DateTime? prev;
    for (final d in days) {
      run = prev != null && d.difference(prev).inDays == 1 ? run + 1 : 1;
      if (run > longest) longest = run;
      prev = d;
    }
    final set = days.toSet();
    final today = dateOnly(now);
    var cur = 0;
    var day = set.contains(today) ? today : today.subtract(const Duration(days: 1));
    while (set.contains(day)) {
      cur++;
      day = DateTime(day.year, day.month, day.day - 1);
    }
    return Streaks(cur, longest);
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

/// What seemed to help this week, from Gemini (null: nothing stood out, or
/// it couldn't be reached). Asked again when the week's entries change.
final helpedNoteProvider = FutureProvider.autoDispose.family<HelpedNote?, String>((ref, key) async {
  final start = DateTime.parse(key.split('|').first);
  try {
    return await ref.read(journalRepoProvider).helpedNote(start);
  } on Object {
    return null;
  }
});

class _Insights extends ConsumerWidget {
  const _Insights();

  static const earlierWeeks = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(journalEntriesProvider);
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final list = entries.valueOrNull ?? const <JournalEntry>[];
    final thisYear = list.where((e) => e.createdAt.year == now.year).length;
    final streaks = Streaks.of(list.map((e) => e.createdAt), now);
    final words = list.fold<int>(0, (a, e) => a + e.words);
    final weeks = weeksOf(list, now);
    final start = weekStart(now);
    final week = weeks.where((w) => w.start == start).firstOrNull ?? JournalWeek(start, const []);
    final earlier = weeks.where((w) => w.start.isBefore(start)).take(earlierWeeks).toList();
    final numbers = NumberFormat('#,##0');
    String days(int n) => n == 1 ? '1 day' : '$n days';

    return Scaffold(
      backgroundColor: J.paper,
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 64,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  JIconButton(icon: Icons.arrow_back, tooltip: 'Back', onTap: () => context.go('/journal')),
                  const SizedBox(width: 4),
                  Text('Insights', style: J.barTitle),
                ],
              ),
            ),
            Expanded(
              child: entries.isLoading && !entries.hasValue
                  ? const Loading()
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(J.hPad, 4, J.hPad, 28),
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _Tile(
                                Icons.calendar_today_outlined,
                                J.accent,
                                numbers.format(thisYear),
                                'Entries this year',
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _Tile(
                                Icons.local_fire_department_outlined,
                                J.bookmark,
                                days(streaks.current),
                                'Current streak',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _Tile(
                                Icons.emoji_events_outlined,
                                J.bookmark,
                                days(streaks.longest),
                                'Longest streak',
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(child: _Tile(Icons.notes_rounded, J.accent, numbers.format(words), 'Words written')),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _WeekCard(week, title: 'This week', helped: true),
                        const SizedBox(height: 14),
                        Text(
                          'Only you see these unless you choose to share.',
                          style: J.t(13.5, c: J.muted),
                          textAlign: TextAlign.center,
                        ),
                        if (earlier.isNotEmpty) ...[
                          const SizedBox(height: 26),
                          const JLabel('Earlier weeks'),
                          const SizedBox(height: 10),
                          for (final w in earlier)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _WeekCard(
                                w,
                                title: w.start == start.subtract(const Duration(days: 7))
                                    ? 'Last week'
                                    : 'Week of ${fmtDay(w.start)}',
                              ),
                            ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.icon, this.colour, this.value, this.label);

  final IconData icon;
  final Color colour;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label: $value',
    excludeSemantics: true,
    child: Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: J.card,
        border: Border.all(color: J.line),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: colour, size: 22),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: J.t(28, w: FontWeight.w800, height: 1.1)),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: J.t(14, w: FontWeight.w700, c: J.muted),
          ),
        ],
      ),
    ),
  );
}

class _WeekCard extends ConsumerWidget {
  const _WeekCard(this.week, {required this.title, this.helped = false});

  final JournalWeek week;
  final String title;

  /// Show "Something that seemed to help" (this week only).
  final bool helped;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final topics = week.topTopics();
    final key = '${week.start.toIso8601String()}|${[for (final e in week.entries) '${e.id}:${e.version}'].join(',')}';
    final note = helped && week.entries.isNotEmpty ? ref.watch(helpedNoteProvider(key)).valueOrNull : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: J.card,
        border: Border.all(color: J.line),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: J.t(17, w: FontWeight.w800)),
          const SizedBox(height: 12),
          Semantics(
            label: 'Written on ${week.days.length} of 7 days',
            excludeSemantics: true,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (var i = 0; i < 7; i++)
                  Column(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: week.days.contains(i) ? J.accent : J.dot,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        'MTWTFSS'[i],
                        style: J.t(12, w: FontWeight.w700, c: J.muted),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const JLabel('Things you wrote about', size: 12.5),
          const SizedBox(height: 10),
          if (topics.isEmpty)
            Text(
              week.entries.isEmpty ? 'No entries yet.' : 'Nothing yet. Topics appear a little after you save.',
              style: J.small,
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in topics)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(
                      color: J.card,
                      border: Border.all(color: J.chipLine),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(t, style: J.t(14, w: FontWeight.w700)),
                  ),
              ],
            ),
          if (note != null) ...[
            const SizedBox(height: 16),
            const JLabel('Something that seemed to help', size: 12.5),
            const SizedBox(height: 8),
            Text.rich(
              TextSpan(
                style: J.t(15, c: J.body, height: 1.45),
                children: [
                  TextSpan(text: '${note.note} '),
                  if (note.entryIds.isNotEmpty)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => context.go('/journal/insights/entries?ids=${note.entryIds.join(',')}'),
                        child: Text(
                          'See entries',
                          style: J.t(15, w: FontWeight.w700, c: J.accent).copyWith(decoration: TextDecoration.underline),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
