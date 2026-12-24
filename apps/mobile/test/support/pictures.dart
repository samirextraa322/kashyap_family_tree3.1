import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

/// `--dart-define=UI_SNAPSHOT_DIR=…` writes 320 px pictures with 2x text.
const pictureDir = String.fromEnvironment('UI_SNAPSHOT_DIR');
const _captureKey = Key('picture-capture');

/// The four looks a changed page is checked in.
const looks = [
  (name: 'en-light', language: 'en', dark: false),
  (name: 'en-dark', language: 'en', dark: true),
  (name: 'ne-light', language: 'ne', dark: false),
  (name: 'ne-dark', language: 'ne', dark: true),
];

Future<void> loadFonts() async {
  await (FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
      .load();
  await (FontLoader('Mukta')
        ..addFont(rootBundle.load('assets/fonts/Mukta-Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-Medium.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-SemiBold.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-Bold.ttf')))
      .load();
  await (FontLoader('NotoSansDevanagari')
        ..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari.ttf')))
      .load();
}

/// A 320 px phone with text at twice the size.
Future<void> pumpSmall(WidgetTester tester, Widget home,
    {required String language,
    required bool dark,
    double height = 640,
    double width = 320,
    double scale = 2}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(RepaintBoundary(
    key: _captureKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      darkTheme: AppTheme.dark,
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale), disableAnimations: true),
          child: child!),
      home: home,
    ),
  ));
}

Future<void> picture(WidgetTester tester, String name) async {
  if (pictureDir.isEmpty) return;
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(pictureDir).create(recursive: true);
    await File('$pictureDir/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
