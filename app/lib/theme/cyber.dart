import 'package:flutter/material.dart';

/// Cyberpunk design tokens: near-black surfaces, neon accents, monospace
/// terminal type, chamfered corners and soft neon glows.
///
/// Contrast (WCAG AA) against [black]: every accent below is >= 4.5:1, so all
/// of them work as text on dark surfaces. On filled accent surfaces the text
/// is [black] (>= 5:1 on each accent). Pure #FF0000 is only ~4.9:1, so red
/// text uses the lighter [red].
abstract final class Cyber {
  // Palette from the brief.
  static const green = Color(0xFF00FF00);
  static const magenta = Color(0xFFFF00FF);
  static const cyan = Color(0xFF00FFFF);
  static const black = Color(0xFF0D0D0D);
  static const yellow = Color(0xFFFFD700);
  static const red = Color(0xFFFF4D4D); // brief: #FF0000, lightened for text

  // Surfaces and text.
  static const panel = Color(0xFF111411); // card fill under the accent tint
  static const field = Color(0xFF0F170F); // input fill
  static const text = Color(0xFFD1D5DB); // body text, ~13:1 on black
  static const textBright = Color(0xFFF3F4F6);
  static const textMuted = Color(0xFF9CA3AF); // ~7:1 on black
  static const dim = Color(0xFF4B5563); // disabled outlines only, not text

  static const String font = 'JetBrainsMono';

  /// Cut top-left and bottom-right corners, the signature HUD shape.
  static BeveledRectangleBorder chamfer(double cut, {BorderSide? side}) {
    return BeveledRectangleBorder(
      borderRadius: BorderRadius.only(
        topLeft: Radius.circular(cut),
        bottomRight: Radius.circular(cut),
      ),
      side: side ?? BorderSide.none,
    );
  }

  /// Neon text glow (CSS text-shadow: 0 0 40px).
  static List<Shadow> glow(Color color, {double blur = 24, double alpha = 0.55}) =>
      [Shadow(color: color.withValues(alpha: alpha), blurRadius: blur)];

  static ThemeData theme() {
    const scheme = ColorScheme.dark(
      primary: green,
      onPrimary: black,
      secondary: magenta,
      onSecondary: black,
      tertiary: cyan,
      onTertiary: black,
      surface: black,
      onSurface: text,
      onSurfaceVariant: textMuted,
      error: red,
      onError: black,
      outline: Color(0x7300FF00),
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: font,
    );
    final t = base.textTheme.apply(bodyColor: text, displayColor: textBright);

    OutlineInputBorder outline(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.zero,
          borderSide: BorderSide(color: color, width: width),
        );

    // Focus must stay visible: a cyan ring, as in the brief's :focus-visible.
    final iconButtonSide = WidgetStateProperty.resolveWith<BorderSide?>(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: cyan, width: 2)
          : null,
    );
    final focusTint = WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.focused) ? cyan : green);

    return base.copyWith(
      scaffoldBackgroundColor: black,
      focusColor: cyan.withValues(alpha: 0.18),
      hoverColor: green.withValues(alpha: 0.08),
      textTheme: t.copyWith(
        displaySmall: t.displaySmall?.copyWith(
            fontWeight: FontWeight.w800, height: 1.0, letterSpacing: -0.5),
        headlineMedium: t.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
        headlineSmall: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        titleLarge: t.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        labelLarge: t.labelLarge
            ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 1.2),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: const Color(0xFF080A08),
        foregroundColor: green,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: t.titleMedium?.copyWith(
          color: green,
          fontWeight: FontWeight.w800,
          letterSpacing: 2,
          shadows: glow(green, blur: 16),
        ),
        shape: Border(
          bottom: BorderSide(color: green.withValues(alpha: 0.5), width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: field,
        border: outline(green.withValues(alpha: 0.45)),
        enabledBorder: outline(green.withValues(alpha: 0.45)),
        focusedBorder: outline(cyan, 2),
        errorBorder: outline(red),
        focusedErrorBorder: outline(red, 2),
        labelStyle: const TextStyle(color: textMuted),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) =>
            TextStyle(
              color: states.contains(WidgetState.focused) ? cyan : green,
              fontWeight: FontWeight.w700,
            )),
        hintStyle: const TextStyle(color: Color(0xFF8B93A1)), // ~6:1 on field
        helperStyle: const TextStyle(color: textMuted),
        counterStyle: const TextStyle(color: textMuted),
        errorStyle: const TextStyle(color: red, fontWeight: FontWeight.w700),
        prefixIconColor: focusTint,
        suffixIconColor: focusTint,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: const WidgetStatePropertyAll(green),
          side: iconButtonSide,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xFF0F1A0F),
        contentTextStyle: const TextStyle(color: textBright, fontFamily: font),
        behavior: SnackBarBehavior.floating,
        shape: chamfer(8, side: const BorderSide(color: green)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xFF0F1A0F),
          border: Border.all(color: green.withValues(alpha: 0.6)),
        ),
        textStyle: const TextStyle(color: textBright, fontFamily: font),
      ),
      dividerTheme: DividerThemeData(
        color: green.withValues(alpha: 0.18),
        thickness: 1,
        space: 1,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: green),
      iconTheme: const IconThemeData(color: green),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: green,
        selectionColor: green.withValues(alpha: 0.3),
        selectionHandleColor: green,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(green.withValues(alpha: 0.35)),
      ),
    );
  }
}
