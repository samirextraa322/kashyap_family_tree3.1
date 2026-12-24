import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/native_push_inbox_entry.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_push_inbox_router_test.dart' show FakeInboxEvents;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

class _Events extends FakeInboxEvents implements PushKindSource {
  @override
  PushKind openedKind = PushKind.other;
  @override
  PushKind arrivedKind = PushKind.other;
}

class _Api extends GenealogyApiService {
  _Api({super.client})
      : super(
            sessionStore: MemorySessionStore(),
            chatOutboxStore: MemoryChatOutboxStore());
  @override
  Future<ChatConnection> openChatConnection() async =>
      throw StateError('No socket in tests');
}

void main() {
  test('every line the server sends is recognised', () {
    final source = File(
            '../../services/api/src/modules/notifications/push-text.ts')
        .readAsStringSync();
    final lines = RegExp(r"\['[A-Z_]+', '([^']+)'\]")
        .allMatches(source)
        .map((match) => match[1]!)
        .toList();
    expect(lines.length, greaterThan(8));
    for (final line in lines) {
      expect(pushKindOf(line), isNot(PushKind.other), reason: line);
    }
    expect(pushKindOf('नयाँ सन्देश / New message'), PushKind.chat);
    expect(pushKindOf('नयाँ जानकारी / You have a new update'), PushKind.other);
    expect(pushKindOf(null), PushKind.other);
  });

  var conversations = <Map<String, dynamic>>[];
  var notices = <Map<String, dynamic>>[];
  late _Events events;
  late NativePushInboxRouter router;
  late _Api api;

  setUp(() {
    final token =
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1'})))}.s';
    conversations = [
      {
        'id': 'c-1',
        'type': 'DIRECT',
        'title': 'Fictional relative',
        'isParticipant': true,
        'unreadCount': 1
      }
    ];
    notices = [
      {
        'id': 'n-1',
        'action': 'CALENDAR_EVENT_CREATED',
        'calendarEventId': 'e-1',
        'readAt': null
      }
    ];
    api = _Api(client: MockClient((request) async {
      final path = request.url.path;
      if (path == '/chat/conversations') return jsonResponse(conversations);
      if (path == '/notifications') {
        return jsonResponse({'items': notices, 'nextCursor': null});
      }
      return jsonResponse({'message': 'none'}, 404);
    }))
      ..setAuthToken(token);
    events = _Events();
    router = NativePushInboxRouter(api, events);
  });
  tearDown(() async {
    await router.close();
    await events.close();
    api.dispose();
  });

  Widget entry() => MaterialApp(
      home: NativePushInboxEntry(
          apiService: api,
          router: router,
          child: const Scaffold(body: Text('Home'))));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final state in ['closed', 'background', 'open']) {
    for (final (kind, page) in [
      (PushKind.chat, ChatConversationScreen),
      (PushKind.newEvent, CalendarEventDetailScreen),
      (PushKind.linkRequest, LinkRequestsScreen),
    ]) {
      testWidgets('${kind.name} from $state opens its page', (tester) async {
        events.openedKind = kind;
        events.arrivedKind = kind;
        events.initial = state == 'closed';
        await router.start();
        await tester.pumpWidget(entry());
        if (state == 'background') events.taps.add(null);
        if (state == 'open') {
          events.arrivals.add(null);
          await settle(tester);
          await tester.tap(find.text('Open'));
        }
        await settle(tester);
        expect(find.byType(page), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('more than one fit shows the list instead of guessing',
      (tester) async {
    conversations.add({...conversations.single, 'id': 'c-2'});
    notices.add({...notices.single, 'id': 'n-2', 'calendarEventId': 'e-2'});
    events.openedKind = PushKind.chat;
    await router.start();
    await tester.pumpWidget(entry());
    events.taps.add(null);
    await settle(tester);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.byType(ChatConversationScreen), findsNothing);
    events.openedKind = PushKind.newEvent;
    events.taps.add(null);
    await settle(tester);
    expect(find.byType(NotificationInboxScreen), findsOneWidget);
    expect(find.byType(CalendarEventDetailScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
