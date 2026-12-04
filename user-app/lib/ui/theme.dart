import 'package:flutter/material.dart';

/// Calm colours from the mockups (files/index.html): warm paper background,
/// white cards, one blue for actions (section 9: "calm colours and plain language").
abstract final class AppColors {
  static const primary = Color(0xFF3B6E8F);
  static const background = Color(0xFFF4F1EC);
  static const card = Color(0xFFFFFFFF);
  static const ink = Color(0xFF1F2A33);
  static const muted = Color(0xFF5E6B75);
  static const line = Color(0xFFE2DDD5);
  static const cardLine = Color(0xFFECE7DF);
  static const okBg = Color(0xFFE1F0E6);
  static const okFg = Color(0xFF2F6E4B);
  static const waitBg = Color(0xFFFBEFDC);
  static const waitFg = Color(0xFF8A5A1A);
  static const mutedBg = Color(0xFFEEF0F2);
  static const mutedFg = Color(0xFF6A7680);
  static const newBg = Color(0xFFFDE9D6);
  static const newFg = Color(0xFF9A4F12);
  static const dangerBg = Color(0xFFFBE4E7);
  static const dangerFg = Color(0xFFA23347);
  static const callBg = Color(0xFF1A2329);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.primary,
    primary: AppColors.primary,
    surface: AppColors.background,
    onSurface: AppColors.ink,
  );
  const radius = BorderRadius.all(Radius.circular(18));
  final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(26));
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
    ),
    cardTheme: const CardThemeData(
      color: AppColors.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: AppColors.cardLine)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: buttonShape,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: buttonShape,
        side: const BorderSide(color: AppColors.line),
        foregroundColor: AppColors.ink,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.card,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line)),
      enabledBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line)),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.primary, width: 1.6),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.card,
      selectedColor: AppColors.primary,
      side: const BorderSide(color: AppColors.line),
      labelStyle: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600),
      secondaryLabelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      showCheckmark: false,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
