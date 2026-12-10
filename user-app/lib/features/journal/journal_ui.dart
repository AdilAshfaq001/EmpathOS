import 'dart:typed_data';

import 'package:flutter/material.dart';

/// The journal's look, from files/Journal/EmpathOS Journal mockups.html:
/// Nunito, a warm paper background, white cards with a soft line, the logo's lavender.
abstract final class J {
  static const font = 'Nunito';

  static const paper = Color(0xFFF7F4EF);
  static const card = Color(0xFFFFFFFF);
  static const ink = Color(0xFF1F2A33);
  static const body = Color(0xFF5E6B75);
  static const muted = Color(0xFF5F6B75); // 4.5:1 or more on every journal surface
  static const faint = Color(0xFF7D8891); // 3:1 on paper, for outlines and hints
  static const line = Color(0xFFEBE6DE);
  static const chipLine = Color(0xFFDCD5CA);
  static const dashed = Color(0xFFCFC7BA);
  // the logo's lavender, as in the rest of the app and the portal
  static const accent = Color(0xFF6B5CA5);
  static const accentDark = Color(0xFF54478A);
  static const accentTint = Color(0xFFECE9F6);
  static const selectTint = Color(0xFFF5F3FA);
  static const tool = Color(0xFFF0EEF5);
  static const key = Color(0xFFF2EFE9);
  static const bookmark = Color(0xFFC47628); // the mockup's orange, deep enough to read as an icon
  static const danger = Color(0xFFB3374C);
  static const promptBg = Color(0xFFFDF0E2);
  static const promptFg = Color(0xFF8A4F16);
  static const dot = Color(0xFFE6E0D6);

  /// Placeholder colours for photos that haven't loaded.
  static const photoTints = [Color(0xFFC9D8C5), Color(0xFFE7CDB8), Color(0xFFD9D3EA)];

  static const hPad = 20.0;

  /// A motion duration, or none when the phone asks for less motion.
  static Duration motion(BuildContext context, int ms) =>
      MediaQuery.maybeDisableAnimationsOf(context) == true ? Duration.zero : Duration(milliseconds: ms);

  static TextStyle t(double size, {FontWeight w = FontWeight.w400, Color c = ink, double? height, double? spacing}) =>
      TextStyle(fontFamily: font, fontSize: size, fontWeight: w, color: c, height: height, letterSpacing: spacing);

  static final pageTitle = t(30, w: FontWeight.w800, height: 1.15);
  static final barTitle = t(19, w: FontWeight.w800);
  static final cardDate = t(13, w: FontWeight.w700, c: muted);
  static final cardTitle = t(17, w: FontWeight.w800, height: 1.25);
  static final cardBody = t(15, c: body, height: 1.45);
  static final label = t(13, w: FontWeight.w800, c: muted, spacing: .8);
  static final editorText = t(17, height: 1.55);
  static final editorTitle = t(24, w: FontWeight.w800, height: 1.25);
  static final small = t(13, c: muted, height: 1.4);

  static OutlineInputBorder _field(Color c, double width) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: width));

  /// The journal's theme: Nunito everywhere, and the mockups' controls.
  static ThemeData theme(ThemeData base) => base.copyWith(
    scaffoldBackgroundColor: paper,
    textTheme: base.textTheme
        .copyWith(
          bodyLarge: base.textTheme.bodyLarge?.copyWith(letterSpacing: .5),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(letterSpacing: .25),
          labelLarge: base.textTheme.labelLarge?.copyWith(letterSpacing: .1),
        )
        .apply(fontFamily: font, bodyColor: ink, displayColor: ink),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: font),
    colorScheme: base.colorScheme.copyWith(primary: accent, surface: paper, onSurface: ink),
    // The journal's own buttons and fields: the booking screens' look different.
    textButtonTheme: const TextButtonThemeData(),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        textStyle: t(16, w: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      border: _field(const Color(0xFFE2DDD5), 1),
      enabledBorder: _field(const Color(0xFFE2DDD5), 1),
      focusedBorder: _field(accent, 1.6),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    dividerTheme: const DividerThemeData(),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: Color(0x553B6E8F),
      selectionHandleColor: accent,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? accent : chipLine),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      contentTextStyle: t(15, w: FontWeight.w700, c: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      titleTextStyle: t(20, w: FontWeight.w800),
      contentTextStyle: t(15.5, c: body, height: 1.45),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: card,
      showDragHandle: false,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    ),
  );
}

/// Wraps a journal page in the journal theme.
class JournalTheme extends StatelessWidget {
  const JournalTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
    data: J.theme(Theme.of(context)),
    child: DefaultTextStyle.merge(
      style: const TextStyle(fontFamily: J.font),
      child: child,
    ),
  );
}

/// A 44 px round icon button, as in the mockups' top bars.
class JIconButton extends StatelessWidget {
  const JIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color = J.ink,
    this.bg,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color color;
  final Color? bg;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: bg ?? Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, size: 23, color: color, semanticLabel: tooltip),
        ),
      ),
    ),
  );
}

/// A big filled button (the mockups' 52 px, 16 px radius).
class JButton extends StatelessWidget {
  const JButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.secondary = false,
    this.danger = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool secondary;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final bg = secondary ? J.tool : (danger ? J.danger : J.accent);
    final fg = secondary ? J.accentDark : Colors.white;
    return SizedBox(
      height: 52,
      width: double.infinity,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          disabledBackgroundColor: J.key,
          disabledForegroundColor: J.faint,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          textStyle: J.t(16, w: FontWeight.w800),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
            Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
    );
  }
}

/// "THIS WEEK", "NOVEMBER", "PHOTOS · 2 OF 5".
class JLabel extends StatelessWidget {
  const JLabel(this.text, {super.key, this.size = 13});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: J.t(size, w: FontWeight.w800, c: J.muted, spacing: .8),
  );
}

/// The pill on a shared entry.
class SharedPill extends StatelessWidget {
  const SharedPill({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(color: J.accentTint, borderRadius: BorderRadius.circular(99)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.share_outlined, size: 13, color: J.accentDark),
        const SizedBox(width: 5),
        Text(
          'Shared with therapist',
          style: J.t(12, w: FontWeight.w700, c: J.accentDark),
        ),
      ],
    ),
  );
}

/// A square photo: the thumbnail when there is one, else a soft tile.
class PhotoTile extends StatelessWidget {
  const PhotoTile({super.key, this.bytes, this.size = 54, this.radius = 10, this.index = 0, this.semanticLabel});

  final Uint8List? bytes;
  final double size;
  final double radius;
  final int index;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel ?? 'Photo',
    image: true,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: bytes != null
            // The soft tile first, the picture fading in over it once decoded.
            ? ColoredBox(
                color: J.photoTints[index % J.photoTints.length],
                child: Image.memory(
                  bytes!,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  cacheWidth: (size * 3).round(),
                  frameBuilder: (context, child, frame, sync) => sync
                      ? child
                      : AnimatedOpacity(
                          opacity: frame == null ? 0 : 1,
                          duration: J.motion(context, 180),
                          curve: Curves.easeOut,
                          child: child,
                        ),
                ),
              )
            : ColoredBox(
                color: J.photoTints[index % J.photoTints.length],
                child: Icon(Icons.image_outlined, size: 18, color: J.ink.withValues(alpha: .45)),
              ),
      ),
    ),
  );
}

/// The grey handle at the top of a bottom sheet.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 40,
      height: 5,
      margin: const EdgeInsets.only(top: 10, bottom: 16),
      decoration: BoxDecoration(color: J.dot, borderRadius: BorderRadius.circular(3)),
    ),
  );
}

void showJournalMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// A yes/no question in the journal's style.
Future<bool> confirmJournal(
  BuildContext context, {
  required String title,
  required String body,
  required String yes,
  String no = 'Cancel',
  bool danger = false,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => JournalTheme(
      child: AlertDialog(
        title: Text(title),
        content: Text(body),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            style: TextButton.styleFrom(
              foregroundColor: J.ink,
              textStyle: J.t(15.5, w: FontWeight.w700),
            ),
            child: Text(no),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: danger ? J.danger : J.accent,
              textStyle: J.t(15.5, w: FontWeight.w800),
            ),
            child: Text(yes),
          ),
        ],
      ),
    ),
  );
  return r ?? false;
}
