import 'package:flutter/material.dart';

class AppTheme {
  static const Color primary = Color(0xFF9333EA);
  static const Color primaryDark = Color(0xFF6B21A8);
  static const Color accent = Color(0xFFA855F7);
  static const Color bg = Color(0xFF000000);
  static const Color card = Color(0xFF1A1025);
  static const Color textDark = Color(0xFFF2F2F7);
  static const Color textMuted = Color(0xFF98989D);
  static const Color savings = Color(0xFF34C759);
  static const Color warning = Color(0xFFFF9500);
  static const Color locked = Color(0xFF3A3A3C);

  static ThemeData get dark => ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: primary, brightness: Brightness.dark),
        scaffoldBackgroundColor: bg,
        appBarTheme: const AppBarTheme(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: true,
        ),
        cardTheme: CardThemeData(
          color: card,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: primary,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          ),
        ),
      );
}
