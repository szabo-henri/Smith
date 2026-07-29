import 'package:flutter/material.dart';

/// Dark, restrained theme for the memory panel — deliberately its own
/// identity, separate from the rest of the app's light theme (see
/// `main.dart`). Styled like a control console (terminal / observability
/// dashboard), not a generic-AI panel: anthracite backgrounds (never pure
/// black), a single accent color used only for the primary action and
/// active states, and a distinct muted alert color for the destructive
/// reset action so the two can never be visually confused. Hierarchy comes
/// from type weight/size, not from color — see [textTheme].
class MemoryTheme {
  MemoryTheme._();

  static const Color background = Color(0xFF16181D);
  static const Color surface = Color(0xFF1D2027);
  static const Color surfaceRaised = Color(0xFF23262E);
  static const Color border = Color(0xFF2A2E38);

  static const Color textPrimary = Color(0xFFE8E9ED);
  static const Color textSecondary = Color(0xFF9298A6);
  static const Color textMuted = Color(0xFF5B6070);

  /// The single accent in this panel. Used only for the primary "Lancer
  /// l'extraction" action and genuinely active states (e.g. the progress
  /// bar) — never decoratively, never as a glow or gradient.
  static const Color accent = Color(0xFFD9A441);
  static const Color onAccent = Color(0xFF1A1406);

  /// Sober, muted alert color for the destructive reset action. Distinct
  /// enough from [accent] (warm red vs. warm gold, but neither neon) that
  /// the two primary buttons in this panel are never mistaken for each other.
  static const Color alert = Color(0xFFC4534A);
  static const Color onAlert = Color(0xFFFCEBE9);

  static const TextTheme textTheme = TextTheme(
    titleMedium: TextStyle(
      color: textPrimary,
      fontSize: 16,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
    ),
    titleSmall: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
    bodyMedium: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w400),
    bodySmall: TextStyle(color: textSecondary, fontSize: 12.5, fontWeight: FontWeight.w400),
    labelSmall: TextStyle(
      color: textMuted,
      fontSize: 11,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.3,
    ),
  );

  static ThemeData themeData() {
    const colorScheme = ColorScheme.dark(
      surface: surface,
      onSurface: textPrimary,
      onSurfaceVariant: textSecondary,
      primary: accent,
      onPrimary: onAccent,
      error: alert,
      onError: onAlert,
      outline: border,
      outlineVariant: border,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      canvasColor: background,
      textTheme: textTheme,
      dividerTheme: const DividerThemeData(color: border, space: 1, thickness: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: textPrimary,
        elevation: 0,
        titleTextStyle: textTheme.titleMedium,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          disabledBackgroundColor: surfaceRaised,
          disabledForegroundColor: textMuted,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: alert,
          side: const BorderSide(color: alert),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: textSecondary),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: accent,
        linearTrackColor: border,
      ),
    );
  }
}
