import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Choose a time (M10.2). The calendar shows free times only and updates
/// live; the request starts as Pending until the therapist accepts. With
/// [rescheduleId] the same screen moves an existing appointment.
class BookingScreen extends ConsumerStatefulWidget {
  const BookingScreen({super.key, required this.therapistId, this.rescheduleId});

  final String therapistId;
  final String? rescheduleId;

  @override
  ConsumerState<BookingScreen> createState() => _BookingScreenState();
}

DateTime mondayOf(DateTime d) => dateOnly(d).subtract(Duration(days: d.weekday - DateTime.monday));

class _BookingScreenState extends ConsumerState<BookingScreen> {
  DateTime? _weekStart;
  DateTime? _day;
  String? _slotId;
  String? _mode;
  String? _error;
  String? _notice;
  bool _busy = false;
  bool _sent = false; // our own request went through: the slot leaves the list
  final _note = TextEditingController();

  bool get _rescheduling => widget.rescheduleId != null;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Map<DateTime, List<Slot>> _byDay(List<Slot> slots) {
    final out = <DateTime, List<Slot>>{};
    for (final s in slots) {
      out.putIfAbsent(dateOnly(s.start), () => []).add(s);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final therapist = ref.watch(therapistProvider(widget.therapistId));
    final slots = ref.watch(freeSlotsProvider(widget.therapistId));
    final current = _rescheduling ? ref.watch(appointmentProvider(widget.rescheduleId!)).valueOrNull : null;
    final now = ref.read(clockProvider)();

    final t = therapist.valueOrNull;
    if (therapist.isLoading && t == null) return AppPage(title: _title, children: const [Loading()]);
    if (t == null) {
      return AppPage(
        title: _title,
        children: [
          therapist.hasError
              ? ErrorText(errorText(therapist.error!))
              : const EmptyState(icon: Icons.person_off_outlined, text: "This therapist isn't taking bookings right now."),
        ],
      );
    }

    final free = slots.valueOrNull ?? const <Slot>[];
    final days = _byDay(free);
    final sortedDays = days.keys.toList()..sort();
    if (_day == null && sortedDays.isNotEmpty) {
      _day = sortedDays.first;
      _weekStart = mondayOf(sortedDays.first);
    }
    _weekStart ??= mondayOf(now);

    Slot? selected;
    for (final s in free) {
      if (s.id == _slotId) selected = s;
    }
    if (_slotId != null && selected == null && slots.hasValue && !_busy && !_sent) {
      // Someone else booked it while we were looking.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _slotId = null;
            _notice = 'That time was just taken. Please pick another.';
          });
        }
      });
    }

    return AppPage(
      title: _title,
      bottom: FilledButton(
        onPressed: selected == null || _busy ? null : () => _confirm(t, selected!),
        child: _busy
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
            : Text(_rescheduling ? 'Change to this time' : 'Request booking'),
      ),
      children: [
        Row(
          children: [
            InitialsAvatar(t.fullName, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.fullName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  Muted([
                    '${t.sessionMinutes} min',
                    t.modesText.toLowerCase(),
                    if (t.sessionFee != null) fmtFee(t.sessionFee!),
                  ].join(' · ')),
                ],
              ),
            ),
          ],
        ),
        if (current != null) ...[
          const SizedBox(height: 14),
          Notice('Current time: ${fmtWhen(current.start)}. Pick a new one below.', icon: Icons.event_repeat),
        ],
        const SizedBox(height: 16),
        if (slots.isLoading && !slots.hasValue)
          const Loading()
        else if (slots.hasError)
          ErrorText(errorText(slots.error!), onRetry: () => ref.invalidate(freeSlotsProvider(widget.therapistId)))
        else if (free.isEmpty)
          const EmptyState(
            icon: Icons.event_busy_outlined,
            text: 'No open times in the next four weeks. Please check again later.',
          )
        else ...[
          _WeekStrip(
            weekStart: _weekStart!,
            selected: _day,
            available: days.keys.toSet(),
            canGoBack: _weekStart!.isAfter(mondayOf(now)),
            canGoForward: sortedDays.isNotEmpty && sortedDays.last.isAfter(_weekStart!.add(const Duration(days: 6))),
            onWeek: (w) => setState(() {
              _weekStart = w;
              // Show the first open day of that week.
              final next = DateTime(w.year, w.month, w.day + 7);
              final open = sortedDays.where((d) => !d.isBefore(w) && d.isBefore(next));
              if (open.isNotEmpty) {
                _day = open.first;
                _slotId = null;
                _notice = null;
              }
            }),
            onDay: (d) => setState(() {
              _day = d;
              _slotId = null;
              _notice = null;
            }),
          ),
          SectionLabel(_day == null ? 'Pick a day' : fmtLongDay(_day!)),
          if (_day != null && days[_day] != null)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in days[_day]!)
                  ChoiceChip(
                    key: ValueKey('slot-${s.id}'),
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(fmtTime(s.start)),
                        if (s.inPerson) ...[
                          const SizedBox(width: 4),
                          Icon(Icons.home_outlined, size: 15, color: s.id == _slotId ? Colors.white : AppColors.muted),
                        ],
                      ],
                    ),
                    selected: s.id == _slotId,
                    onSelected: (_) => setState(() {
                      _slotId = s.id;
                      _mode = s.mode == 'both' ? (_mode ?? current?.mode ?? 'online') : s.mode;
                      _notice = null;
                      _error = null;
                    }),
                  ),
              ],
            )
          else
            const Muted('No open times on this day.'),
          const SizedBox(height: 6),
          const Muted('A house icon means you can meet in person.', size: 12.5),
        ],
        if (_notice != null) ...[const SizedBox(height: 14), Notice(_notice!, tone: Tone.wait)],
        if (selected != null) ...[
          if (selected.mode == 'both') ...[
            const SectionLabel('How would you like to meet?'),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'online', label: Text('Video call'), icon: Icon(Icons.videocam_outlined)),
                ButtonSegment(value: 'in_person', label: Text('In person'), icon: Icon(Icons.home_outlined)),
              ],
              selected: {_mode ?? 'online'},
              onSelectionChanged: (v) => setState(() => _mode = v.first),
            ),
          ],
          if (!_rescheduling) ...[
            const SectionLabel('Anything you would like them to know? (optional)'),
            TextField(
              controller: _note,
              maxLength: 300,
              maxLines: 3,
              minLines: 2,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'For example: exam stress, trouble sleeping'),
            ),
          ],
          const SizedBox(height: 10),
          _Summary(slot: selected, mode: _modeFor(selected), therapist: t),
        ],
        if (_error != null) ...[const SizedBox(height: 14), Notice(_error!, icon: Icons.error_outline, tone: Tone.danger)],
      ],
    );
  }

  String get _title => _rescheduling ? 'Choose a new time' : 'Choose a time';

  String _modeFor(Slot s) => s.mode == 'both' ? (_mode ?? 'online') : s.mode;

  Future<void> _confirm(Therapist t, Slot s) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(appointmentsRepoProvider);
    try {
      if (_rescheduling) {
        await repo.reschedule(widget.rescheduleId!, slotId: s.id, mode: _modeFor(s));
        _sent = true;
        if (!mounted) return;
        showMessage(context, 'Time changed. ${t.fullName} will confirm the new time.');
        context.go('/appointments/${widget.rescheduleId}');
      } else {
        final aid = await repo.book(therapistId: t.id, slotId: s.id, mode: _modeFor(s), note: _note.text);
        _sent = true;
        if (!mounted) return;
        showMessage(context, "Request sent. We'll let you know when ${t.fullName} confirms.");
        context.go('/appointments/$aid');
      }
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          if (e.isConflict) _slotId = null;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _WeekStrip extends StatelessWidget {
  const _WeekStrip({
    required this.weekStart,
    required this.selected,
    required this.available,
    required this.canGoBack,
    required this.canGoForward,
    required this.onWeek,
    required this.onDay,
  });

  final DateTime weekStart;
  final DateTime? selected;
  final Set<DateTime> available;
  final bool canGoBack;
  final bool canGoForward;
  final ValueChanged<DateTime> onWeek;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final days = [for (var i = 0; i < 7; i++) DateTime(weekStart.year, weekStart.month, weekStart.day + i)];
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: Text(fmtMonth(days[3]), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            IconButton(
              tooltip: 'Previous week',
              onPressed: canGoBack ? () => onWeek(DateTime(weekStart.year, weekStart.month, weekStart.day - 7)) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: 'Next week',
              onPressed: canGoForward ? () => onWeek(DateTime(weekStart.year, weekStart.month, weekStart.day + 7)) : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final d in days)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: _DayButton(
                    day: d,
                    selected: selected != null && sameDay(d, selected!),
                    enabled: available.contains(d),
                    onTap: () => onDay(d),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _DayButton extends StatelessWidget {
  const _DayButton({required this.day, required this.selected, required this.enabled, required this.onTap});

  final DateTime day;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  static const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : (enabled ? AppColors.ink : AppColors.muted.withValues(alpha: 0.5));
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: '${fmtLongDay(day)}${enabled ? '' : ', no open times'}',
      child: ExcludeSemantics(
        child: Material(
          color: selected ? AppColors.primary : (enabled ? AppColors.card : Colors.transparent),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: selected ? AppColors.primary : AppColors.line),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: enabled ? onTap : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                children: [
                  Text(_names[day.weekday - 1], style: TextStyle(fontSize: 12, color: fg)),
                  const SizedBox(height: 2),
                  Text('${day.day}', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: fg)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.slot, required this.mode, required this.therapist});

  final Slot slot;
  final String mode;
  final Therapist therapist;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${fmtDay(slot.start)} · ${fmtRange(slot.start, slot.end)}',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
              ),
              const SizedBox(height: 6),
              InfoRow(
                mode == 'online' ? Icons.videocam_outlined : Icons.place_outlined,
                mode == 'online'
                    ? 'Video call in the app'
                    : 'In person${therapist.place.isEmpty ? '' : ' at ${therapist.place}'}',
              ),
              const SizedBox(height: 4),
              Muted(
                '${therapist.fullName} confirms the request. You can change or cancel it until it starts.',
                size: 13.5,
              ),
            ],
          ),
        ),
      );
}
