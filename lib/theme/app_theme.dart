import 'package:flutter/material.dart';

class AppTheme {
  AppTheme._();

  // Core Green & OLED Black Palette
  static const Color background = Color(0xFF050807);
  static const Color surface = Color(0xFF0D1511);
  static const Color surfaceElevated = Color(0xFF14221B);
  static const Color accent = Color(0xFF1DB954);
  static const Color accentBright = Color(0xFF00E676);
  static const Color accentSecondary = Color(0xFF00E676);
  static const Color textPrimary = Color(0xFFF3F7F4);
  static const Color textSecondary = Color(0xFF94A89B);

  static const LinearGradient backgroundGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xFF0B1F14),
      Color(0xFF050807),
      Color(0xFF030504),
    ],
    stops: [0.0, 0.42, 1.0],
  );

  static const LinearGradient emeraldGlowGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xFF1DB954),
      Color(0xFF0B5D2E),
    ],
  );

  static ThemeData dark() {
    const colorScheme = ColorScheme.dark(
      primary: accent,
      secondary: accentBright,
      surface: surface,
      onPrimary: textPrimary,
      onSurface: textPrimary,
      surfaceContainerHighest: surfaceElevated,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: 'Poppins',
      fontFamilyFallback: const <String>['Noto Sans', 'Roboto', 'sans-serif'],
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'Poppins',
          fontFamilyFallback: <String>['Noto Sans', 'Roboto', 'sans-serif'],
          color: textPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        color: surface.withValues(alpha: 0.78),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: accent.withValues(alpha: 0.14),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: textPrimary,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.selected)
              ? accentBright
              : textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.selected)
              ? accent.withValues(alpha: 0.45)
              : surfaceElevated;
        }),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accentBright,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
        thumbColor: accentBright,
        overlayColor: accent.withValues(alpha: 0.2),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: const Color(0xCC070C09),
        elevation: 0,
        indicatorColor: accent.withValues(alpha: 0.22),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? accentBright : textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? accentBright : textSecondary,
          );
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceElevated,
        contentTextStyle: const TextStyle(color: textPrimary),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: accent.withValues(alpha: 0.25)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: accent.withValues(alpha: 0.12),
        thickness: 1,
      ),
    );
  }
}
