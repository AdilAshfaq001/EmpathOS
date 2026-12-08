import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'booking_explainer.dart';
import 'month_calendar.dart';

/// Choose a time (M10.2). The calendar updates live; taken times are crossed
/// out. A request costs nothing until the therapist accepts. With
/// [rescheduleId] the same screen asks to move a booked session, which stays
/// as it is until the therapist agrees.
class BookingScreen extends ConsumerStatefulWidget {
  const BookingScreen({super.key, required this.therapistId, this.rescheduleId, this.slotId});

  final String therapistId;
  final String? rescheduleId;

  /// Picked already (one-tap rebooking after a therapist cancelled).
  final String? slotId;

  @override
  ConsumerState<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends ConsumerState<BookingScreen> {
  DateTime? _month;
  DateTime? _day;
  late String? _slotId = widget.slotId;
  String? _error;
  String? _notice;
  bool _noteOpen = false;
  bool _busy = false;
  bool _sent = false; // our own request went through: the slot leaves the list
  ChangeOptions? _options; // rescheduling: the refund rate now, shown before asking
  final _note = TextEditingController();

  bool get _rescheduling => widget.rescheduleId != null;
  String get _title => _rescheduling ? 'Reschedule' : 'Available times';

  @override
  void initState() {
    super.initState();
    if (_rescheduling) _loadOptions();
  }

  Future<void> _loadOptions() async {
    try {
      final o = await ref.read(appointmentsRepoProvider).options(widget.rescheduleId!);
      if (mounted) setState(() => _options = o);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _showDay(DateTime d) {
    _day = d;
    _month = DateTime(d.year, d.month);
  }

  @override
  Widget build(BuildContext context) {
    final therapist = ref.watch(therapistProvider(widget.therapistId));
    final slots = ref.watch(slotsProvider(widget.therapistId));
    final current = _rescheduling ? ref.watch(appointmentProvider(widget.rescheduleId!)).valueOrNull : null;
    final now = ref.watch(nowProvider).valueOrNull ?? ref.read(clockProvider)();

    final t = therapist.valueOrNull;
    if (therapist.isLoading && t == null) return AppPage(title: _title, children: const [Loading()]);
    if (t == null || (!_rescheduling && !t.takesBookings(now))) {
      return AppPage(
        title: _title,
        children: [
          therapist.hasError
              ? ErrorText(errorText(therapist.error!))
              : const EmptyState(icon: Ic.user, text: "This therapist isn't taking bookings right now."),
        ],
      );
    }

    final all = [
      for (final s in slots.valueOrNull ?? const <Slot>[])
        if (s.start.isAfter(now) && s.id != current?.slotId) s,
    ];
    final free = all.where((s) => !s.booked).toList();
    final open = {for (final s in free) dateOnly(s.start)};
    final selected = free.where((s) => s.id == _slotId).firstOrNull;
    if (_day == null && free.isNotEmpty) _showDay(dateOnly((selected ?? free.first).start));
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

    final short = shortName(t.fullName);
    return AppPage(
      title: _title,
      gap: 14,
      bottom: Foot([
        FilledButton(
          onPressed: selected == null || _busy ? null : () => _confirm(t, selected),
          child: _busy
              ? const ButtonSpinner()
              : Text(selected == null
                  ? (_rescheduling ? 'Pick a new time' : 'Pick a time')
                  : '${_rescheduling ? 'Ask for' : 'Request'} ${fmtAt(selected.start, now)}'),
        ),
        if (selected != null)
          Hint(_rescheduling
              ? 'Free · you can reschedule a booking once'
              : '${t.sessionMinutes} min video · nothing to pay until $short accepts'),
      ]),
      children: [
        if (current != null)
          Text.rich(
            TextSpan(
              text: 'Now: ',
              children: [
                TextSpan(
                  text: fmtAt(current.start, now),
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                ),
                TextSpan(text: '. It stays booked until $short agrees to the new time.'),
              ],
            ),
            style: const TextStyle(fontSize: 14.5, height: 1.55, color: AppColors.text),
          ),
        if (_options case ChangeOptions(canReschedule: true, :final percent) when percent < 100)
          Notice(
            "It's less than 24 hours to your session. If $short agrees and you cancel the new time later, "
            "you'll get back $percent% at most.",
            tone: Tone.wait,
          ),
        if (slots.isLoading && !slots.hasValue)
          const Loading()
        else if (slots.hasError)
          ErrorText(errorText(slots.error!), onRetry: () => ref.invalidate(slotsProvider(widget.therapistId)))
        else if (free.isEmpty)
          const EmptyState(
            icon: Ic.calendar,
            text: 'No open times in the next four weeks. Please check again later.',
          )
        else ...[
          MonthCalendar(
            month: _month!,
            today: now,
            open: open,
            selected: _day,
            current: current?.start,
            onMonth: (m) => setState(() => _month = m),
            onDay: (d) => setState(() {
              _showDay(d);
              _slotId = null;
              _notice = null;
            }),
          ),
          SectionLabel(
            [if (!fmtRelDay(_day!, now).startsWith(fmtDay(_day!))) fmtRelDay(_day!, now), fmtDay(_day!)].join(' · '),
          ),
          if (open.contains(_day))
            SlotGrid(
              [for (final s in all) if (sameDay(s.start, _day!)) s],
              selected: _slotId,
              onPick: _busy
                  ? null
                  : (s) => setState(() {
                        _slotId = s.id;
                        _notice = null;
                        _error = null;
                      }),
            )
          else
            const Para('No times left on this day.', size: 14),
        ],
        if (_notice != null) Notice(_notice!, tone: Tone.wait),
        if (selected != null && !_rescheduling)
          if (_noteOpen)
            TextField(
              controller: _note,
              maxLength: 200,
              maxLines: 3,
              minLines: 2,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(hintText: 'Anything $short should know (optional)'),
            )
          else
            LinkButton('Add a note (optional)', icon: Ic.message, onPressed: () => setState(() => _noteOpen = true)),
        if (_error != null) Notice(_error!, icon: Ic.alert, tone: Tone.danger),
      ],
    );
  }

  Future<void> _confirm(Therapist t, Slot s) async {
    final repo = ref.read(appointmentsRepoProvider);
    final uid = ref.read(clientUidProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_rescheduling) {
        if (_options == null) {
          await _loadOptions(); // it didn't load before
          if ((_options?.percent ?? 0) < 100) return; // the limit has to be read before asking
        }
        await repo.reschedule(widget.rescheduleId!, s.id, percent: _options!.percent);
        _sent = true;
        if (!mounted) return;
        showMessage(context, "Asked. We'll let you know when ${t.fullName} answers.");
        context.go('/appointments/${widget.rescheduleId}');
        return;
      }
      if (uid == null) return;
      if (!await ref.read(bookingRulesProvider.future)) {
        if (!mounted) return;
        final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const BookingExplainer()));
        if (ok != true) return;
        await ref.read(consentsRepoProvider).acceptBookingRules(uid);
      }
      final aid = await repo.book(therapistId: t.id, slotId: s.id, note: _note.text);
      _sent = true;
      if (!mounted) return;
      showMessage(context, "Request sent. We'll let you know when ${t.fullName} answers.");
      context.go('/appointments/$aid');
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          if (e.isConflict) _slotId = null;
        });
        if (_rescheduling && e.isConflict) await _loadOptions(); // the rate may have changed
      }
    } catch (_) {
      if (mounted) setState(() => _error = "Can't reach EmpathOS. Check your connection and try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
