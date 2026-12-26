import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/cultural_content_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/home/home_feed_builder.dart';
import 'package:kashyap_mobile/screens/our_roots_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/article_photo.dart';

import 'support/gallery_api.dart';
import 'support/our_roots_api.dart';

final Uint8List _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=');

Widget _app(Widget home, {String locale = 'en', double scale = 1}) => MaterialApp(
      theme: AppTheme.dark,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: home,
    );

OurRootsApi _api({Uint8List? picture}) {
  final api = OurRootsApi(
      fixture: GalleryFixture(
          nepali: false, homeScenario: GalleryHomeScenario.birthdayTomorrow))
    ..picture = picture;
  addTearDown(api.dispose);
  return api;
}

void _tall(WidgetTester tester, {double width = 390}) {
  tester.view.physicalSize = Size(width, 5000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('A row shows the small picture; without one it keeps no gap',
      (tester) async {
    _tall(tester);
    final api = _api(picture: _png);
    for (final page in [
      OurRootsScreen(api: api),
      CulturalContentScreen(apiService: api),
    ]) {
      await tester.pumpWidget(_app(page));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('article-thumb-learn-gotra')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('article-thumb-learn-dashain')),
          findsNothing);
      if (page is OurRootsScreen) {
        expect(tester.getTopLeft(find.text('Dashain')).dx,
            tester.getTopLeft(find.text('What is a gotra?')).dx);
      } else {
        expect(tester.getTopLeft(find.text('Dashain')).dx,
            lessThan(tester.getTopLeft(find.text('What is a gotra?')).dx));
      }
    }
    // Lists never fetch the large one, and nothing is fetched twice.
    expect(api.picturesAsked,
        unorderedEquals(['learn-gotra thumbnail', 'poem thumbnail']));
  });

  testWidgets('The open article has the picture, its words and who took it',
      (tester) async {
    _tall(tester);
    final handle = tester.ensureSemantics();
    final api = _api(picture: _png);
    await tester.pumpWidget(_app(CulturalContentScreen(apiService: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('What is a gotra?'));
    await tester.pumpAndSettle();
    expect(find.byType(ArticlePicture), findsOneWidget);
    expect(find.bySemanticsLabel('A temple on a hill'), findsOneWidget);
    expect(find.text('Photo: Test Photographer'), findsOneWidget);
    expect(api.picturesAsked, contains('learn-gotra display'));
    handle.dispose();
  });

  testWidgets('An article without a picture has no space for one',
      (tester) async {
    _tall(tester);
    await tester.pumpWidget(
        _app(CulturalContentScreen(apiService: _api(picture: _png))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dashain'));
    await tester.pumpAndSettle();
    expect(find.byType(ArticlePicture), findsNothing);
    expect(find.textContaining('Photo:'), findsNothing);
  });

  testWidgets('A picture that fails says so, and the article still reads',
      (tester) async {
    _tall(tester);
    final api = _api();
    await tester.pumpWidget(_app(CulturalContentScreen(apiService: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('What is a gotra?'));
    await tester.pumpAndSettle();
    expect(find.text('The picture did not load.'), findsOneWidget);
    expect(find.text('A sample article.'), findsOneWidget);
    api.picture = _png;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('The picture did not load.'), findsNothing);
    expect(find.text('Photo: Test Photographer'), findsOneWidget);
  });

  testWidgets('The Home card shows it small', (tester) async {
    _tall(tester);
    final api = _api(picture: _png);
    final articles = parseCultureArticles(
        await api.requestJson('/cultural/content/published'));
    await tester.pumpWidget(_app(Material(
        child: HomeCultureCard(
            api: api, article: articles.first, onRead: () {}))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('article-thumb-poem')), findsOneWidget);
    expect(api.picturesAsked, ['poem thumbnail']);
  });

  for (final locale in ['en', 'ne']) {
    testWidgets('Fits a small phone with big text, $locale', (tester) async {
      _tall(tester, width: 320);
      final api = _api(picture: _png);
      await tester.pumpWidget(_app(CulturalContentScreen(apiService: api),
          locale: locale, scale: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('culture-learn-gotra')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  test('A description written in both languages is read in one', () {
    const both = 'डाँडाको मन्दिर / A temple on a hill';
    expect(pictureWords(both, nepali: true), 'डाँडाको मन्दिर');
    expect(pictureWords(both, nepali: false), 'A temple on a hill');
    for (final other in ['Father / mother', 'मन्दिर', 'मन्दिर / घर', '']) {
      expect(pictureWords(other, nepali: true), other);
    }
  });
}
