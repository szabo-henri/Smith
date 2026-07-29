import 'package:flutter/material.dart';

/// Nemo's app-wide theme: dark "atelier premium" — warm anthracite, no
/// glow/neon/glassmorphism, a single muted amber/copper accent used
/// sparingly (see [accent]'s doc). Deliberately its own curated class
/// (not just `ColorScheme.dark()` off a seed color) so every screen pulls
/// from the same small palette instead of Material3's auto-generated tonal
/// colors, which tend to drift toward generic-AI blue/purple the moment a
/// widget reaches for `tertiaryContainer` or similar.
///
/// This is the *only* theme the app ships with for this iteration — no
/// light mode. `MaterialApp.theme` is set directly to [themeData]; there's
/// no `darkTheme`/`themeMode` split to maintain.
class AppTheme {
  AppTheme._();

  static const Color background = Color(0xFF16151A);
  static const Color surface = Color(0xFF211F26);
  static const Color surfaceRaised = Color(0xFF2A2830);

  static const Color border = Color(0xFF2A2830);
  static const Color borderStrong = Color(0xFF33303A);

  static const Color textPrimary = Color(0xFFF0EDE6);
  static const Color textSecondary = Color(0xFF8A8790);
  static const Color textMuted = Color(0xFF6E6B73);

  /// The single accent — muted amber/copper. Used sparingly and only for
  /// genuinely active/actionable elements: the send button, and the
  /// active-model "voyant" dot in [ModelSelector]. Never a fill color for
  /// large surfaces, never decorative.
  static const Color accent = Color(0xFFC89B6C);
  static const Color onAccent = Color(0xFF16151A);

  static const Color alert = Color(0xFFC4534A);
  static const Color onAlert = Color(0xFFFCEBE9);

  static const TextTheme textTheme = TextTheme(
    titleLarge: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w600),
    titleMedium: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
    titleSmall: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
    bodyLarge: TextStyle(color: textPrimary, fontSize: 15, height: 1.4),
    bodyMedium: TextStyle(color: textPrimary, fontSize: 14, height: 1.4),
    bodySmall: TextStyle(color: textSecondary, fontSize: 12.5),
    labelSmall: TextStyle(color: textMuted, fontSize: 11, letterSpacing: 0.3),
  );

  static ThemeData themeData() {
    const colorScheme = ColorScheme.dark(
      surface: surface,
      onSurface: textPrimary,
      onSurfaceVariant: textSecondary,
      primary: accent,
      onPrimary: onAccent,
      outline: border,
      outlineVariant: borderStrong,
      error: alert,
      onError: onAlert,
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
        centerTitle: false,
        titleTextStyle: textTheme.titleMedium,
      ),
      iconTheme: const IconThemeData(color: textSecondary),
      drawerTheme: const DrawerThemeData(backgroundColor: surface, elevation: 0),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        hintStyle: TextStyle(color: textMuted, fontSize: 14),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: accent.withValues(alpha: 0.28),
        selectionHandleColor: accent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: onAccent),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: textSecondary),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: accent, linearTrackColor: border),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: surfaceRaised, borderRadius: BorderRadius.circular(4)),
        textStyle: textTheme.bodySmall,
      ),
    );
  }
}
