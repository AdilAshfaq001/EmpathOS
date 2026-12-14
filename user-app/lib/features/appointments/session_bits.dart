import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../therapists/therapist_avatar.dart';
import '../therapists/therapist_bits.dart';

/// Requested, Accepted, Booked: where a new booking stands.
class BookingSteps extends StatelessWidget {
  const BookingSteps(this.current, {super.key});

  final int current;

  static const _names = ['Requested', 'Accepted', 'Booked'];

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Step ${current + 1} of 3: ${_names[current]}',
        excludeSemantics: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: _line(i == 0 ? null : i <= current)),
                        const SizedBox(width: 3),
                        _dot(i),
                        const SizedBox(width: 3),
                        Expanded(child: _line(i == 2 ? null : i < current)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _names[i],
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: i <= current ? AppColors.deep : const Color(0xFF7A8791),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );

  Widget _dot(int i) => Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: i < current ? AppColors.primary : (i == current ? Colors.white : const Color(0xFFECE8E1)),
          border: i == current ? Border.all(color: AppColors.primary, width: 2) : null,
        ),
        child: i < current
            ? const AppIcon(Ic.check, size: 16, color: Colors.white)
            : Text(
                '${i + 1}',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: i == current ? AppColors.primary : const Color(0xFF6D7A84),
                ),
              ),
      );

  Widget _line(bool? done) => Container(
        height: 2,
        color: done == null ? Colors.transparent : (done ? AppColors.primary : AppColors.line),
      );
}

/// Who and when; opens what's known about the therapist and this booking.
class WhenCard extends StatelessWidget {
  const WhenCard(this.a, {super.key, required this.now});

  final Appointment a;
  final DateTime now;

  @override
  Widget build(BuildContext context) => TapCard(
        onTap: () async {
          final open = await showAppSheet<bool>(context, builder: (_) => _TherapistSheet(a, now: now));
          if (open == true && context.mounted) await context.push('/therapists/${a.therapistId}');
        },
        child: Row(
          children: [
            TherapistAvatar(a.therapistId, a.therapistName, size: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(fmtSoon(a.start, now), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                  Muted('${a.therapistName} · Video session'),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const AppIcon(Ic.chevron, size: 18, color: AppColors.ink),
          ],
        ),
      );
}

/// "Your therapist": this booking, and their profile in short.
class _TherapistSheet extends ConsumerWidget {
  const _TherapistSheet(this.a, {required this.now});

  final Appointment a;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(therapistProvider(a.therapistId)).valueOrNull;
    final paid = a.money != null || ApptStatus.booked.contains(a.status) || a.status == ApptStatus.inProgress;
    final stars = t?.reviews.average;
    return SheetBody([
      const SheetTitle('Your therapist', close: true),
      Row(
        children: [
          t != null ? TherapistAvatar.of(t, size: 64) : TherapistAvatar(a.therapistId, a.therapistName, size: 64),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a.therapistName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                if (t != null) Muted(t.title.isEmpty ? t.professionLabel : t.title),
                if (t != null && stars != null) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Stars(stars, size: 14),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Muted(
                          '${stars.toStringAsFixed(1)} · ${t.reviews.count} ${t.reviews.count == 1 ? 'review' : 'reviews'}',
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      if (t != null) KeptCard(t),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _Fact('Your session', fmtSoon(a.start, now), '${a.minutes} min video')),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _Fact(
                      paid ? 'Booked on' : 'Requested on',
                      a.bookedAt == null ? '' : fmtRelDay(a.bookedAt!, now),
                      a.fee == 0 ? '' : '${paid ? 'Paid' : 'Fee'} ${fmtFee(a.fee)}',
                    ),
                  ),
                ],
              ),
              if (a.note.isNotEmpty) ...[const SizedBox(height: 10), Muted('Your note: “${a.note}”')],
            ],
          ),
        ),
      ),
      if (t != null) ...[
        if (t.about.isNotEmpty) Section('About', [Para(t.about)]),
        if (t.specialties.isNotEmpty) Section('Can help you with', [HelpChips(t.specialties)]),
        if (t.languages.isNotEmpty) Section('Languages', [Para(t.languages.join(', '))]),
        Section('Qualifications', [
          Para([
            t.professionLabel,
            if (t.yearsExperience != null) '${t.yearsExperience} ${t.yearsExperience == 1 ? 'year' : 'years'} of practice',
          ].join(' · ')),
          VerifiedLine(t.badgeText),
        ]),
        OutlinedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open full profile')),
      ],
    ]);
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, this.small);

  final String label;
  final String value;
  final String small;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: const TextStyle(fontSize: 12.5, letterSpacing: .4, fontWeight: FontWeight.w700, color: AppColors.muted),
          ),
          const SizedBox(height: 2),
          if (value.isNotEmpty) Text(value, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          if (small.isNotEmpty) Muted(small),
        ],
      );
}

/// The colours of a status: waiting for the therapist, needs the client, all
/// good, over, worth a look, and accepted.
enum Mood {
  wait(Color(0xFFEFEDF6), Color(0xFF3A3263)),
  act(Color(0xFFECE9F6), Color(0xFF352C66)),
  ok(Color(0xFFE3F1E8), Color(0xFF21553A)),
  over(Color(0xFFECE9E4), Color(0xFF3D4851)),
  warm(Color(0xFFFBEFDC), Color(0xFF5C3E10)),
  good(AppColors.deep, Colors.white);

  const Mood(this.bg, this.fg);

  final Color bg;
  final Color fg;
}

/// The state of the booking in one line, with what it means.
class StatusCard extends StatelessWidget {
  const StatusCard(this.mood, this.icon, this.title, {super.key, this.text, this.was, this.left, this.action});

  final Mood mood;
  final Ic icon;
  final String title;
  final String? text;

  /// The old time, crossed out.
  final String? was;

  /// "11 hrs left", in a small pill.
  final String? left;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final fg = mood.fg;
    final good = mood == Mood.good;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: mood.bg,
        borderRadius: BorderRadius.circular(20),
        gradient: good
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.primary, AppColors.deep],
              )
            : null,
        boxShadow: good
            ? const [BoxShadow(color: Color(0x592C5873), blurRadius: 18, spreadRadius: -6, offset: Offset(0, 10))]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(icon, color: fg, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title, style: TextStyle(color: fg, fontSize: 18, height: 1.25, fontWeight: FontWeight.w900)),
              ),
            ],
          ),
          if (text != null && text!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(text!, style: TextStyle(fontSize: 15, height: 1.5, color: fg)),
          ],
          if (was != null) ...[
            const SizedBox(height: 6),
            Text(
              was!,
              style: TextStyle(
                fontSize: 13.5,
                color: fg.withValues(alpha: .8),
                decoration: TextDecoration.lineThrough,
                decorationColor: fg.withValues(alpha: .8),
              ),
            ),
          ],
          if (left != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: good ? const Color(0x2EFFFFFF) : const Color(0xA6FFFFFF),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(Ic.clock, size: 16, color: fg),
                  const SizedBox(width: 6),
                  Text(left!, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: fg)),
                ],
              ),
            ),
          ],
          ?action,
        ],
      ),
    );
  }
}

/// What the therapist wrote.
class TherapistNote extends StatelessWidget {
  const TherapistNote(this.name, this.text, {super.key, this.therapistId = ''});

  final String name;
  final String text;
  final String therapistId;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TherapistAvatar(therapistId, name, size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: const BoxDecoration(
                color: AppColors.card,
                border: Border.fromBorderSide(BorderSide(color: AppColors.cardLine)),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(4),
                  topRight: Radius.circular(16),
                  bottomLeft: Radius.circular(16),
                  bottomRight: Radius.circular(16),
                ),
              ),
              child: Text(text, style: const TextStyle(fontSize: 14.5, height: 1.45, color: Color(0xFF33424D))),
            ),
          ),
        ],
      );
}

/// Why a booking ended, and what happened to the money.
(Ic, String, String) closingText(Appointment a) {
  final who = shortName(a.therapistName);
  final refund = a.money?.refund ?? 0;
  final by = a.money?.refundBy;
  final back = refund == 0
      ? 'Nothing was charged.'
      : 'Your ${fmtFee(refund)}${refund == a.fee ? '' : ' refund'} is on its way back to your Easypaisa'
          '${by == null ? ', within 5 working days.' : '. It arrives by ${fmtDay(by)}.'}';
  if (a.status == ApptStatus.rejected) return (Ic.info, "$who couldn't take this time", back);
  if (a.status == ApptStatus.noShow) {
    return switch (a.noShowBy) {
      'user' => (Ic.clock, 'You missed this session', "Missed sessions aren't refunded."),
      'therapist' => (Ic.heart, "$who didn't join. We're sorry.", back),
      'both' => (Ic.info, 'Nobody joined this session', back),
      _ => (Ic.info, "We couldn't tell who joined this session", 'That was a problem on our side. $back'),
    };
  }
  return switch (a.closedReason) {
    'no_answer' => (Ic.info, 'No reply in time', back),
    'unpaid' => (Ic.info, 'Not paid in time', 'The time was released. $back'),
    'withdrawn' => (Ic.info, 'You withdrew this request', back),
    'none_fit' => (Ic.info, 'Request closed', back),
    'offer_ended' => (Ic.info, 'The suggested times passed', back),
    'offer_withdrawn' => (Ic.info, '$who withdrew the times', back),
    'acceptance_withdrawn' => (Ic.info, "$who can't take this session after all", back),
    'not_taking_bookings' => (Ic.info, "$who isn't taking new bookings right now", back),
    'therapist_unavailable' => (Ic.info, '$who is no longer available on EmpathOS', back),
    'move_declined' => (Ic.close, 'Session cancelled', back),
    _ when a.cancelledBy == 'user' => (Ic.close, 'You cancelled', refund == 0 ? 'No refund for this one.' : back),
    _ when a.cancelledBy == 'therapist' => (Ic.heart, "$who had to cancel. We're sorry.", back),
    _ => (Ic.close, 'Session cancelled', back),
  };
}

/// Other therapists with an open time close to a session that fell through.
class FreeAroundList extends ConsumerWidget {
  const FreeAroundList(this.a, {super.key, required this.now});

  final Appointment a;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(freeAroundProvider((at: a.start, exclude: a.therapistId))).valueOrNull ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    return Section('Free around the same time', [
      RowCard([
        for (final t in list)
          ListRow(
            leading: TherapistAvatar(t.therapistId, t.name, size: 40),
            title: t.name,
            subtitle: '${fmtSoon(t.start, now)} · ${fmtFee(t.fee)}',
            trailing: OutlinedButton(
              key: ValueKey('rebook-${t.therapistId}'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                textStyle: const TextStyle(fontFamily: 'Nunito', fontSize: 14, fontWeight: FontWeight.w800),
              ),
              onPressed: () => context.go('/therapists/${t.therapistId}/book?slot=${t.slotId}'),
              child: const Text('Book'),
            ),
          ),
      ]),
    ]);
  }
}
