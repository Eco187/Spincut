import 'package:flutter/material.dart';

/// The SpinCut palette: a deep navy stage lit by periwinkle, lime, coral and
/// gold.
///
/// This is a party, not a terminal. The navy base keeps the footage and the
/// controls calm, while the accent colours carry the celebration: periwinkle
/// for navigation and information, lime for the one action that matters,
/// coral and gold for the confetti that makes a screen feel alive. None of the
/// accents are asked to carry body text, so they can stay bright.
abstract final class SpinColors {
  /// Deep navy base. Every panel is a lighter step of the same hue so the
  /// bright accents read as light instead of stickers.
  static const Color ink = Color(0xFF101426);

  /// Card and sheet surfaces.
  static const Color surface = Color(0xFF191F34);
  static const Color surfaceAlt = Color(0xFF222941);
  static const Color surfaceHigh = Color(0xFF2B3452);

  /// The brand action colour: a bright, fizzy lime.
  static const Color lime = Color(0xFFD9F477);

  /// Periwinkle: the calm secondary that ties the navy to the celebration.
  static const Color mint = Color(0xFF7588FF);
  static const Color emerald = Color(0xFF9BA8FF);
  static const Color glow = Color(0xFF8B7CFF);

  /// Warm accents, used for highlights and confetti.
  static const Color spark = Color(0xFFFFD16A);
  static const Color coral = Color(0xFFFF8BA7);
  static const Color gold = spark;
  static const Color periwinkle = mint;

  static const Color text = Color(0xFFF6F7FB);
  static const Color textDim = Color(0xFFB8C0D9);
  static const Color textFaint = Color(0xFF8B95B0);
  static const Color outline = Color(0xFF303953);
  static const Color danger = Color(0xFFFF8BA7);

  /// The celebration gradient used on primary actions and the hero title:
  /// lime into gold into coral, the colours of a lit-up dance floor.
  static const LinearGradient celebration = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [lime, spark, coral],
  );

  /// The cooler companion used behind the home hero and feature cards.
  static const LinearGradient dusk = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF333E75), Color(0xFF252C50), Color(0xFF1C2440)],
  );

  static const LinearGradient card = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [surfaceAlt, surface],
  );
}

/// Builds the one theme the app uses, so a new screen cannot drift off-palette.
ThemeData buildSpinTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: SpinColors.mint,
        brightness: Brightness.dark,
      ).copyWith(
        primary: SpinColors.lime,
        onPrimary: SpinColors.ink,
        secondary: SpinColors.mint,
        onSecondary: SpinColors.ink,
        tertiary: SpinColors.coral,
        surface: SpinColors.surface,
        onSurface: SpinColors.text,
        error: SpinColors.danger,
        outline: SpinColors.outline,
      );

  const roundedField = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(16)),
    borderSide: BorderSide(color: SpinColors.outline),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: SpinColors.ink,
    canvasColor: SpinColors.ink,
    dividerColor: SpinColors.outline,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      foregroundColor: SpinColors.text,
    ),
    textTheme: const TextTheme(
      bodyMedium: TextStyle(color: SpinColors.text),
      bodySmall: TextStyle(color: SpinColors.textDim),
    ),
    iconTheme: const IconThemeData(color: SpinColors.textDim),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: SpinColors.lime,
        foregroundColor: SpinColors.ink,
        disabledBackgroundColor: SpinColors.surfaceHigh,
        disabledForegroundColor: SpinColors.textFaint,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(
          fontWeight: FontWeight.w900,
          letterSpacing: 1,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: SpinColors.lime,
        side: const BorderSide(color: SpinColors.outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(
          fontWeight: FontWeight.w900,
          letterSpacing: 1,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: SpinColors.emerald,
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: SpinColors.surfaceAlt,
      labelStyle: const TextStyle(color: SpinColors.textDim),
      hintStyle: const TextStyle(color: SpinColors.textFaint),
      prefixIconColor: SpinColors.textDim,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: roundedField,
      enabledBorder: roundedField,
      focusedBorder: roundedField.copyWith(
        borderSide: const BorderSide(color: SpinColors.mint, width: 1.6),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: SpinColors.lime,
      inactiveTrackColor: SpinColors.surfaceHigh,
      thumbColor: SpinColors.lime,
      overlayColor: SpinColors.lime.withValues(alpha: 0.16),
      trackHeight: 3,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: SpinColors.surfaceHigh,
      contentTextStyle: const TextStyle(color: SpinColors.text),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: SpinColors.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: false,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: SpinColors.lime,
      linearTrackColor: SpinColors.surfaceHigh,
    ),
  );
}
