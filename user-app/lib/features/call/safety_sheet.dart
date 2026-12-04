import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// The Safety Hub button is on every main screen, including video calls
/// (FR3.1). Until the Safety Hub module (contacts, Anchor Cards) is built,
/// it offers emergency numbers.
Future<void> showSafetySheet(BuildContext context, {VoidCallback? onLeaveCall}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    backgroundColor: AppColors.card,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Safety Hub', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            const Muted("If you're in danger or might hurt yourself, please get help now."),
            const SizedBox(height: 8),
            _CallTile(number: '1122', title: 'Rescue 1122', subtitle: 'Ambulance and emergency rescue'),
            _CallTile(number: '15', title: 'Police 15', subtitle: 'If you or someone else is in danger'),
            const SizedBox(height: 4),
            const Muted("Your own contacts and Anchor Cards will be here once they're set up.", size: 13),
            if (onLeaveCall != null) ...[
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  onLeaveCall();
                },
                child: const Text('Leave the call'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _CallTile extends StatelessWidget {
  const _CallTile({required this.number, required this.title, required this.subtitle});

  final String number;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const CircleAvatar(
          backgroundColor: AppColors.dangerBg,
          child: Icon(Icons.phone_outlined, color: AppColors.dangerFg),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        onTap: () => launchUrl(Uri(scheme: 'tel', path: number)),
      );
}
