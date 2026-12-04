import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Find a therapist (M10.1): only Verified therapists with a published
/// profile are listed, with their PMDC or HEC badge.
class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});

  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen> {
  final _search = TextEditingController();
  String _query = '';
  String? _tag;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// The most common specialties and languages, as filter chips.
  static List<String> topTags(List<Therapist> all, {int max = 8}) {
    final counts = <String, int>{};
    final label = <String, String>{};
    for (final t in all) {
      for (final tag in t.tags.toSet()) {
        final k = tag.toLowerCase();
        counts[k] = (counts[k] ?? 0) + 1;
        label.putIfAbsent(k, () => tag);
      }
    }
    final keys = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!) != 0 ? counts[b]!.compareTo(counts[a]!) : a.compareTo(b));
    return keys.take(max).map((k) => label[k]!).toList();
  }

  @override
  Widget build(BuildContext context) {
    final therapists = ref.watch(publishedTherapistsProvider);
    return AppPage(
      title: 'Find a therapist',
      children: [
        TextField(
          controller: _search,
          decoration: InputDecoration(
            hintText: 'Search by name or concern',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() {
                      _search.clear();
                      _query = '';
                    }),
                  ),
          ),
          textInputAction: TextInputAction.search,
          onChanged: (v) => setState(() => _query = v),
        ),
        ...therapists.when(
          loading: () => const [Loading()],
          error: (e, _) => [ErrorText(errorText(e), onRetry: () => ref.invalidate(publishedTherapistsProvider))],
          data: (all) {
            if (all.isEmpty) {
              return const [
                EmptyState(
                  icon: Icons.person_search_outlined,
                  text: 'No therapists are taking bookings right now. Please check back soon.',
                ),
              ];
            }
            final tags = topTags(all);
            final shown = all
                .where((t) => t.matches(_query))
                .where((t) => _tag == null || t.tags.any((x) => x.toLowerCase() == _tag!.toLowerCase()))
                .toList();
            return [
              if (tags.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in tags)
                        ChoiceChip(
                          label: Text(tag),
                          selected: _tag == tag,
                          onSelected: (on) => setState(() => _tag = on ? tag : null),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Muted(
                  '${shown.length} ${shown.length == 1 ? 'therapist' : 'therapists'} · all verified',
                  size: 13,
                ),
              ),
              if (shown.isEmpty)
                const EmptyState(icon: Icons.search_off, text: 'No therapists match. Try another word.')
              else
                for (final t in shown) ...[TherapistCard(t), const SizedBox(height: 12)],
            ];
          },
        ),
      ],
    );
  }
}

class TherapistCard extends ConsumerWidget {
  const TherapistCard(this.therapist, {super.key});

  final Therapist therapist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = therapist;
    final next = ref.watch(nextFreeSlotProvider(t.id));
    final now = ref.watch(nowProvider).valueOrNull ?? DateTime.now();
    final meta = [
      if (t.yearsExperience != null) '${t.yearsExperience} years',
      if (t.sessionFee != null) fmtFee(t.sessionFee!),
      t.modesText,
    ];
    return TapCard(
      onTap: () => context.go('/therapists/${t.id}'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InitialsAvatar(t.fullName, size: 56),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.fullName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                const SizedBox(height: 2),
                Muted(t.title.isNotEmpty ? t.title : t.professionLabel),
                const SizedBox(height: 8),
                VerifiedBadge(t.badgeText),
                const SizedBox(height: 8),
                Text(meta.join(' · '), style: const TextStyle(fontSize: 14, color: AppColors.ink)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.schedule, size: 15, color: AppColors.muted),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Muted(
                        switch (next) {
                          AsyncData(value: final Slot s) => 'Next: ${fmtSoon(s.start, now)}',
                          AsyncData() => 'No open times right now',
                          _ => 'Checking times…',
                        },
                        size: 13,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
