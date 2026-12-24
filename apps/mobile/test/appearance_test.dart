import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/appearance.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore;
import 'support/gallery_api.dart';

GenealogyApiService _api() => GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((request) async => http.Response(
          jsonEncode(<String, dynamic>{}), 404,
          headers: {'content-type': 'application/json'})),
    );

ThemeData _shownTheme(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(Scaffold).first));

Future<GenealogyApiService> _pumpApp(WidgetTester tester,
    {String? saved, List<String>? writes}) async {
  final api = _api();
  addTearDown(api.dispose);
  await tester.pumpWidget(KashyapApp(
    apiService: api,
    loadSavedLanguage: () async => 'en',
    loadSavedTheme: () async => saved,
    saveTheme: (mode) async => writes?.add(mode),
  ));
  await tester.pumpAndSettle();
  return api;
}

void _phoneIs(WidgetTester tester, Brightness brightness) {
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
}

void main() {
  testWidgets('with nothing saved the app follows the phone, live',
      (tester) async {
    _phoneIs(tester, Brightness.dark);
    await _pumpApp(tester);
    expect(_shownTheme(tester).brightness, Brightness.dark);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(_shownTheme(tester).brightness, Brightness.light);
  });

  testWidgets('a saved choice wins over the phone and survives sign-out',
      (tester) async {
    _phoneIs(tester, Brightness.light);
    final api = await _pumpApp(tester, saved: 'dark');
    expect(_shownTheme(tester).brightness, Brightness.dark);
    expect(_shownTheme(tester).extension<AppColors>(), AppColors.dark);

    api.onSessionExpired!();
    await tester.pumpAndSettle();
    expect(_shownTheme(tester).brightness, Brightness.dark);
  });

  testWidgets('a choice is applied at once and saved', (tester) async {
    _phoneIs(tester, Brightness.light);
    final writes = <String>[];
    await _pumpApp(tester, writes: writes);
    final scope = AppearanceScope.maybeOf(
        tester.element(find.byType(Scaffold).first))!;
    scope.onSelected(ThemeMode.dark);
    await tester.pumpAndSettle();
    expect(_shownTheme(tester).brightness, Brightness.dark);
    expect(writes, ['dark']);
  });

  for (final (code, heading, labels) in const [
    ('en', 'Appearance', ['Same as phone', 'Light', 'Dark']),
    ('ne', 'रूप', ['फोन अनुसार', 'उज्यालो', 'अँध्यारो']),
  ]) {
    testWidgets('Settings offers the three looks in one language ($code)',
        (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final chosen = <ThemeMode>[];
      final api = GalleryApi(
          fixture: GalleryFixture(nepali: code == 'ne'), signedIn: true);
      addTearDown(api.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark,
        locale: Locale(code),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: AppearanceScope(
              mode: ThemeMode.system, onSelected: chosen.add, child: child!),
        ),
        home: SettingsScreen(api: api, onLanguageSelected: (_) {}),
      ));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text(labels.last), 120);
      expect(find.text(heading), findsOneWidget);
      for (final label in labels) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.ensureVisible(find.text(labels.last));
      await tester.pumpAndSettle();
      await tester.tap(find.text(labels.last));
      expect(chosen, [ThemeMode.dark]);
      expect(tester.takeException(), isNull);
    });
  }
}
