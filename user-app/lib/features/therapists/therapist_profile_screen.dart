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

/// Therapist profile (A14): who they are, sessions kept, the session's length
/// and fee, the verification badge, and reviews.
class TherapistProfileScreen extends ConsumerWidget {
  const TherapistProfileScreen({super.key, required this.therapistId});

  final String therapistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(therapistProvider(therapistId));
    if (t.valueOrNull case final Therapist found) return _Profile(found);
    return AppPage(
      nav: MainTab.therapists,
      inner: true,
      children: [
        if (t.isLoading)
          const Loading()
        else if (t.hasError)
          ErrorText(errorText(t.error!))
        else
          const EmptyState(icon: Ic.user, text: "This therapist isn't taking bookings right now."),
      ],
    );
  }
}

class _Profile extends ConsumerWidget {
  const _Profile(this.t);

  final Therapist t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final open = t.takesBookings(now);
    final until = t.pausedUntil;
    const line = VerticalDivider(width: 1, color: Color(0xFFF0EBE4));
    return AppPage(
      nav: MainTab.therapists,
      inner: true,
      gap: 16,
      bottom: Foot([
        FilledButton.icon(
          onPressed: open ? () => context.go('/therapists/${t.id}/book') : null,
          icon: open ? const AppIcon(Ic.calendar, size: 18) : null,
          label: Text(open ? 'See available times' : 'Not taking bookings'),
        ),
        Hint(
          !open
              ? until != null && until.isAfter(now) && until.year < 9000
                  ? 'Takes new bookings again from ${fmtDay(until)}'
                  : "They aren't taking new bookings right now"
              : switch (ref.watch(nextFreeSlotProvider(t.id))) {
                  AsyncData(value: final Slot s) => 'Earliest available: ${fmtAt(s.start, now).replaceFirst(', ', ' at ')}',
                  AsyncData() => 'No open times soon',
                  _ => 'Checking times…',
                },
        ),
      ]),
      children: [
        Row(
          children: [
            TherapistAvatar.of(t, size: 76),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PageTitle(t.fullName, size: 22),
                  const SizedBox(height: 2),
                  Muted(t.title.isEmpty ? t.professionLabel : t.title),
                  if (t.title.isNotEmpty && t.title.toLowerCase() != t.professionLabel.toLowerCase())
                    _Line(Ic.graduation, t.professionLabel),
                  if (t.gender == 'female' || t.gender == 'male')
                    _Line(Ic.user, t.gender == 'female' ? 'Woman' : 'Man'),
                  if (t.yearsExperience != null)
                    _Line(Ic.briefcase, '${t.yearsExperience} ${t.yearsExperience == 1 ? 'year' : 'years'} of practice'),
                ],
              ),
            ),
          ],
        ),
        KeptCard(t),
        if (t.about.isNotEmpty) Section('About', [Para(t.about)]),
        Section('Session details', [
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    _Detail(Ic.clock, 'Length', '${t.sessionMinutes} minutes'),
                    line,
                    if (t.sessionFee != null) ...[_Detail(Ic.wallet, 'Fee', fmtFee(t.sessionFee!)), line],
                    const _Detail(Ic.video, 'Type', 'Video call'),
                  ],
                ),
              ),
            ),
          ),
        ]),
        if (t.specialties.isNotEmpty) Section('Can help you with', [HelpChips(t.specialties)]),
        if (t.languages.isEmpty)
          VerifiedLine(t.badgeText)
        else
          Section('Languages', [Para(t.languages.join(', ')), VerifiedLine(t.badgeText)]),
        Section('Reviews', [ReviewsCard(t)]),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.text);

  final Ic icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 1),
        child: Row(
          children: [
            AppIcon(icon, size: 15, color: AppColors.primary),
            const SizedBox(width: 6),
            Expanded(child: Muted(text)),
          ],
        ),
      );
}

class _Detail extends StatelessWidget {
  const _Detail(this.icon, this.label, this.value);

  final Ic icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
        child: MergeSemantics(
          child: Column(
            children: [
              AppIcon(icon, size: 22, color: AppColors.primary),
              const SizedBox(height: 6),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              const SizedBox(height: 2),
              Muted(value, size: 13, align: TextAlign.center),
            ],
          ),
        ),
      );
}
