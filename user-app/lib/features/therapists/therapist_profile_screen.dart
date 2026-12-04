import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Therapist profile with the verification badge (A14).
class TherapistProfileScreen extends ConsumerWidget {
  const TherapistProfileScreen({super.key, required this.therapistId});

  final String therapistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final therapist = ref.watch(therapistProvider(therapistId));
    return therapist.when(
      loading: () => const AppPage(children: [Loading()]),
      error: (e, _) => AppPage(children: [ErrorText(errorText(e))]),
      data: (t) => t == null
          ? const AppPage(
              children: [
                EmptyState(
                  icon: Icons.person_off_outlined,
                  text: "This therapist isn't taking bookings right now.",
                ),
              ],
            )
          : _Profile(t),
    );
  }
}

class _Profile extends StatelessWidget {
  const _Profile(this.t);

  final Therapist t;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      bottom: FilledButton.icon(
        onPressed: () => context.go('/therapists/${t.id}/book'),
        icon: const Icon(Icons.calendar_month_outlined),
        label: const Text('See available times'),
      ),
      children: [
        Center(child: InitialsAvatar(t.fullName, size: 88)),
        const SizedBox(height: 12),
        Text(t.fullName,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink)),
        const SizedBox(height: 4),
        Muted(
          [t.title.isNotEmpty ? t.title : t.professionLabel, if (t.yearsExperience != null) '${t.yearsExperience} years']
              .join(' · '),
          align: TextAlign.center,
          size: 15,
        ),
        const SizedBox(height: 10),
        Center(child: VerifiedBadge(t.badgeText)),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                _Stat('${t.sessionMinutes} min', 'session'),
                if (t.sessionFee != null) _Stat(fmtFee(t.sessionFee!), 'per session'),
                _Stat(t.modesText, t.offersInPerson && !t.offersOnline ? 'only' : 'sessions'),
              ],
            ),
          ),
        ),
        if (t.about.isNotEmpty) ...[
          const SectionLabel('About'),
          Text(t.about, style: const TextStyle(fontSize: 15.5, height: 1.45)),
        ],
        if (t.specialties.isNotEmpty) ...[
          const SectionLabel('Can help with'),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final s in t.specialties) Chip(label: Text(s))]),
        ],
        if (t.languages.isNotEmpty) ...[
          const SectionLabel('Languages'),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final s in t.languages) Chip(label: Text(s))]),
        ],
        if (t.offersInPerson && t.place.isNotEmpty) ...[
          const SectionLabel('In person'),
          InfoRow(Icons.place_outlined, t.place),
        ],
        const SizedBox(height: 16),
        const Muted(
          'The badge means an administrator checked their registration on the official PMDC or HEC records. '
          'Booking is free in the app; any session fee is settled with the therapist.',
          size: 13,
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(
          children: [
            Text(value, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 2),
            Muted(label, size: 12.5, align: TextAlign.center),
          ],
        ),
      );
}
