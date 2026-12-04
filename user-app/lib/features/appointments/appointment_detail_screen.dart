import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Appointment detail (A15): status, time, how to meet, Join when the window
/// opens, and change or cancel until the start time.
class AppointmentDetailScreen extends ConsumerWidget {
  const AppointmentDetailScreen({super.key, required this.appointmentId});

  final String appointmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appt = ref.watch(appointmentProvider(appointmentId));
    return appt.when(
      loading: () => const AppPage(title: 'Appointment', children: [Loading()]),
      error: (e, _) => AppPage(title: 'Appointment', children: [ErrorText(errorText(e))]),
      data: (a) => a == null
          ? const AppPage(
              title: 'Appointment',
              children: [EmptyState(icon: Icons.event_busy_outlined, text: "This appointment couldn't be found.")],
            )
          : _Detail(a),
    );
  }
}

class _Detail extends ConsumerWidget {
  const _Detail(this.a);

  final Appointment a;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final join = watchJoinState(ref, a);
    final therapist = ref.watch(therapistProvider(a.therapistId)).valueOrNull;
    final window = ref.watch(joinWindowProvider).valueOrNull ?? 10;
    return AppPage(
      title: 'Appointment',
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                InitialsAvatar(a.therapistName, size: 60),
                const SizedBox(height: 10),
                Text(a.therapistName, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                StatusPill(a.status),
                const SizedBox(height: 14),
                InfoRow(Icons.calendar_today_outlined, fmtLongDay(a.start)),
                InfoRow(Icons.schedule, fmtRange(a.start, a.end)),
                InfoRow(
                  a.online ? Icons.videocam_outlined : Icons.place_outlined,
                  a.online
                      ? 'Video call in the app'
                      : 'In person${(therapist?.place ?? '').isEmpty ? '' : ' at ${therapist!.place}'}',
                ),
                if (a.note.isNotEmpty) InfoRow(Icons.notes_outlined, 'Your note: “${a.note}”'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        ..._statusInfo(context, a),
        if (join.shown) ...[
          const SizedBox(height: 4),
          FilledButton.icon(
            onPressed: join.canJoin ? () => context.go('/appointments/${a.id}/precall') : null,
            icon: const Icon(Icons.videocam_outlined),
            label: Text(join.kind == JoinKind.rejoin ? 'Rejoin call' : 'Join call'),
          ),
          const SizedBox(height: 8),
          Muted(
            switch (join.kind) {
              JoinKind.tooEarly =>
                'You can join from ${fmtTime(join.opensAt!)} (${fmtIn(join.opensAt!.difference(now))}), $window minutes before the start.',
              JoinKind.notConfirmed => 'You can join once the request is confirmed, $window minutes before the start.',
              JoinKind.rejoin => 'Your session is still open. You can rejoin until your therapist ends it.',
              _ => 'This call is not recorded.',
            },
            align: TextAlign.center,
            size: 13.5,
          ),
        ],
        if (a.canRate) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => context.go('/appointments/${a.id}/rate'),
            icon: const Icon(Icons.star_outline),
            label: const Text('Rate this session'),
          ),
        ],
        if (ref.watch(shareTargetsProvider).any((t) => t.id == a.therapistId)) ...[
          const SizedBox(height: 18),
          Card(
            child: ListTile(
              leading: const Icon(Icons.people_outline, color: AppColors.primary),
              title: const Text("What you're sharing"),
              subtitle: Text(_sharedCount(ref, a.therapistId)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/journal/sharing?therapist=${a.therapistId}'),
            ),
          ),
        ],
        if (a.canChange(now)) ...[
          const SizedBox(height: 18),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.event_repeat),
                  title: const Text('Change time'),
                  subtitle: const Text('Your therapist confirms the new time'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.go('/therapists/${a.therapistId}/book?reschedule=${a.id}'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.event_busy_outlined, color: AppColors.dangerFg),
                  title: const Text('Cancel appointment', style: TextStyle(color: AppColors.dangerFg)),
                  onTap: () => _cancel(context, ref),
                ),
              ],
            ),
          ),
        ],
        if (a.status == ApptStatus.rejected || a.status == ApptStatus.cancelled || a.status == ApptStatus.noShow) ...[
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: () => context.go('/therapists/${a.therapistId}'),
            child: const Text('Book another time'),
          ),
        ],
      ],
    );
  }

  /// Active journal shares with this therapist (section 3.13).
  String _sharedCount(WidgetRef ref, String tid) {
    final n = ref.watch(activeSharesByEntryProvider).values.where((l) => l.any((s) => s.therapistId == tid)).length;
    return switch (n) { 0 => 'Nothing shared yet', 1 => '1 journal entry', _ => '$n journal entries' };
  }

  List<Widget> _statusInfo(BuildContext context, Appointment a) {
    final who = a.therapistName;
    final note = switch (a.status) {
      ApptStatus.pending => Notice(
          'Waiting for $who to confirm. A request that isn\'t answered by the start time is cancelled automatically.',
          icon: Icons.hourglass_top_outlined,
          tone: Tone.wait,
        ),
      ApptStatus.confirmed when !a.online => Notice('Confirmed. $who will meet you in person.', tone: Tone.ok),
      ApptStatus.rejected => Notice(
          a.rejectMessage.isEmpty ? "$who couldn't take this time." : "$who couldn't take this time: “${a.rejectMessage}”",
          tone: Tone.danger,
        ),
      ApptStatus.cancelled => Notice(
          switch (a.cancelledBy) {
            'user' => 'You cancelled this appointment.',
            'therapist' => '$who cancelled this appointment${a.cancelReason.isEmpty ? '.' : ': “${a.cancelReason}”'}',
            _ => a.cancelReason.isEmpty ? 'This appointment was cancelled.' : 'This appointment was cancelled. ${a.cancelReason}',
          },
        ),
      ApptStatus.noShow => Notice(switch (a.noShowBy) {
          'user' => 'This session was marked as missed because you didn\'t join.',
          'therapist' => '$who didn\'t join, so this session was marked as missed.',
          _ => 'Nobody joined this session, so it was marked as missed.',
        }),
      ApptStatus.completed => Notice(
          a.rating == null
              ? 'Session completed.'
              : 'Session completed. You rated it ${a.rating} ${a.rating == 1 ? 'star' : 'stars'}.',
          icon: Icons.check_circle_outline,
          tone: Tone.ok,
        ),
      _ => null,
    };
    return note == null ? const [] : [note, const SizedBox(height: 12)];
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final reason = await showDialog<String>(context: context, builder: (_) => _CancelDialog(a.therapistName));
    if (reason == null) return; // kept it
    try {
      await ref.read(appointmentsRepoProvider).cancel(a.id, reason: reason);
      if (context.mounted) showMessage(context, 'Appointment cancelled.');
    } on ApiError catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }
}

/// Confirms a cancellation; pops with the (optional) reason, or null to keep it.
class _CancelDialog extends StatefulWidget {
  const _CancelDialog(this.therapistName);

  final String therapistName;

  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Cancel this appointment?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${widget.therapistName} will be told, and the time becomes free for others.'),
            const SizedBox(height: 12),
            TextField(
              controller: _reason,
              maxLength: 300,
              decoration: const InputDecoration(labelText: 'Reason (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep it')),
          TextButton(
            onPressed: () => Navigator.pop(context, _reason.text.trim()),
            style: TextButton.styleFrom(foregroundColor: AppColors.dangerFg),
            child: const Text('Cancel appointment'),
          ),
        ],
      );
}
