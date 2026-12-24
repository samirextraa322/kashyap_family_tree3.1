import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;

String _token() =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.signature';

http.Response _json(Object value) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), 200);

ChatTestApi _api() {
  final api = ChatTestApi(FakeChatConnection(), MockClient((request) async {
    switch (request.url.path) {
      case '/notifications':
        return _json({
          'unreadCount': 1,
          'nextCursor': null,
          'items': [
            {
              'id': 'n1',
              'destination': '/chat',
              'conversationId': conversation,
              'messageCount': 3,
              'subject': 'Sender Test',
              'subjectEn': 'Sender Test',
              'subjectNe': 'परीक्षण प्रेषक',
              'message': '३ नयाँ सन्देश (3 new messages)',
              'messageEn': '3 new messages',
              'messageNe': '३ नयाँ सन्देश',
              'createdAt': '2026-05-01T04:00:00Z',
              'readAt': null,
            },
          ],
        });
      case '/chat/conversations':
        return _json([
          {'id': conversation, 'type': 'DIRECT', 'partnerNameEnglish': 'Sender Test', 'isParticipant': true},
        ]);
      default:
        return _json(<String, dynamic>{});
    }
  }))
    ..setAuthToken(_token());
  addTearDown(api.dispose);
  return api;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  testWidgets('A chat line names the sender and opens that chat', (tester) async {
    await tester.pumpWidget(MaterialApp(home: NotificationInboxScreen(apiService: _api())));
    await tester.pumpAndSettle();
    expect(find.text('Sender Test'), findsOneWidget);
    expect(find.text('3 new messages'), findsOneWidget);

    await tester.tap(find.text('3 new messages'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final chat = tester.widget<ChatConversationScreen>(find.byType(ChatConversationScreen));
    expect(chat.conversation['id'], conversation);
    await _close(tester);
  });

  testWidgets('The Home bell shows a dot when a notice is unread', (tester) async {
    await tester.pumpWidget(MaterialApp(home: PersonSearchScreen(apiService: _api())));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('notifications-dot')), findsOneWidget);
    expect(find.byTooltip('New notifications'), findsOneWidget);
    await _close(tester);
  });
}
