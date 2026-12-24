import 'package:flutter/material.dart';

/// Every colour that differs between light and dark, in one place. Read it with
/// `context.colors`. Colours that are the same in both stay on [AppTheme].
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.background,
    required this.surface,
    required this.sheet,
    required this.raised,
    required this.stone,
    required this.text,
    required this.muted,
    required this.outline,
    required this.fieldOutline,
    required this.accent,
    required this.softPeach,
    required this.marigoldSoft,
    required this.marigoldInk,
    required this.green,
    required this.branch,
    required this.shadow,
  });

  static const light = AppColors(
    background: Colors.white,
    surface: Colors.white,
    sheet: Colors.white,
    raised: Colors.white,
    stone: Color(0xFFF6F4F3),
    text: Color(0xFF211B1D),
    muted: Color(0xFF665C60), // 6.4:1 on white, 5.8:1 on stone
    outline: Color(0xFFEAE5E6),
    fieldOutline: Color(0xFFD5CDCF),
    accent: AppTheme.sindoor,
    softPeach: Color(0xFFF8E9EB),
    marigoldSoft: Color(0xFFFBF0D9),
    marigoldInk: Color(0xFF6B4A00),
    green: AppTheme.dhakaGreen,
    branch: Color(0xFFCDB583),
    shadow: Color(0xFF211B1D),
  );

  /// Warm near-black, never pure black or pure white.
  static const dark = AppColors(
    background: Color(0xFF151110),
    surface: Color(0xFF1F1A19),
    sheet: Color(0xFF262020),
    raised: Color(0xFF504445),
    stone: Color(0xFF302928),
    text: Color(0xFFF1EBE9),
    muted: Color(0xFFBBAFB2),
    outline: Color(0xFF3B3334),
    fieldOutline: Color(0xFF8B7E81),
    accent: Color(0xFFFF929B),
    softPeach: Color(0xFF422329),
    marigoldSoft: Color(0xFF3A301A),
    marigoldInk: Color(0xFFEFCB78),
    green: Color(0xFF92CBB0),
    branch: Color(0xFF8A7750),
    shadow: Colors.black,
  );

  /// The page, and cards and bars lying on it.
  final Color background, surface;

  /// Sheets, dialogs and menus.
  final Color sheet;

  /// The chosen segment lying on a stone track.
  final Color raised;

  /// Quiet surface for grouped content, received messages and icon buttons.
  final Color stone;

  final Color text, muted;

  /// Thin decorative lines, and the edge of something that can be typed in.
  final Color outline, fieldOutline;

  /// Red words, icons and links. Filled buttons use [AppTheme.sindoor].
  final Color accent;

  /// Soft red behind a highlight.
  final Color softPeach;

  /// Soft marigold, and readable words on it.
  final Color marigoldSoft, marigoldInk;

  /// "Yes", "verified" and "living" words and icons.
  final Color green;

  /// Tree lines.
  final Color branch;

  final Color shadow;

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      background: mix(background, other.background),
      surface: mix(surface, other.surface),
      sheet: mix(sheet, other.sheet),
      raised: mix(raised, other.raised),
      stone: mix(stone, other.stone),
      text: mix(text, other.text),
      muted: mix(muted, other.muted),
      outline: mix(outline, other.outline),
      fieldOutline: mix(fieldOutline, other.fieldOutline),
      accent: mix(accent, other.accent),
      softPeach: mix(softPeach, other.softPeach),
      marigoldSoft: mix(marigoldSoft, other.marigoldSoft),
      marigoldInk: mix(marigoldInk, other.marigoldInk),
      green: mix(green, other.green),
      branch: mix(branch, other.branch),
      shadow: mix(shadow, other.shadow),
    );
  }
}

extension AppColorsContext on BuildContext {
  AppColors get colors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;
}

/// The app's look, in one place: white space, family photos, one deep red for
/// actions, a little marigold and gold, and a thin Dhaka border.
class AppTheme {
  /// The one action colour. White on it is 7.6:1.
  static const sindoor = Color(0xFFA8182D);

  /// Decoration only, never text: thin arch lines and tree branches.
  static const gold = Color(0xFFB98A2F);
  static const marigold = Color(0xFFD9A441);
  static const dhakaIndigo = Color(0xFF2C2338);
  static const dhakaGreen = Color(0xFF3F6B57);

  static const _family = 'Mukta';
  static const _fallback = ['NotoSansDevanagari'];

  static TextStyle get editorial => const TextStyle(
        fontFamily: _family,
        fontFamilyFallback: _fallback,
        fontWeight: FontWeight.w700,
        height: 1.3,
      );

  static ThemeData get light => _build(Brightness.light, AppColors.light);
  static ThemeData get dark => _build(Brightness.dark, AppColors.dark);

  /// The light theme, under its earlier name.
  static ThemeData get theme => light;

  static ThemeData _build(Brightness brightness, AppColors colors) {
    final isDark = brightness == Brightness.dark;
    final editorial = AppTheme.editorial.copyWith(color: colors.text);
    const buttonText = TextStyle(
        fontFamily: _family,
        fontFamilyFallback: _fallback,
        fontWeight: FontWeight.w600,
        fontSize: 16);
    const pill = StadiumBorder();
    final buttonShape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26));
    const buttonSize = Size(48, 48);
    const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 10);
    final disabledBg = isDark ? colors.stone : colors.outline;
    final disabledFg = isDark ? colors.muted : colors.muted;
    final field = BorderRadius.circular(16);
    final typography = Typography.material2021();
    final text = (isDark ? typography.white : typography.black).apply(
      fontFamily: _family,
      fontFamilyFallback: _fallback,
      bodyColor: colors.text,
      displayColor: colors.text,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      extensions: [colors],
      fontFamily: _family,
      fontFamilyFallback: _fallback,
      colorScheme: isDark ? _darkScheme(colors) : _lightScheme(colors),
      scaffoldBackgroundColor: colors.background,
      canvasColor: isDark ? colors.sheet : null,
      // Light keeps Material's own switches, menus and pickers.
      switchTheme: isDark
          ? SwitchThemeData(
              thumbColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected) ? null : colors.muted),
              trackOutlineColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected)
                      ? null
                      : colors.fieldOutline))
          : null,
      // Unread counts stay white on the deep red.
      badgeTheme: isDark
          ? const BadgeThemeData(
              backgroundColor: sindoor, textColor: Colors.white)
          : null,
      popupMenuTheme: isDark
          ? PopupMenuThemeData(
              color: colors.sheet, surfaceTintColor: Colors.transparent)
          : null,
      datePickerTheme: isDark
          ? DatePickerThemeData(
              backgroundColor: colors.sheet,
              surfaceTintColor: Colors.transparent)
          : null,
      timePickerTheme: isDark
          ? TimePickerThemeData(backgroundColor: colors.sheet)
          : null,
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
            ?.copyWith(fontSize: 14, color: colors.muted, height: 1.45),
      ),
      appBarTheme: AppBarTheme(
          backgroundColor: colors.background,
          foregroundColor: colors.text,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          titleTextStyle: editorial.copyWith(fontSize: 21)),
      cardTheme: CardThemeData(
          color: colors.surface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          margin: const EdgeInsets.symmetric(vertical: 6),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: colors.outline))),
      dividerTheme:
          DividerThemeData(color: colors.outline, thickness: 1, space: 24),
      iconTheme: IconThemeData(color: colors.text, size: 24),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
              backgroundColor: sindoor,
              foregroundColor: Colors.white,
              disabledBackgroundColor: disabledBg,
              disabledForegroundColor: disabledFg,
              minimumSize: buttonSize,
              padding: buttonPadding,
              shape: buttonShape,
              textStyle: buttonText)),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
              backgroundColor: sindoor,
              foregroundColor: Colors.white,
              disabledBackgroundColor: disabledBg,
              disabledForegroundColor: disabledFg,
              elevation: 0,
              minimumSize: buttonSize,
              padding: buttonPadding,
              shape: buttonShape,
              textStyle: buttonText)),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
              foregroundColor: colors.text,
              disabledForegroundColor: disabledFg,
              minimumSize: buttonSize,
              padding: buttonPadding,
              shape: buttonShape,
              textStyle: buttonText,
              side: BorderSide(
                  color: isDark ? colors.fieldOutline : colors.outline,
                  width: 1.5))),
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
              foregroundColor: colors.accent,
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
          fillColor: colors.surface,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          labelStyle: TextStyle(color: colors.muted, fontSize: 16),
          hintStyle: TextStyle(color: colors.muted, fontSize: 16),
          border: OutlineInputBorder(borderRadius: field),
          enabledBorder: OutlineInputBorder(
              borderRadius: field,
              borderSide: BorderSide(color: colors.fieldOutline, width: 1.4)),
          focusedBorder: OutlineInputBorder(
              borderRadius: field,
              borderSide: BorderSide(color: colors.accent, width: 1.8))),
      chipTheme: ChipThemeData(
          backgroundColor: colors.surface,
          selectedColor: colors.softPeach,
          showCheckmark: false,
          side: BorderSide(
              color: isDark ? colors.fieldOutline : colors.outline),
          shape: pill,
          labelStyle: TextStyle(
              fontFamily: _family,
              fontFamilyFallback: _fallback,
              fontSize: 15,
              color: colors.text),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6)),
      listTileTheme: ListTileThemeData(
          iconColor: colors.text,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6)),
      navigationBarTheme: NavigationBarThemeData(
          backgroundColor: colors.background,
          surfaceTintColor: Colors.transparent,
          indicatorColor: Colors.transparent,
          height: 74,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
                fontFamily: _family,
                fontFamilyFallback: _fallback,
                fontSize: 13,
                color: selected ? colors.accent : colors.muted,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500);
          })),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: colors.accent),
      dialogTheme: DialogThemeData(
          backgroundColor: colors.sheet,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
      bottomSheetTheme: BottomSheetThemeData(
          backgroundColor: colors.sheet,
          surfaceTintColor: Colors.transparent,
          shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
      snackBarTheme: SnackBarThemeData(
          // In dark a lifted surface, not a glaring light bar.
          backgroundColor: isDark ? const Color(0xFF453B3B) : colors.text,
          contentTextStyle: isDark
              ? TextStyle(
                  fontFamily: _family,
                  fontFamilyFallback: _fallback,
                  fontSize: 15,
                  color: colors.text)
              : null,
          actionTextColor: isDark ? colors.marigoldInk : null,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    );
  }

  static ColorScheme _lightScheme(AppColors colors) => ColorScheme.light(
      primary: sindoor,
      secondary: colors.text,
      surface: colors.surface,
      onSurface: colors.text,
      primaryContainer: colors.softPeach,
      onPrimaryContainer: sindoor,
      outline: colors.outline);

  static ColorScheme _darkScheme(AppColors colors) => ColorScheme.dark(
      primary: colors.accent,
      onPrimary: const Color(0xFF3B060D),
      primaryContainer: colors.softPeach,
      onPrimaryContainer: colors.accent,
      secondary: colors.text,
      onSecondary: colors.background,
      secondaryContainer: colors.stone,
      onSecondaryContainer: colors.text,
      error: const Color(0xFFFFB4A9),
      onError: const Color(0xFF561E16),
      surface: colors.surface,
      onSurface: colors.text,
      onSurfaceVariant: colors.muted,
      surfaceContainerLowest: colors.background,
      surfaceContainerLow: colors.surface,
      surfaceContainer: colors.sheet,
      surfaceContainerHigh: colors.sheet,
      surfaceContainerHighest: colors.stone,
      inverseSurface: colors.text,
      onInverseSurface: colors.background,
      inversePrimary: sindoor,
      outline: colors.fieldOutline,
      outlineVariant: colors.outline,
      shadow: Colors.black,
      surfaceTint: Colors.transparent);
}
