import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_group_management_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/chat_search_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/widgets/messages_icon_button.dart';
import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;

final _token =
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.signature';

http.Response _json(Object value) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), 200);

ChatTestApi _api(FakeChatConnection chat,
    [Object Function(http.Request)? answer]) {
  final api = ChatTestApi(chat, MockClient((request) async => _json(answer?.call(request) ?? <Object>[])))
    ..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

Map<String, dynamic> _message(int i, {String sender = 'asha', String? at}) => {
      'id': 'm$i',
      'senderUserId': sender,
      'senderName': 'Asha Test',
      'sequence': i,
      // Short lines first and long ones last, so the drawn part misleads about the length.
      'content': i < 30 ? 'Line $i' : 'Line $i ${'and more words ' * 14}',
      'createdAt': at,
      'isDeleted': false,
      'readByUserIds': <String>[],
      'deliveredToUserIds': <String>[],
    };

Future<FakeChatConnection> _openChat(WidgetTester tester, List<Map<String, dynamic>> messages) async {
  final chat = FakeChatConnection();
  await tester.pumpWidget(MaterialApp(
    home: ChatConversationScreen(
      api: _api(chat),
      conversation: const {'id': conversation, 'title': 'Family', 'type': 'GROUP', 'isParticipant': true},
      userId: 'viewer',
    ),
  ));
  await tester.pump();
  chat.events.add({'type': 'snapshot', 'conversationId': conversation, 'typingUserIds': <String>[], 'messages': messages});
  await tester.pumpAndSettle();
  return chat;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

ScrollPosition _position(WidgetTester tester) =>
    tester.widget<ListView>(find.byType(ListView).first).controller!.position;

void main() {
  testWidgets('C9: closing the message actions does not bring the keyboard back', (tester) async {
    await _openChat(tester, [_message(1)]);
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.longPress(find.byKey(const ValueKey('chat-message-m1')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await _close(tester);
  });

  testWidgets('C10: a chat opens, and stays with the keyboard, at the very last message', (tester) async {
    addTearDown(tester.view.reset);
    await _openChat(tester, [for (var i = 1; i <= 60; i++) _message(i)]);
    expect(_position(tester).pixels, closeTo(_position(tester).maxScrollExtent, 1));
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, closeTo(_position(tester).maxScrollExtent, 1));
    await _close(tester);
  });

  testWidgets('C11: one time for messages of the same minute', (tester) async {
    await _openChat(tester, [
      _message(1, at: '2026-05-01T04:01:05Z'),
      _message(2, at: '2026-05-01T04:01:40Z'),
      _message(3, at: '2026-05-01T04:07:00Z'),
    ]);
    expect(find.textContaining(RegExp(r'\d:\d\d')), findsNWidgets(2));
    await _close(tester);
  });

  testWidgets('C12: an empty group asks to say namaste', (tester) async {
    await _openChat(tester, []);
    expect(find.text('No messages yet. Say namaste.'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('C12, C13: new group marks who cannot join and empties the search after a pick', (tester) async {
    Map<String, dynamic> person(String id, String name, {bool claimed = true, String living = 'LIVING'}) => {
          'id': id,
          'primaryNameNepali': name,
          'primaryNameEnglish': name,
          'gender': 'MALE',
          'livingStatus': living,
          'isClaimed': claimed,
        };
    final api = _api(FakeChatConnection(), (request) => request.url.path == '/genealogy/search'
        ? {
            'items': [
              person('p1', 'Here Test'),
              person('p2', 'Away Test', claimed: false),
              person('p3', 'Gone Test', living: 'DECEASED'),
            ],
            'total': 3,
          }
        : <Object>[]);
    await tester.pumpWidget(MaterialApp(home: PrivateChatGroupDialog(api: api)));
    await tester.enterText(find.byKey(const Key('person-finder')), 'test');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Not on the app yet'), findsOneWidget);
    expect(find.text('Passed away'), findsOneWidget);
    await tester.tap(find.byKey(const Key('person-finder-p2')));
    await tester.pump();
    expect(find.byType(InputChip), findsNothing);

    await tester.tap(find.byKey(const Key('person-finder-p1')));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('person-finder'))).controller!.text, isEmpty);
    await _close(tester);
  });

  testWidgets('C14: Home offers Messages as its own button to a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(home: PersonSearchScreen(apiService: _api(FakeChatConnection()))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getSemantics(find.byType(MessagesIconButton)).label, 'Messages');
    semantics.dispose();
    await _close(tester);
  });

  testWidgets('Look: message search has no empty box', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ChatSearchScreen(
          api: _api(FakeChatConnection()), conversationId: conversation, conversationTitle: 'Family', userId: 'viewer'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Find older messages inside this chat.'), findsOneWidget);
    expect(find.byType(Card), findsNothing);
    await _close(tester);
  });
}
