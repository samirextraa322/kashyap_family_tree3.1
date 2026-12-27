import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:kashyap_mobile/widgets/look/app_logo.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'support/pictures.dart';

void main() {
  setUpAll(loadFonts);
  testWidgets(
      'NEXT-51 main tab titles share 24 bold, Home is 28 with a 44 logo',
      (tester) async {
    await pumpSmall(
        tester,
        const Scaffold(
            body: Column(children: [
          AppLogo.brand(),
          PageTitle('Family tree', showLogo: true, compact: true),
          PageTitle('Events', showLogo: true),
          PageTitle('Community', showLogo: true),
          PageTitle('My profile', showLogo: true),
        ])),
        language: 'en',
        dark: false,
        width: 390,
        scale: 1);
    expect(
        tester
            .widget<Text>(find.byKey(const Key('home-brand-word')))
            .style!
            .fontSize,
        28);
    expect(tester.widget<AppLogo>(find.byType(AppLogo).first).size, 44);
    for (final title in ['Family tree', 'Events', 'Community', 'My profile']) {
      final style = tester.widget<Text>(find.text(title)).style!;
      expect(style.fontSize, 24);
      expect(style.fontWeight, FontWeight.w700);
    }
  });

  testWidgets('NEXT-51 large text keeps brand and three actions on one row',
      (tester) async {
    for (final language in ['en', 'ne']) {
      await pumpSmall(
          tester,
          const Scaffold(
              body: PageHeader(
            actions: [
              IconButton(onPressed: null, icon: Icon(Icons.search)),
              IconButton(onPressed: null, icon: Icon(Icons.notifications)),
              IconButton(onPressed: null, icon: Icon(Icons.chat)),
            ],
            child: AppLogo.brand(),
          )),
          language: language,
          dark: false,
          width: 320,
          height: 640,
          scale: 2);
      expect(tester.getTopLeft(find.byKey(const Key('home-brand'))).dy,
          lessThan(tester.getBottomLeft(find.byType(IconButton).first).dy));
      expect(tester.getSize(find.byType(PageHeader)).height,
          lessThanOrEqualTo(122));
      expect(tester.takeException(), isNull);
    }
  });

  for (final look in [
    (name: 'en-light', language: 'en', dark: false, width: 390.0, scale: 1.0),
    (name: 'ne-dark', language: 'ne', dark: true, width: 390.0, scale: 1.0),
    (name: '320-2x', language: 'en', dark: false, width: 320.0, scale: 2.0),
    (
      name: 'ne-dark-320-2x',
      language: 'ne',
      dark: true,
      width: 320.0,
      scale: 2.0
    ),
  ]) {
    testWidgets('NEXT-51 five headers side by side ${look.name}',
        (tester) async {
      final key = GlobalKey();
      final ne = look.language == 'ne';
      final titles = ne
          ? ['वंशज', 'वंशवृक्ष', 'कार्यक्रम', 'समुदाय', 'मेरो प्रोफाइल']
          : ['Bansaj', 'Family tree', 'Events', 'Community', 'My profile'];
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(look.width * 5, 300);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: AppTheme.forLanguage(
            look.dark ? Brightness.dark : Brightness.light,
            nepali: ne),
        home: RepaintBoundary(
            key: key,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (var i = 0; i < 5; i++)
                SizedBox(
                    width: look.width,
                    child: MediaQuery(
                        data: MediaQueryData(
                            size: Size(look.width, 740),
                            textScaler: TextScaler.linear(look.scale)),
                        child: Builder(
                            builder: (context) => Localizations.override(
                                context: context,
                                locale: Locale(look.language),
                                child: PageHeader(
                                    compact: i == 1,
                                    actions: [
                                      for (var j = 0; j < (i == 0 ? 3 : 0); j++)
                                        IconButton(
                                            onPressed: () {},
                                            icon: const Icon(Icons.circle))
                                    ],
                                    child: i == 0
                                        ? const AppLogo.brand()
                                        : PageTitle(titles[i],
                                            showLogo: true,
                                            compact: i == 1,
                                            subtitle:
                                                ne ? 'परिवार' : 'Family')))))),
            ])),
      ));
      await tester.pumpAndSettle();
      final logos = find.byType(AppLogo);
      final firstTop = tester.getTopLeft(logos.first).dy;
      for (var i = 1; i < 5; i++) {
        // Non-brand emblems are centered inside the same 44 px first line.
        expect(tester.getTopLeft(logos.at(i)).dy, firstTop + 2);
      }
      expect(find.byType(IconButton), findsNWidgets(3));
      expect(tester.takeException(), isNull);
      const directory = String.fromEnvironment('NEXT51_PICTURES');
      if (directory.isNotEmpty) {
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final bytes =
                await image.toByteData(format: ui.ImageByteFormat.png);
            Directory(directory).createSync(recursive: true);
            File('$directory/headers-${look.name}.png')
                .writeAsBytesSync(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
    });
  }
}
