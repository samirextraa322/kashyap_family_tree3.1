import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;

void main() {
  testWidgets('A group made by someone else appears in the open list by itself', (tester) async {
    var rows = <Map<String, dynamic>>[];
    var asked = 0;
    final api = ChatTestApi(FakeChatConnection(), MockClient((request) async {
      if (request.url.path == '/chat/conversations') {
        asked++;
        return http.Response(jsonEncode(rows), 200);
      }
      return http.Response('{"id":"viewer","userId":"viewer"}', 200);
    }))
      ..setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.signature');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: ChatScreen(apiService: api)));
    await tester.pumpAndSettle();
    expect(find.text('Picnic plans'), findsNothing);

    rows = [
      {'id': conversation, 'title': 'Picnic plans', 'type': 'GROUP', 'isParticipant': true, 'unreadCount': 1},
    ];
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.text('Picnic plans'), findsOneWidget);

    // Nothing is asked while the app is in the background.
    for (final state in const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    final before = asked;
    await tester.pump(const Duration(seconds: 30));
    expect(asked, before);
    for (final state in const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(asked, before + 1);
  });
}
