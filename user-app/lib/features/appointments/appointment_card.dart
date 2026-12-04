import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/widgets.dart';

/// One appointment in a list (M10.3): who, when, how, status, and Join when open.
class AppointmentCard extends ConsumerWidget {
  const AppointmentCard(this.appointment, {super.key});

  final Appointment appointment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = appointment;
    final join = watchJoinState(ref, a);
    return TapCard(
      onTap: () => context.go('/appointments/${a.id}'),
      child: Row(
        children: [
          InitialsAvatar(a.therapistName, size: 46),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a.therapistName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 3),
                Muted('${fmtWhen(a.start)} · ${a.online ? 'Video' : 'In person'}'),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (join.canJoin)
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 16)),
              onPressed: () => context.go('/appointments/${a.id}/precall'),
              child: Text(join.kind == JoinKind.rejoin ? 'Rejoin' : 'Join'),
            )
          else
            StatusPill(a.status),
        ],
      ),
    );
  }
}
