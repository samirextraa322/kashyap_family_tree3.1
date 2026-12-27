import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

/// The one place in the app where the language is chosen.
Future<void> openSettings(WidgetTester tester) async {
  final settings = find.byKey(const ValueKey('profile-settings'));
  await tester.scrollUntilVisible(settings, 200,
      scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(settings);
  await tester.pumpAndSettle();
}

void main() {
  GenealogyApiService mockAppApi() => GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          switch (request.url.path) {
            case '/auth/mfa/status':
              return jsonResponse({
                'required': false,
                'verified': true,
                'enrolled': false,
                'eligible': false,
              });
            case '/profile/me':
              return jsonResponse({
                'id': 'fictional-user-1',
                'personId': null,
                'isPhoneVerified': false,
                'phoneNumber': '',
                'person': <String, dynamic>{},
                'onboarding': {
                  'required': false,
                  'completed': true,
                  'familyStatus': 'UNLINKED',
                },
              });
            case '/genealogy/search':
              return jsonResponse({'items': <dynamic>[]});
            case '/calendar/events':
              return jsonResponse(<dynamic>[]);
            case '/notifications/broadcasts':
              return jsonResponse(<dynamic>[]);
            default:
              return jsonResponse({'message': 'Unexpected path'}, 404);
          }
        }),
      );

  testWidgets('a chosen language is remembered for phone alerts', (tester) async {
    final chosen = mockAppApi(), untouched = mockAppApi();
    addTearDown(chosen.dispose);
    addTearDown(untouched.dispose);
    await tester.pumpWidget(KashyapApp(
        key: const ValueKey('untouched'),
        initialToken: 'synthetic-token',
        apiService: untouched,
        loadSavedLanguage: () async => null));
    await tester.pumpAndSettle();
    expect(untouched.pushLanguage, isNull);
    await tester.pumpWidget(KashyapApp(
        key: const ValueKey('chosen'),
        initialToken: 'synthetic-token',
        apiService: chosen,
        loadSavedLanguage: () async => 'ne'));
    await tester.pumpAndSettle();
    expect(chosen.pushLanguage, 'ne');
  });

  testWidgets('switching language on the Profile tab updates text both ways',
      (tester) async {
    String? savedLanguage;
    final api = mockAppApi();
    addTearDown(api.dispose);

    await tester.pumpWidget(KashyapApp(
      initialToken: 'synthetic-token',
      apiService: api,
      loadSavedLanguage: () async => savedLanguage,
      saveLanguage: (code) async => savedLanguage = code,
    ));
    await tester.pumpAndSettle();

    // Default without saved choice is English.
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('प्रोफाइल'), findsNothing);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();

    expect(find.text('My profile'), findsOneWidget);

    final neChip = find.byKey(const ValueKey('settings-language-ne'));
    final enChip = find.byKey(const ValueKey('settings-language-en'));
    await openSettings(tester);
    await tester.scrollUntilVisible(
      neChip,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(neChip);
    await tester.pumpAndSettle();

    expect(find.text('Language'), findsOneWidget);
    expect(find.text('भाषा'), findsNothing);

    // Both language options always stay in their own language.
    expect(find.descendant(of: neChip, matching: find.text('नेपाली')),
        findsOneWidget);
    expect(find.descendant(of: enChip, matching: find.text('English')),
        findsOneWidget);

    // Switch English -> Nepali.
    await tester.tap(neChip);
    await tester.pumpAndSettle();
    expect(savedLanguage, 'ne');
    expect(find.text('सेटिङ'), findsOneWidget);
    expect(find.text('Settings'), findsNothing);
    expect(find.text('भाषा'), findsOneWidget);
    expect(find.text('Language'), findsNothing);

    // Switch Nepali -> English.
    await tester.tap(enChip);
    await tester.pumpAndSettle();
    expect(savedLanguage, 'en');
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('सेटिङ'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('saved language choice is restored after restart',
      (tester) async {
    String? savedLanguage;
    final firstApi = mockAppApi();
    addTearDown(firstApi.dispose);

    await tester.pumpWidget(KashyapApp(
      initialToken: 'synthetic-token',
      apiService: firstApi,
      loadSavedLanguage: () async => savedLanguage,
      saveLanguage: (code) async => savedLanguage = code,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    final neChip = find.byKey(const ValueKey('settings-language-ne'));
    await openSettings(tester);
    await tester.scrollUntilVisible(
      neChip,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(neChip);
    await tester.pumpAndSettle();
    expect(savedLanguage, 'ne');

    // Simulate app restart with a fresh KashyapApp instance.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final secondApi = mockAppApi();
    addTearDown(secondApi.dispose);
    await tester.pumpWidget(KashyapApp(
      initialToken: 'synthetic-token',
      apiService: secondApi,
      loadSavedLanguage: () async => savedLanguage,
      saveLanguage: (code) async => savedLanguage = code,
    ));
    await tester.pumpAndSettle();

    expect(find.text('प्रोफाइल'), findsOneWidget);
    expect(find.text('Profile'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'without saved choice, app follows device language and falls back to English',
      (tester) async {
    // Locale resolution reads the device's preferred list, not only `locale`.
    tester.platformDispatcher.localesTestValue = const [Locale('ne', 'NP')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    final neApi = mockAppApi();
    addTearDown(neApi.dispose);
    await tester.pumpWidget(KashyapApp(
      initialToken: 'synthetic-token',
      apiService: neApi,
      loadSavedLanguage: () async => null,
      saveLanguage: (_) async {},
    ));
    await tester.pumpAndSettle();
    expect(find.text('प्रोफाइल'), findsOneWidget);
    expect(find.text('Profile'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'FR')];
    final frApi = mockAppApi();
    addTearDown(frApi.dispose);
    await tester.pumpWidget(KashyapApp(
      initialToken: 'synthetic-token',
      apiService: frApi,
      loadSavedLanguage: () async => null,
      saveLanguage: (_) async {},
    ));
    await tester.pumpAndSettle();
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('प्रोफाइल'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('lib string literals do not mix Devanagari with parenthesised English',
      () {
    final libDir = Directory('lib');
    expect(libDir.existsSync(), isTrue,
        reason: 'Run tests from apps/mobile so lib/ resolves.');
    final devanagari = RegExp(r'[\u0900-\u097F]');
    final parenthesisedEnglish =
        RegExp(r"\([A-Za-z][A-Za-z0-9\s,.;:!?\-/’']+\)");
    final literalPattern =
        RegExp(r'''(?:'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*")''');
    final interpolation = RegExp(r'\$\{[^}]*\}|\$[A-Za-z_][A-Za-z0-9_]*');

    final violations = <String>[];
    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final normalized = entity.path.replaceAll('\\', '/');
      if (normalized.contains('/dev_preview/')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (line.trimLeft().startsWith('//')) continue;
        for (final match in literalPattern.allMatches(line)) {
          final raw = match.group(0)!;
          // Two words the owner keeps beside the Nepali: what the mail app
          // calls its folder, and the kind of file the family book is.
          final cleaned = raw
              .replaceAll(interpolation, '')
              .replaceAll('(Spam)', '')
              .replaceAll('(PDF)', '');
          if (devanagari.hasMatch(cleaned) &&
              parenthesisedEnglish.hasMatch(cleaned)) {
            violations.add('$normalized:${i + 1}: $raw');
          }
        }
      }
    }

    expect(violations, isEmpty,
        reason: 'Found mixed Devanagari and parenthesised English:\n'
            '${violations.join('\n')}');
  });
}
