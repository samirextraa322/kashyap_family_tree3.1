import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/account_deletion_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/content_report_dialog.dart';
import 'package:kashyap_mobile/widgets/voice_message.dart';

const _outDir = String.fromEnvironment('PLAY_READY_OUT');
const _captureKey = Key('play-ready-capture');

Future<void> _loadFonts() async {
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

Widget _shell(Widget child, {required String locale, bool dark = false, double textScale = 1.0}) =>
    RepaintBoundary(
      key: _captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.theme,
        darkTheme: AppTheme.dark,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: true,
          ),
          child: inner!,
        ),
        home: child,
      ),
    );

Future<void> _savePng(WidgetTester tester, String name) async {
  if (_outDir.isEmpty) return;
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1.0));
  final byteData =
      await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  final file = File('$_outDir/$name.png');
  await tester.runAsync(() async {
    await file.parent.create(recursive: true);
    await file.writeAsBytes(byteData!.buffer.asUint8List());
  });
}

http.Response _json(Object value) =>
    http.Response(jsonEncode(value), 200, headers: {'content-type': 'application/json'});

void main() {
  setUpAll(() async {
    if (_outDir.isNotEmpty) await _loadFonts();
  });

  testWidgets('captures Settings, Delete Account, Mic Notice, and Report Dialog', (tester) async {
    if (_outDir.isEmpty) return;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final api = GenealogyApiService(client: MockClient((r) async {
      if (r.url.path.endsWith('/capabilities')) return _json({'publicHelpEmail': null});
      return _json({});
    }))..setAuthToken('fictional');
    addTearDown(api.dispose);

    // 1. Settings (light EN, 390x844)
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(_shell(SettingsScreen(api: api), locale: 'en'));
    await tester.pumpAndSettle();
    await _savePng(tester, 'settings-en-light');

    // 2. Delete account (light EN, 390x844)
    await tester.pumpWidget(_shell(AccountDeletionScreen(api: api), locale: 'en'));
    await tester.pumpAndSettle();
    await _savePng(tester, 'delete-account-en-light');

    // 3. Delete account (dark NE, 320x740 at 1.6x text to inspect legibility)
    tester.view.physicalSize = const Size(320, 740);
    await tester.pumpWidget(_shell(AccountDeletionScreen(api: api), locale: 'ne', dark: true, textScale: 1.6));
    await tester.pumpAndSettle();
    await _savePng(tester, 'delete-account-ne-dark');

    // 4. Mic notice (light NE, 390x844)
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(_shell(
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => confirmMicrophoneOnce(context, alreadyAsked: () async => false),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      locale: 'ne',
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await _savePng(tester, 'mic-notice-ne-light');
  });

  testWidgets('captures Report Dialog', (tester) async {
    if (_outDir.isEmpty) return;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    // 5. Report dialog (light EN, 390x844)
    await tester.pumpWidget(_shell(
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => askContentReportReason(
                context,
                titleNe: 'कार्यक्रम रिपोर्ट गर्नुहोस्',
                titleEn: 'Report event',
                hintNe: 'के समस्या भयो छोटकरीमा लेख्नुहोस्।',
                hintEn: 'Briefly explain the problem. A moderator will review it.',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      locale: 'en',
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await _savePng(tester, 'report-event-en-light');
  });
}
