import 'package:flutter/material.dart';

import 'icons.dart';

/// The look of the booking prototype (files/booking/), which is also the
/// journal's: warm paper, white cards, Nunito, and the logo's lavender for actions
/// (the same accent as the therapist portal, files/logo/).
abstract final class AppColors {
  static const primary = Color(0xFF6B5CA5); // the logo's lavender
  static const deep = Color(0xFF54478A); // links, quiet buttons, the selected tab
  static const tint = Color(0xFFECE9F6);
  static const iconBg = Color(0xFFF1EFF8);
  static const background = Color(0xFFF7F4EF);
  static const card = Color(0xFFFFFFFF);
  static const ink = Color(0xFF1F2A33);
  static const text = Color(0xFF56636D); // running text
  static const muted = Color(0xFF5E6B75);
  static const line = Color(0xFFE2DDD5);
  static const cardLine = Color(0xFFECE6DD);
  static const rowLine = Color(0xFFF2EEE8);
  static const okBg = Color(0xFFE1F0E6);
  static const okFg = Color(0xFF2B6745);
  static const waitBg = Color(0xFFFBEFDC);
  static const waitFg = Color(0xFF7F5212);
  static const mutedBg = Color(0xFFEEF0F2);
  static const mutedFg = Color(0xFF5E6B75);
  static const dangerBg = Color(0xFFFBE4E7);
  static const dangerFg = Color(0xFF9E3044);
  static const count = Color(0xFFF2A65A); // "waits for you" numbers; the logo's peach
  static const onCount = Color(0xFF3A2405);
  static const callBg = Color(0xFF26243A); // as the portal's video stage
}

ThemeData buildTheme() {
  const font = 'Nunito';
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.primary,
    primary: AppColors.primary,
    surface: AppColors.background,
    onSurface: AppColors.ink,
  );
  const radius = BorderRadius.all(Radius.circular(18));
  final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  const buttonText = TextStyle(fontFamily: font, fontSize: 16, fontWeight: FontWeight.w800);
  OutlineInputBorder field(Color c) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: 1.5));
  return ThemeData(
    fontFamily: font,
    textTheme: const TextTheme(
      bodyLarge: TextStyle(letterSpacing: 0),
      bodyMedium: TextStyle(letterSpacing: 0),
      labelLarge: TextStyle(letterSpacing: 0),
    ),
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    dividerTheme: const DividerThemeData(color: AppColors.rowLine, thickness: 1),
    actionIconTheme: ActionIconThemeData(backButtonIconBuilder: (_) => const AppIcon(Ic.back)),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: font, fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink),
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
        textStyle: buttonText,
        disabledBackgroundColor: const Color(0xFFD3CFE2),
        disabledForegroundColor: Colors.white,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: buttonShape,
        backgroundColor: AppColors.card,
        side: const BorderSide(color: Color(0xFFDAD5EC), width: 1.5),
        foregroundColor: AppColors.deep,
        textStyle: buttonText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AppColors.deep, textStyle: buttonText, shape: buttonShape),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.card,
      hintStyle: const TextStyle(color: Color(0xFF6D7A84)),
      border: field(AppColors.line),
      enabledBorder: field(AppColors.line),
      focusedBorder: field(AppColors.primary),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      contentTextStyle:
          const TextStyle(fontFamily: font, fontSize: 14.5, height: 1.35, fontWeight: FontWeight.w700, color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      titleTextStyle: const TextStyle(fontFamily: font, fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.ink),
      contentTextStyle: const TextStyle(fontFamily: font, fontSize: 15.5, height: 1.45, color: AppColors.text),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
  );
}
