import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;

String _token() =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.signature';

/// Sixty messages; the last one quotes the first.
List<Map<String, dynamic>> _messages() => [
      for (var i = 1; i <= 60; i++)
        {
          'id': 'm$i',
          'senderUserId': i.isEven ? 'viewer' : 'asha',
          'senderName': 'Asha Test',
          'sequence': i,
          'content': i == 1 ? 'The very first words' : 'Line number $i',
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
          if (i == 60)
            'replyTo': {
              'available': true,
              'id': 'm1',
              'sequence': 1,
              'senderUserId': 'asha',
              'senderName': 'Asha Test',
              'kind': 'TEXT',
              'content': 'Quoted words',
            },
        },
    ];

Future<FakeChatConnection> _open(WidgetTester tester, {String? target}) async {
  final chat = FakeChatConnection();
  final api = ChatTestApi(chat, MockClient((_) async => http.Response('[]', 200)))
    ..setAuthToken(_token());
  addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(
    home: ChatConversationScreen(
      api: api,
      conversation: const {'id': conversation, 'title': 'Family', 'type': 'GROUP', 'isParticipant': true},
      userId: 'viewer',
      initialTargetMessageId: target,
      initialTargetSequence: target == null ? null : 40,
    ),
  ));
  await tester.pump();
  chat.events.add({'type': 'snapshot', 'conversationId': conversation, 'typingUserIds': <String>[], 'messages': _messages()});
  await tester.pumpAndSettle();
  return chat;
}

Color? _bubbleColor(WidgetTester tester, String id) {
  final box = tester.widget<AnimatedContainer>(find.descendant(
      of: find.byKey(ValueKey('chat-message-$id')), matching: find.byType(AnimatedContainer)));
  return (box.decoration! as BoxDecoration).color;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  testWidgets('Tapping a quote reaches and marks a loaded message far above', (tester) async {
    await _open(tester);
    await tester.scrollUntilVisible(find.text('Quoted words'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-message-m1')), findsNothing);

    await tester.tap(find.text('Quoted words'));
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('The very first words').hitTestable(), findsOneWidget);
    final marked = _bubbleColor(tester, 'm1');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(_bubbleColor(tester, 'm1'), isNot(marked));
    await _close(tester);
  });

  testWidgets('A search result opens the chat at the message found, not at the bottom', (tester) async {
    await _open(tester, target: 'm40');
    expect(find.text('Line number 40').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await _close(tester);
  });
}
