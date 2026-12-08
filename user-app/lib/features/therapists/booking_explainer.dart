import 'package:flutter/material.dart';

import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Shown once, before the first request (booking policy, section 9). Pops with
/// true when the client ticked "I understand" and wants to send the request.
class BookingExplainer extends StatefulWidget {
  const BookingExplainer({super.key});

  @override
  State<BookingExplainer> createState() => _BookingExplainerState();
}

class _BookingExplainerState extends State<BookingExplainer> {
  bool _ok = false;

  @override
  Widget build(BuildContext context) => AppPage(
        maxWidth: 560,
        gap: 14,
        bottom: Foot([
          CheckRow(
            'I understand',
            key: const ValueKey('understand'),
            value: _ok,
            onChanged: (v) => setState(() => _ok = v),
          ),
          FilledButton(onPressed: _ok ? () => Navigator.pop(context, true) : null, child: const Text('Send request')),
        ]),
        children: const [
          PageTitle('How booking works'),
          _Step(1, 'You send a request', 'Nothing to pay yet'),
          _Step(2, 'Your therapist accepts', 'Or suggests another time'),
          _Step(3, 'You pay to confirm', 'Pay in the app. Then the session is yours.'),
          Notice("If you ever need to cancel or reschedule a session, we'll show you exactly what happens before you decide."),
        ],
      );
}

class _Step extends StatelessWidget {
  const _Step(this.n, this.title, this.text);

  final int n;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: AppColors.tint, shape: BoxShape.circle),
            child: Text(
              '$n',
              textScaler: TextScaler.noScaling,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.deep),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                Muted(text, size: 14),
              ],
            ),
          ),
        ],
      );
}
