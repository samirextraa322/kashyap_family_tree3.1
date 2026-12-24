import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05));
}

void main() {
  for (final (mode, c) in const [
    ('light', AppColors.light),
    ('dark', AppColors.dark),
  ]) {
    final grounds = {
      'page': c.background,
      'card': c.surface,
      'sheet': c.sheet,
      'stone': c.stone,
      'field': c.field,
    };

    test('$mode: words are at least 4.5:1', () {
      final pairs = <String, (Color, Color)>{
        for (final g in grounds.entries) ...{
          'text on ${g.key}': (c.text, g.value),
          'muted on ${g.key}': (c.muted, g.value),
          'red words on ${g.key}': (c.accent, g.value),
        },
        'text on soft red': (c.text, c.softPeach),
        'muted on soft red': (c.muted, c.softPeach),
        'red on soft red': (c.accent, c.softPeach),
        'text on marigold': (c.text, c.marigoldSoft),
        'marigold words': (c.marigoldInk, c.marigoldSoft),
        'green on page': (c.green, c.background),
        'green on card': (c.green, c.surface),
        'green on stone': (c.green, c.stone),
        'green on field': (c.green, c.field),
        'chosen segment': (c.text, c.raised),
        'white on the red button': (Colors.white, AppTheme.sindoor),
      };
      for (final pair in pairs.entries) {
        final (ink, ground) = pair.value;
        expect(_contrast(ink, ground), greaterThanOrEqualTo(4.5),
            reason: pair.key);
      }
    });

    test('$mode: red icons and the focused field edge are at least 3:1', () {
      for (final g in grounds.entries) {
        expect(_contrast(c.accent, g.value), greaterThanOrEqualTo(3),
            reason: g.key);
      }
    });
  }

  // Seen on a cheap phone in sunlight: 1.10 and 1.07 melted together.
  test('each kind of fill can be told from the page', () {
    for (final (mode, c) in const [
      ('light', AppColors.light),
      ('dark', AppColors.dark),
    ]) {
      expect(_contrast(c.stone, c.background), greaterThanOrEqualTo(1.15),
          reason: '$mode card');
      expect(_contrast(c.field, c.background), greaterThanOrEqualTo(1.22),
          reason: '$mode field');
      expect(_contrast(c.softPeach, c.background), greaterThanOrEqualTo(1.28),
          reason: '$mode chosen');
      expect(_contrast(c.raised, c.stone), greaterThanOrEqualTo(1.15),
          reason: '$mode button on a card');
    }
  });

  test('buttons lying on a card keep readable words', () {
    for (final (mode, theme) in [
      ('light', AppTheme.light),
      ('dark', AppTheme.dark),
    ]) {
      final style = AppTheme.onCard(theme).outlinedButtonTheme.style!;
      for (final states in [<WidgetState>{}, {WidgetState.disabled}]) {
        expect(
            _contrast(style.foregroundColor!.resolve(states)!,
                style.backgroundColor!.resolve(states)!),
            greaterThanOrEqualTo(4.5),
            reason: '$mode $states');
      }
    }
  });

  test('a chosen chip has red words on soft red', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final chip = theme.chipTheme;
      final words = WidgetStateProperty.resolveAs<Color?>(
          chip.labelStyle!.color, {WidgetState.selected})!;
      expect(_contrast(words, chip.selectedColor!), greaterThanOrEqualTo(4.5));
      expect(chip.showCheckmark, isTrue);
    }
  });

  test('one text scale: no letter gaps, three weights, nothing under 13', () {
    for (final nepali in [false, true]) {
      for (final brightness in Brightness.values) {
        final t =
            AppTheme.forLanguage(brightness, nepali: nepali).textTheme;
        final all = [
          t.displayLarge, t.displayMedium, t.displaySmall, //
          t.headlineLarge, t.headlineMedium, t.headlineSmall,
          t.titleLarge, t.titleMedium, t.titleSmall,
          t.bodyLarge, t.bodyMedium, t.bodySmall,
          t.labelLarge, t.labelMedium, t.labelSmall,
        ];
        for (final style in all) {
          expect(style!.letterSpacing, 0);
          expect(style.fontSize, greaterThanOrEqualTo(13));
          expect(style.height, greaterThanOrEqualTo(nepali ? 1.35 : 1.2));
          expect([FontWeight.w400, FontWeight.w600, FontWeight.w700],
              contains(style.fontWeight));
        }
      }
    }
  });

  test('at the largest setting reading text doubles and a name grows 1.5', () {
    const scaler = ReadingScaler(TextScaler.linear(2));
    expect(scaler.scale(17), 34);
    expect(scaler.scale(26), 39);
    var last = 0.0;
    for (var size = 13.0; size <= 30; size++) {
      expect(scaler.scale(size), greaterThan(last), reason: '$size');
      last = scaler.scale(size);
    }
    expect(const ReadingScaler(TextScaler.noScaling).scale(30), 30);
    expect(const ReadingScaler(TextScaler.linear(1.3)).scale(26), 26 * 1.3);
  });

  // Light keeps the approved, softer field edge (about 1.6:1).
  test('dark: the edges of controls are at least 3:1', () {
    const c = AppColors.dark;
    for (final ground in [c.background, c.surface, c.sheet]) {
      expect(_contrast(c.fieldOutline, ground), greaterThanOrEqualTo(3));
    }
  });

  test('initials stay readable in both sets of circles', () {
    for (final (ground, ink) in [
      ...HeritageAvatar.palette,
      ...HeritageAvatar.darkPalette,
      HeritageAvatar.deceasedColors,
      HeritageAvatar.darkDeceasedColors,
    ]) {
      expect(_contrast(ink, ground), greaterThanOrEqualTo(4.5),
          reason: '$ink on $ground');
    }
  });

  test('the dark error, snack bar and unread count words are readable', () {
    final dark = AppTheme.dark;
    expect(
        _contrast(
            dark.badgeTheme.textColor!, dark.badgeTheme.backgroundColor!),
        greaterThanOrEqualTo(4.5));
    expect(
        _contrast(dark.colorScheme.error, AppColors.dark.surface),
        greaterThanOrEqualTo(4.5));
    expect(
        _contrast(dark.snackBarTheme.contentTextStyle!.color!,
            dark.snackBarTheme.backgroundColor!),
        greaterThanOrEqualTo(4.5));
  });

  test('disabled buttons remain readable and multi-line buttons keep rounded corners', () {
    for (final (mode, theme) in [
      ('light', AppTheme.light),
      ('dark', AppTheme.dark),
    ]) {
      final style = theme.filledButtonTheme.style!;
      final disabledBg = style.backgroundColor!.resolve({WidgetState.disabled})!;
      final disabledFg = style.foregroundColor!.resolve({WidgetState.disabled})!;
      expect(_contrast(disabledFg, disabledBg), greaterThanOrEqualTo(4.5),
          reason: '$mode disabled FilledButton');
      expect(style.shape!.resolve({}), isA<RoundedRectangleBorder>(),
          reason: '$mode button shape avoids egg pills on wrapped text');
    }
  });

  test('resting cards, secondary buttons, fields, and chips avoid wireframe borders', () {
    for (final (mode, theme) in [
      ('light', AppTheme.light),
      ('dark', AppTheme.dark),
    ]) {
      final cardShape = theme.cardTheme.shape as RoundedRectangleBorder;
      expect(cardShape.side, BorderSide.none, reason: '$mode card border');
      final outlinedSide =
          theme.outlinedButtonTheme.style!.side!.resolve({});
      expect(outlinedSide, BorderSide.none, reason: '$mode OutlinedButton');
      final enabledBorder =
          theme.inputDecorationTheme.enabledBorder as OutlineInputBorder;
      expect(enabledBorder.borderSide, BorderSide.none,
          reason: '$mode resting input border');
      final focusedBorder =
          theme.inputDecorationTheme.focusedBorder as OutlineInputBorder;
      expect(focusedBorder.borderSide.width, greaterThan(0),
          reason: '$mode focused input keeps visible border');
      expect(theme.chipTheme.side, BorderSide.none, reason: '$mode chip');
    }
  });
}
