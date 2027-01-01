import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/unsent_words.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'native_session_test.dart' show MemorySessionStore;
import 'support/pictures.dart' show loadFonts;

Future<void> _open(WidgetTester tester, GenealogyApiService api,
    String language, Brightness brightness) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(MaterialApp(
    locale: Locale(language),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: AppTheme.forLanguage(brightness, nepali: language == 'ne'),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: const TextScaler.linear(2)),
      child: child!,
    ),
    home: CommunityCommentsScreen(api: api, post: const {
      'id': 'fictional-post',
      'content': 'Fictional family photo',
    }),
  ));
  await tester.pumpAndSettle();
}

class _BlockingDraftStore extends MemoryUnsentWordsStore {
  Completer<void>? gate;
  bool fail = false;

  @override
  Future<void> write(String value) async {
    final waiting = gate;
    if (waiting != null) {
      await waiting.future;
    }
    if (fail) {
      throw StateError('Fictional draft storage unavailable');
    }
    await super.write(value);
  }
}

GenealogyApiService _api(MockClient client, {UnsentWordsStore? drafts}) {
  return GenealogyApiService(
    sessionStore: MemorySessionStore(),
    unsentWordsStore: drafts ?? MemoryUnsentWordsStore(),
    client: client,
  )..setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': 'fictional-member'
        })))}.signature');
}

void main() {
  setUpAll(loadFonts);
  for (final language in ['en', 'ne']) {
    for (final brightness in Brightness.values) {
      final variant = '$language ${brightness.name}';
      for (final success in [false, true]) {
        for (final changedBeginning in [false, true]) {
          testWidgets(
              'WEEK-60-01 writable pending send keeps keyboard and new words '
              '$variant success=$success changedBeginning=$changedBeginning',
              (tester) async {
            final pending = Completer<http.Response>();
            var posts = 0;
            final api = _api(MockClient((request) async {
              if (request.method == 'POST') {
                posts++;
                expect((jsonDecode(request.body) as Map)['content'],
                    'Fictional reply');
                return pending.future;
              }
              return http.Response('{"items":[],"nextBefore":null}', 200);
            }));
            addTearDown(api.dispose);
            await _open(tester, api, language, brightness);
            await tester.enterText(find.byType(TextField), 'Fictional reply');
            await tester.pump();
            tester.testTextInput.log.clear();
            await tester.tap(find
                .byTooltip(language == 'ne' ? 'पठाउनुहोस्' : 'Send comment'));
            await tester.pump();
            expect(posts, 1);
            expect(tester.widget<TextField>(find.byType(TextField)).readOnly,
                isFalse);
            expect(tester.testTextInput.isRegistered, isTrue);
            expect(
                tester.testTextInput.log.where((call) => const {
                      'TextInput.clearClient',
                      'TextInput.setClient',
                      'TextInput.hide',
                    }.contains(call.method)),
                isEmpty);
            final typed = changedBeginning
                ? 'Changed fictional reply'
                : 'Fictional reply next words';
            await tester.enterText(find.byType(TextField), typed);
            pending.complete(http.Response('{}', success ? 200 : 503));
            await tester.pumpAndSettle();
            expect(tester.testTextInput.isRegistered, isTrue);
            expect(
                tester.testTextInput.log.where((call) => const {
                      'TextInput.clearClient',
                      'TextInput.setClient',
                      'TextInput.hide',
                    }.contains(call.method)),
                isEmpty);
            expect(
                tester
                    .widget<TextField>(find.byType(TextField))
                    .controller!
                    .text,
                success && !changedBeginning ? ' next words' : typed);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            await _open(tester, api, language, brightness);
            expect(
                tester
                    .widget<TextField>(find.byType(TextField))
                    .controller!
                    .text,
                success && !changedBeginning ? ' next words' : typed);
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            expect(posts, 1);
          });
        }
      }

      testWidgets(
          'WEEK-60-01 hanging or failing draft write does not hold up sending $variant',
          (tester) async {
        final drafts = _BlockingDraftStore()
          ..gate = Completer<void>()
          ..fail = true;
        var posts = 0;
        var loads = 0;
        final api = _api(
          MockClient((request) async {
            if (request.method == 'POST') {
              posts++;
              return http.Response('{}', 200);
            }
            loads++;
            return http.Response('{"items":[],"nextBefore":null}', 200);
          }),
          drafts: drafts,
        );
        addTearDown(api.dispose);
        await _open(tester, api, language, brightness);
        expect(loads, 1);
        await tester.enterText(find.byType(TextField), 'Fictional comment');
        await tester.pump();
        await tester.tap(
            find.byTooltip(language == 'ne' ? 'पठाउनुहोस्' : 'Send comment'));
        await tester.pumpAndSettle();
        expect(posts, 1);
        expect(loads, 2);
        expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            '');
        // Refresh button is not stuck disabled while draft storage hangs.
        final refresh = find.byKey(const ValueKey('refresh-comments'));
        final listScroll = find.descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable));
        await tester.scrollUntilVisible(refresh, 120, scrollable: listScroll);
        expect(tester.widget<TextButton>(refresh).onPressed, isNotNull);
        drafts.gate!.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });

      for (final available in [false, true]) {
        testWidgets(
            'WEEK-60-04 restores reply target and requires a choice if unavailable '
            '$variant available=$available', (tester) async {
          final sent = <Map>[];
          var showParent = true;
          final api = _api(MockClient((request) async {
            if (request.method == 'POST') {
              sent.add(jsonDecode(request.body) as Map);
              return http.Response('{}', 200);
            }
            return http.Response(
                jsonEncode({
                  'items': showParent
                      ? [
                          {
                            'id': 'fictional-parent',
                            'content': 'Fictional original answer'
                          }
                        ]
                      : [],
                  'nextBefore': null
                }),
                200);
          }));
          addTearDown(api.dispose);
          await _open(tester, api, language, brightness);
          final reply = find.widgetWithText(
              TextButton, language == 'ne' ? 'जवाफ' : 'Reply');
          final listScroll = find.descendant(
              of: find.byType(ListView), matching: find.byType(Scrollable));
          await tester.scrollUntilVisible(reply, 120, scrollable: listScroll);
          await tester.ensureVisible(reply);
          await tester.pumpAndSettle();
          await tester.tap(reply);
          await tester.enterText(
              find.byType(TextField), 'Fictional saved reply');
          // Disposal flushes text AND target before the debounce runs.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          showParent = available;
          await _open(tester, api, language, brightness);
          expect(
              tester.widget<TextField>(find.byType(TextField)).controller!.text,
              'Fictional saved reply');
          final send =
              find.byTooltip(language == 'ne' ? 'पठाउनुहोस्' : 'Send comment');
          if (!available) {
            expect(
                find.text(language == 'ne'
                    ? 'जवाफ दिन खोजेको टिप्पणी उपलब्ध छैन।'
                    : 'The comment you were replying to is unavailable.'),
                findsOneWidget);
            expect(
                tester
                    .widget<IconButton>(find.byWidgetPredicate((widget) =>
                        widget is IconButton &&
                        widget.tooltip ==
                            (language == 'ne' ? 'पठाउनुहोस्' : 'Send comment')))
                    .onPressed,
                isNull);
            final choose = find.text(language == 'ne'
                ? 'नयाँ टिप्पणी बनाउनुहोस्'
                : 'Make this a new comment');
            tester.testTextInput.hide();
            await tester.ensureVisible(choose);
            await tester.tap(choose);
            await tester.pumpAndSettle();
          }
          await tester.ensureVisible(send);
          await tester.tap(send);
          await tester.pumpAndSettle();
          expect(sent.single['parentCommentId'],
              available ? 'fictional-parent' : isNull);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        });
      }

      testWidgets(
          'WEEK-60-02 retry and read new answers without leaving $variant',
          (tester) async {
        var loads = 0;
        final api = _api(MockClient((request) async {
          loads++;
          if (loads == 1) {
            return http.Response('{"message":"Unavailable"}', 503);
          }
          return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'fictional-answer',
                    'content': loads == 2
                        ? 'Fictional first answer'
                        : 'Fictional new answer'
                  },
                ],
                'nextBefore': null,
              }),
              200);
        }));
        addTearDown(api.dispose);
        await _open(tester, api, language, brightness);
        final refresh = find.byKey(const ValueKey('refresh-comments'));
        final listScroll = find.descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable));
        // v59 has no retry/refresh control, even after an initial failure.
        expect(refresh, findsOneWidget);
        expect(
            find.text(language == 'ne'
                ? 'टिप्पणी फेरि लोड गर्नुहोस्'
                : 'Refresh comments'),
            findsOneWidget);
        await tester.enterText(
            find.byType(TextField), 'Fictional unsent words');
        await tester.pump();
        tester.testTextInput.hide();
        await tester.ensureVisible(refresh);
        await tester.pumpAndSettle();
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(loads, 2);
        final firstAnswer = find.text('Fictional first answer');
        await tester.scrollUntilVisible(firstAnswer, 120,
            scrollable: listScroll);
        await tester.ensureVisible(firstAnswer);
        await tester.pumpAndSettle();
        expect(firstAnswer, findsOneWidget);
        await tester.scrollUntilVisible(refresh, 120, scrollable: listScroll);
        await tester.ensureVisible(refresh);
        await tester.pumpAndSettle();
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(loads, 3);
        final newAnswer = find.text('Fictional new answer');
        await tester.scrollUntilVisible(newAnswer, -120,
            scrollable: listScroll);
        await tester.ensureVisible(newAnswer);
        await tester.pumpAndSettle();
        expect(newAnswer, findsOneWidget);
        expect(find.text('Fictional unsent words'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });
    }
  }
}
