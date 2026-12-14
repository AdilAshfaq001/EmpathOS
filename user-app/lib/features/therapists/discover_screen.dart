import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';
import '../../ui/main_nav.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'therapist_avatar.dart';
import 'therapist_bits.dart';

enum _Sort {
  name('Name', 'A to Z'),
  fee('Lowest fee', null),
  kept('Most sessions kept', 'Rarely cancels or reschedules'),
  soon('Soonest available', 'Earliest open time');

  const _Sort(this.label, this.hint);

  final String label;
  final String? hint;
}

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
  String? _concern;
  String? _language;
  String? _gender;
  _Sort _sort = _Sort.name;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Every value once, whatever its capitals, A to Z.
  static List<String> _distinct(Iterable<String> all) {
    final out = <String, String>{for (final v in all) v.toLowerCase(): v};
    return out.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  static const _genders = {'Women': 'female', 'Men': 'male'};

  static bool _has(List<String> list, String? wanted) =>
      wanted == null || list.any((x) => x.toLowerCase() == wanted.toLowerCase());

  /// Sorted as chosen; therapists who can't take a booking now come last.
  List<Therapist> _sorted(List<Therapist> list, DateTime now) {
    final next = {
      if (_sort == _Sort.soon)
        for (final t in list) t.id: ref.watch(nextFreeSlotProvider(t.id)).valueOrNull?.start,
    };
    num key(Therapist t) => switch (_sort) {
      _Sort.name => 0,
      _Sort.fee => t.sessionFee ?? 0,
      _Sort.kept => -(t.reliability.score ?? 0),
      _Sort.soon => next[t.id]?.millisecondsSinceEpoch ?? double.infinity,
    };
    int rank(Therapist t) => t.takesBookings(now) ? 0 : 1;
    final at = {for (final (i, t) in list.indexed) t.id: i}; // keeps A to Z between equals
    return [...list]..sort((a, b) {
      if (rank(a) != rank(b)) return rank(a) - rank(b);
      final c = key(a).compareTo(key(b));
      return c != 0 ? c : at[a.id]! - at[b.id]!;
    });
  }

  Future<void> _choose(String title, List<String> options, String? current, ValueChanged<String?> onPick) async {
    final picked = await showAppSheet<String>(
      context,
      builder: (ctx) => SheetBody([
        SheetTitle(title),
        Choices([
          ChoiceRow(title: 'Any', selected: current == null, onTap: () => Navigator.pop(ctx, '')),
          for (final o in options) ChoiceRow(title: o, selected: o == current, onTap: () => Navigator.pop(ctx, o)),
        ]),
      ]),
    );
    if (picked != null && mounted) setState(() => onPick(picked.isEmpty ? null : picked));
  }

  Future<void> _chooseSort() async {
    final picked = await showAppSheet<_Sort>(
      context,
      builder: (ctx) => SheetBody([
        const SheetTitle('Sort therapists'),
        Choices([
          for (final s in _Sort.values)
            ChoiceRow(title: s.label, subtitle: s.hint, selected: s == _sort, onTap: () => Navigator.pop(ctx, s)),
        ]),
      ]),
    );
    if (picked != null && mounted) setState(() => _sort = picked);
  }

  void _clearFilters() => setState(() {
    _concern = null;
    _language = null;
    _gender = null;
  });

  bool get _filtered => _concern != null || _language != null || _gender != null;

  @override
  Widget build(BuildContext context) {
    final therapists = ref.watch(publishedTherapistsProvider);
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    return AppPage(
      title: 'Therapists',
      nav: MainTab.therapists,
      gap: 14,
      children: [
        const TherapistsTabs(mine: false),
        TextField(
          controller: _search,
          style: const TextStyle(fontSize: 15.5),
          decoration: InputDecoration(
            hintText: 'Search by name or concern',
            prefixIcon: const Center(
              widthFactor: 1,
              heightFactor: 1,
              child: AppIcon(Ic.search, size: 18, color: Color(0xFF7A8791)),
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 13),
            prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 48),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const AppIcon(Ic.close, size: 18),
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
                  icon: Ic.users,
                  text: 'No therapists are taking bookings right now. Please check back soon.',
                ),
              ];
            }
            final shown = _sorted([
              for (final t in all)
                if (t.matches(_query) &&
                    _has(t.specialties, _concern) &&
                    _has(t.languages, _language) &&
                    (_gender == null || t.gender == _genders[_gender]))
                  t,
            ], now);
            return [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _FilterChip(
                    'Concern',
                    _concern,
                    onTap: () => _choose(
                      'What would you like help with?',
                      _distinct(all.expand((t) => t.specialties)),
                      _concern,
                      (v) => _concern = v,
                    ),
                  ),
                  _FilterChip(
                    'Language',
                    _language,
                    onTap: () =>
                        _choose('Speaks', _distinct(all.expand((t) => t.languages)), _language, (v) => _language = v),
                  ),
                  _FilterChip(
                    'Gender',
                    _gender,
                    onTap: () => _choose('Show', _genders.keys.toList(), _gender, (v) => _gender = v),
                  ),
                  if (_filtered) LinkButton('Clear', onPressed: _clearFilters),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${shown.length} ${shown.length == 1 ? 'therapist' : 'therapists'} · all verified',
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.muted),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _chooseSort,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const AppIcon(Ic.sort, size: 16),
                    label: Text(_sort.label, style: const TextStyle(fontSize: 14)),
                  ),
                ],
              ),
              if (shown.isEmpty)
                EmptyState(
                  icon: Ic.search,
                  text: 'No therapists match. Try another word or filter.',
                  action: !_filtered
                      ? null
                      : OutlinedButton(onPressed: _clearFilters, child: const Text('Clear filters')),
                )
              else
                _Grid(shown),
            ];
          },
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip(this.label, this.value, {required this.onTap});

  final String label;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final on = value != null;
    final fg = on ? Colors.white : const Color(0xFF4A5761);
    return Semantics(
      button: true,
      label: on ? '$label: $value' : 'Filter by ${label.toLowerCase()}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: on ? AppColors.ink : AppColors.card,
        shape: StadiumBorder(side: BorderSide(color: on ? AppColors.ink : AppColors.line, width: 1.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      value ?? label,
                      style: TextStyle(fontSize: 14, color: fg, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(width: 4),
                  AppIcon(Ic.down, size: 14, color: fg),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Two cards next to each other on a phone, three on a tablet.
class _Grid extends StatelessWidget {
  const _Grid(this.list);

  final List<Therapist> list;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final bigText = MediaQuery.textScalerOf(context).scale(10) > 14;
      final n = box.maxWidth >= 600 ? 3 : (bigText || box.maxWidth < 300 ? 1 : 2);
      return Column(
        children: [
          for (var i = 0; i < list.length; i += n)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = i; j < i + n; j++) ...[
                      if (j > i) const SizedBox(width: 10),
                      Expanded(
                        child: j < list.length
                            ? TherapistCard(list[j], key: ValueKey('therapist-${list[j].id}'))
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class TherapistCard extends ConsumerWidget {
  const TherapistCard(this.therapist, {super.key});

  final Therapist therapist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = therapist;
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final next = ref.watch(nextFreeSlotProvider(t.id));
    final stars = t.reviews.average;
    final open = t.takesBookings(now);
    final free = open && next.valueOrNull != null;
    return MergeSemantics(
      child: Semantics(
        label: stars == null
            ? t.badgeText
            : '${t.badgeText}. Rated ${stars.toStringAsFixed(1)} from ${t.reviews.count} reviews',
        child: TapCard(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
          onTap: () => context.go('/therapists/${t.id}'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(child: _Tile(t, stars)),
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.fullName, style: const TextStyle(fontSize: 14.5, height: 1.25, fontWeight: FontWeight.w800)),
                    Muted(
                      t.specialties.isNotEmpty
                          ? t.specialties.take(2).join(' · ')
                          : t.title.isNotEmpty
                          ? t.title
                          : t.professionLabel,
                      size: 12.5,
                      lines: 1,
                    ),
                    if (t.sessionFee != null) ...[
                      const SizedBox(height: 4),
                      Text(fmtFee(t.sessionFee!), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                    ],
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (free) ...[const AppIcon(Ic.clock, size: 13, color: _green), const SizedBox(width: 4)],
                        Expanded(
                          child: Text(
                            !open
                                ? 'Not taking bookings'
                                : switch (next) {
                                    AsyncData(value: final Slot s) => fmtSoon(s.start, now),
                                    AsyncData() => 'No open times soon',
                                    _ => 'Checking times…',
                                  },
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: !open ? AppColors.dangerFg : (free ? _green : AppColors.muted),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _green = Color(0xFF2C6A4C);

/// The therapist's photo (or a coloured tile with large initials) and the rating.
class _Tile extends ConsumerWidget {
  const _Tile(this.t, this.stars);

  final Therapist t;
  final double? stars;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = t.fullName;
    final photo = watchTherapistPhoto(ref, t.id, version: t.photoVersion, known: true);
    return Container(
      height: 110,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: personColor(name), borderRadius: BorderRadius.circular(13)),
      child: Stack(
        children: [
          if (photo != null)
            Positioned.fill(child: PhotoImage(photo, height: 110))
          else
            Center(
              child: Text(
                initials(name),
                textScaler: TextScaler.noScaling,
                style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, color: Color(0xFF2C4A5E)),
              ),
            ),
          Positioned(
            left: 7,
            bottom: 7,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: const Color(0xF0FFFFFF), borderRadius: BorderRadius.circular(99)),
              child: Row(
                children: [
                  if (stars != null) ...[const StarIcon(size: 13), const SizedBox(width: 3)],
                  Text(
                    stars?.toStringAsFixed(1) ?? 'New',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: AppColors.ink),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
