import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;

const eventId = 'fictitious-event';
const event = {'id': eventId, 'title': 'Fictional family gathering',
  'lifecycleState': 'ACTIVE', 'canMessageOrganizer': true};
const chat = {'id': 'fictitious-chat', 'title': 'Private conversation',
  'type': 'DIRECT', 'isParticipant': true};

String token(String user) => 'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': user})))}.signature';

void main() {
  testWidgets('event detail opens only the conversation authorized by the server', (tester) async {
    var attempts = 0;
    final connection = FakeChatConnection();
    final api = ChatTestApi(connection, MockClient((request) async {
      if (request.method == 'GET') return jsonResponse(event);
      expect(request.url.path, '/chat/event-organizers/$eventId');
      attempts++;
      return jsonResponse(chat, 201);
    }))..setAuthToken(token('fixture-member'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: CalendarEventDetailScreen(api: api, eventId: eventId)));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Message organizer'));
    await tester.pumpAndSettle();
    expect(attempts, 1);
    expect(tester.widget<ChatConversationScreen>(find.byType(ChatConversationScreen)).conversation['id'], chat['id']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('late organizer response cannot open a chat after the session changes', (tester) async {
    final pending = Completer<void>();
    final api = ChatTestApi(FakeChatConnection(), MockClient((request) async {
      if (request.method == 'GET') return jsonResponse(event);
      await pending.future;
      return jsonResponse(chat, 201);
    }))..setAuthToken(token('fixture-member'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: CalendarEventDetailScreen(api: api, eventId: eventId)));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Message organizer'));
    await tester.pump();
    api.setAuthToken(token('replacement'));
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ChatConversationScreen), findsNothing);
    expect(find.textContaining('Your sign-in changed. Open the calendar again'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
