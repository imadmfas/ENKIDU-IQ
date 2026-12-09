import 'package:material_ui/material_ui.dart';

/// Enkidu design tokens. Teal = care, lapis = Mesopotamian trust, gold = the care point.
class EnkColors {
  static const teal = Color(0xFF0B7A72);
  static const tealBright = Color(0xFF0E8C82);
  static const lapis = Color(0xFF1E3A8A);
  static const gold = Color(0xFFC08A1E);
  static const ivory = Color(0xFFF7F4EC);
  static const ink = Color(0xFF0F2A3D);
  static const night = Color(0xFF0B1B2B);
  static const danger = Color(0xFFB42318);
  static const warning = Color(0xFFB54708);
  static const success = Color(0xFF067647);
}

const _font = 'IBMPlexSansArabic';

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: EnkColors.teal,
    brightness: b,
    primary: dark ? const Color(0xFF4FD1C5) : EnkColors.teal,
    secondary: dark ? const Color(0xFF93B4FF) : EnkColors.lapis,
    tertiary: EnkColors.gold,
    error: dark ? const Color(0xFFFF8A80) : EnkColors.danger,
    surface: dark ? EnkColors.night : Colors.white,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: _font, brightness: b);
  return base.copyWith(
    scaffoldBackgroundColor: dark ? const Color(0xFF07131F) : EnkColors.ivory,
    textTheme: base.textTheme.apply(bodyColor: dark ? const Color(0xFFE6EDF3) : EnkColors.ink, displayColor: dark ? Colors.white : EnkColors.ink),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? EnkColors.night : EnkColors.ivory,
      foregroundColor: dark ? Colors.white : EnkColors.ink,
      elevation: 0,
      scrolledUnderElevation: 1,
      centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: _font, fontSize: 20, fontWeight: FontWeight.w700, color: dark ? Colors.white : EnkColors.ink),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: dark ? const Color(0xFF102436) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: dark ? const Color(0xFF1C3448) : const Color(0xFFE7E2D6))),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF0F2233) : Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: dark ? const Color(0xFF24405A) : const Color(0xFFD9D3C4))),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)), textStyle: const TextStyle(fontFamily: _font, fontSize: 16, fontWeight: FontWeight.w600)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)), textStyle: const TextStyle(fontFamily: _font, fontSize: 15, fontWeight: FontWeight.w600)),
    ),
    chipTheme: base.chipTheme.copyWith(labelStyle: const TextStyle(fontFamily: _font)),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? EnkColors.night : Colors.white,
      indicatorColor: scheme.primary.withValues(alpha: 0.14),
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontFamily: _font, fontSize: 12, fontWeight: FontWeight.w600)),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}
