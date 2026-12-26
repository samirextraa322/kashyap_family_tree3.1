import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/events/event_roster_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'native_session_test.dart' show jsonResponse;

/// Guest list: ask one person in a chat, or remind everyone still to reply.
class _Server {
  final requests = <String>[];
  http.Response Function() remind = () => jsonResponse({'sent': 2}, 201);
  late final api = GenealogyApiService(client: MockClient((request) async {
    requests.add('${request.method} ${request.url.path} ${request.body}');
    if (request.url.path.endsWith('/roster')) {
      return jsonResponse({
        'eventId': 'e-1',
        'people': [
          {'personId': 'p-asha', 'displayName': 'Asha', 'response': 'INVITED', 'hasApp': true},
          {'personId': 'p-esha', 'displayName': 'Esha', 'response': 'INVITED', 'hasApp': false},
        ],
      });
    }
    if (request.url.path.endsWith('/remind')) return remind();
    return jsonResponse({'message': 'no'}, 403);
  }))
    ..setAuthToken(
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-host'})))}.s');
}

Future<_Server> _open(WidgetTester tester, {String host = 'u-host'}) async {
  final server = _Server();
  addTearDown(server.api.dispose);
  await tester.pumpWidget(MaterialApp(
      home: EventRosterScreen(api: server.api, event: {
    'id': 'e-1',
    'title': 'Gathering',
    'startsAt': '2999-11-10T04:15:00Z',
    'lifecycleState': 'ACTIVE',
    'createdByUserId': host,
  })));
  await tester.pumpAndSettle();
  return server;
}

void main() {
  testWidgets('tapping a guest with the app starts a chat; others are not tappable',
      (tester) async {
    final server = await _open(tester);
    expect(find.byKey(const ValueKey('roster-chat-p-esha')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('roster-chat-p-asha')));
    await tester.pumpAndSettle();
    expect(
        server.requests.where((r) => r.startsWith('POST /chat/conversations')),
        hasLength(1));
    expect(server.requests.last, contains('p-asha'));
  });

  testWidgets('the organizer sends a reminder and is told how many',
      (tester) async {
    final server = await _open(tester);
    await tester.tap(find.byKey(const ValueKey('roster-remind')));
    await tester.pumpAndSettle();
    // It asks first, and No sends nothing.
    expect(find.text('Remind 1 person?'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.startsWith('POST /calendar/events/e-1/remind')), isEmpty);
    await tester.tap(find.byKey(const ValueKey('roster-remind')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('roster-remind-yes')));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.startsWith('POST /calendar/events/e-1/remind')),
        hasLength(1));
    expect(find.text('Reminder sent to 2 people.'), findsOneWidget);
  });

  for (final (code, words) in [
    ('REMINDER_QUIET_HOURS', 'after 7:00 AM Nepal time'),
    ('REMINDER_ALREADY_SENT', 'already sent today'),
  ]) {
    testWidgets('says when a reminder can be sent ($code)', (tester) async {
      final server = await _open(tester);
      server.remind = () => jsonResponse({'errorCode': code, 'message': 'raw'}, 409);
      await tester.tap(find.byKey(const ValueKey('roster-remind')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('roster-remind-yes')));
      await tester.pumpAndSettle();
      expect(find.textContaining(words), findsOneWidget);
    });
  }

  testWidgets('only the organizer is offered the reminder', (tester) async {
    await _open(tester, host: 'somebody-else');
    expect(find.byKey(const ValueKey('roster-remind')), findsNothing);
  });
}
