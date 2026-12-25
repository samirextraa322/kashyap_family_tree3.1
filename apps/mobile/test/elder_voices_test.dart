import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/home/elder_question_source.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/chat_outbox.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_features.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/elder_stories.dart';

import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'support/fake_voice_audio.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

String _token(String sub) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': sub})))}.s';

Widget _app(Widget home, {String locale = 'en', bool dark = false, double scale = 1.0, double width = 390}) =>
    MediaQuery(
      data: MediaQueryData(
        size: Size(width, 844),
        textScaler: TextScaler.linear(scale),
      ),
      child: MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.theme,
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: home,
      ),
    );

class _FailingOutboxStore implements ChatOutboxStore {
  @override
  Future<void> clear() async {}
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {
    throw StateError('disk full');
  }
}

void main() {
  testWidgets('Elder sees the weekly question card with Answer by voice and Write; asker does not', (tester) async {
    final chat = FakeChatConnection();
    final api = ChatTestApi(
      chat,
      MockClient((r) async => _json({'id': 'm-new'}, 201)),
    )..caps = const Capabilities(chatVoiceMessages: true);
    api.setAuthToken(_token('elder-id'));
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(ChatConversationScreen(
      api: api,
      conversation: const {'id': conversation, 'type': 'DIRECT', 'partnerName': 'Sita', 'isParticipant': true},
      userId: 'elder-id',
      voiceAudio: FakeVoiceAudio(),
    )));
    await tester.pump();
    chat.events.add({
      'type': 'snapshot',
      'conversationId': conversation,
      'typingUserIds': <String>[],
      'messages': [
        {
          'id': 'q-msg-1',
          'senderUserId': 'sita-id',
          'sequence': 1,
          'content': 'Which game did you like best when you were small?',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
          'question': {
            'id': 'q-1',
            'textNepali': 'तपाईं सानो हुँदा कुन खेल सबैभन्दा मन पर्थ्यो?',
            'textEnglish': 'Which game did you like best when you were small?',
            'answeredByMe': false,
          },
        },
      ],
    });
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('elder-question-card-q-msg-1')), findsOneWidget);
    expect(find.text('Answer by voice'), findsOneWidget);
    expect(find.text('Write'), findsOneWidget);

    // Tear down before opening as the asker.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));

    final chatAsker = FakeChatConnection();
    final apiAsker = ChatTestApi(
      chatAsker,
      MockClient((r) async => _json({'id': 'm-new'}, 201)),
    )..caps = const Capabilities(chatVoiceMessages: true);
    apiAsker.setAuthToken(_token('sita-id'));
    addTearDown(apiAsker.dispose);

    await tester.pumpWidget(_app(ChatConversationScreen(
      api: apiAsker,
      conversation: const {'id': conversation, 'type': 'DIRECT', 'partnerName': 'Aama', 'isParticipant': true},
      userId: 'sita-id',
      voiceAudio: FakeVoiceAudio(),
    )));
    await tester.pump();
    chatAsker.events.add({
      'type': 'snapshot',
      'conversationId': conversation,
      'typingUserIds': <String>[],
      'messages': [
        {
          'id': 'q-msg-1',
          'senderUserId': 'sita-id',
          'sequence': 1,
          'content': 'Which game did you like best when you were small?',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
          'question': {
            'id': 'q-1',
            'textNepali': 'तपाईं सानो हुँदा कुन खेल सबैभन्दा मन पर्थ्यो?',
            'textEnglish': 'Which game did you like best when you were small?',
          },
        },
      ],
    });
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('elder-question-card-q-msg-1')), findsNothing);
    expect(find.text('Answer by voice'), findsNothing);
  });

  testWidgets('Failed voice save keeps the recording on screen', (tester) async {
    final chat = FakeChatConnection();
    final voice = FakeVoiceAudio();
    final testApi = _FailingOutboxChatApi(chat, 'http://test', _FailingOutboxStore())
      ..caps = const Capabilities(chatVoiceMessages: true);
    testApi.setAuthToken(_token('elder-id'));
    addTearDown(testApi.dispose);

    await tester.pumpWidget(_app(ChatConversationScreen(
      api: testApi,
      conversation: const {'id': conversation, 'type': 'DIRECT', 'partnerName': 'Sita', 'isParticipant': true},
      userId: 'elder-id',
      voiceAudio: voice,
    )));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byKey(const Key('voice-record')));
    await tester.pumpAndSettle();
    final ok = find.byKey(const Key('mic-notice-continue'));
    if (ok.evaluate().isNotEmpty) {
      await tester.tap(ok);
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byKey(const Key('voice-send')));
    await tester.pumpAndSettle();

    // Recording stays in review so the elder never loses it!
    expect(find.byKey(const Key('voice-send')), findsOneWidget);
    expect(find.byKey(const Key('voice-delete')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('An ordinary message right after the question is offered to keep, once; a greeting is not', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final chat = FakeChatConnection();
    Object? decided;
    final api = ChatTestApi(
      chat,
      MockClient((r) async {
        if (r.url.path == '/elder-answers/m-2/decide') decided = jsonDecode(r.body);
        return _json({'id': 'x', 'audience': 'IMMEDIATE_FAMILY'}, 201);
      }),
    )..caps = const Capabilities(chatVoiceMessages: true);
    api.setAuthToken(_token('elder-id'));
    addTearDown(api.dispose);
    Map<String, Object?> said(String id, String by, int sequence, String text, [Map<String, Object?>? question]) => {
          'id': id, 'senderUserId': by, 'sequence': sequence, 'content': text, 'isDeleted': false,
          'readByUserIds': <String>[], 'deliveredToUserIds': <String>[],
          if (question != null) 'question': question,
        };
    void arrive(List<Map<String, Object?>> messages) => chat.events.add({
          'type': 'snapshot', 'conversationId': conversation, 'typingUserIds': <String>[], 'messages': messages,
        });
    await tester.pumpWidget(_app(MediaQuery(
      data: const MediaQueryData(size: Size(320, 700), textScaler: TextScaler.linear(2)),
      child: ChatConversationScreen(
        api: api,
        conversation: const {'id': conversation, 'type': 'DIRECT', 'partnerName': 'Sita', 'isParticipant': true},
        userId: 'elder-id',
        voiceAudio: FakeVoiceAudio(),
      ),
    )));
    await tester.pump();
    arrive([said('q-msg-1', 'sita-id', 1, 'Which game did you like best?', {
      'id': 'q-1', 'textNepali': 'कुन खेल मन पर्थ्यो?', 'textEnglish': 'Which game did you like best?', 'answeredByMe': false,
    })]);
    await tester.pumpAndSettle();
    arrive([said('m-1', 'elder-id', 2, 'Namaste')]);
    await tester.pumpAndSettle();
    expect(find.text('Keep this for the family?'), findsNothing);
    arrive([said('m-2', 'elder-id', 3, 'We played dandi biyo by the river')]);
    await tester.pumpAndSettle();
    expect(find.text('Keep this for the family?'), findsOneWidget);
    expect(find.textContaining('answer to “Which game did you like best?”'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('elder-keep-close')));
    await tester.tap(find.byKey(const Key('elder-keep-close')));
    await tester.pumpAndSettle();
    expect(decided, {'audience': 'IMMEDIATE_FAMILY', 'questionId': 'q-1'});
    await tester.ensureVisible(find.byKey(const Key('elder-kept-done')));
    await tester.tap(find.byKey(const Key('elder-kept-done')));
    await tester.pumpAndSettle();
    // The card no longer asks with two big buttons.
    await tester.scrollUntilVisible(find.text('You have answered this'), -100,
        scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first);
    expect(find.text('You have answered this'), findsOneWidget);
    expect(find.text('Answer by voice'), findsNothing);
    arrive([said('m-3', 'elder-id', 4, 'And then we went home')]);
    await tester.pumpAndSettle();
    expect(find.text('Keep this for the family?'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home asks no question that is answered; the teller sees own stories in Profile; a written one is read', (tester) async {
    var answered = <String>['q-1'];
    final api = GenealogyApiService(
      baseUrl: 'http://test',
      client: MockClient((r) async => switch (r.url.path) {
            '/cultural/content/questions/this-week' => _json({'question': {'id': 'q-1', 'textNepali': 'प्रश्न', 'textEnglish': 'Question'}}),
            '/elder-answers/elders' => _json({'eldest': false, 'elders': [{'personId': 'e', 'nameEnglish': 'Aama'}], 'others': [], 'answeredQuestionIds': answered}),
            '/profile/me' => _json({'id': 'elder-id', 'personId': 'p-1', 'person': {'primaryNameEnglish': 'Fictional Elder'}}),
            '/elder-answers/person/p-1' => _json({'canManage': true, 'items': [
                {'id': 'ea-1', 'questionId': 'q-1', 'questionNepali': 'प्रश्न', 'questionEnglish': 'Which game?', 'elderPersonId': 'p-1', 'kind': 'TEXT',
                  'text': 'We played by the river', 'audience': 'RELATIVES', 'keptAt': '2026-12-20T03:00:00Z', 'isMine': true, 'canManage': true},
              ]}),
            _ => _json({}),
          }),
    )..setAuthToken(_token('elder-id'));
    addTearDown(api.dispose);
    expect(await ServerElderQuestionSource(api).fetchWeeklyQuestion(), isNull);
    answered = [];
    expect((await ServerElderQuestionSource(api).fetchWeeklyQuestion())?.id, 'q-1');

    await tester.pumpWidget(_app(MemberAccountScreen(api: api)));
    await tester.pumpAndSettle();
    final back = find.byKey(const ValueKey('elder-story-withdraw-ea-1'));
    await tester.scrollUntilVisible(back, 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(back);
    await tester.pumpAndSettle();
    expect(find.text('My stories'), findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.textContaining('no longer be able to read it'), findsOneWidget);
    expect(find.textContaining('listen'), findsNothing);
  });

  testWidgets('Elder keep sheet shows three plain options and handles save failure cleanly', (tester) async {
    var attempts = 0;
    final sentAudiences = <String>[];
    final api = GenealogyApiService(
      baseUrl: 'http://test',
      client: MockClient((request) async {
        if (request.url.path == '/elder-answers/ans-1/decide') {
          attempts++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          sentAudiences.add(body['audience'] as String);
          if (attempts == 1) {
            return _json({'message': 'Offline'}, 503);
          }
          return _json({'id': 'ea-1', 'audience': body['audience'], 'keptAt': '2026-12-25T03:00:00Z'}, 201);
        }
        return _json({});
      }),
    )..setAuthToken(_token('elder-id'));
    addTearDown(api.dispose);

    String? result;
    await tester.pumpWidget(_app(Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showElderKeepAnswerSheet(
              context: context,
              api: api,
              answerMessageId: 'ans-1',
              askerName: 'Sita',
              boundAccountId: 'elder-id',
            );
          },
          child: const Text('open'),
        ),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Keep this for the family?'), findsOneWidget);
    expect(find.text('Yes, close family'), findsOneWidget);
    expect(find.text('Yes, whole family'), findsOneWidget);
    expect(find.text('No, only for Sita'), findsOneWidget);

    // First tap fails -> sheet stays open with plain error message.
    await tester.tap(find.byKey(const Key('elder-keep-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('elder-keep-error')), findsOneWidget);
    expect(result, isNull);

    // Second tap succeeds -> says it is kept, for whom and where, then closes.
    await tester.tap(find.byKey(const Key('elder-keep-relatives')));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.text('Kept for your whole family'), findsOneWidget);
    expect(find.textContaining('in your Profile, under “My stories”'), findsOneWidget);
    await tester.tap(find.byKey(const Key('elder-kept-done')));
    await tester.pumpAndSettle();
    expect(result, 'RELATIVES');
    expect(sentAudiences, ['IMMEDIATE_FAMILY', 'RELATIVES']);
  });

  testWidgets('PersonStoriesSection renders elder controls and withdraws cleanly', (tester) async {
    var withdrawn = false;
    final api = GenealogyApiService(
      baseUrl: 'http://test',
      client: MockClient((request) async {
        if (request.url.path == '/elder-answers/person/p-elder') {
          return _json({
            'canManage': !withdrawn,
            'items': withdrawn
                ? <Map<String, dynamic>>[]
                : [
                    {
                      'id': 'ea-1',
                      'questionId': 'q-1',
                      'questionNepali': 'तपाईं सानो हुँदा कुन खेल सबैभन्दा मन पर्थ्यो?',
                      'questionEnglish': 'Which game did you like best?',
                      'elderPersonId': 'p-elder',
                      'elderName': 'Aama',
                      'kind': 'VOICE',
                      'audio': {'durationSeconds': 24, 'url': '/elder-answers/ea-1/audio-signed?v=1', 'expiresAt': '2026-12-25T04:00:00Z'},
                      'audience': 'IMMEDIATE_FAMILY',
                      'keptAt': '2026-12-25T03:00:00Z',
                      'isMine': true,
                      'canManage': true,
                    },
                  ],
          });
        }
        if (request.url.path == '/elder-answers/ea-1/withdraw') {
          withdrawn = true;
          return _json({'ok': true});
        }
        if (request.url.path == '/elder-answers/ea-1/audio-url') {
          return _json({'url': '/elder-answers/ea-1/audio-signed?v=1'});
        }
        if (request.url.path.endsWith('/audio-signed')) {
          return http.Response.bytes(Uint8List.fromList([1, 2, 3]), 200);
        }
        return _json({});
      }),
    )..setAuthToken(_token('elder-id'));
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(Scaffold(
      body: SingleChildScrollView(
        child: PersonStoriesSection(
          api: api,
          personId: 'p-elder',
          voiceAudio: FakeVoiceAudio(),
        ),
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.text('Stories'), findsOneWidget);
    expect(find.text('Which game did you like best?'), findsOneWidget);
    expect(find.text('Close family'), findsOneWidget);
    expect(find.byKey(const ValueKey('elder-story-audience-ea-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('elder-story-withdraw-ea-1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('elder-story-withdraw-ea-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('elder-withdraw-confirm')));
    await tester.pumpAndSettle();

    expect(withdrawn, isTrue);
    expect(find.byKey(const Key('person-stories-section')), findsNothing);
  });

  testWidgets('Following leaves My family and moves to Settings; Extra sign-in check only for admin or enrolled', (tester) async {
    final memberApi = GenealogyApiService(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        if (r.url.path == '/profile/me') return _json({'personId': 'p-1'});
        if (r.url.path == '/auth/mfa/status') {
          return _json({'required': false, 'eligible': false, 'enrolled': false, 'verified': false, 'generation': 0});
        }
        return _json({});
      }),
    )..setAuthToken(_token('member-1'));
    addTearDown(memberApi.dispose);

    await tester.pumpWidget(_app(MyFamilyScreen(api: memberApi)));
    await tester.pumpAndSettle();
    expect(find.text('Following'), findsNothing);

    await tester.pumpWidget(_app(SettingsScreen(api: memberApi)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-following')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-extra-sign-in-check')), findsNothing);

    // Admin sees Extra sign-in check.
    final adminApi = GenealogyApiService(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        if (r.url.path == '/auth/mfa/status') {
          return _json({'required': false, 'eligible': true, 'enrolled': false, 'verified': false, 'generation': 0});
        }
        return _json({});
      }),
    )..setAuthToken(_token('admin-1'));
    addTearDown(adminApi.dispose);

    await tester.pumpWidget(_app(SettingsScreen(api: adminApi)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-extra-sign-in-check')), findsOneWidget);
  });
}

class _FailingOutboxChatApi extends ChatTestApi {
  _FailingOutboxChatApi(FakeChatConnection connection, String baseUrl, ChatOutboxStore store)
      : super(connection, MockClient((_) async => _json({}))) {
    _failingOutbox = ChatOutbox(
      store: store,
      server: Uri.parse(baseUrl).toString(),
      currentOwner: () => chatAccountId,
      send: (_, __) async {},
    );
  }
  late final ChatOutbox _failingOutbox;
  @override
  ChatOutbox get chatOutbox => _failingOutbox;
}
