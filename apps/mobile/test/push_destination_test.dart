import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/family_code_chat_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/native_push_inbox_entry.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/push_destination.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_push_inbox_router_test.dart' show FakeInboxEvents;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

class _Events extends FakeInboxEvents implements PushKindSource, PushDeliveryIdSource {
  @override
  PushKind openedKind = PushKind.other;
  @override
  PushKind arrivedKind = PushKind.other;
  @override
  String? openedDeliveryId;
  @override
  String? arrivedDeliveryId;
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

class _NoContext extends Fake implements BuildContext {}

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
      // Sent in one language when the member chose one.
      for (final half in line.split(' / ')) {
        expect(pushKindOf(half), pushKindOf(line), reason: half);
      }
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
      (PushKind.requestConfirmed, MyChangeRequestsScreen),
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

  testWidgets('deliveryId asks exact target endpoint first and opens exact chat or event',
      (tester) async {
    const chatDelivery = '11111111-1111-4111-8111-111111111111';
    const eventDelivery = '22222222-2222-4222-8222-222222222222';
    const chatId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    const otherChatId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    const eventId = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
    final token =
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1'})))}.s';
    final exactApi = _Api(client: MockClient((request) async {
      final path = request.url.path;
      if (path == '/notifications/deliveries/$chatDelivery/target') {
        return jsonResponse({'kind': 'chat', 'id': chatId});
      }
      if (path == '/notifications/deliveries/$eventDelivery/target') {
        return jsonResponse({'kind': 'event', 'id': eventId});
      }
      if (path == '/chat/conversations') {
        return jsonResponse([
          {'id': otherChatId, 'type': 'DIRECT', 'title': 'Other', 'isParticipant': true, 'unreadCount': 2},
          {'id': chatId, 'type': 'DIRECT', 'title': 'Exact', 'isParticipant': true, 'unreadCount': 1},
        ]);
      }
      if (path == '/calendar/events/$eventId') {
        return jsonResponse({'id': eventId, 'title': 'Exact ceremony', 'lifecycleState': 'ACTIVE', 'canManage': false});
      }
      return jsonResponse({'message': 'Not Found'}, 404);
    }))
      ..setAuthToken(token);
    addTearDown(exactApi.dispose);

    final exactRouter = NativePushInboxRouter(exactApi, events);
    addTearDown(exactRouter.close);
    events.openedKind = PushKind.chat;
    events.openedDeliveryId = chatDelivery;
    await exactRouter.start();
    await tester.pumpWidget(MaterialApp(
      home: NativePushInboxEntry(
        apiService: exactApi,
        router: exactRouter,
        child: const Scaffold(body: Text('Home')),
      ),
    ));
    events.taps.add(null);
    await settle(tester);
    expect(find.byType(ChatConversationScreen), findsOneWidget);
    expect(
      tester.widget<ChatConversationScreen>(find.byType(ChatConversationScreen)).conversation['id'],
      chatId,
    );

    events.openedKind = PushKind.newEvent;
    events.openedDeliveryId = eventDelivery;
    events.taps.add(null);
    await settle(tester);
    expect(find.byType(CalendarEventDetailScreen), findsOneWidget);
    expect(
      tester.widget<CalendarEventDetailScreen>(find.byType(CalendarEventDetailScreen)).eventId,
      eventId,
    );
    await tester.pumpWidget(const SizedBox());
  });

  test('a notice to a family admin opens My family, where "To review" is', () async {
    const delivery = '88888888-8888-4888-8888-888888888888';
    final adminApi = _Api(client: MockClient((request) async =>
        jsonResponse({'kind': 'toReview'})))
      ..setAuthToken(
          'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1'})))}.s');
    addTearDown(adminApi.dispose);
    final page = await pushDestination(adminApi, PushKind.other, deliveryId: delivery);
    expect(page, isNotNull);
    expect(page!(_NoContext()), isA<FamilyGroupScreen>());
  });

  test('all 6 family-code push lines open their right page', () async {
    final token =
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1'})))}.s';
    expect(pushKindOf('Someone asked to join with a family code.'),
        PushKind.familyCodeJoin);
    expect(pushKindOf('Your request to join has been approved.'),
        PushKind.familyCodeJoinApproved);
    expect(pushKindOf('There is news about your request.'),
        PushKind.familyCodeJoinEnded);
    expect(pushKindOf('Your request to join has ended.'),
        PushKind.familyCodeJoinEnded);
    expect(pushKindOf('You have a new message.'),
        PushKind.familyCodeJoinChat);
    expect(pushKindOf('Your approval was undone. Your request is waiting again.'),
        PushKind.familyCodeJoinUndone);

    // Waiting & approved -> FamilyGroupScreen
    final memberApi = _Api(client: MockClient((_) async => jsonResponse({}, 404)))
      ..setAuthToken(token);
    addTearDown(memberApi.dispose);
    expect((await pushDestination(memberApi, PushKind.familyCodeJoin))!(_NoContext()),
        isA<FamilyGroupScreen>());
    expect((await pushDestination(memberApi, PushKind.familyCodeJoinApproved))!(_NoContext()),
        isA<FamilyGroupScreen>());

    // Declined / ended -> HalfApprovedShell (ended outcome)
    final endedApi = _Api(client: MockClient((req) async {
      if (req.url.path == '/family-code-join/me') {
        return jsonResponse({
          'items': [
            {
              'id': 'req-end',
              'familyId': 'fam-1',
              'codeId': 'c-1',
              'accountId': 'u-1',
              'kind': 'ADD_SELF',
              'status': 'DECLINED',
              'createdAt': '2026-12-27T10:00:00Z',
            }
          ],
        });
      }
      return jsonResponse({'kind': 'family'});
    }))
      ..setAuthToken(token);
    addTearDown(endedApi.dispose);
    final endedPage = (await pushDestination(
      endedApi,
      PushKind.familyCodeJoinEnded,
      deliveryId: '99999999-9999-4999-8999-999999999999',
    ))!(_NoContext());
    expect(endedPage, isA<HalfApprovedShell>());
    expect((endedPage as HalfApprovedShell).initialRequest.status.isEnded, isTrue);

    // Undone -> HalfApprovedShell (waiting)
    final waitingApi = _Api(client: MockClient((req) async {
      if (req.url.path == '/family-code-join/me') {
        return jsonResponse({
          'items': [
            {
              'id': 'req-wait',
              'familyId': 'fam-1',
              'codeId': 'c-1',
              'accountId': 'u-1',
              'kind': 'ADD_SELF',
              'status': 'WAITING',
              'createdAt': '2026-12-27T10:00:00Z',
            }
          ],
        });
      }
      if (req.url.path == '/family-code-join/requests/req-wait/chats') {
        return jsonResponse({
          'threads': [
            {
              'otherUserId': 'admin-1',
              'nameEn': 'Hari',
              'messageCount': 1,
              'blocked': false,
              'blockedByMe': false,
              'canWrite': true,
            }
          ],
        });
      }
      return jsonResponse({'kind': 'family'});
    }))
      ..setAuthToken(token);
    addTearDown(waitingApi.dispose);
    final undonePage = (await pushDestination(
      waitingApi,
      PushKind.familyCodeJoinUndone,
      deliveryId: '99999999-9999-4999-8999-999999999998',
    ))!(_NoContext());
    expect(undonePage, isA<HalfApprovedShell>());
    expect((undonePage as HalfApprovedShell).initialRequest.status.isWaiting, isTrue);

    // Chat message for applicant with 1 admin thread -> FamilyCodeChatScreen
    final chatPage = (await pushDestination(
      waitingApi,
      PushKind.familyCodeJoinChat,
      deliveryId: '99999999-9999-4999-8999-999999999997',
    ))!(_NoContext());
    expect(chatPage, isA<FamilyCodeChatScreen>());
    // Chat message for admin (no own waiting request) -> FamilyGroupScreen
    expect((await pushDestination(memberApi, PushKind.familyCodeJoinChat))!(_NoContext()),
        isA<FamilyGroupScreen>());
  });

  test('404 or inbox target does not fall back to guessing; timeout falls back safely', () async {
    const lostDelivery = '33333333-3333-4333-8333-333333333333';
    const foreignDelivery = '44444444-4444-4444-8444-444444444444';
    const serverDownDelivery = '55555555-5555-4555-8555-555555555555';
    final token =
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1'})))}.s';
    final testApi = _Api(client: MockClient((request) async {
      final path = request.url.path;
      if (path == '/notifications/deliveries/$lostDelivery/target') {
        return jsonResponse({'kind': 'inbox'});
      }
      if (path == '/notifications/deliveries/$foreignDelivery/target') {
        return jsonResponse({'message': 'Not Found'}, 404);
      }
      if (path == '/notifications/deliveries/$serverDownDelivery/target') {
        return jsonResponse({'message': 'Unavailable'}, 503);
      }
      if (path == '/chat/conversations') {
        return jsonResponse([
          {'id': 'c-1', 'type': 'DIRECT', 'title': 'Single unread', 'isParticipant': true, 'unreadCount': 1},
        ]);
      }
      return jsonResponse({'message': 'Not Found'}, 404);
    }))
      ..setAuthToken(token);
    addTearDown(testApi.dispose);

    expect(await pushDestination(testApi, PushKind.chat, deliveryId: lostDelivery), isNull);
    expect(await pushDestination(testApi, PushKind.chat, deliveryId: foreignDelivery), isNull);
    final fallback = await pushDestination(testApi, PushKind.chat, deliveryId: serverDownDelivery);
    expect(fallback, isNotNull);

    final timeoutApi = _Api(client: MockClient((request) async {
      if (request.url.path.endsWith('/target')) {
        throw TimeoutException('slow');
      }
      if (request.url.path == '/chat/conversations') {
        return jsonResponse([
          {'id': 'c-1', 'type': 'DIRECT', 'title': 'Single unread', 'isParticipant': true, 'unreadCount': 1},
        ]);
      }
      return jsonResponse({'message': 'Not Found'}, 404);
    }))
      ..setAuthToken(token);
    addTearDown(timeoutApi.dispose);
    expect(await pushDestination(timeoutApi, PushKind.chat, deliveryId: serverDownDelivery), isNotNull);
  });

  test('sign-out or account switch fences deliveryId and in-flight target lookup', () async {
    const delivery = '66666666-6666-4666-8666-666666666666';
    final tokenA =
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-a'})))}.s';
    final tokenB =
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-b'})))}.s';
    final delayed = Completer<void>();
    final switchApi = _Api(client: MockClient((request) async {
      if (request.url.path == '/notifications/deliveries/$delivery/target') {
        await delayed.future;
        return jsonResponse({'kind': 'event', 'id': '77777777-7777-4777-8777-777777777777'});
      }
      return jsonResponse({'message': 'Not Found'}, 404);
    }))
      ..setAuthToken(tokenA);
    addTearDown(switchApi.dispose);

    final switchRouter = NativePushInboxRouter(switchApi, events);
    addTearDown(switchRouter.close);
    events.openedKind = PushKind.newEvent;
    events.openedDeliveryId = delivery;
    await switchRouter.start();
    events.taps.add(null);
    expect(switchRouter.openedDeliveryId, delivery);

    final inFlight = pushDestination(switchApi, PushKind.newEvent, deliveryId: delivery);
    switchApi.setAuthToken(tokenB);
    expect(switchRouter.openedDeliveryId, isNull);
    delayed.complete();
    expect(await inFlight, isNull);
  });
}
