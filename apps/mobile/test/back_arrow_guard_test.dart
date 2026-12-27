import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/new_family/family_page_parts.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';

/// Material and Cupertino icon names that draw a different back arrow than
/// `AppIcon(AppGlyph.back)`.
final _otherBackArrow = RegExp(
  r'\bIcons\.(arrow_back\w*|chevron_left\w*|navigate_before\w*|keyboard_arrow_left\w*|keyboard_backspace\w*|west\w*|arrow_left\w*)\b'
  r'|\bCupertinoIcons\.(back|chevron_left|left_chevron)\b',
);

/// Strips single-line `//` comments so prose comments do not trigger matches.
String _stripLineComments(String source) => source
    .split('\n')
    .map((line) => line.replaceFirst(RegExp(r'//.*$'), ''))
    .join('\n');

void main() {
  test('nothing in lib draws another back arrow', () {
    final hits = <String>[];
    for (final file in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))) {
      final text = _stripLineComments(file.readAsStringSync());
      for (final match in _otherBackArrow.allMatches(text)) {
        hits.add('${file.path.substring('lib/'.length)}: ${match[0]}');
      }
    }
    expect(hits, isEmpty);
  });

  test('app theme sets backButtonIconBuilder once with AppGlyph.back', () {
    final theme = File('lib/theme/app_theme.dart').readAsStringSync();
    expect(
      theme,
      contains('backButtonIconBuilder: (context) => Semantics('),
    );
    expect(
      theme,
      contains('const AppIcon(AppGlyph.back, size: 24)'),
    );
  });

  test('screens do not keep unnecessary AppGlyph.back leading overrides', () {
    final overrides = <String>{};
    final pattern = RegExp(
      r'leading:\s*(?:Navigator\.maybeOf\(context\)\?\.canPop\(\)\s*==\s*true\s*\?\s*)?IconButton\([\s\S]{0,280}?AppGlyph\.back',
    );
    for (final file in Directory('lib/screens')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))) {
      final rel = file.path.substring('lib/'.length);
      if (pattern.hasMatch(file.readAsStringSync())) {
        overrides.add(rel);
      }
    }
    // memorial_form.dart keeps its custom step-back handler so it disables
    // cleanly while submitting.
    expect(overrides, {'screens/memorial/memorial_form.dart'});
  });

  test('custom top bars draw AppGlyph.back at size 24', () {
    final smallBack = <String>[];
    final pattern = RegExp(r'AppIcon\(\s*AppGlyph\.back,\s*size:\s*(?!24\b)\d+');
    for (final file in [
      File('lib/widgets/look/page_header.dart'),
      File('lib/screens/new_family/family_page_parts.dart'),
      File('lib/screens/new_family/family_name_screen.dart'),
      File('lib/screens/new_family/family_photo_place_screen.dart'),
      File('lib/screens/new_family/connect_answer_screen.dart'),
      File('lib/screens/new_family/first_people_screen.dart'),
    ]) {
      final text = file.readAsStringSync();
      if (pattern.hasMatch(text)) {
        smallBack.add(file.path);
      }
    }
    expect(smallBack, isEmpty);
  });

  for (final (modeLabel, brightness) in [
    ('light', Brightness.light),
    ('dark', Brightness.dark),
  ]) {
    for (final (lang, expectedTooltip) in [
      ('en', 'Back'),
      ('ne', 'पछाडि जानुहोस्'),
    ]) {
      testWidgets(
          'plain AppBar, HeaderBack, and FamilyPageTopBar share slim back arrow ($modeLabel, $lang)',
          (tester) async {
        final nepali = lang == 'ne';
        final theme = AppTheme.forLanguage(brightness, nepali: nepali);
        final expectedColor =
            brightness == Brightness.dark ? AppColors.dark.text : AppColors.light.text;
        final handle = tester.ensureSemantics();

        await tester.pumpWidget(MaterialApp(
          theme: theme,
          locale: Locale(lang),
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Page')),
                      body: Column(
                        children: [
                          const PageHeader(
                            leading: HeaderBack(backKey: Key('header-back')),
                            child: PageTitle('Header'),
                          ),
                          FamilyPageTopBar(
                            title: 'Top bar',
                            backKey: const Key('family-back'),
                            onBack: () {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ));

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        // Plain AppBar BackButton.
        final appBarBack = find.byType(BackButton);
        expect(appBarBack, findsOneWidget);
        final appBarIconFinder =
            find.descendant(of: appBarBack, matching: find.byType(AppIcon));
        final appBarIcon = tester.widget<AppIcon>(appBarIconFinder);
        expect(appBarIcon.glyph, AppGlyph.back);
        expect(appBarIcon.size, 24);
        final appBarPaint = tester.widget<CustomPaint>(
          find.descendant(
            of: appBarIconFinder,
            matching: find.byType(CustomPaint),
          ),
        );
        expect((appBarPaint.painter as dynamic).color, expectedColor);
        expect(tester.getSize(appBarBack).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(appBarBack).height, greaterThanOrEqualTo(48));
        expect(find.byTooltip(expectedTooltip), findsNWidgets(3));
        expect(tester.getSemantics(appBarBack).label, expectedTooltip);
        expect(find.byIcon(Icons.arrow_back), findsNothing);
        expect(find.byIcon(Icons.chevron_left), findsNothing);

        // HeaderBack.
        final headerBack = find.byKey(const Key('header-back'));
        final headerIcon = tester.widget<AppIcon>(
          find.descendant(of: headerBack, matching: find.byType(AppIcon)),
        );
        expect(headerIcon.glyph, AppGlyph.back);
        expect(headerIcon.size, 24);
        expect(headerIcon.color, expectedColor);
        expect(tester.getSize(headerBack).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(headerBack).height, greaterThanOrEqualTo(48));
        expect(tester.getSemantics(headerBack).label, expectedTooltip);

        // FamilyPageTopBar.
        final familyBack = find.byKey(const Key('family-back'));
        final familyIcon = tester.widget<AppIcon>(
          find.descendant(of: familyBack, matching: find.byType(AppIcon)),
        );
        expect(familyIcon.glyph, AppGlyph.back);
        expect(familyIcon.size, 24);
        expect(familyIcon.color, expectedColor);
        expect(tester.getSize(familyBack).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(familyBack).height, greaterThanOrEqualTo(48));
        expect(tester.getSemantics(familyBack).label, expectedTooltip);
        handle.dispose();
      });
    }
  }

  testWidgets('photo viewer AppBar keeps white slim back arrow and fullscreen dialog keeps close icon',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('en'), Locale('ne')],
      home: Builder(
        builder: (context) => Scaffold(
          body: Column(
            children: [
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(
                        backgroundColor: Colors.black,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
                ),
                child: const Text('Photo'),
              ),
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    fullscreenDialog: true,
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Dialog')),
                    ),
                  ),
                ),
                child: const Text('Dialog'),
              ),
            ],
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Photo'));
    await tester.pumpAndSettle();
    final photoBack = find.byType(BackButton);
    expect(photoBack, findsOneWidget);
    final photoIconFinder =
        find.descendant(of: photoBack, matching: find.byType(AppIcon));
    final photoPaint = tester.widget<CustomPaint>(
      find.descendant(of: photoIconFinder, matching: find.byType(CustomPaint)),
    );
    expect((photoPaint.painter as dynamic).color, Colors.white);
    Navigator.of(tester.element(photoBack)).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Dialog'));
    await tester.pumpAndSettle();
    expect(find.byType(CloseButton), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
  });
}
