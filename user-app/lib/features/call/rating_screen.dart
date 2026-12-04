import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Post-call rating (A19): once, after a completed session; optional.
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

  static const _words = ['', 'Not helpful', 'A little helpful', 'Helpful', 'Very helpful', 'Really helped'];

  void _done() => context.go('/appointments/${widget.appointmentId}');

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(appointmentsRepoProvider).rate(widget.appointmentId, _stars);
      if (!mounted) return;
      showMessage(context, 'Thanks for your rating.');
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
      leading: IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: _done),
      maxWidth: 520,
      bottom: rated || notYet
          ? FilledButton(onPressed: _done, child: const Text('Done'))
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton(
                  onPressed: _stars == 0 || _busy ? null : _submit,
                  child: const Text('Submit'),
                ),
                TextButton(onPressed: _done, child: const Text('Skip')),
              ],
            ),
      children: [
        const SizedBox(height: 12),
        Center(child: InitialsAvatar(name, size: 76)),
        const SizedBox(height: 18),
        Text(
          rated
              ? 'Thanks for rating your session'
              : notYet
                  ? 'Your session is still open'
                  : 'How did the session feel?',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink),
        ),
        const SizedBox(height: 8),
        Muted(
          rated
              ? 'You gave it ${a!.rating} ${a.rating == 1 ? 'star' : 'stars'}.'
              : notYet
                  ? 'You can rate it once $name ends the session.'
                  : 'Your star rating helps $name know how sessions are going. It\'s optional.',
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
                  iconSize: 44,
                  onPressed: _busy ? null : () => setState(() => _stars = i),
                  icon: Icon(
                    i <= _stars ? Icons.star_rounded : Icons.star_outline_rounded,
                    color: i <= _stars ? const Color(0xFFE0A526) : AppColors.muted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Muted(_words[_stars], align: TextAlign.center),
        ],
        if (_error != null) ...[const SizedBox(height: 16), Notice(_error!, icon: Icons.error_outline, tone: Tone.danger)],
      ],
    );
  }
}
