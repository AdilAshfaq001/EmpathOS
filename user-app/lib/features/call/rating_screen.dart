import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/icons.dart';
import '../../ui/widgets.dart';
import '../therapists/therapist_avatar.dart';
import '../therapists/therapist_bits.dart';

/// Review after a completed session (A19): stars and, if the client likes, a
/// few words. Optional, once, and public without their name.
class RatingScreen extends ConsumerStatefulWidget {
  const RatingScreen({super.key, required this.appointmentId});

  final String appointmentId;

  @override
  ConsumerState<RatingScreen> createState() => _RatingScreenState();
}

class _RatingScreenState extends ConsumerState<RatingScreen> {
  int _stars = 0;
  bool _busy = false;
  String? _error;
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  static const _words = ['', 'Not helpful', 'A little helpful', 'Helpful', 'Very helpful', 'Really helped'];

  void _done() => context.go('/appointments/${widget.appointmentId}');

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(appointmentsRepoProvider).rate(widget.appointmentId, _stars, text: _text.text);
      if (!mounted) return;
      showMessage(context, 'Thanks for your review.');
      _done();
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(appointmentProvider(widget.appointmentId)).valueOrNull;
    final name = a?.therapistName ?? 'your therapist';
    final rated = a?.rating != null;
    final notYet = a != null && a.status != ApptStatus.completed;
    return AppPage(
      leading: IconButton(tooltip: 'Close', icon: const AppIcon(Ic.close), onPressed: _done),
      maxWidth: 520,
      bottom: rated || notYet
          ? FilledButton(onPressed: _done, child: const Text('Done'))
          : Foot([
              FilledButton(onPressed: _stars == 0 || _busy ? null : _submit, child: const Text('Submit')),
              GhostButton('Skip', onPressed: _done),
            ]),
      children: [
        const SizedBox(height: 12),
        Center(child: TherapistAvatar(a?.therapistId ?? '', name, size: 76)),
        const SizedBox(height: 18),
        PageTitle(
          rated
              ? 'Thanks for your review'
              : notYet
                  ? 'Your session is still open'
                  : 'How did the session feel?',
          align: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Para(
          rated
              ? 'You gave it ${a!.rating} ${a.rating == 1 ? 'star' : 'stars'}.'
              : notYet
                  ? 'You can review it once $name ends the session.'
                  : 'A review helps other people choose a therapist. It\'s optional.',
          align: TextAlign.center,
        ),
        if (!rated && !notYet) ...[
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  tooltip: i == 1 ? '1 star' : '$i stars',
                  onPressed: _busy ? null : () => setState(() => _stars = i),
                  icon: StarIcon(size: 42, fill: i <= _stars ? 1 : 0),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Muted(_words[_stars], align: TextAlign.center),
          const SizedBox(height: 16),
          TextField(
            controller: _text,
            enabled: !_busy,
            maxLength: 500,
            minLines: 3,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'What was it like? (optional)'),
          ),
          const SizedBox(height: 8),
          Notice(
            "Your review is public on $name's profile, with the month. Your name is never shown. "
            "Please leave out anything that could identify you.",
            icon: Ic.globe,
          ),
        ],
        if (_error != null) ...[const SizedBox(height: 16), Notice(_error!, icon: Ic.alert, tone: Tone.danger)],
      ],
    );
  }
}
