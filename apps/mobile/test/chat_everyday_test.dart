import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/chat_search_screen.dart';
import 'package:kashyap_mobile/services/chat_outbox.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_features.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore, conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show MemorySessionStore;
import 'support/fake_voice_audio.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

const _origId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _replyId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

String _token(String user) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': user})))}.signature';

Widget _wrap(Widget child, {Locale locale = const Locale('en'), bool dark = false, double textScale = 1.0}) {
  return MaterialApp(
    theme: AppTheme.theme,
    darkTheme: AppTheme.dark,
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    locale: locale,
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: inner!,
    ),
    home: child,
  );
}

void main() {
  test('ChatOutbox persists replyToMessageId across restart and retry', () async {
    final store = MemoryChatOutboxStore();
    final sentPayloads = <Map<String, dynamic>>[];
    var failFirst = true;
    Future<void> send(QueuedChatMessage row, String owner) async {
      sentPayloads.add(row.toJson());
      if (failFirst) {
        failFirst = false;
        throw const ChatSendFailure(503);
      }
    }

    final first = ChatOutbox(store: store, server: 'fixture-api', currentOwner: () => 'owner', send: send);
    final row = await first.enqueue(conversation, 'Reply text', replyToMessageId: _origId);
    expect(row.replyToMessageId, _origId);
    await first.pump();
    first.dispose();

    final restored = ChatOutbox(store: store, server: 'fixture-api', currentOwner: () => 'owner', send: send);
    addTearDown(restored.dispose);
    final pending = await restored.list();
    expect(pending.single.replyToMessageId, _origId);
    await restored.retry(row.id);
    await restored.pump();
    expect(await restored.list(), isEmpty);
    expect(sentPayloads.map((p) => p['replyToMessageId']), [_origId, _origId]);
  });

  test('GenealogyApiService sends replyToMessageId for text and voice retries', () async {
    final requests = <http.Request>[];
    final api = GenealogyApiService(
      chatOutboxStore: MemoryChatOutboxStore(),
      sessionStore: MemorySessionStore(),
      client: MockClient((req) async {
        requests.add(req);
        if (req.url.path.endsWith('/attachment-intents')) {
          return http.Response(
            jsonEncode({
              'intentId': 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
              'upload': {'url': '/chat/attachment-uploads/cccccccc-cccc-4ccc-8ccc-cccccccccccc?expires=9999999999&sig=abc'},
            }),
            200,
          );
        }
        if (req.method == 'PUT') return http.Response('{}', 200);
        return http.Response('{"id":"sent-id"}', 201);
      }),
    )..setAuthToken(_token('viewer'));
    addTearDown(api.dispose);

    await api.chatOutbox.enqueue(conversation, 'Text reply', replyToMessageId: _origId);
    await api.chatOutbox.enqueue(
      conversation,
      'Voice message',
      attachment: {'mimeType': 'audio/mp4', 'dataBase64': base64Encode([0, 0, 0, 24, 102, 116, 121, 112]), 'durationSeconds': '5'},
      replyToMessageId: _origId,
    );
    await api.chatOutbox.pump();

    final textBody = jsonDecode(requests.first.body) as Map<String, dynamic>;
    expect(textBody['replyToMessageId'], _origId);
    final voiceAttach = requests.last;
    expect(voiceAttach.url.path, '/chat/conversations/$conversation/attachments');
    expect((jsonDecode(voiceAttach.body) as Map<String, dynamic>)['replyToMessageId'], _origId);
  });

  testWidgets('Swipe right and semantic Reply open composer bar, x cancels, and send carries replyToMessageId', (tester) async {
    final semantics = tester.ensureSemantics();
    final chat = FakeChatConnection();
    final bodies = <Map<String, dynamic>>[];
    final api = ChatTestApi(
      chat,
      MockClient((req) async {
        if (req.method == 'POST' && req.url.path.endsWith('/messages')) {
          bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response('{"id":"new-msg"}', 201);
        }
        return http.Response('[]', 200);
      }),
    )..setAuthToken(_token('viewer'));
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(ChatConversationScreen(
      api: api,
      conversation: const {'id': conversation, 'title': 'Family', 'type': 'GROUP', 'isParticipant': true},
      userId: 'viewer',
    )));
    await tester.pump();
    chat.events.add({
      'type': 'snapshot',
      'conversationId': conversation,
      'typingUserIds': <String>[],
      'messages': [
        {
          'id': _origId,
          'senderUserId': 'asha',
          'senderName': 'Asha Test',
          'sequence': 1,
          'content': 'Original hello',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
        },
      ],
    });
    await tester.pumpAndSettle();

    // Semantic action includes Reply without long press or swipe
    final labels = tester
        .getSemantics(find.byKey(const ValueKey('chat-message-$_origId')))
        .getSemanticsData()
        .customSemanticsActionIds!
        .map((id) => CustomSemanticsAction.getAction(id)!.label);
    expect(labels, contains('Reply'));

    // Swipe right triggers Reply composer bar
    await tester.drag(find.byKey(const ValueKey('chat-message-$_origId')), const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-reply-composer-bar')), findsOneWidget);
    expect(find.text('Original hello'), findsNWidgets(2));

    // Cancel clears bar
    await tester.tap(find.byKey(const Key('chat-reply-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-reply-composer-bar')), findsNothing);

    // Reply via long-press menu and send
    await tester.longPress(find.byKey(const ValueKey('chat-message-$_origId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Sending my reply');
    await tester.pump();
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();

    expect(bodies.single['replyToMessageId'], _origId);
    expect(bodies.single['content'], 'Sending my reply');
    expect(find.byKey(const ValueKey('chat-reply-composer-bar')), findsNothing);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Quoted bubbles show Photo, Voice message, Event, or Message not available and hide Copy on voice', (tester) async {
    final chat = FakeChatConnection();
    final api = ChatTestApi(chat, MockClient((_) async => http.Response('[]', 200)))
      ..caps = const Capabilities(chatVoiceMessages: true)
      ..setAuthToken(_token('viewer'));
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(ChatConversationScreen(
      api: api,
      conversation: const {'id': conversation, 'title': 'Family', 'type': 'GROUP', 'isParticipant': true},
      userId: 'viewer',
      voiceAudio: FakeVoiceAudio(),
    )));
    await tester.pump();
    chat.events.add({
      'type': 'snapshot',
      'conversationId': conversation,
      'typingUserIds': <String>[],
      'messages': [
        {
          'id': 'm-photo-q',
          'senderUserId': 'viewer',
          'sequence': 1,
          'content': 'Nice photo!',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
          'replyTo': {'id': _origId, 'available': true, 'sequence': 1, 'senderUserId': 'asha', 'senderName': 'Asha Test', 'kind': 'PHOTO', 'content': ''},
        },
        {
          'id': 'm-voice-q',
          'senderUserId': 'viewer',
          'sequence': 2,
          'content': 'Custom voice caption',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
          'attachment': {'id': 'a1', 'mimeType': 'audio/mp4', 'byteSize': 3, 'fileName': 'v.m4a', 'durationSeconds': 10},
          'replyTo': {'id': _replyId, 'available': true, 'sequence': 1, 'senderUserId': 'asha', 'senderName': 'Asha Test', 'kind': 'VOICE', 'content': ''},
        },
        {
          'id': 'm-event-q',
          'senderUserId': 'viewer',
          'sequence': 3,
          'content': 'Count me in',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
          'replyTo': {'id': 'e1', 'available': true, 'sequence': 1, 'senderUserId': 'asha', 'senderName': 'Asha Test', 'kind': 'EVENT', 'content': ''},
        },
        {
          'id': 'm-gone-q',
          'senderUserId': 'viewer',
          'sequence': 4,
          'content': 'After delete',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
          'replyTo': {'id': 'gone', 'available': false},
        },
      ],
    });
    await tester.pumpAndSettle();

    expect(find.text('Photo'), findsOneWidget);
    expect(find.text('Voice message'), findsWidgets);
    expect(find.text('Event'), findsOneWidget);
    expect(find.text('Message not available'), findsOneWidget);

    // Voice message long-press menu hides Copy
    await tester.longPress(find.byKey(const ValueKey('chat-message-m-voice-q')));
    await tester.pumpAndSettle();
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Mute sheet sends selected duration, shows crossed bell in list and app bar, and keeps unread badge', (tester) async {
    final requests = <http.Request>[];
    final chat = FakeChatConnection();
    final api = ChatTestApi(
      chat,
      MockClient((req) async {
        requests.add(req);
        if (req.url.path == '/chat/conversations') {
          return http.Response(
            jsonEncode([
              {
                'id': conversation,
                'type': 'GROUP',
                'title': 'Quiet Family Group',
                'isParticipant': true,
                'unreadCount': 4,
                'isMuted': true,
                'mutedForever': true,
                'mutedUntil': null,
                'updatedAt': DateTime.now().toUtc().toIso8601String(),
              },
            ]),
            200,
          );
        }
        if (req.url.path == '/profile/me' || req.url.path == '/users/me') {
          return http.Response('{"id":"viewer"}', 200);
        }
        if (req.url.path.endsWith('/mute')) {
          return http.Response('{"isMuted":true,"mutedForever":false,"mutedUntil":"2099-01-01T00:00:00.000Z"}', 201);
        }
        return http.Response('[]', 200);
      }),
    )..setAuthToken(_token('viewer'));
    addTearDown(api.dispose);

    // Conversation list shows crossed bell AND unread count 4
    await tester.pumpWidget(_wrap(ChatScreen(apiService: api)));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.bellOff), findsOneWidget);
    expect(find.text('4'), findsOneWidget);

    // Inside conversation, open Mute sheet via menu and pick 8 hours
    await tester.tap(find.text('Quiet Family Group'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(AppBar), matching: find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.bellOff)), findsOneWidget);

    await tester.tap(find.byTooltip('Conversation options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn notifications back on'));
    await tester.pumpAndSettle();
    expect(find.text('8 hours'), findsOneWidget);
    expect(find.text('1 week'), findsOneWidget);
    expect(find.text('Until I turn it on'), findsOneWidget);
    await tester.tap(find.text('8 hours'));
    await tester.pumpAndSettle();

    final muteReq = requests.singleWhere((r) => r.url.path.endsWith('/mute'));
    expect(jsonDecode(muteReq.body), {'duration': '8h'});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('ChatSearchScreen enforces 2 chars, searches server, paginates, and returns tapped message', (tester) async {
    final paths = <String>[];
    Map<String, dynamic>? picked;
    final api = ChatTestApi(
      FakeChatConnection(),
      MockClient((req) async {
        paths.add(req.url.toString());
        final page = req.url.queryParameters['page'];
        if (page == '2') {
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'r2', 'conversationId': conversation, 'senderUserId': 'asha', 'senderName': 'Asha Test', 'sequence': 2, 'content': 'Second दशैं note', 'createdAt': '2026-01-01T10:00:00Z', 'kind': 'TEXT'},
              ],
              'page': 2,
              'hasMore': false,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({
            'items': [
              {'id': 'r1', 'conversationId': conversation, 'senderUserId': 'asha', 'senderName': 'Asha Test', 'sequence': 20, 'content': 'First दशैं note', 'createdAt': '2026-01-02T10:00:00Z', 'kind': 'TEXT'},
            ],
            'page': 1,
            'hasMore': true,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    )..setAuthToken(_token('viewer'));
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async {
            picked = await Navigator.push<Map<String, dynamic>>(
              context,
              MaterialPageRoute(
                builder: (_) => ChatSearchScreen(
                  api: api,
                  conversationId: conversation,
                  conversationTitle: 'Family',
                  userId: 'viewer',
                ),
              ),
            );
          },
          child: const Text('Open search'),
        ),
      ),
    )));
    await tester.tap(find.text('Open search'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('chat-search-input')), 'द');
    await tester.pump();
    expect(find.text('Type at least 2 characters.'), findsOneWidget);
    expect(paths, isEmpty);

    await tester.enterText(find.byKey(const Key('chat-search-input')), 'दश');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.textContaining('First', findRichText: true), findsOneWidget);
    expect(find.text('Load more'), findsOneWidget);

    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Second', findRichText: true), findsOneWidget);
    expect(find.text('Load more'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('chat-search-result-r2')));
    await tester.pumpAndSettle();
    expect(picked, {'id': 'r2', 'sequence': 2});
  });

  testWidgets('Shows New messages line and Jump to newest button with count when scrolled up', (tester) async {
    final chat = FakeChatConnection();
    final api = ChatTestApi(chat, MockClient((_) async => http.Response('[]', 200)))
      ..setAuthToken(_token('viewer'));
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(ChatConversationScreen(
      api: api,
      conversation: const {'id': conversation, 'title': 'Family', 'type': 'GROUP', 'isParticipant': true, 'lastReadSequence': 15},
      userId: 'viewer',
    )));
    await tester.pump();
    final initial = [
      for (var i = 1; i <= 25; i++)
        {
          'id': 'm$i',
          'senderUserId': i.isEven ? 'viewer' : 'asha',
          'senderName': 'Asha Test',
          'sequence': i,
          'content': 'Message line number $i for scrolling test',
          'createdAt': '2026-05-01T04:${i.toString().padLeft(2, '0')}:00Z',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
        },
    ];
    chat.events.add({'type': 'snapshot', 'conversationId': conversation, 'typingUserIds': <String>[], 'messages': initial});
    await tester.pumpAndSettle();

    // First snapshot opens at newest messages; scroll up to inspect New messages line and Jump to newest
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('chat-new-messages-line')),
      -200,
      scrollable: scrollable,
    );
    expect(find.byKey(const ValueKey('chat-new-messages-line')), findsOneWidget);
    expect(find.text('New messages'), findsOneWidget);

    await tester.drag(scrollable, const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-jump-to-newest')), findsOneWidget);

    // A new message from someone else increments badge on jump-to-newest
    chat.events.add({
      'type': 'snapshot',
      'conversationId': conversation,
      'typingUserIds': <String>[],
      'messages': [
        {
          'id': 'm26',
          'senderUserId': 'asha',
          'senderName': 'Asha Test',
          'sequence': 26,
          'content': 'Brand new arriving message',
          'createdAt': '2026-05-01T04:55:00Z',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
        },
      ],
    });
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(Stack), matching: find.text('1')), findsWidgets);

    // Tap jump to newest clears the button and scrolls down
    await tester.tap(find.byKey(const Key('chat-jump-to-newest')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-jump-to-newest')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  for (final locale in const [Locale('en'), Locale('ne')]) {
    for (final dark in const [false, true]) {
      testWidgets('Renders reply, quote, new line, and mute cleanly at 320px 2x (${locale.languageCode}, dark=$dark)', (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 700));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final chat = FakeChatConnection();
        final api = ChatTestApi(chat, MockClient((_) async => http.Response('[]', 200)))
          ..setAuthToken(_token('viewer'));
        addTearDown(api.dispose);

        await tester.pumpWidget(_wrap(
          ChatConversationScreen(
            api: api,
            conversation: const {
              'id': conversation,
              'title': 'भक्तपुर परिवार समूह',
              'type': 'GROUP',
              'memberCount': 12,
              'isParticipant': true,
              'isMuted': true,
              'lastReadSequence': 1,
            },
            userId: 'viewer',
          ),
          locale: locale,
          dark: dark,
          textScale: 2.0,
        ));
        await tester.pump();
        chat.events.add({
          'type': 'snapshot',
          'conversationId': conversation,
          'typingUserIds': <String>[],
          'messages': [
            {
              'id': _origId,
              'senderUserId': 'asha',
              'senderName': 'Asha Test',
              'senderNameNepali': 'आशा परीक्षण',
              'sequence': 1,
              'content': locale.languageCode == 'ne' ? 'नमस्ते सबैलाई!' : 'Hello everyone!',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
              'isDeleted': false,
              'readByUserIds': <String>[],
              'deliveredToUserIds': <String>[],
            },
            {
              'id': _replyId,
              'senderUserId': 'viewer',
              'sequence': 2,
              'content': locale.languageCode == 'ne' ? 'धन्यवाद' : 'Thank you!',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
              'isDeleted': false,
              'readByUserIds': <String>[],
              'deliveredToUserIds': <String>[],
              'replyTo': {
                'id': _origId,
                'available': true,
                'sequence': 1,
                'senderUserId': 'asha',
                'senderName': 'Asha Test',
                'senderNameNepali': 'आशा परीक्षण',
                'kind': 'TEXT',
                'content': locale.languageCode == 'ne' ? 'नमस्ते सबैलाई!' : 'Hello everyone!',
              },
            },
            {
              'id': 'm-unread',
              'senderUserId': 'asha',
              'senderName': 'Asha Test',
              'senderNameNepali': 'आशा परीक्षण',
              'sequence': 3,
              'content': locale.languageCode == 'ne' ? 'नयाँ सन्देश यहाँ छ' : 'New message here',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
              'isDeleted': false,
              'readByUserIds': <String>[],
              'deliveredToUserIds': <String>[],
            },
          ],
        });
        await tester.pumpAndSettle();
        final target = find.byKey(const ValueKey('chat-message-$_replyId'));
        await tester.scrollUntilVisible(target, -150, scrollable: find.byType(Scrollable).first);
        await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.longPress(target);
        await tester.pumpAndSettle();
        await tester.tap(find.text(locale.languageCode == 'ne' ? 'जवाफ दिनुहोस्' : 'Reply'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });
    }
  }
}
