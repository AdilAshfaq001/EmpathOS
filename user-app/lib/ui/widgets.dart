import 'package:flutter/material.dart';

import '../data/models.dart';
import 'format.dart';
import 'theme.dart';

/// A screen with a calm app bar and content that stays readable on a tablet
/// (centred, at most [maxWidth] wide).
class AppPage extends StatelessWidget {
  const AppPage({
    super.key,
    this.title,
    required this.children,
    this.actions,
    this.bottom,
    this.maxWidth = 720,
    this.padding = const EdgeInsets.fromLTRB(20, 8, 20, 28),
    this.leading,
  });

  final String? title;
  final List<Widget> children;
  final List<Widget>? actions;

  /// Pinned under the content (a primary action, for example).
  final Widget? bottom;
  final double maxWidth;
  final EdgeInsets padding;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: title == null ? null : Text(title!), actions: actions, leading: leading),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: ListView(padding: padding, children: children),
          ),
        ),
      ),
      // The Scaffold's bottom bar, so banners (SnackBars) appear above the
      // action instead of covering it.
      bottomNavigationBar: bottom == null ? null : _PinnedBottom(maxWidth: maxWidth, child: bottom!),
    );
  }
}

class _PinnedBottom extends StatelessWidget {
  const _PinnedBottom({required this.maxWidth, required this.child});

  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        // Above the keyboard while one is open.
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          top: false,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), child: child),
            ),
          ),
        ),
      );
}

const _avatarColors = [Color(0xFFCFE0EA), Color(0xFFE3ECDF), Color(0xFFF4DCCF), Color(0xFFE7E0F0), Color(0xFFF6E7C8)];

class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar(this.name, {super.key, this.size = 48});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = _avatarColors[name.codeUnits.fold<int>(0, (a, b) => a + b) % _avatarColors.length];
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: Text(
          initials(name),
          style: TextStyle(fontSize: size * 0.36, fontWeight: FontWeight.w700, color: AppColors.ink),
        ),
      ),
    );
  }
}

enum Tone { ok, wait, muted, fresh, danger }

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.tone = Tone.muted, this.icon});

  final String text;
  final Tone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      Tone.ok => (AppColors.okBg, AppColors.okFg),
      Tone.wait => (AppColors.waitBg, AppColors.waitFg),
      Tone.muted => (AppColors.mutedBg, AppColors.mutedFg),
      Tone.fresh => (AppColors.newBg, AppColors.newFg),
      Tone.danger => (AppColors.dangerBg, AppColors.dangerFg),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 4)],
          Text(text, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12.5)),
        ],
      ),
    );
  }
}

/// Plain-language labels for the backend's statuses.
String statusLabel(String status) => switch (status) {
      ApptStatus.ready => 'Ready to join',
      ApptStatus.noShow => 'Missed',
      ApptStatus.rejected => 'Declined',
      _ => status,
    };

class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key});

  final String status;

  @override
  Widget build(BuildContext context) {
    final tone = switch (status) {
      ApptStatus.pending => Tone.wait,
      ApptStatus.confirmed || ApptStatus.ready => Tone.ok,
      ApptStatus.inProgress => Tone.fresh,
      ApptStatus.rejected || ApptStatus.noShow => Tone.danger,
      _ => Tone.muted,
    };
    return Pill(statusLabel(status), tone: tone);
  }
}

/// "License verified with PMDC" / "Degree verified with HEC".
class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Pill(text, tone: Tone.ok, icon: Icons.verified_user_outlined);
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Text(
          text.toUpperCase(),
          style: const TextStyle(fontSize: 12, letterSpacing: 0.8, fontWeight: FontWeight.w700, color: AppColors.muted),
        ),
      );
}

class Muted extends StatelessWidget {
  const Muted(this.text, {super.key, this.size = 14, this.align});

  final String text;
  final double size;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) =>
      Text(text, textAlign: align, style: TextStyle(color: AppColors.muted, fontSize: size, height: 1.4));
}

class InfoRow extends StatelessWidget {
  const InfoRow(this.icon, this.text, {super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Icon(icon, size: 19, color: AppColors.muted),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
          ],
        ),
      );
}

/// A soft note: what happens next, or why something can't be done.
class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.icon = Icons.info_outline, this.tone = Tone.muted});

  final String text;
  final IconData icon;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      Tone.ok => (AppColors.okBg, AppColors.okFg),
      Tone.wait => (AppColors.waitBg, AppColors.waitFg),
      Tone.danger => (AppColors.dangerBg, AppColors.dangerFg),
      _ => (AppColors.mutedBg, AppColors.ink),
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: fg),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: fg, fontSize: 14.5, height: 1.35))),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 12),
        child: Column(
          children: [
            Icon(icon, size: 40, color: AppColors.muted),
            const SizedBox(height: 12),
            Muted(text, align: TextAlign.center, size: 15),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      );
}

class Loading extends StatelessWidget {
  const Loading({super.key});

  @override
  Widget build(BuildContext context) =>
      const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
}

class ErrorText extends StatelessWidget {
  const ErrorText(this.message, {super.key, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            Notice(message, icon: Icons.error_outline, tone: Tone.danger),
            if (onRetry != null) TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      );
}

/// A tappable white card.
class TapCard extends StatelessWidget {
  const TapCard({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
      );
}

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// Friendly wording for errors that reach the UI.
String errorText(Object e) {
  final s = e.toString();
  if (s.contains('permission-denied')) return "You don't have access to this.";
  if (s.contains('unavailable') || s.contains('network')) return "Can't reach EmpathOS. Check your connection.";
  return s.startsWith('Exception: ') ? s.substring(11) : s;
}
