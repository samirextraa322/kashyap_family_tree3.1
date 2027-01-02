import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/reading_snackbar.dart';

/// Every colour that differs between light and dark, in one place. Read it with
/// `context.colors`. Colours that are the same in both stay on [AppTheme].
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.background,
    required this.surface,
    required this.sheet,
    required this.raised,
    required this.stone,
    required this.field,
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
    required this.bar,
    required this.barInk,
    required this.scrim,
  });

  static const light = AppColors(
    background: Colors.white,
    surface: Colors.white,
    sheet: Colors.white,
    raised: Colors.white,
    stone: Color(0xFFF1EDEA),
    field: Color(0xFFECE6E3),
    text: Color(0xFF211B1D),
    muted: Color(0xFF665C60), // 6.4:1 on white, 5.2:1 on a field
    outline: Color(0xFFEAE5E6),
    fieldOutline: Color(0xFFD5CDCF),
    accent: AppTheme.sindoor,
    softPeach: Color(0xFFF6DDE0),
    marigoldSoft: Color(0xFFFBF0D9),
    marigoldInk: Color(0xFF6B4A00),
    green: AppTheme.dhakaGreen,
    branch: Color(0xFFCDB583),
    shadow: Color(0xFF211B1D),
    bar: Color(0xFFFFFFFF),
    barInk: Color(0xFF554A4D),
    scrim: Color(0xFFFFFAF6),
  );

  /// Warm near-black, never pure black or pure white.
  static const dark = AppColors(
    background: Color(0xFF151110),
    surface: Color(0xFF251F1E),
    sheet: Color(0xFF1B1615),
    raised: Color(0xFF504445),
    stone: Color(0xFF251F1E),
    field: Color(0xFF332B2A),
    text: Color(0xFFF1EBE9),
    muted: Color(0xFFBBAFB2),
    outline: Color(0xFF3B3334),
    fieldOutline: Color(0xFF8B7E81),
    accent: Color(0xFFFF929B),
    softPeach: Color(0xFF54272F),
    marigoldSoft: Color(0xFF3A301A),
    marigoldInk: Color(0xFFEFCB78),
    green: Color(0xFF92CBB0),
    branch: Color(0xFF8A7750),
    shadow: Colors.black,
    bar: Color(0xFF2D2524),
    barInk: Color(0xFFD0C5C7),
    scrim: Color(0xFF100A12),
  );

  /// The page, and cards and bars lying on it.
  final Color background, surface;

  /// Sheets, dialogs and menus.
  final Color sheet;

  /// Buttons lying on a card, and the chosen segment on a track.
  final Color raised;

  /// A card: grouped content and received messages. Never the only sign that
  /// something can be pressed.
  final Color stone;

  /// Something to type in, press or choose, lying on the page.
  final Color field;

  final Color text, muted;

  /// Thin decorative lines, and the edge of something that can be typed in.
  final Color outline, fieldOutline;

  /// Red words, icons and links. Filled buttons use [AppTheme.sindoor].
  final Color accent;

  /// Soft red: chosen, highlighted, or my own message.
  final Color softPeach;

  /// Soft marigold, and readable words on it.
  final Color marigoldSoft, marigoldInk;

  /// "Yes", "verified" and "living" words and icons.
  final Color green;

  /// Tree lines.
  final Color branch;

  final Color shadow;

  /// The floating bottom bar, nearly solid, and the words of a tab not chosen.
  final Color bar, barInk;

  /// Washed over a header's picture, so the words on it can be read.
  final Color scrim;

  @override
  AppColors copyWith(
          {Color? background,
          Color? stone,
          Color? raised,
          Color? field}) =>
      AppColors(
        background: background ?? this.background,
        surface: surface,
        sheet: sheet,
        raised: raised ?? this.raised,
        stone: stone ?? this.stone,
        field: field ?? this.field,
        text: text,
        muted: muted,
        outline: outline,
        fieldOutline: fieldOutline,
        accent: accent,
        softPeach: softPeach,
        marigoldSoft: marigoldSoft,
        marigoldInk: marigoldInk,
        green: green,
        branch: branch,
        shadow: shadow,
        bar: bar,
        barInk: barInk,
        scrim: scrim,
      );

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
      field: mix(field, other.field),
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
      bar: mix(bar, other.bar),
      barInk: mix(barInk, other.barInk),
      scrim: mix(scrim, other.scrim),
    );
  }
}

extension AppColorsContext on BuildContext {
  AppColors get colors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;

  /// Red words, for the one thing a page wants pressed or opened.
  ButtonStyle get redWords =>
      TextButton.styleFrom(foregroundColor: colors.accent);

  /// The one look of the answer "no", on any kind of button: an outline and
  /// the text colour, never red. The answer "yes" stays the filled button.
  ButtonStyle get refusal => OutlinedButton.styleFrom(
      foregroundColor: colors.text,
      backgroundColor: Colors.transparent,
      disabledForegroundColor: colors.muted,
      disabledBackgroundColor: Colors.transparent,
      side: BorderSide(color: colors.fieldOutline),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10));
}

/// The app's look, in one place: white space, family photos, one deep red for
/// actions, a little marigold and gold, and a thin Dhaka border.
class AppTheme {
  /// The one action colour. White on it is 7.4:1.
  static const sindoor = Color(0xFFA8182D);

  /// Words and icons on the red, in both modes.
  static const onSindoor = Color(0xFFFFFFFF);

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
        letterSpacing: 0,
      );

  static final ThemeData light = _build(Brightness.light, AppColors.light);
  static final ThemeData dark = _build(Brightness.dark, AppColors.dark);

  static final _nepaliLight =
      _build(Brightness.light, AppColors.light, nepali: true);
  static final _nepaliDark =
      _build(Brightness.dark, AppColors.dark, nepali: true);

  /// The light theme, under its earlier name.
  static ThemeData get theme => light;

  /// Nepali letters carry signs above and below the line, so its lines stand a
  /// little further apart.
  static ThemeData forLanguage(Brightness brightness, {required bool nepali}) =>
      switch ((brightness, nepali)) {
        (Brightness.light, false) => light,
        (Brightness.dark, false) => dark,
        (Brightness.light, true) => _nepaliLight,
        (Brightness.dark, true) => _nepaliDark,
      };

  static final _onCard = Expando<ThemeData>();

  /// The same look for buttons and fields lying on a card, which need a lighter
  /// ground than the card itself.
  static ThemeData onCard(ThemeData base) => _onCard[base] ??= (() {
        final colors = base.extension<AppColors>() ?? AppColors.light;
        final isDark = base.brightness == Brightness.dark;
        final fill = isDark ? colors.field : colors.raised;
        return base.copyWith(
          outlinedButtonTheme: OutlinedButtonThemeData(
              style: base.outlinedButtonTheme.style?.copyWith(
                  backgroundColor: WidgetStateProperty.resolveWith((states) =>
                      states.contains(WidgetState.disabled)
                          ? colors.field
                          : colors.raised),
                  foregroundColor: WidgetStateProperty.resolveWith((states) =>
                      states.contains(WidgetState.disabled)
                          ? colors.muted
                          : isDark
                              ? colors.text
                              : colors.accent))),
          inputDecorationTheme:
              base.inputDecorationTheme.copyWith(fillColor: fill),
          chipTheme: base.chipTheme.copyWith(backgroundColor: fill),
        );
      })();

  static final _tabs = Expando<ThemeData>();

  /// The main tabs: white cards resting on a warm page, with a soft shadow and
  /// no edge. Dark already has lighter cards on a warm near-black.
  static ThemeData tabLook(ThemeData base) => _tabs[base] ??= (() {
        var colors = base.extension<AppColors>() ?? AppColors.light;
        if (base.brightness == Brightness.light) {
          colors = colors.copyWith(
              background: const Color(0xFFFBF7F3),
              stone: const Color(0xFFFFFFFF),
              raised: const Color(0xFFF3EDE8),
              field: const Color(0xFFF1EAE5));
        }
        return base.copyWith(
          extensions: [colors],
          scaffoldBackgroundColor: colors.background,
          cardTheme: base.cardTheme.copyWith(
              color: colors.stone,
              elevation: 3,
              shadowColor: colors.shadow.withValues(
                  alpha: base.brightness == Brightness.dark ? .5 : .22),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24))),
          outlinedButtonTheme: OutlinedButtonThemeData(
              style: base.outlinedButtonTheme.style?.copyWith(
                  backgroundColor: WidgetStatePropertyAll(colors.field))),
          inputDecorationTheme:
              base.inputDecorationTheme.copyWith(fillColor: colors.field),
          chipTheme: base.chipTheme.copyWith(backgroundColor: colors.field),
        );
      })();

  /// A button's words on two lines stand in the middle.
  static Widget _centred(
          BuildContext context, Set<WidgetState> states, Widget? child) =>
      DefaultTextStyle.merge(
          textAlign: TextAlign.center, child: child ?? const SizedBox.shrink());

  static ThemeData _build(Brightness brightness, AppColors colors,
      {bool nepali = false}) {
    final isDark = brightness == Brightness.dark;
    // One scale for the whole app. Never letter gaps: the head line of a Nepali
    // word must run unbroken.
    TextStyle style(double size, FontWeight weight, double latin, double ne,
            {Color? color}) =>
        TextStyle(
            fontFamily: _family,
            fontFamilyFallback: _fallback,
            fontSize: size,
            fontWeight: weight,
            height: nepali ? ne : latin,
            letterSpacing: 0,
            color: color ?? colors.text);
    const bold = FontWeight.w700, strong = FontWeight.w600;
    const plain = FontWeight.w400;
    final pageTitle = style(21, bold, 1.3, 1.4);
    final body = style(17, plain, 1.45, 1.55);
    final small = style(15, plain, 1.4, 1.5, color: colors.muted);
    // No colour: each kind of button brings its own.
    final buttonText = TextStyle(
        fontFamily: _family,
        fontFamilyFallback: _fallback,
        fontWeight: strong,
        fontSize: 17,
        height: nepali ? 1.4 : 1.25,
        letterSpacing: 0);
    const pill = StadiumBorder();
    final buttonShape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26));
    const mainSize = Size(48, 52);
    const buttonSize = Size(48, 48);
    const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 10);
    final disabledBg = colors.field;
    final disabledFg = colors.muted;
    final field = BorderRadius.circular(16);
    FieldBorder edge([Color? color]) => FieldBorder(
        borderRadius: field,
        borderSide:
            color == null ? BorderSide.none : BorderSide(color: color, width: 2));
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
              color: colors.field, surfaceTintColor: Colors.transparent)
          : null,
      datePickerTheme: DatePickerThemeData(
          backgroundColor: isDark ? colors.sheet : null,
          surfaceTintColor: isDark ? Colors.transparent : null,
          confirmButtonStyle:
              TextButton.styleFrom(foregroundColor: colors.accent)),
      timePickerTheme: TimePickerThemeData(
          backgroundColor: isDark ? colors.sheet : null,
          confirmButtonStyle:
              TextButton.styleFrom(foregroundColor: colors.accent)),
      textTheme: text.copyWith(
        displayLarge: style(30, bold, 1.2, 1.35),
        displayMedium: style(30, bold, 1.2, 1.35),
        displaySmall: style(30, bold, 1.2, 1.35),
        // The welcome.
        headlineLarge: style(30, bold, 1.2, 1.35),
        // A person's name, or the one thing a card is about.
        headlineMedium: style(26, bold, 1.25, 1.35),
        // The title of a page.
        headlineSmall: pageTitle,
        // The title of a section.
        titleLarge: style(19, bold, 1.3, 1.4),
        // The first line of a row.
        titleMedium: style(17, strong, 1.35, 1.45),
        titleSmall: style(15, strong, 1.35, 1.45),
        bodyLarge: body,
        bodyMedium: body,
        bodySmall: small,
        labelLarge: buttonText.copyWith(color: colors.text),
        labelMedium: style(15, strong, 1.4, 1.5),
        // The smallest words allowed anywhere.
        labelSmall: style(13, strong, 1.35, 1.45),
      ),
      appBarTheme: AppBarTheme(
          backgroundColor: colors.background,
          foregroundColor: colors.text,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          titleSpacing: 20,
          titleTextStyle: pageTitle),
      cardTheme: CardThemeData(
          color: colors.stone,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          margin: const EdgeInsets.symmetric(vertical: 6),
          // The same corner as the cards of the main tabs.
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: BorderSide.none)),
      dividerTheme:
          DividerThemeData(color: colors.outline, thickness: 1, space: 24),
      iconTheme: IconThemeData(color: colors.text, size: 24),
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (context) => Semantics(
          label: MaterialLocalizations.of(context).backButtonTooltip,
          child: const AppIcon(AppGlyph.back, size: 24),
        ),
        closeButtonIconBuilder: (context) => Semantics(
          label: MaterialLocalizations.of(context).closeButtonTooltip,
          child: const AppIcon(AppGlyph.close, size: 24),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
              backgroundColor: sindoor,
              foregroundColor: Colors.white,
              disabledBackgroundColor: disabledBg,
              disabledForegroundColor: disabledFg,
              minimumSize: mainSize,
              padding: buttonPadding,
              shape: buttonShape,
              textStyle: buttonText).copyWith(foregroundBuilder: _centred)),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
              backgroundColor: sindoor,
              foregroundColor: Colors.white,
              disabledBackgroundColor: disabledBg,
              disabledForegroundColor: disabledFg,
              elevation: 0,
              minimumSize: mainSize,
              padding: buttonPadding,
              shape: buttonShape,
              textStyle: buttonText).copyWith(foregroundBuilder: _centred)),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
              backgroundColor: colors.field,
              foregroundColor: colors.text,
              disabledBackgroundColor: disabledBg,
              disabledForegroundColor: disabledFg,
              minimumSize: buttonSize,
              padding: buttonPadding,
              shape: buttonShape,
              textStyle: buttonText,
              side: BorderSide.none).copyWith(foregroundBuilder: _centred)),
      // Words that act are quiet; a page asks for red with
      // [AppColorsContext.redWords].
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
              foregroundColor: colors.text,
              minimumSize: buttonSize,
              textStyle: buttonText).copyWith(foregroundBuilder: _centred)),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: sindoor,
          foregroundColor: Colors.white,
          elevation: 2,
          extendedTextStyle: buttonText,
          shape: pill),
      inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: colors.field,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          labelStyle: body.copyWith(color: colors.muted),
          // Drawn at three quarters of this: 15 above the typed words.
          floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) =>
              body.copyWith(
                  fontSize: 20,
                  color: states.contains(WidgetState.error)
                      ? _error(isDark)
                      : states.contains(WidgetState.focused)
                          ? colors.accent
                          : colors.muted)),
          hintStyle: body.copyWith(color: colors.muted),
          helperStyle: small,
          errorStyle: small.copyWith(color: _error(isDark)),
          errorMaxLines: 3,
          helperMaxLines: 3,
          // A one-line field would cut its hint; large letters need two.
          hintMaxLines: 3,
          border: edge(),
          enabledBorder: edge(),
          disabledBorder: edge(),
          focusedBorder: edge(colors.accent),
          errorBorder: edge(_error(isDark)),
          focusedErrorBorder: edge(_error(isDark))),
      chipTheme: ChipThemeData(
          backgroundColor: colors.field,
          selectedColor: colors.softPeach,
          showCheckmark: true,
          checkmarkColor: colors.accent,
          side: BorderSide.none,
          shape: pill,
          labelStyle: small.copyWith(
              color: WidgetStateColor.resolveWith((states) =>
                  states.contains(WidgetState.selected)
                      ? colors.accent
                      : states.contains(WidgetState.disabled)
                          ? colors.muted
                          : colors.text)),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
      listTileTheme: ListTileThemeData(
          iconColor: colors.text,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4)),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: colors.accent),
      dialogTheme: DialogThemeData(
          backgroundColor: colors.sheet,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(28))),
      bottomSheetTheme: BottomSheetThemeData(
          backgroundColor: colors.sheet,
          // As wide as the phone, also when the words inside are short.
          constraints: const BoxConstraints(minWidth: 640, maxWidth: 640),
          surfaceTintColor: Colors.transparent,
          shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
      snackBarTheme: SnackBarThemeData(
          // In dark a lifted surface, not a glaring light bar.
          backgroundColor: isDark ? const Color(0xFF453B3B) : colors.text,
          contentTextStyle: small.copyWith(
              color: isDark ? colors.text : colors.background),
          actionTextColor: isDark ? colors.marigoldInk : null,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    );
  }

  static Color _error(bool isDark) =>
      isDark ? const Color(0xFFFFB4A9) : const Color(0xFFB3261E);

  static ColorScheme _lightScheme(AppColors colors) => ColorScheme.light(
      primary: sindoor,
      secondary: colors.text,
      surface: colors.surface,
      onSurface: colors.text,
      primaryContainer: colors.softPeach,
      onPrimaryContainer: sindoor,
      error: _error(false),
      outline: colors.outline);

  static ColorScheme _darkScheme(AppColors colors) => ColorScheme.dark(
      primary: colors.accent,
      onPrimary: const Color(0xFF3B060D),
      primaryContainer: colors.softPeach,
      onPrimaryContainer: colors.accent,
      secondary: colors.text,
      onSecondary: colors.background,
      secondaryContainer: colors.field,
      onSecondaryContainer: colors.text,
      error: _error(true),
      onError: const Color(0xFF561E16),
      surface: colors.surface,
      onSurface: colors.text,
      onSurfaceVariant: colors.muted,
      surfaceContainerLowest: colors.background,
      surfaceContainerLow: colors.surface,
      surfaceContainer: colors.sheet,
      surfaceContainerHigh: colors.sheet,
      surfaceContainerHighest: colors.field,
      inverseSurface: colors.text,
      onInverseSurface: colors.background,
      inversePrimary: sindoor,
      outline: colors.fieldOutline,
      outlineVariant: colors.outline,
      shadow: Colors.black,
      surfaceTint: Colors.transparent);
}

/// The edge of a filled field: nothing at rest, a red line while typing. The
/// label stays inside the fill, above the typed words.
class FieldBorder extends OutlineInputBorder {
  const FieldBorder({super.borderSide, super.borderRadius});

  @override
  bool get isOutline => false;

  @override
  FieldBorder copyWith(
          {BorderSide? borderSide,
          BorderRadius? borderRadius,
          double? gapPadding}) =>
      FieldBorder(
          borderSide: borderSide ?? this.borderSide,
          borderRadius: borderRadius ?? this.borderRadius);

  @override
  FieldBorder scale(double t) => FieldBorder(
      borderSide: borderSide.scale(t), borderRadius: borderRadius * t);

  FieldBorder _mix(FieldBorder a, FieldBorder b, double t) => FieldBorder(
      borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
      borderRadius: BorderRadius.lerp(a.borderRadius, b.borderRadius, t)!);

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is FieldBorder ? _mix(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is FieldBorder ? _mix(this, b, t) : super.lerpTo(b, t);

  @override
  void paint(Canvas canvas, Rect rect,
          {double? gapStart,
          double gapExtent = 0,
          double gapPercentage = 0,
          TextDirection? textDirection}) =>
      super.paint(canvas, rect, textDirection: textDirection);
}

/// Words that are already large grow less than the rest: at the phone's largest
/// setting reading text doubles and a name grows one and a half times.
class ReadingScaler extends TextScaler {
  const ReadingScaler(this.phone);

  final TextScaler phone;

  static double _limit(double size) =>
      size <= 17 ? 2 : size >= 26 ? 1.5 : 2 - (size - 17) / 18;

  @override
  double scale(double fontSize) {
    if (fontSize <= 17) return phone.scale(fontSize);
    final growth = phone.scale(fontSize) / fontSize;
    final body = phone.scale(17) / 17;
    final most = _limit(fontSize) * (body > 2 ? body / 2 : 1);
    return fontSize * (growth < most ? growth : most);
  }

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => phone.textScaleFactor;

  @override
  bool operator ==(Object other) =>
      other is ReadingScaler && other.phone == phone;

  @override
  int get hashCode => phone.hashCode;
}

/// Sits above every page: line heights for the chosen language, and the
/// reader's text size.
class ReadingScope extends StatelessWidget {
  const ReadingScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.textScalerOf(context);
    return Theme(
      data: AppTheme.forLanguage(Theme.of(context).brightness,
          nepali: context.usesNepali),
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: phone is ReadingScaler ? phone : ReadingScaler(phone)),
        child: SlowReaderScaffoldMessenger(child: child),
      ),
    );
  }
}
