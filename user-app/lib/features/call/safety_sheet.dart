import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ui/icons.dart';
import '../../ui/widgets.dart';

/// The Safety Hub button is on every main screen, and in a call while
/// the therapist isn't there (FR3.1, DEVIATIONS.md). Until the Safety Hub module (contacts, Anchor Cards) is built,
/// it offers emergency numbers.
Future<void> showSafetySheet(BuildContext context, {VoidCallback? onLeaveCall}) => showAppSheet<void>(
      context,
      builder: (ctx) => SheetBody([
        const SheetTitle('Safety Hub', close: true),
        const Para("If you're in danger or might hurt yourself, please get help now."),
        const RowCard([
          _CallRow(number: '1122', title: 'Rescue 1122', subtitle: 'Ambulance and emergency rescue'),
          _CallRow(number: '15', title: 'Police 15', subtitle: 'If you or someone else is in danger'),
        ]),
        const Muted("Your own contacts and Anchor Cards will be here once they're set up."),
        if (onLeaveCall != null)
          OutlinedButton(
            onPressed: () {
              Navigator.pop(ctx);
              onLeaveCall();
            },
            child: const Text('Leave the call'),
          ),
      ]),
    );

class _CallRow extends StatelessWidget {
  const _CallRow({required this.number, required this.title, required this.subtitle});

  final String number;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => ListRow(
        leading: const IconTile(Ic.phone, danger: true),
        title: title,
        subtitle: subtitle,
        onTap: () => launchUrl(Uri(scheme: 'tel', path: number)),
      );
}
