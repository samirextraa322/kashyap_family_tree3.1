import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/claim_status_screen.dart';
import 'package:kashyap_mobile/services/chat_outbox.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore, conversation;
import 'claim_correction_test.dart' show detail;
import 'native_session_test.dart' show jsonResponse;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

// Repairs after the four-person review. Made-up data only.

class _CountingStore extends MemoryChatOutboxStore {
  int reads = 0;
  @override
  Future<String?> read() {
    reads++;
    return super.read();
  }
}

String _token(String who) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': who})))}.s';

Map<String, dynamic> _row(int sequence) => {
      'id': 'm-$sequence',
      'senderUserId': 'other',
      'senderName': 'Hari Fictional',
      'sequence': sequence,
      'content': 'Words $sequence',
      'createdAt': '2026-12-20T04:15:00Z',
      'isDeleted': false,
      'readByUserIds': <String>[],
      'deliveredToUserIds': <String>[],
    };

void main() {
  testWidgets('an approved request leads to the family, not to a refresh',
      (tester) async {
    final api = GenealogyApiService(client: MockClient((request) async =>
        jsonResponse(detail(status: 'APPROVED', version: 2))))
      ..setAuthToken(_token('owner'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) =>
                        ClaimStatusScreen(claimId: 'claim', api: api))),
                child: const Text('Family home')))));
    await tester.tap(find.text('Family home'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.refresh), findsNothing);
    await tester.tap(find.text('See my family'));
    await tester.pumpAndSettle();
    expect(find.text('Family home'), findsOneWidget);
  });

  testWidgets('a message still waiting goes out after the chat is left',
      (tester) async {
    var online = false;
    final sent = <String>[];
    final api = ChatTestApi(FakeChatConnection(), MockClient((request) async {
      if (request.method == 'POST' && request.url.path.endsWith('/messages')) {
        if (!online) throw http.ClientException('no internet');
        sent.add((jsonDecode(request.body) as Map)['content'] as String);
        return http.Response('{"id":"m-1"}', 201);
      }
      return http.Response('[]', 200);
    }))
      ..setAuthToken(_token('viewer'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: ChatConversationScreen(
            api: api,
            conversation: const {
              'id': conversation,
              'title': 'Fictional family',
              'type': 'DIRECT',
              'isParticipant': true
            },
            userId: 'viewer')));
    await tester.pump();
    await api.chatOutbox.enqueue(conversation, 'Waiting words');
    await tester.pump(const Duration(seconds: 1));
    expect(sent, isEmpty);

    // Another screen now, and the internet comes back.
    await tester.pumpWidget(const MaterialApp(home: Text('Home')));
    await tester.pump();
    online = true;
    // The wait before the next try is counted on the real clock.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2300)));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    expect(sent, ['Waiting words']);
    api.chatOutbox.stop();
  });

  testWidgets('the queue sleeps while nothing waits, and a new message wakes it',
      (tester) async {
    final store = _CountingStore();
    final sent = <String>[];
    final queue = ChatOutbox(
        store: store,
        server: 'fixture-api',
        currentOwner: () => 'owner',
        send: (row, owner) async => sent.add(row.content));
    addTearDown(queue.dispose);
    queue.start();
    await tester.pump();
    final before = store.reads;
    await tester.pump(const Duration(minutes: 5));
    expect(store.reads, before);
    await queue.enqueue(conversation, 'New words');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(sent, ['New words']);
  });

  testWidgets('nothing is sent once the member has signed out', (tester) async {
    String? owner = 'owner';
    var tries = 0;
    final queue = ChatOutbox(
        store: MemoryChatOutboxStore(),
        server: 'fixture-api',
        currentOwner: () => owner,
        send: (row, who) async {
          tries++;
          throw const ChatSendFailure(503);
        });
    addTearDown(queue.dispose);
    queue.start();
    await queue.enqueue(conversation, 'Private words');
    await tester.pump(const Duration(milliseconds: 100));
    expect(tries, 1);
    owner = null;
    await tester.pump(const Duration(minutes: 5));
    expect(tries, 1);
  });

  testWidgets('older messages load once and the button goes at the start',
      (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final connection = FakeChatConnection();
    final gate = Completer<void>();
    var asked = 0;
    final api = ChatTestApi(connection, MockClient((request) async {
      if (request.url.queryParameters['before'] != null) {
        asked++;
        await gate.future;
        return http.Response(jsonEncode([_row(9), _row(10), _row(11)]), 200);
      }
      return http.Response('[]', 200);
    }))
      ..setAuthToken(_token('viewer'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: ChatConversationScreen(
            api: api,
            conversation: const {
              'id': conversation,
              'title': 'Fictional family',
              'type': 'DIRECT',
              'isParticipant': true
            },
            userId: 'viewer')));
    await tester.pump();
    connection.events.add({
      'type': 'snapshot',
      'conversationId': conversation,
      'typingUserIds': <String>[],
      'messages': [for (var i = 11; i < 111; i++) _row(i)],
    });
    await tester.pumpAndSettle();
    final older = find.text('Load earlier messages');
    final list = find
        .ancestor(of: find.text('Words 110'), matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(list).position;
    for (var i = 0; i < 6 && older.evaluate().isEmpty; i++) {
      position.jumpTo(position.minScrollExtent);
      await tester.pump();
      if (older.evaluate().isEmpty) position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    expect(older, findsOneWidget);
    await tester.tap(older);
    await tester.pump();
    await tester.tap(older, warnIfMissed: false);
    await tester.pump();
    expect(asked, 1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(older, findsNothing);
    position.jumpTo(position.minScrollExtent);
    await tester.pump();
    expect(find.text('Words 9'), findsOneWidget);
    expect(find.text('Words 11'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
