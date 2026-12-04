import 'package:flutter/material.dart';

/// The SpinCut palette: celebration green, not "dark app with a green button".
///
/// Every surface carries a green cast (a true grey next to this lime reads
/// dirty), and the brand lime is reserved for the one action that matters on
/// each screen. Warm spark is used only as confetti — never as a UI colour.
abstract final class SpinColors {
  /// Near-black with a green undertone. Pure black would make the mint glow
  /// look like a sticker instead of light.
  static const Color ink = Color(0xFF06120C);

  /// Card and sheet surfaces.
  static const Color surface = Color(0xFF0D1F16);
  static const Color surfaceAlt = Color(0xFF123024);
  static const Color surfaceHigh = Color(0xFF183D2C);

  /// The brand action colour.
  static const Color lime = Color(0xFFB8F36B);

  /// Secondary celebration green for gradients and highlights.
  static const Color mint = Color(0xFF4EE39B);
  static const Color emerald = Color(0xFF12A56B);
  static const Color glow = Color(0xFF2BE08A);

  /// Confetti only.
  static const Color spark = Color(0xFFFFD97A);

  static const Color text = Color(0xFFEAF7EE);
  static const Color textDim = Color(0xB3EAF7EE);
  static const Color textFaint = Color(0x66EAF7EE);
  static const Color outline = Color(0x33EAF7EE);
  static const Color danger = Color(0xFFFF7A8A);

  /// The celebration gradient used on primary actions and the hero title.
  static const LinearGradient celebration = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [lime, mint, emerald],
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
        tertiary: SpinColors.emerald,
        surface: SpinColors.surface,
        onSurface: SpinColors.text,
        error: SpinColors.danger,
        outline: SpinColors.outline,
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
