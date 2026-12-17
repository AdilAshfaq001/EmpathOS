import 'package:flutter/material.dart';

import '../../ui/icons.dart';
import '../../ui/main_nav.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// The booking rules in plain words, to read at any time (booking policy V2).
/// The exact amounts and deadlines of a session always come from the backend.
class BookingRulesScreen extends StatefulWidget {
  const BookingRulesScreen({super.key});

  @override
  State<BookingRulesScreen> createState() => _BookingRulesScreenState();
}

class _BookingRulesScreenState extends State<BookingRulesScreen> {
  int? _open = 0;

  static const _sections = <(String, List<Widget>)>[
    (
      'Booking and paying',
      [
        _Text('Send a request: nothing to pay. Your therapist has 24 hrs to accept, suggest other times or say no.'),
        _Text("Once accepted, you have up to 12 hrs to pay, less if the session is soon. Your session is booked once you "
            "pay. If you don't pay in time, the time is released and nothing is charged."),
      ],
    ),
    (
      'Cancelling',
      [
        _RefundTable(),
        _Text('Booked at short notice? You get a full refund for a short time after paying: 1 hour, or 15 minutes if the '
            'session starts in under 2 hrs.'),
        _Text('We always show you the exact amount before you decide. Refunds arrive within 5 working days.'),
      ],
    ),
    (
      'Rescheduling',
      [
        _Text('Once per booking, free, more than 2 hrs before, if your therapist agrees. Your booking stays until they do.'),
        _Text("If they can't, you keep your session, or cancel within 2 hrs and get back what you would have when you asked."),
        _Text('If you reschedule less than 24 hrs before and then cancel the new time, you get back 50% at most.'),
      ],
    ),
    (
      'If your therapist cancels or ends early',
      [
        _Text('You always get a full refund, or a new time you choose if they need to reschedule.'),
        _Text("If they don't join, you get a full refund too."),
        _Text("They can't end a session in its first 15 minutes, counted from when you're both in the call if you start "
            "early. After that, if they want to end early while you're in "
            "the call, we ask you first, and it only ends if you say yes."),
        _Text('If they leave more than 5 minutes early without ending it and you stay, you get back the part of the fee '
            'for the time you missed.'),
      ],
    ),
    (
      'Sessions kept',
      [
        _Text('The share of sessions a therapist kept as booked in the last 90 days. It shows after 10 sessions. '
            'Green 98 or more, orange 95 to 97, red under 95.'),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) => AppPage(
        title: 'How booking works',
        nav: MainTab.me,
        inner: true,
        gap: 14,
        children: [
          for (final (i, (title, body)) in _sections.indexed)
            Card(
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: AppColors.cardLine),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    button: true,
                    expanded: _open == i,
                    child: InkWell(
                      onTap: () => setState(() => _open = _open == i ? null : i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                            ),
                            AppIcon(_open == i ? Ic.close : Ic.chevron, size: 18),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_open == i)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [for (final (j, c) in body.indexed) ...[if (j > 0) const SizedBox(height: 8), c]],
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
}

class _Text extends StatelessWidget {
  const _Text(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Para(text, size: 14);
}

class _RefundTable extends StatelessWidget {
  const _RefundTable();

  static const _rows = [
    ('When', 'You get back'),
    ('More than 24 hrs before', '100%'),
    ('24 to 2 hrs before', '50%'),
    ('Under 2 hrs, or missed', 'Nothing'),
  ];

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Table(
          columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(2)},
          children: [
            for (final (i, (time, back)) in _rows.indexed)
              TableRow(
                decoration: BoxDecoration(
                  color: i == 0 ? const Color(0xFFFAF8F5) : null,
                  border: const Border(bottom: BorderSide(color: Color(0xFFF0EBE4))),
                ),
                children: [_cell(time, i == 0, false), _cell(back, i == 0, true)],
              ),
          ],
        ),
      );

  Widget _cell(String text, bool head, bool bold) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Text(
          text,
          style: head
              ? const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.muted)
              : TextStyle(fontSize: 14, fontWeight: bold ? FontWeight.w800 : FontWeight.w400, color: AppColors.ink),
        ),
      );
}
