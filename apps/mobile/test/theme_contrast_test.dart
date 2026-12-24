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
