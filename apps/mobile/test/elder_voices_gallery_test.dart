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
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/elder_stories.dart';

import 'support/fake_voice_audio.dart';

const _outDir = String.fromEnvironment('ELDER_VOICES_OUT');
const _captureKey = Key('elder-voices-capture');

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

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

String _token(String sub) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': sub})))}.s';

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
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2.0));
  final data = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  image?.dispose();
  if (data == null) return;
  final file = File('$_outDir/$name.png');
  await tester.runAsync(() async {
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data.buffer.asUint8List());
  });
}

void _size(WidgetTester tester, double w, double h) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(w, h);
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(() async {
    if (_outDir.isNotEmpty) await _loadFonts();
  });

  testWidgets('captures elder question card in en/ne, light/dark, and 320px 2x', (tester) async {
    for (final (name, locale, dark, w, scale) in [
      ('01-chat-question-en-light', 'en', false, 390.0, 1.0),
      ('02-chat-question-ne-light', 'ne', false, 390.0, 1.0),
      ('03-chat-question-en-dark', 'en', true, 390.0, 1.0),
      ('04-chat-question-320-2x-ne', 'ne', false, 320.0, 2.0),
    ]) {
      _size(tester, w, 700);
      await tester.pumpWidget(_shell(
        Scaffold(
          appBar: AppBar(title: Text(locale == 'ne' ? 'सीता' : 'Sita')),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ElderQuestionChatCard(
              messageId: 'q1',
              questionText: locale == 'ne'
                  ? 'तपाईं सानो हुँदा कुन खेल सबैभन्दा मन पर्थ्यो?'
                  : 'Which game did you like best when you were small?',
              answeredByMe: false,
              voiceAvailable: true,
              onAnswerByVoice: () {},
              onWrite: () {},
            ),
          ),
        ),
        locale: locale,
        dark: dark,
        textScale: scale,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, name);
    }
  });

  testWidgets('captures keep answer sheet in en/ne, light/dark, and 320px 2x', (tester) async {
    for (final (name, locale, dark, w, scale) in [
      ('05-keep-sheet-en-light', 'en', false, 390.0, 1.0),
      ('06-keep-sheet-ne-light', 'ne', false, 390.0, 1.0),
      ('07-keep-sheet-en-dark', 'en', true, 390.0, 1.0),
      ('08-keep-sheet-320-2x-en', 'en', false, 320.0, 2.0),
    ]) {
      _size(tester, w, 780);
      final api = GenealogyApiService(
        baseUrl: 'http://test',
        client: MockClient((_) async => _json({})),
      )..setAuthToken(_token('elder-1'));
      await tester.pumpWidget(_shell(
        Scaffold(
          key: ValueKey('keep-$name'),
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showElderKeepAnswerSheet(
                  context: context,
                  api: api,
                  answerMessageId: 'a1',
                  askerName: locale == 'ne' ? 'सीता' : 'Sita',
                  boundAccountId: 'elder-1',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        locale: locale,
        dark: dark,
        textScale: scale,
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, name);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      api.dispose();
    }
  });

  testWidgets('captures Stories section and Home story card in en/ne light/dark', (tester) async {
    for (final (name, locale, dark, canManage) in [
      ('09-person-stories-elder-en-light', 'en', false, true),
      ('10-person-stories-elder-ne-dark', 'ne', true, true),
      ('11-person-stories-relative-en-light', 'en', false, false),
    ]) {
      _size(tester, 390, 760);
      final api = GenealogyApiService(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path == '/elder-answers/person/p-1') {
            return _json({
              'canManage': canManage,
              'items': [
                {
                  'id': 's1',
                  'questionId': 'q1',
                  'questionNepali': 'तपाईं सानो हुँदा कुन खेल सबैभन्दा मन पर्थ्यो?',
                  'questionEnglish': 'Which game did you like best when you were small?',
                  'elderPersonId': 'p-1',
                  'elderNameNepali': 'आमा',
                  'elderNameEnglish': 'Aama',
                  'kind': 'VOICE',
                  'audio': {'durationSeconds': 42, 'url': '/elder-answers/s1/audio-signed?v=1', 'expiresAt': '2026-12-25T04:00:00Z'},
                  'audience': 'IMMEDIATE_FAMILY',
                  'keptAt': '2026-12-25T03:00:00Z',
                  'isMine': canManage,
                  'canManage': canManage,
                },
                {
                  'id': 's2',
                  'questionId': 'q2',
                  'questionNepali': 'तपाईं कुन विद्यालयमा पढ्नुभयो?',
                  'questionEnglish': 'Where did you go to school?',
                  'elderPersonId': 'p-1',
                  'elderNameNepali': 'आमा',
                  'elderNameEnglish': 'Aama',
                  'kind': 'TEXT',
                  'text': locale == 'ne'
                      ? 'हामी पैदल हिँडेर नजिकको विद्यालय जान्थ्यौं।'
                      : 'We walked together to the school near the river.',
                  'audience': 'RELATIVES',
                  'keptAt': '2026-12-24T03:00:00Z',
                  'isMine': canManage,
                  'canManage': canManage,
                },
              ],
            });
          }
          return _json({});
        }),
      )..setAuthToken(_token('elder-1'));
      await tester.pumpWidget(_shell(
        Scaffold(
          appBar: AppBar(title: Text(locale == 'ne' ? 'आमा' : 'Aama')),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: PersonStoriesSection(
              key: ValueKey('stories-$name'),
              api: api,
              personId: 'p-1',
              voiceAudio: FakeVoiceAudio(),
            ),
          ),
        ),
        locale: locale,
        dark: dark,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, name);
      api.dispose();
    }

    for (final (name, locale, dark) in [
      ('12-home-story-card-en-light', 'en', false),
      ('13-home-story-card-ne-dark', 'ne', true),
    ]) {
      _size(tester, 390, 520);
      final api = GenealogyApiService(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path == '/elder-answers/home') {
            return _json({
              'answer': {
                'id': 's1',
                'questionId': 'q1',
                'questionNepali': 'तपाईं सानो हुँदा कुन खेल सबैभन्दा मन पर्थ्यो?',
                'questionEnglish': 'Which game did you like best when you were small?',
                'elderPersonId': 'p-1',
                'elderNameNepali': 'आमा',
                'elderNameEnglish': 'Aama',
                'kind': 'VOICE',
                'audio': {'durationSeconds': 42, 'url': '/elder-answers/s1/audio-signed?v=1', 'expiresAt': '2026-12-25T04:00:00Z'},
                'audience': 'RELATIVES',
                'keptAt': '2026-12-25T03:00:00Z',
                'isMine': false,
                'canManage': false,
              },
            });
          }
          return _json({});
        }),
      )..setAuthToken(_token('sita-1'));
      await tester.pumpWidget(_shell(
        Scaffold(
          appBar: AppBar(title: Text(locale == 'ne' ? 'गृह पृष्ठ' : 'Home')),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: HomeElderStoryCard(
              key: ValueKey('home-$name'),
              api: api,
              viewerPersonId: 'p-sita',
              voiceAudio: FakeVoiceAudio(),
            ),
          ),
        ),
        locale: locale,
        dark: dark,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, name);
      api.dispose();
    }
  });

  testWidgets('captures Settings with Following and conditional Extra sign-in check', (tester) async {
    for (final (name, eligible) in [
      ('14-settings-member-en-light', false),
      ('15-settings-admin-en-light', true),
    ]) {
      _size(tester, 390, 920);
      final api = GenealogyApiService(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path == '/auth/mfa/status') {
            return _json({'required': false, 'eligible': eligible, 'enrolled': false, 'verified': false, 'generation': 0});
          }
          return _json({});
        }),
      )..setAuthToken(_token(eligible ? 'admin-1' : 'member-1'));
      await tester.pumpWidget(_shell(SettingsScreen(key: ValueKey('settings-$name'), api: api), locale: 'en'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, name);
      api.dispose();
    }
  });
}
