import 'package:flutter/material.dart';

/// The app's look, in one place: white space, family photos, one deep red for
/// actions, a little marigold and gold, and a thin Dhaka border.
class AppTheme {
  /// The one action colour. White on it is 7.6:1.
  static const sindoor = Color(0xFFA8182D);

  /// Decoration only, never text: thin arch lines and tree branches.
  static const gold = Color(0xFFB98A2F);
  static const branch = Color(0xFFCDB583);
  static const marigold = Color(0xFFD9A441);
  static const marigoldSoft = Color(0xFFFBF0D9);

  /// Readable text on [marigoldSoft].
  static const marigoldInk = Color(0xFF6B4A00);
  static const dhakaIndigo = Color(0xFF2C2338);
  static const dhakaGreen = Color(0xFF3F6B57);

  /// Quiet surface for grouped content, received messages and icon buttons.
  static const stone = Color(0xFFF6F4F3);

  // Earlier names, kept so every screen follows the look from here.
  static const heritageBrown = Color(0xFF211B1D);
  static const saffron = sindoor;
  static const saffronLight = marigold;
  static const warmCream = Colors.white;
  static const cardBg = Colors.white;
  static const textDark = Color(0xFF211B1D);
  static const textMuted = Color(0xFF665C60); // 6.4:1 on white, 5.8:1 on stone
  static const livingGreen = dhakaGreen;
  static const deceasedSlate = Color(0xFF697282);
  static const outline = Color(0xFFEAE5E6);
  static const softPeach = Color(0xFFF8E9EB);
  static const fieldBg = stone;

  static const _family = 'Mukta';
  static const _fallback = ['NotoSansDevanagari'];

  static TextStyle get editorial => const TextStyle(
        fontFamily: _family,
        fontFamilyFallback: _fallback,
        color: textDark,
        fontWeight: FontWeight.w700,
        height: 1.3,
      );

  static ThemeData get theme {
    const buttonText = TextStyle(
        fontFamily: _family,
        fontFamilyFallback: _fallback,
        fontWeight: FontWeight.w600,
        fontSize: 16);
    const pill = StadiumBorder();
    const buttonSize = Size(48, 48);
    const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 10);
    final field = BorderRadius.circular(16);
    final text = Typography.material2021().black.apply(
          fontFamily: _family,
          fontFamilyFallback: _fallback,
          bodyColor: textDark,
          displayColor: textDark,
        );
    return ThemeData(
      useMaterial3: true,
      fontFamily: _family,
      fontFamilyFallback: _fallback,
      colorScheme: const ColorScheme.light(
          primary: sindoor,
          secondary: textDark,
          surface: Colors.white,
          onSurface: textDark,
          primaryContainer: softPeach,
          onPrimaryContainer: sindoor,
          outline: outline),
      scaffoldBackgroundColor: Colors.white,
      textTheme: text.copyWith(
        headlineLarge: editorial.copyWith(fontSize: 31, height: 1.2),
        headlineMedium: editorial.copyWith(fontSize: 28, height: 1.22),
        headlineSmall: editorial.copyWith(fontSize: 25, height: 1.25),
        titleLarge: editorial.copyWith(fontSize: 21),
        titleMedium:
            editorial.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
        bodyLarge: text.bodyLarge?.copyWith(fontSize: 17, height: 1.5),
        bodyMedium: text.bodyMedium?.copyWith(fontSize: 16, height: 1.5),
        bodySmall: text.bodySmall
            ?.copyWith(fontSize: 14, color: textMuted, height: 1.45),
      ),
      appBarTheme: AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: textDark,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          titleTextStyle: editorial.copyWith(fontSize: 21)),
      cardTheme: CardThemeData(
          color: cardBg,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          margin: const EdgeInsets.symmetric(vertical: 6),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: outline))),
      dividerTheme:
          const DividerThemeData(color: outline, thickness: 1, space: 24),
      iconTheme: const IconThemeData(color: textDark, size: 24),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
              backgroundColor: sindoor,
              foregroundColor: Colors.white,
              minimumSize: buttonSize,
              padding: buttonPadding,
              shape: pill,
              textStyle: buttonText)),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
              backgroundColor: sindoor,
              foregroundColor: Colors.white,
              elevation: 0,
              minimumSize: buttonSize,
              padding: buttonPadding,
              shape: pill,
              textStyle: buttonText)),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
              foregroundColor: textDark,
              minimumSize: buttonSize,
              padding: buttonPadding,
              shape: pill,
              textStyle: buttonText,
              side: const BorderSide(color: outline, width: 1.5))),
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
              foregroundColor: sindoor,
              minimumSize: buttonSize,
              textStyle: buttonText)),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: sindoor,
          foregroundColor: Colors.white,
          elevation: 2,
          extendedTextStyle: buttonText,
          shape: pill),
      inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          labelStyle: const TextStyle(color: textMuted, fontSize: 16),
          hintStyle: const TextStyle(color: textMuted, fontSize: 16),
          border: OutlineInputBorder(borderRadius: field),
          enabledBorder: OutlineInputBorder(
              borderRadius: field,
              borderSide: const BorderSide(color: Color(0xFFD5CDCF), width: 1.4)),
          focusedBorder: OutlineInputBorder(
              borderRadius: field,
              borderSide: const BorderSide(color: sindoor, width: 1.8))),
      chipTheme: const ChipThemeData(
          backgroundColor: Colors.white,
          selectedColor: softPeach,
          showCheckmark: false,
          side: BorderSide(color: outline),
          shape: pill,
          labelStyle: TextStyle(
              fontFamily: _family,
              fontFamilyFallback: _fallback,
              fontSize: 15,
              color: textDark),
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6)),
      listTileTheme: const ListTileThemeData(
          iconColor: textDark,
          contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 6)),
      navigationBarTheme: NavigationBarThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          indicatorColor: Colors.transparent,
          height: 74,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
                fontFamily: _family,
                fontFamilyFallback: _fallback,
                fontSize: 13,
                color: selected ? sindoor : textMuted,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500);
          })),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: sindoor),
      dialogTheme: DialogThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
      bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
      snackBarTheme: SnackBarThemeData(
          backgroundColor: textDark,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    );
  }
}
