import 'package:flutter/material.dart';

/// Nemo's app-wide theme: "terminal engineering" — modern, clean, closer to
/// a well-configured tmux/neovim setup or a tool like Linear/Vercel's CLI
/// than to a retro green-phosphor terminal or a broken/brutalist look.
/// Square corners everywhere (zero border radius, no exceptions), thin
/// visible borders instead of shadows/glassmorphism for structure, and
/// [monoFontFamily] as the default typeface throughout — this is meant to
/// *feel* like a command line while staying fully mouse-driven and
/// comfortable for daily use, not a cosplay of one.
///
/// Deliberately its own curated class (not `ColorScheme.dark()` off a seed
/// color) so every screen pulls from the same small palette instead of
/// Material3's auto-generated tonal colors.
///
/// This is the *only* theme the app ships with — no light mode.
class AppTheme {
  AppTheme._();

  /// App background — the darkest layer.
  static const Color background = Color(0xFF131217);

  /// Standard surface: response blocks, cards, the sidebar. One step up
  /// from [background] — e.g. an assistant reply block renders in
  /// [surface] against the [background] behind it.
  static const Color surface = Color(0xFF16151A);

  /// A further step up: containers that should read as slightly more
  /// prominent than a plain surface — the input bar, the consent card.
  static const Color surfaceRaised = Color(0xFF1B1A20);

  static const Color border = Color(0xFF2A2830);
  static const Color borderStrong = Color(0xFF33303A);

  static const Color textPrimary = Color(0xFFF0EDE6);
  static const Color textSecondary = Color(0xFF8A8790);
  static const Color textMuted = Color(0xFF6E6B73);

  /// The single accent — muted amber/copper. Used sparingly and only for
  /// genuinely active/actionable elements: the send button, the
  /// active-model indicator, a pending-confirmation status. Never a fill
  /// color for large surfaces, never decorative.
  static const Color accent = Color(0xFFC89B6C);
  static const Color onAccent = Color(0xFF131217);

  static const Color alert = Color(0xFFC4534A);
  static const Color onAlert = Color(0xFFFCEBE9);

  /// A muted green, used where a status genuinely needs to read
  /// independently of the accent's "primary action" meaning: the Ollama
  /// "connected" dot, and the header mascot's "responding" state (see
  /// widgets/nemo_orb.dart) — never used decoratively beyond real status.
  static const Color statusOk = Color(0xFF7FB88F);

  static const String monoFontFamily = 'JetBrains Mono';

  /// Zero radius, everywhere, no exceptions — see the class doc.
  static const BorderRadius radius = BorderRadius.zero;

  static const TextTheme textTheme = TextTheme(
    titleLarge: TextStyle(
      color: textPrimary,
      fontSize: 20,
      fontWeight: FontWeight.w600,
      fontFamily: monoFontFamily,
    ),
    titleMedium: TextStyle(
      color: textPrimary,
      fontSize: 16,
      fontWeight: FontWeight.w600,
      fontFamily: monoFontFamily,
    ),
    titleSmall: TextStyle(
      color: textPrimary,
      fontSize: 13,
      fontWeight: FontWeight.w600,
      fontFamily: monoFontFamily,
    ),
    bodyLarge: TextStyle(
        color: textPrimary,
        fontSize: 15,
        height: 1.5,
        fontFamily: monoFontFamily),
    bodyMedium: TextStyle(
        color: textPrimary,
        fontSize: 14,
        height: 1.5,
        fontFamily: monoFontFamily),
    bodySmall: TextStyle(
        color: textSecondary, fontSize: 12.5, fontFamily: monoFontFamily),
    labelSmall: TextStyle(
      color: textMuted,
      fontSize: 11,
      letterSpacing: 0.3,
      fontFamily: monoFontFamily,
    ),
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
      fontFamily: monoFontFamily,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      canvasColor: background,
      textTheme: textTheme,
      dividerTheme:
          const DividerThemeData(color: border, space: 1, thickness: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: textPrimary,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleMedium,
      ),
      iconTheme: const IconThemeData(color: textSecondary),
      drawerTheme: const DrawerThemeData(
        backgroundColor: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
            borderRadius: radius, side: const BorderSide(color: border)),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        hintStyle: TextStyle(
            color: textMuted, fontSize: 14, fontFamily: monoFontFamily),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: accent.withValues(alpha: 0.28),
        selectionHandleColor: accent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          shape: RoundedRectangleBorder(borderRadius: radius),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            shape: RoundedRectangleBorder(borderRadius: radius)),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: textSecondary,
          shape: RoundedRectangleBorder(borderRadius: radius),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: accent, linearTrackColor: border),
      tooltipTheme: TooltipThemeData(
        decoration: const BoxDecoration(color: surfaceRaised),
        textStyle: textTheme.bodySmall,
      ),
    );
  }
}
