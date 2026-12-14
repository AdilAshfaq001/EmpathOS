import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../therapists/therapist_avatar.dart';

/// One appointment in a list (M10.3): who, when, what it needs, and Join when
/// open. What waits for the client has a lavender edge.
class AppointmentCard extends ConsumerWidget {
  const AppointmentCard(this.appointment, {super.key});

  final Appointment appointment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = appointment;
    final join = watchJoinState(ref, a);
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final (label, tone) = sessionStatus(a, now);
    final waits = a.needsClient(now);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: waits ? const [BoxShadow(color: Color(0xFFE6E2F4), spreadRadius: 2)] : null,
      ),
      child: Card(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: waits ? const Color(0xFFB9AFDD) : AppColors.cardLine),
        ),
        child: InkWell(
          onTap: () => context.go('/appointments/${a.id}'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                TherapistAvatar(a.therapistId, a.therapistName, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  // The label goes under the time when there is no room next to it.
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            shortName(a.therapistName),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                          ),
                          Muted(fmtSoon(a.start, now)),
                        ],
                      ),
                      if (join.canJoin && !waits)
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => context.go('/appointments/${a.id}/precall'),
                          child: Text(join.kind == JoinKind.rejoin ? 'Rejoin' : 'Join'),
                        )
                      else
                        Pill(label, tone: tone),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
