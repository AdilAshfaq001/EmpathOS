import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api.dart';
import '../../data/appointments_repo.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';
import '../../ui/main_nav.dart';
import '../../ui/widgets.dart';
import '../call/safety_sheet.dart';
import 'change_sheets.dart';
import 'session_bits.dart';

/// One booking from request to review (A15, booking policy V2): what is
/// happening, what the client can do about it, and by when.
class AppointmentDetailScreen extends ConsumerWidget {
  const AppointmentDetailScreen({super.key, required this.appointmentId});

  final String appointmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appt = ref.watch(appointmentProvider(appointmentId));
    if (appt.valueOrNull case final Appointment a) return _Detail(a);
    return AppPage(
      title: 'Session',
      nav: MainTab.therapists,
      inner: true,
      children: [
        if (appt.isLoading)
          const Loading()
        else if (appt.hasError)
          ErrorText(errorText(appt.error!))
        else
          const EmptyState(icon: Ic.calendar, text: "This session couldn't be found."),
      ],
    );
  }
}

/// The parts of the screen that depend on the state of the booking.
typedef _View = ({List<Widget> body, List<Widget> acts, List<Widget> foot});

class _Detail extends ConsumerStatefulWidget {
  const _Detail(this.a);

  final Appointment a;

  @override
  ConsumerState<_Detail> createState() => _DetailState();
}

class _DetailState extends ConsumerState<_Detail> {
  String? _picked; // the chosen one of the offered times
  bool _busy = false;

  Appointment get a => widget.a;
  String get who => shortName(a.therapistName);
  AppointmentsRepository get _repo => ref.read(appointmentsRepoProvider);

  Future<void> _do(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) showMessage(context, done);
    } on ApiError catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();
    final v = switch (a.status) {
      ApptStatus.pending => _pending(now),
      ApptStatus.offered => _offered(now),
      ApptStatus.accepted => _accepted(now),
      ApptStatus.confirmed || ApptStatus.ready => a.change == null ? _booked(now) : _changing(now),
      ApptStatus.inProgress => _running(now),
      ApptStatus.completed => a.asksEarlyEnd(now) ? _endedEarly(now) : _completed(),
      _ => _closed(now),
    };
    final step = switch (a.status) { ApptStatus.pending => 0, ApptStatus.offered => 1, ApptStatus.accepted => 2, _ => null };
    final asked = a.change != null && !a.change!.byClient; // the therapist wants another time
    return AppPage(
      title: a.status == ApptStatus.pending ? 'Your request' : 'Session',
      nav: MainTab.therapists,
      inner: true,
      gap: 14,
      bottom: v.foot.isEmpty ? null : Foot(v.foot),
      children: [
        if (step != null) BookingSteps(step),
        if (a.status != ApptStatus.offered) WhenCard(a, now: now),
        ...v.body,
        if (step == null && !asked && (a.isUpcoming || a.status == ApptStatus.completed)) ..._sharing(),
        ...v.acts,
      ],
    );
  }

  // ---------------------------------------------------------------- before it's booked
  _View _pending(DateTime now) => (
        body: [
          StatusCard(
            Mood.wait,
            Ic.clock,
            'Waiting for $who',
            text: a.replyBy == null ? null : 'Reply by ${fmtAt(a.replyBy!, now)}',
          ),
        ],
        acts: const [],
        foot: [_quiet('Withdraw request', () => _withdraw('Withdraw this request?', 'Keep request', 'Withdraw'))],
      );

  _View _offered(DateTime now) => (
        body: [
          StatusCard(
            Mood.act,
            Ic.calendar,
            '$who suggested other times',
            text: 'Instead of ${fmtAt(a.start, now)}. They hold these for you until you choose.',
          ),
          if (a.offerNote.isNotEmpty) TherapistNote(a.therapistName, a.offerNote),
          _choices(a.offer, now),
        ],
        acts: const [],
        foot: [
          _pickButton(a.offer, now, 'Pick a time', 'Choose', 'Time chosen. Now pay to book it.'),
          _quiet('None of these work', () async {
            final ok = await confirmSheet(
              context,
              title: 'Close this request?',
              text: "You haven't paid anything.",
              keep: 'Go back',
              go: 'Close request',
            );
            if (ok) await _do(() => _repo.declineOffer(a.id), 'Request closed.');
          }),
        ],
      );

  _View _accepted(DateTime now) => (
        body: [
          StatusCard(
            Mood.good,
            Ic.check,
            '$who accepted your request',
            text: a.payBy == null ? null : 'Pay by ${fmtAt(a.payBy!, now)} to lock in your session.',
            left: a.payBy == null ? null : '${fmtSpan(a.payBy!.difference(now))} left',
          ),
        ],
        acts: const [],
        foot: [
          FilledButton(
            onPressed: _busy ? null : () => context.go('/appointments/${a.id}/pay'),
            child: Text('Pay ${fmtFee(a.fee)}'),
          ),
          _quiet("I don't want it any more", () => _withdraw('Give up this session?', 'Keep it', 'Give it up')),
        ],
      );

  Future<void> _withdraw(String title, String keep, String go) async {
    final ok = await confirmSheet(context, title: title, text: "You haven't paid anything.", keep: keep, go: go);
    if (ok) await _do(() => _repo.withdraw(a.id), 'Request withdrawn.');
  }

  // ---------------------------------------------------------------- booked
  _View _booked(DateTime now) {
    final before = now.isBefore(a.start);
    final moved = a.previousStart;
    final left = fmtSpan(a.start.difference(now));
    return (
      body: [
        if (a.hasLockedRate(now) && before)
          StatusCard(
            Mood.warm,
            Ic.info,
            "$who couldn't reschedule it",
            text: 'Your session stays as booked.',
            action: LinkButton(
              'Cancel instead (${a.lockedPercent == 100 ? 'full refund' : '${a.lockedPercent}% back'} '
              'until ${fmtTime(a.lockedUntil!)})',
              onPressed: _busy ? null : _cancel,
            ),
          )
        else if (!before)
          const StatusCard(Mood.ok, Ic.video, 'Your session is on now')
        else if (moved != null)
          StatusCard(
            Mood.ok,
            Ic.refresh,
            a.movedBy == 'user' ? 'Reschedule accepted' : 'Session rescheduled',
            text: '${a.movedBy == 'user' ? '$who accepted your new time' : 'You picked this new time'}. In $left.',
            was: 'Was ${fmtAt(moved, now)}',
          )
        else
          StatusCard(Mood.ok, Ic.check, "You're booked", text: 'In $left'),
      ],
      acts: [
        if (before)
          Row(
            children: [
              Expanded(child: _side(Ic.refresh, 'Reschedule', _reschedule)),
              const SizedBox(width: 10),
              Expanded(child: _side(Ic.close, 'Cancel', _cancel)),
            ],
          ),
      ],
      foot: _joinFoot(now),
    );
  }

  Widget _side(Ic icon, String label, VoidCallback onTap) => OutlinedButton.icon(
        onPressed: _busy ? null : onTap,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        icon: AppIcon(icon, size: 18),
        label: Text(label, style: const TextStyle(fontSize: 15)),
      );

  List<Widget> _joinFoot(DateTime now) {
    final join = watchJoinState(ref, a);
    return [
      FilledButton.icon(
        onPressed: join.canJoin ? () => context.go('/appointments/${a.id}/precall') : null,
        icon: const AppIcon(Ic.video, size: 18),
        label: Text(join.kind == JoinKind.rejoin ? 'Rejoin call' : 'Join call'),
      ),
      Hint(switch (join.kind) {
        JoinKind.tooEarly => 'Opens at ${sameDay(join.opensAt!, now) ? fmtTime(join.opensAt!) : fmtAt(join.opensAt!, now)}',
        JoinKind.rejoin => 'Your session is still open. You can rejoin until your therapist ends it.',
        _ => 'This call is not recorded.',
      }),
    ];
  }

  Future<void> _cancel() => showCancelSheet(context, a, onReschedule: _openCalendar);

  void _openCalendar() => context.go('/therapists/${a.therapistId}/book?reschedule=${a.id}');

  /// The backend says whether it can still be rescheduled, and why not.
  Future<void> _reschedule() async {
    setState(() => _busy = true);
    ChangeOptions? o;
    try {
      o = await _repo.options(a.id);
    } on ApiError catch (e) {
      if (mounted) showMessage(context, e.message);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (o == null) return;
    if (o.canReschedule) return _openCalendar();
    final cancel = await confirmSheet(
      context,
      title: "This session can't be rescheduled",
      text: o.rescheduleBlocked,
      keep: 'Keep my session',
      go: 'Cancel instead',
    );
    if (cancel && mounted) await _cancel();
  }

  // ---------------------------------------------------------------- an open reschedule
  _View _changing(DateTime now) {
    final ch = a.change!;
    final canJoin = watchJoinState(ref, a).canJoin;
    if (ch.byClient && !ch.offered) {
      return (
        body: [
          StatusCard(
            Mood.wait,
            Ic.refresh,
            ch.slots.isEmpty ? 'Reschedule requested' : 'Reschedule to ${fmtAt(ch.slots.first.start, now)} requested',
            text: '${ch.replyBy == null ? '' : '$who replies by ${fmtAt(ch.replyBy!, now)}. '}'
                'Until then, your current time stays.',
            action: LinkButton(
              'Withdraw request',
              onPressed: _busy ? null : () => _do(() => _repo.withdraw(a.id), 'Your session stays at the same time.'),
            ),
          ),
        ],
        acts: [_cancelLink()],
        foot: _joinFoot(now),
      );
    }
    final wanted = ch.byClient ? null : 'Pick a new time, or get a full refund.';
    return (
      body: [
        StatusCard(
          Mood.act,
          Ic.refresh,
          ch.byClient ? "$who can't do the time you asked for" : '$who needs to reschedule this session',
          text: wanted ?? 'How about one of these? Your session stays at ${fmtAt(a.start, now)} until you pick one.',
        ),
        if (ch.note.isNotEmpty) TherapistNote(a.therapistName, ch.note),
        _choices(ch.slots, now),
      ],
      acts: [
        if (ch.byClient) _cancelLink(),
        if (canJoin)
          LinkButton(
            'Join the call at the current time',
            icon: Ic.video,
            onPressed: () => context.go('/appointments/${a.id}/precall'),
          ),
      ],
      foot: [
        _pickButton(ch.slots, now, 'Pick a new time', 'Reschedule to', 'Session rescheduled.'),
        ch.byClient
            ? _quiet('Keep my original time',
                () => _do(() => _repo.declineOffer(a.id), 'Your session stays at the same time.'))
            : _quiet('None work, refund me', () async {
                final ok = await confirmSheet(
                  context,
                  title: 'Cancel and get a refund?',
                  text: "You'll get your full ${fmtFee(a.fee)} back within 5 working days.",
                  keep: 'Go back',
                  go: 'Cancel and refund me',
                );
                if (ok) await _do(() => _repo.declineOffer(a.id), 'Session cancelled. Your refund is on its way.');
              }),
      ],
    );
  }

  Widget _choices(List<Slot> slots, DateTime now) => Choices([
        for (final s in slots)
          ChoiceRow(
            key: ValueKey('choice-${s.id}'),
            radioFirst: true,
            title: fmtSoon(s.start, now),
            subtitle: '${switch (s.start.hour) { < 12 => 'Morning', < 17 => 'Afternoon', _ => 'Evening' }} · '
                '${s.end.difference(s.start).inMinutes} min video',
            selected: s.id == _picked,
            onTap: _busy ? null : () => setState(() => _picked = s.id),
          ),
      ]);

  Widget _pickButton(List<Slot> slots, DateTime now, String idle, String verb, String done) {
    final s = slots.where((s) => s.id == _picked).firstOrNull;
    return FilledButton(
      onPressed: s == null || _busy ? null : () => _do(() => _repo.pick(a.id, s.id), done),
      child: _busy ? const ButtonSpinner() : Text(s == null ? idle : '$verb ${fmtAt(s.start, now)}'),
    );
  }

  Widget _quiet(String label, VoidCallback onTap) => GhostButton(label, onPressed: _busy ? null : onTap);

  Widget _cancelLink() => LinkButton('Cancel the session', danger: true, onPressed: _busy ? null : _cancel);

  // ---------------------------------------------------------------- during and after
  _View _running(DateTime now) => (
        body: const [StatusCard(Mood.ok, Ic.video, 'Your session is on now')],
        acts: const [],
        foot: _joinFoot(now),
      );

  _View _endedEarly(DateTime now) => (
        body: [
          StatusCard(
            Mood.act,
            Ic.clock,
            'Your session ended ${a.earlyEnd!.minutes} min early',
            text: 'Tell us if you agreed to that.',
            left: a.earlyEnd!.answerBy == null ? null : '${fmtSpan(a.earlyEnd!.answerBy!.difference(now))} left',
          ),
        ],
        acts: const [],
        foot: [
          FilledButton(onPressed: () => context.go('/appointments/${a.id}/rate'), child: const Text('Answer')),
        ],
      );

  _View _completed() => (
        body: [
          StatusCard(
            Mood.ok,
            Ic.check,
            'Session completed',
            text: a.rating == null ? null : 'You gave it ${a.rating} ${a.rating == 1 ? 'star' : 'stars'}.',
          ),
          if (a.earlyEnd?.state == 'not_agreed')
            Notice("It ended ${a.earlyEnd!.minutes} min early and you didn't agree. "
                '${fmtFee(a.money?.refund ?? a.earlyEnd!.refund)} is refunded'
                '${a.money?.refundBy == null ? '.' : ' by ${fmtDay(a.money!.refundBy!)}.'}'),
        ],
        acts: const [],
        foot: [
          if (a.canRate)
            FilledButton.icon(
              onPressed: () => context.go('/appointments/${a.id}/rate'),
              icon: const AppIcon(Ic.star, size: 18),
              label: const Text('Leave a review'),
            ),
          a.canRate
              ? OutlinedButton(onPressed: _toProfile, child: const Text('Book again'))
              : FilledButton(onPressed: _toProfile, child: const Text('Book again')),
        ],
      );

  _View _closed(DateTime now) {
    final (icon, title, text) = closingText(a);
    // The therapist or we ended it: offer someone else, and a place to turn to (policy section 7).
    final letDown = a.noShowBy == 'therapist' ||
        (a.money != null && a.status == ApptStatus.cancelled && a.cancelledBy != 'user');
    final gone = a.closedReason == 'therapist_unavailable' || a.closedReason == 'not_taking_bookings';
    final said = a.status == ApptStatus.rejected ? a.rejectMessage : (a.cancelledBy == 'therapist' ? a.cancelReason : '');
    return (
      body: [
        StatusCard(Mood.over, icon, title, text: text),
        if (said.isNotEmpty) TherapistNote(a.therapistName, said),
        if (letDown && now.isBefore(a.start.add(const Duration(days: 1)))) FreeAroundList(a, now: now),
        if (letDown)
          RowCard(border: const Color(0xFFF3D5DB), [
            ListRow(
              leading: const IconTile(Ic.shield, danger: true),
              title: 'Need support right now?',
              subtitle: 'Open the Safety Hub',
              onTap: () => showSafetySheet(context),
            ),
          ]),
      ],
      acts: const [],
      foot: [
        gone
            ? FilledButton(onPressed: () => context.go('/therapists'), child: const Text('Find a therapist'))
            : FilledButton(onPressed: _toProfile, child: const Text('Book another time')),
      ],
    );
  }

  void _toProfile() => context.go('/therapists/${a.therapistId}');

  /// Active journal shares with this therapist (section 3.13).
  List<Widget> _sharing() {
    if (!ref.watch(shareTargetsProvider).any((t) => t.id == a.therapistId)) return const [];
    final n =
        ref.watch(activeSharesByEntryProvider).values.where((l) => l.any((s) => s.therapistId == a.therapistId)).length;
    return [
      RowCard([
        ListRow(
          leading: const IconTile(Ic.lock),
          title: 'What you share with $who',
          subtitle: switch (n) { 0 => 'Nothing shared yet', 1 => '1 journal entry', _ => '$n journal entries' },
          onTap: () => context.go('/journal'),
        ),
      ]),
    ];
  }
}
