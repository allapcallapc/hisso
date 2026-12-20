import 'package:flutter/material.dart';

/// Shared color tokens, kept in one place so screens stay in sync.
///
/// The palette is the logo's: near-black, deep green, teal and lavender.
/// Keep [ink] in step with pubspec.yaml's flutter_launcher_icons colors,
/// web/manifest.json and android/app/src/main/res/values/hisso_colors.xml.
class AppColors {
  const AppColors._();

  /// Near-black: the logo's background and the app's page background.
  static const ink = Color(0xFF0B0909);

  /// Deep green: raised surfaces (cards, fields, tonal buttons).
  static const pine = Color(0xFF2E4540);

  /// Teal: secondary accents and outlines.
  static const teal = Color(0xFF408175);

  /// Lavender: the primary accent (filled buttons, the Garmin number).
  static const lavender = Color(0xFFB5B9F0);

  /// Mint: a set logged "up" (next time heavier).
  static const up = Color(0xFF7FD8BE);

  /// Coral: a set logged "down" (next time lighter).
  static const down = Color(0xFFF4A68A);

  static ThemeData get theme {
    Color mix(double t) => Color.lerp(ink, pine, t)!;
    final scheme = ColorScheme.fromSeed(seedColor: teal, brightness: Brightness.dark).copyWith(
      primary: lavender,
      onPrimary: ink,
      primaryContainer: pine,
      onPrimaryContainer: lavender,
      secondary: teal,
      onSecondary: Colors.white,
      secondaryContainer: pine,
      onSecondaryContainer: lavender,
      tertiary: lavender,
      onTertiary: ink,
      surface: ink,
      onSurface: const Color(0xFFECEDF5),
      onSurfaceVariant: const Color(0xFFB9C4C1),
      surfaceContainerLowest: ink,
      surfaceContainerLow: mix(0.25),
      surfaceContainer: mix(0.35),
      surfaceContainerHigh: mix(0.5),
      surfaceContainerHighest: mix(0.65),
      outline: teal,
      outlineVariant: pine,
      inversePrimary: teal,
    );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: ink,
      appBarTheme: const AppBarTheme(backgroundColor: ink, surfaceTintColor: Colors.transparent),
    );
  }
}
