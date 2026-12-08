import 'package:flutter/material.dart';

abstract final class AppColors {
  static const background = Color(0xFFF2F4F3);
  static const ink = Color(0xFF1E2A24);
  static const primary = Color(0xFF1E8A4F);
  static const muted = Color(0xFF6B7570);
  static const card = Color(0xFFFBFCFB);
  static const historyBackground = Color(0xFFF3F4F3);
  static const historyDateBackground = Color(0xFFE5F3EA);
  static const settingsBackground = historyBackground;
  static const settingsIconBackground = historyDateBackground;
  static const destructive = Color(0xFFED4D56);
}

abstract final class AppTheme {
  static ThemeData get light => ThemeData(
    useMaterial3: true,
    fontFamily: 'Prompt',
    fontFamilyFallback: const ['Helvetica Neue', 'Arial', 'sans-serif'],
    colorScheme: ColorScheme.fromSeed(seedColor: AppColors.primary),
    scaffoldBackgroundColor: AppColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.ink,
      centerTitle: false,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
    ),
  );
}
