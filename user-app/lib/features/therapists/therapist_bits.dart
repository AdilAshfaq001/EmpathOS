import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// "Find a therapist" and "My sessions", the two halves of the Therapists tab.
class TherapistsTabs extends ConsumerWidget {
  const TherapistsTabs({super.key, required this.mine});

  final bool mine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = ref.watch(needsClientCountProvider);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0xFFEBE6DE), borderRadius: BorderRadius.circular(14)),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _Tab('Find a therapist', on: !mine, path: '/therapists')),
            const SizedBox(width: 4),
            Expanded(child: _Tab('My sessions', on: mine, path: '/appointments', count: waiting)),
          ],
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab(this.label, {required this.on, required this.path, this.count = 0});

  final String label;
  final bool on;
  final String path;
  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: on,
        child: Material(
          color: on ? Colors.white : Colors.transparent,
          elevation: on ? 1 : 0,
          shadowColor: const Color(0x40000000),
          borderRadius: BorderRadius.circular(11),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: on ? null : () => context.go(path),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 42),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: on ? AppColors.ink : AppColors.muted,
                      ),
                    ),
                  ),
                  if (count > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                      decoration: BoxDecoration(color: AppColors.count, borderRadius: BorderRadius.circular(99)),
                      child: Text(
                        '$count',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.onCount),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
}

const _starColor = Color(0xFFE2A25F);
final _star = svgPath('M12 2.5l2.9 6 6.6.9-4.8 4.6 1.2 6.5L12 17.4l-5.9 3.1 1.2-6.5L2.5 9.4l6.6-.9z');

/// One star, filled up to [fill] (0 to 1).
class StarIcon extends StatelessWidget {
  const StarIcon({super.key, this.size = 16, this.fill = 1});

  final double size;
  final double fill;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _StarPainter(fill));
}

class _StarPainter extends CustomPainter {
  const _StarPainter(this.fill);

  final double fill;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    canvas.drawPath(_star, Paint()..color = const Color(0xFFE3DDD4));
    if (fill <= 0) return;
    canvas.clipRect(Rect.fromLTWH(0, 0, 24 * fill, 24));
    canvas.drawPath(_star, Paint()..color = _starColor);
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.fill != fill;
}

class Stars extends StatelessWidget {
  const Stars(this.value, {super.key, this.size = 18});

  final double value;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 5; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              StarIcon(size: size, fill: (value - i).clamp(0, 1).toDouble()),
            ],
          ],
        ),
      );
}

Color _bandColor(String band) => switch (band) {
      'green' => const Color(0xFF3A7F5B),
      'orange' => const Color(0xFFB86E1C),
      'red' || 'suspend' => const Color(0xFFB5473A),
      _ => const Color(0xFF8A959E),
    };

/// "Keeps 98% of sessions" on the profile; tapping explains it (policy section 8).
class KeptCard extends StatelessWidget {
  const KeptCard(this.therapist, {super.key});

  final Therapist therapist;

  @override
  Widget build(BuildContext context) {
    final p = therapist.reliability.percent;
    return TapCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      onTap: () => showAppSheet<void>(context, builder: (_) => _KeptSheet(therapist)),
      child: Row(
        children: [
          KeptBadge(therapist.reliability, size: 40),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p == null ? 'New on EmpathOS' : 'Keeps $p% of sessions',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                ),
                Muted(p == null ? 'Shows after 10 sessions' : 'Booked sessions that went ahead, last 90 days', size: 13),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const AppIcon(Ic.chevron, size: 18, color: AppColors.ink),
        ],
      ),
    );
  }
}

/// The calendar page with the share of sessions kept.
class KeptBadge extends StatelessWidget {
  const KeptBadge(this.r, {super.key, required this.size});

  final Reliability r;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(size, size * 1.05),
        painter: _KeptPainter(r.percent, _bandColor(r.percent == null ? 'new' : r.band)),
      );
}

class _KeptPainter extends CustomPainter {
  const _KeptPainter(this.percent, this.color);

  final int? percent;
  final Color color;

  static final _head = svgPath('M3 13a7 7 0 0 1 7-7h20a7 7 0 0 1 7 7v3H3z');

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 40);
    final fill = Paint()..color = color;
    Paint line(Color c, double w) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..color = c;
    final page = RRect.fromLTRBR(3, 6, 37, 40, const Radius.circular(7));
    canvas
      ..drawRRect(page, Paint()..color = Colors.white)
      ..drawPath(_head, fill)
      ..drawRRect(page, line(color, 2.5));
    for (final x in [11.0, 25.0]) {
      final ring = RRect.fromLTRBR(x, 2, x + 4, 11, const Radius.circular(2));
      canvas
        ..drawRRect(ring, fill)
        ..drawRRect(ring, line(Colors.white, 1.2));
    }
    final text = TextPainter(
      text: TextSpan(
        text: percent == null ? 'New' : '$percent',
        style: TextStyle(
          fontFamily: 'Nunito',
          fontSize: percent == null ? 11 : (percent == 100 ? 14 : 16),
          height: 1,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, Offset(20 - text.width / 2, 28.5 - text.height / 2));
    text.dispose();
  }

  @override
  bool shouldRepaint(_KeptPainter old) => old.percent != percent || old.color != color;
}

class _KeptSheet extends StatelessWidget {
  const _KeptSheet(this.t);

  final Therapist t;

  static String _num(double n) => n == n.roundToDouble() ? '${n.toInt()}' : '$n';

  @override
  Widget build(BuildContext context) {
    final r = t.reliability;
    final isNew = r.percent == null;
    final short = shortName(t.fullName);
    Widget band(String band, String range, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: _bandColor(band), shape: BoxShape.circle),
              ),
              const SizedBox(width: 10),
              SizedBox(width: 92, child: Text(range, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800))),
              Expanded(child: Muted(text)),
            ],
          ),
        );
    return SheetBody([
      Row(
        children: [
          KeptBadge(r, size: 64),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SheetTitle(isNew ? 'New therapist' : '${r.percent}% of sessions kept'),
                const SizedBox(height: 4),
                Para(
                  isNew
                      ? '$short has had ${r.sessions} ${r.sessions == 1 ? 'session' : 'sessions'} so far. A score shows after 10.'
                      : '$short kept ${_num(r.sessions - r.broken)} of ${r.sessions} sessions as booked in the last 90 days.',
                  size: 14,
                ),
              ],
            ),
          ),
        ],
      ),
      const Para('It goes down when a therapist cancels late, reschedules sessions or misses them.', size: 14),
      Column(
        children: [
          band('green', '98 or more', 'Keeps almost every session'),
          band('orange', '95 to 97', 'Keeps most sessions'),
          band('red', 'Under 95', 'Has changed several sessions'),
        ],
      ),
      FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Got it')),
    ]);
  }
}

/// The average on the profile; tapping shows every written review.
class ReviewsCard extends StatelessWidget {
  const ReviewsCard(this.therapist, {super.key});

  final Therapist therapist;

  @override
  Widget build(BuildContext context) {
    final r = therapist.reviews;
    if (r.count == 0 || r.average == null) return const Para('No reviews yet.');
    return TapCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      onTap: () => showAppSheet<void>(context, builder: (_) => _ReviewsSheet(therapist)),
      child: Row(
        children: [
          Text(
            r.average!.toStringAsFixed(1),
            style: const TextStyle(fontSize: 30, height: 1.1, fontWeight: FontWeight.w900),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stars(r.average!),
                const SizedBox(height: 1),
                Muted('${r.count} ${r.count == 1 ? 'review' : 'reviews'} from clients'),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const Text(
            'See all',
            style: TextStyle(
              fontSize: 14.5,
              color: AppColors.deep,
              fontWeight: FontWeight.w800,
              decoration: TextDecoration.underline,
              decorationColor: Color(0xFFA9C4D4),
            ),
          ),
          const SizedBox(width: 4),
          const AppIcon(Ic.chevron, size: 16, color: AppColors.deep),
        ],
      ),
    );
  }
}

class _ReviewsSheet extends ConsumerWidget {
  const _ReviewsSheet(this.t);

  final Therapist t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = t.reviews;
    final written = ref.watch(reviewsProvider(t.id));
    return SheetBody([
      SheetTitle('Reviews for ${shortName(t.fullName)}', close: true),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFFFAF8F5), borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            Column(
              children: [
                Text(
                  r.average!.toStringAsFixed(1),
                  style: const TextStyle(fontSize: 38, height: 1.1, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 4),
                Stars(r.average!, size: 16),
                const SizedBox(height: 4),
                Muted(r.count == 1 ? '1 review' : '${r.count} reviews', size: 12.5),
              ],
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                children: [
                  for (var s = 5; s >= 1; s--)
                    Semantics(
                      label: '$s stars: ${r.stars[s - 1]}',
                      excludeSemantics: true,
                      child: Row(
                        children: [
                          SizedBox(width: 18, child: _Small('$s')),
                          Expanded(
                            child: LinearProgressIndicator(
                              value: r.stars[s - 1] / r.count,
                              minHeight: 7,
                              borderRadius: BorderRadius.circular(4),
                              backgroundColor: const Color(0xFFECE7DF),
                              color: _starColor,
                            ),
                          ),
                          SizedBox(width: 30, child: _Small('${r.stars[s - 1]}', align: TextAlign.end)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      ...written.when(
        loading: () => const [Loading()],
        error: (e, _) => [ErrorText(errorText(e), onRetry: () => ref.invalidate(reviewsProvider(t.id)))],
        data: (list) => [
          if (list.isEmpty) const Para('Nobody has written a review yet.'),
          for (final (i, v) in list.indexed) ...[
            if (i > 0) const Divider(height: 1),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Semantics(label: '${v.stars} stars', child: Stars(v.stars.toDouble(), size: 14)),
                    const Spacer(),
                    if (v.month != null) Muted(fmtMonth(v.month!), size: 12.5),
                  ],
                ),
                const SizedBox(height: 6),
                Text(v.text, style: const TextStyle(fontSize: 15, height: 1.5, color: Color(0xFF33424D))),
                const SizedBox(height: 4),
                const Muted('Verified client · name hidden', size: 12.5),
              ],
            ),
          ],
        ],
      ),
      const Hint('Only clients who completed a session can leave a review.'),
    ]);
  }
}

class _Small extends StatelessWidget {
  const _Small(this.text, {this.align});

  final String text;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) => Text(
        text,
        textAlign: align,
        style: const TextStyle(fontSize: 12.5, height: 1.5, fontWeight: FontWeight.w800, color: AppColors.muted),
      );
}

/// What someone can help with, as grey labels.
class HelpChips extends StatelessWidget {
  const HelpChips(this.items, {super.key});

  final List<String> items;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final s in items)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(color: const Color(0xFFEEF1F3), borderRadius: BorderRadius.circular(99)),
              child: Text(
                s,
                style: const TextStyle(fontSize: 13, height: 1.25, fontWeight: FontWeight.w800, color: Color(0xFF3C4A55)),
              ),
            ),
        ],
      );
}

/// "License verified with PMDC" / "Degree verified with HEC", with a check.
class VerifiedLine extends StatelessWidget {
  const VerifiedLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          const AppIcon(Ic.check, size: 16, color: AppColors.okFg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.okFg)),
          ),
        ],
      );
}
