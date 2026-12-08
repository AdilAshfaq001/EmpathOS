import 'package:flutter/material.dart';

import '../../ui/format.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

const _open = Color(0xFFE8F0F5);
const _current = Color(0xFFC9822F);

/// A month with the days that have open times marked.
class MonthCalendar extends StatelessWidget {
  const MonthCalendar({
    super.key,
    required this.month,
    required this.today,
    required this.open,
    required this.selected,
    required this.onMonth,
    required this.onDay,
    this.current,
  });

  final DateTime month; // the first of the month
  final DateTime today;
  final Set<DateTime> open;
  final DateTime? selected;
  final ValueChanged<DateTime> onMonth;
  final ValueChanged<DateTime> onDay;

  /// The day of the session being rescheduled.
  final DateTime? current;

  static const _letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  @override
  Widget build(BuildContext context) {
    final lead = month.weekday - DateTime.monday;
    final days = DateTime(month.year, month.month + 1, 0).day;
    final next = DateTime(month.year, month.month + 1);
    final cells = [
      for (var i = 0; i < lead; i++) null,
      for (var d = 1; d <= days; d++) DateTime(month.year, month.month, d),
    ];
    while (cells.length % 7 != 0) {
      cells.add(null);
    }
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous month',
              onPressed:
                  month.isAfter(DateTime(today.year, today.month)) ? () => onMonth(DateTime(month.year, month.month - 1)) : null,
              icon: const AppIcon(Ic.back, size: 20),
            ),
            Expanded(
              child: Text(
                fmtMonth(month),
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
              ),
            ),
            IconButton(
              tooltip: 'Next month',
              onPressed: open.any((d) => !d.isBefore(next)) ? () => onMonth(next) : null,
              icon: const AppIcon(Ic.chevron, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ExcludeSemantics(
          child: Row(
            children: [
              for (final l in _letters)
                Expanded(
                  child: Text(
                    l,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF7A8791)),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < cells.length; i += 7)
          Row(
            children: [
              for (final d in cells.sublist(i, i + 7))
                Expanded(
                  child: d == null
                      ? const SizedBox(height: 48)
                      : _Day(
                          day: d,
                          open: open.contains(d),
                          selected: selected != null && sameDay(d, selected!),
                          isToday: sameDay(d, today),
                          isCurrent: current != null && sameDay(d, current!),
                          onTap: () => onDay(d),
                        ),
                ),
            ],
          ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              const _Key(_open, 'Days with open times', border: Color(0xFFC9DBE6)),
              if (current != null) const _Key(_current, 'Your current day', size: 8),
            ],
          ),
        ),
      ],
    );
  }
}

class _Day extends StatelessWidget {
  const _Day({
    required this.day,
    required this.open,
    required this.selected,
    required this.isToday,
    required this.isCurrent,
    required this.onTap,
  });

  final DateTime day;
  final bool open;
  final bool selected;
  final bool isToday;
  final bool isCurrent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: open,
        selected: selected,
        label: '${fmtLongDay(day)}${isCurrent ? ', your current session' : ''}${open ? ', has open times' : ', no open times'}',
        excludeSemantics: true,
        onTap: open ? onTap : null,
        child: SizedBox(
          height: 48,
          child: Center(
            child: Material(
              color: selected ? AppColors.primary : (open ? _open : Colors.transparent),
              shape: CircleBorder(
                side: isToday ? const BorderSide(color: AppColors.primary, width: 2) : BorderSide.none,
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('day-${day.month}-${day.day}'),
                onTap: open ? onTap : null,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Text(
                        '${day.day}',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: selected ? Colors.white : (open ? AppColors.ink : const Color(0xFFB3BBC1)),
                        ),
                      ),
                      if (isCurrent) const Positioned(bottom: 5, child: _Dot(_current, 6)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

class _Dot extends StatelessWidget {
  const _Dot(this.color, this.size, {this.border});

  final Color color;
  final double size;
  final Color? border;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: border == null ? null : Border.all(color: border!),
        ),
      );
}

class _Key extends StatelessWidget {
  const _Key(this.color, this.text, {this.size = 12, this.border});

  final Color color;
  final String text;
  final double size;
  final Color? border;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [_Dot(color, size, border: border), const SizedBox(width: 6), Muted(text, size: 12.5)],
      );
}
