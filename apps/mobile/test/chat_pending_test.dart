import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;

void main() {
  testWidgets('A failed message says why, with Retry and Remove, and does not hold the next one', (tester) async {
    final sent = <String>[];
    final api = ChatTestApi(FakeChatConnection(), MockClient((request) async {
      final content = (jsonDecode(request.body) as Map)['content'] as String;
      if (content == 'Too much') return http.Response('{}', 403);
      sent.add(content);
      return http.Response('{"id":"saved"}', 201);
    }))
      ..setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.signature');
    addTearDown(api.dispose);
    await api.chatOutbox.enqueue(conversation, 'Too much');
    await api.chatOutbox.enqueue(conversation, 'Goes anyway');

    await tester.pumpWidget(MaterialApp(
      home: ChatConversationScreen(
        api: api,
        conversation: const {'id': conversation, 'title': 'Family', 'type': 'GROUP', 'isParticipant': true},
        userId: 'viewer',
      ),
    ));
    await tester.pumpAndSettle();

    expect(sent, ['Goes anyway']);
    expect(find.text('Not sent. You can no longer send messages here.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Remove'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
