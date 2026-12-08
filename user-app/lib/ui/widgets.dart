import 'package:flutter/material.dart';

import '../data/models.dart';
import '../features/call/safety_sheet.dart';
import 'format.dart';
import 'icons.dart';
import 'main_nav.dart';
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
    this.padding = const EdgeInsets.fromLTRB(18, 4, 18, 22),
    this.gap = 0,
    this.leading,
    this.nav,
    this.inner = false,
    this.safety = true,
  });

  final String? title;
  final List<Widget> children;
  final List<Widget>? actions;

  /// Pinned under the content (a primary action, for example).
  final Widget? bottom;
  final double maxWidth;
  final EdgeInsets padding;

  /// The space between the children.
  final double gap;
  final Widget? leading;

  /// The tab this page belongs to: shows the bottom bar.
  final MainTab? nav;

  /// A page inside its tab, with a back arrow.
  final bool inner;

  /// The Safety Hub button, on every screen of a signed-in client (FR3.1).
  final bool safety;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: title == null ? null : Text(title!),
        titleSpacing: nav != null && !inner ? 20 : 4,
        actions: [
          ...?actions,
          if (safety) const Padding(padding: EdgeInsets.only(left: 6, right: 12), child: SafetyButton()),
        ],
        leading: leading,
        automaticallyImplyLeading: nav == null || inner,
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: ListView(
              padding: padding,
              children: [
                for (final (i, c) in children.indexed)
                  gap == 0 || i == 0 ? c : Padding(padding: EdgeInsets.only(top: gap), child: c),
              ],
            ),
          ),
        ),
      ),
      // The Scaffold's bottom bar, so banners (SnackBars) appear above the
      // action instead of covering it.
      bottomNavigationBar: nav == null && bottom == null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (bottom != null) _PinnedBottom(maxWidth: maxWidth, last: nav == null, child: bottom!),
                if (nav != null) MainNav(nav!, root: !inner),
              ],
            ),
    );
  }
}

class _PinnedBottom extends StatelessWidget {
  const _PinnedBottom({required this.maxWidth, required this.last, required this.child});

  final double maxWidth;
  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        // Above the keyboard while one is open.
        margin: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        decoration: const BoxDecoration(
          color: AppColors.background,
          border: Border(top: BorderSide(color: Color(0xFFEBE5DC))),
        ),
        child: SafeArea(
          top: false,
          bottom: last,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Padding(padding: const EdgeInsets.fromLTRB(18, 12, 18, 16), child: child),
            ),
          ),
        ),
      );
}

/// The pinned buttons of a page, with a hint under them.
class Foot extends StatelessWidget {
  const Foot(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final (i, w) in children.indexed) ...[if (i > 0) const SizedBox(height: 8), w]],
      );
}

/// The small line under a pinned button.
class Hint extends StatelessWidget {
  const Hint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Muted(text, align: TextAlign.center);
}

/// The round pink button at the top right.
class SafetyButton extends StatelessWidget {
  const SafetyButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Safety Hub',
        onPressed: () => showSafetySheet(context),
        style: IconButton.styleFrom(
          backgroundColor: const Color(0xFFFBE4E7),
          foregroundColor: const Color(0xFFC8475D),
          fixedSize: const Size.square(44),
        ),
        icon: const AppIcon(Ic.shield, size: 21),
      );
}

const _avatarColors = [Color(0xFFCFE0EA), Color(0xFFE4DCEF), Color(0xFFF4DCCF), Color(0xFFDCEBDC)];

/// The colour behind someone's initials.
Color personColor(String name) => _avatarColors[name.codeUnits.fold<int>(0, (a, b) => a + b) % _avatarColors.length];

class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar(this.name, {super.key, this.size = 48});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: personColor(name), shape: BoxShape.circle),
          child: Text(
            initials(name),
            textScaler: TextScaler.noScaling,
            style: TextStyle(fontSize: size * 0.34, fontWeight: FontWeight.w900, color: const Color(0xFF2C4A5E)),
          ),
        ),
      );
}

enum Tone { ok, wait, info, muted, fresh, danger }

/// A small status label. [Tone.fresh] is for what waits for the client.
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.tone = Tone.muted, this.icon});

  final String text;
  final Tone tone;
  final Ic? icon;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      Tone.ok => (AppColors.okBg, AppColors.okFg),
      Tone.wait => (AppColors.waitBg, AppColors.waitFg),
      Tone.info => (AppColors.tint, AppColors.deep),
      Tone.muted => (AppColors.mutedBg, AppColors.mutedFg),
      Tone.fresh => (AppColors.primary, Colors.white),
      Tone.danger => (AppColors.dangerBg, AppColors.dangerFg),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[AppIcon(icon!, size: 14, color: fg), const SizedBox(width: 5)],
          Flexible(
            child: Text(text, style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 13, height: 1.25)),
          ),
        ],
      ),
    );
  }
}

/// What a booking needs or where it stands, in a few words.
(String, Tone) sessionStatus(Appointment a, DateTime now) {
  final change = a.change;
  return switch (a.status) {
    ApptStatus.pending => ('Waiting for reply', Tone.muted),
    ApptStatus.offered => ('Pick a time', Tone.fresh),
    ApptStatus.accepted => (a.payBy == null ? 'Pay to book' : 'Pay by ${fmtTime(a.payBy!)}', Tone.fresh),
    ApptStatus.confirmed || ApptStatus.ready when change != null && !change.byClient => ('New time needed', Tone.fresh),
    ApptStatus.confirmed || ApptStatus.ready when change != null && change.offered => ('Pick a time', Tone.fresh),
    ApptStatus.confirmed || ApptStatus.ready when change != null => ('Reschedule requested', Tone.info),
    ApptStatus.confirmed || ApptStatus.ready when a.hasLockedRate(now) => ('Decide by ${fmtTime(a.lockedUntil!)}', Tone.fresh),
    ApptStatus.confirmed || ApptStatus.ready => (a.previousStart == null ? 'Booked' : 'Rescheduled', Tone.ok),
    ApptStatus.inProgress => ('In session', Tone.ok),
    ApptStatus.completed when a.asksEarlyEnd(now) => ('Ended early', Tone.fresh),
    ApptStatus.completed => ('Completed', Tone.muted),
    ApptStatus.noShow => a.noShowBy == 'therapist' ? ("Therapist didn't join", Tone.danger) : ('Missed', Tone.muted),
    ApptStatus.rejected => ('Not accepted', Tone.muted),
    _ when a.closedReason == 'cancelled' && a.cancelledBy == 'therapist' => ('Cancelled by therapist', Tone.danger),
    _ => (
        switch (a.closedReason) {
          'no_answer' => 'No reply',
          'unpaid' => 'Not paid in time',
          'withdrawn' => 'Withdrawn',
          'none_fit' => 'Times declined',
          'offer_ended' => 'Offer ended',
          'offer_withdrawn' => 'Offer withdrawn',
          'acceptance_withdrawn' => 'Withdrawn by therapist',
          'cancelled' when a.cancelledBy == 'user' => 'You cancelled',
          _ => 'Cancelled',
        },
        Tone.muted,
      ),
  };
}

/// The heading of a part of a page.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Text(
          text,
          style: const TextStyle(fontSize: 18, height: 1.3, fontWeight: FontWeight.w800, color: AppColors.ink),
        ),
      );
}

/// A heading with what belongs to it.
class Section extends StatelessWidget {
  const Section(this.title, this.children, {super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(title),
          for (final c in children) ...[const SizedBox(height: 8), c],
        ],
      );
}

/// The large title of a page.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key, this.size = 25, this.align});

  final String text;
  final double size;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Text(
          text,
          textAlign: align,
          style: TextStyle(
            fontSize: size,
            height: 1.15,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.01 * size,
            color: AppColors.ink,
          ),
        ),
      );
}

/// Running text.
class Para extends StatelessWidget {
  const Para(this.text, {super.key, this.size = 15.5, this.align});

  final String text;
  final double size;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) =>
      Text(text, textAlign: align, style: TextStyle(color: AppColors.text, fontSize: size, height: 1.5));
}

class Muted extends StatelessWidget {
  const Muted(this.text, {super.key, this.size = 13.5, this.align, this.lines});

  final String text;
  final double size;
  final TextAlign? align;
  final int? lines;

  @override
  Widget build(BuildContext context) => Text(
        text,
        textAlign: align,
        maxLines: lines,
        overflow: lines == null ? null : TextOverflow.ellipsis,
        style: TextStyle(color: AppColors.muted, fontSize: size, height: 1.4),
      );
}

/// A soft note: what happens next, or why something can't be done.
class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.icon = Ic.info, this.tone = Tone.muted});

  final String text;
  final Ic icon;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      Tone.ok => (AppColors.okBg, AppColors.okFg),
      Tone.wait => (AppColors.waitBg, const Color(0xFF5C3E10)),
      Tone.danger => (AppColors.dangerBg, AppColors.dangerFg),
      _ => (AppColors.iconBg, const Color(0xFF33505F)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(icon, size: 20, color: fg),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: fg, fontSize: 14, height: 1.45))),
        ],
      ),
    );
  }
}

/// A text link, underlined.
class LinkButton extends StatelessWidget {
  const LinkButton(this.text, {super.key, required this.onPressed, this.icon, this.danger = false});

  final String text;
  final VoidCallback? onPressed;
  final Ic? icon;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      heightFactor: 1,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: danger ? const Color(0xFFA8394C) : AppColors.deep,
          padding: EdgeInsets.zero,
          minimumSize: const Size(0, 40),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[AppIcon(icon!, size: 16), const SizedBox(width: 6)],
            Flexible(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 14.5,
                  decoration: TextDecoration.underline,
                  decorationColor: danger ? const Color(0xFFE5B5BE) : const Color(0xFFA9C4D4),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet button without a border.
class GhostButton extends StatelessWidget {
  const GhostButton(this.text, {super.key, required this.onPressed, this.danger = false});

  final String text;
  final VoidCallback? onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size.fromHeight(44),
          foregroundColor: danger ? const Color(0xFFA8394C) : null,
        ),
        child: Text(text, textAlign: TextAlign.center),
      );
}

/// The small rounded square behind an icon in a list.
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.size = 40, this.danger = false});

  final Ic icon;
  final double size;
  final bool danger;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: danger ? const Color(0xFFFBE4E7) : AppColors.iconBg,
          borderRadius: BorderRadius.circular(size * .3),
        ),
        child: AppIcon(icon, size: size / 2, color: danger ? const Color(0xFFC8475D) : AppColors.primary),
      );
}

/// A row in a list: an icon tile or avatar, a title, a small line and an end.
class ListRow extends StatelessWidget {
  const ListRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.bold = true,
  });

  final Widget leading;
  final String title;
  final String? subtitle;

  /// A chevron when the row can be tapped and nothing else is given.
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool bold;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 15.5,
                          height: 1.3,
                          fontWeight: bold ? FontWeight.w800 : FontWeight.w400,
                          color: AppColors.ink,
                        ),
                      ),
                      if (subtitle != null) Muted(subtitle!),
                    ],
                  ),
                ),
                if (trailing != null || onTap != null) ...[
                  const SizedBox(width: 10),
                  trailing ?? const AppIcon(Ic.chevron, size: 18, color: AppColors.ink),
                ],
              ],
            ),
          ),
        ),
      );
}

/// Rows in one white card, with lines between them.
class RowCard extends StatelessWidget {
  const RowCard(this.rows, {super.key, this.border = AppColors.cardLine});

  final List<Widget> rows;
  final Color border;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: border)),
        child: Column(
          children: [for (final (i, r) in rows.indexed) ...[if (i > 0) const Divider(height: 1), r]],
        ),
      );
}

/// A square checkbox with its text.
class CheckRow extends StatelessWidget {
  const CheckRow(this.text, {super.key, required this.value, required this.onChanged});

  final String text;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          checked: value,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onChanged(!value),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: value ? AppColors.primary : Colors.white,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: value ? AppColors.primary : const Color(0xFFB9C5CD), width: 2),
                    ),
                    child: value ? const AppIcon(Ic.check, size: 16, color: Colors.white) : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
                ],
              ),
            ),
          ),
        ),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text, this.action});

  final Ic icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 12),
        child: Column(
          children: [
            AppIcon(icon, size: 40, color: const Color(0xFF9FB6C5)),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15.5, height: 1.4, fontWeight: FontWeight.w700, color: AppColors.muted),
            ),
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
            Notice(message, icon: Ic.alert, tone: Tone.danger),
            if (onRetry != null) TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      );
}

/// A tappable white card.
class TapCard extends StatelessWidget {
  const TapCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  });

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

/// A sheet from the bottom; long content scrolls.
Future<T?> showAppSheet<T>(BuildContext context, {required WidgetBuilder builder}) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: const Color(0x6B19232D),
      backgroundColor: AppColors.card,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(color: const Color(0xFFD9D4CC), borderRadius: BorderRadius.circular(3)),
                ),
              ),
              const SizedBox(height: 12),
              builder(ctx),
            ],
          ),
        ),
      ),
    );

/// What a sheet holds, evenly spaced.
class SheetBody extends StatelessWidget {
  const SheetBody(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final (i, w) in children.indexed) ...[if (i > 0) const SizedBox(height: 12), w]],
      );
}

class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key, this.close = false});

  final String text;

  /// With a cross to close the sheet.
  final bool close;

  @override
  Widget build(BuildContext context) => !close
      ? SectionLabel(text)
      : Row(
          children: [
            Expanded(child: SectionLabel(text)),
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.pop(context),
              icon: const AppIcon(Ic.close, size: 20),
            ),
          ],
        );
}

/// The spinner inside a button that is working.
class ButtonSpinner extends StatelessWidget {
  const ButtonSpinner({super.key});

  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white));
}

/// One choice in a list of them (a radio row that fills the width).
class ChoiceRow extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
    this.radioFirst = false,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback? onTap;
  final bool radioFirst;

  @override
  Widget build(BuildContext context) {
    final radio = Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white,
        border: Border.all(color: selected ? AppColors.primary : const Color(0xFFB9C5CD), width: selected ? 7 : 2),
      ),
    );
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: selected ? const [BoxShadow(color: Color(0xFFDBE8F0), spreadRadius: 3)] : null,
        ),
        child: Material(
          color: AppColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: selected ? AppColors.primary : AppColors.line, width: 1.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 54),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: Row(
                  children: [
                    if (radioFirst) ...[radio, const SizedBox(width: 12)],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                          if (subtitle != null) Muted(subtitle!),
                        ],
                      ),
                    ),
                    if (!radioFirst) ...[const SizedBox(width: 12), radio],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Choices under each other.
class Choices extends StatelessWidget {
  const Choices(this.rows, {super.key});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [for (final (i, w) in rows.indexed) ...[if (i > 0) const SizedBox(height: 8), w]],
      );
}

/// The times of a day, three next to each other on a phone. Taken ones are
/// crossed out.
class SlotGrid extends StatelessWidget {
  const SlotGrid(this.slots, {super.key, required this.selected, required this.onPick});

  final List<Slot> slots;
  final String? selected;
  final ValueChanged<Slot>? onPick;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final big = MediaQuery.textScalerOf(context).scale(10) > 13;
          final n = box.maxWidth >= 560 ? 5 : (big ? 2 : 3);
          final w = ((box.maxWidth - 8 * (n - 1)) / n).floorToDouble();
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in slots)
                SizedBox(
                  width: w,
                  child: SlotButton(
                    s,
                    key: ValueKey('slot-${s.id}'),
                    selected: s.id == selected,
                    onTap: onPick == null ? null : () => onPick!(s),
                  ),
                ),
            ],
          );
        },
      );
}

class SlotButton extends StatelessWidget {
  const SlotButton(this.slot, {super.key, required this.selected, required this.onTap});

  final Slot slot;
  final bool selected;
  final VoidCallback? onTap;

  static const _off = Color(0xFFA4AEB6);

  @override
  Widget build(BuildContext context) {
    final taken = slot.booked;
    final tap = taken ? null : onTap;
    final side = taken
        ? BorderSide.none
        : BorderSide(color: selected ? AppColors.primary : AppColors.line, width: 1.5);
    final button = Semantics(
      button: true,
      enabled: tap != null,
      selected: selected,
      label: taken ? '${fmtTime(slot.start)}, taken' : fmtTime(slot.start),
      excludeSemantics: true,
      onTap: tap,
      child: Material(
        color: taken ? Colors.transparent : (selected ? AppColors.primary : AppColors.card),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13), side: side),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tap,
          child: Container(
            height: MediaQuery.textScalerOf(context).scale(14.5) + 32,
            alignment: Alignment.center,
            child: Text(
              fmtTime(slot.start),
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: taken ? _off : (selected ? Colors.white : AppColors.ink),
                decoration: taken ? TextDecoration.lineThrough : null,
                decorationColor: _off,
              ),
            ),
          ),
        ),
      ),
    );
    return taken ? CustomPaint(foregroundPainter: const _Dashes(AppColors.line, 13), child: button) : button;
  }
}

/// Anything inside a dashed rounded border.
class DashedBox extends StatelessWidget {
  const DashedBox({super.key, required this.color, required this.background, required this.child});

  final Color color;
  final Color background;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _Dashes(color, 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(12)),
          child: child,
        ),
      );
}

class _Dashes extends CustomPainter {
  const _Dashes(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(.75), Radius.circular(radius)));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 8) {
        canvas.drawPath(m.extractPath(d, d + 4.5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.color != color || old.radius != radius;
}
