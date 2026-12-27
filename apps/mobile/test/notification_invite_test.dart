import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/native_push_inbox_entry.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';
import 'package:kashyap_mobile/widgets/notification_invite.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_push_inbox_router_test.dart' show FakeInboxEvents;
import 'native_session_test.dart' show jsonResponse;

final sheet = find.text('Never miss a family day');
const later = Key('notification-invite-later');
const accept = Key('notification-invite-accept');

void main() {
  late GenealogyApiService api;
  late NativePushInboxRouter router;
  late FakeInboxEvents events;
  Object? registration;
  var enables = 0;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    resetNotificationInviteGuard();
    registration = null;
    enables = 0;
    api = GenealogyApiService(
        client: MockClient(
            (_) async => jsonResponse({'registration': registration})))
      ..setAuthToken('fictional-first');
    events = FakeInboxEvents();
    router = NativePushInboxRouter(api, events);
  });
  tearDown(() async {
    await router.close();
    await events.close();
    api.dispose();
  });

  Future<void> app(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: NativePushInboxEntry(
            apiService: api,
            router: router,
            onEnablePush: () async {
              enables++;
              return true;
            },
            child: const Scaffold(body: Text('A main tab')))));
    await tester.pumpAndSettle();
  }

  Future<void> act(WidgetTester tester) async {
    markNotificationWorthyAct(api);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, Key key) async {
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  /// As if the 14 days had gone by.
  Future<void> wait() => SharedPreferencesAsync()
      .setInt('notification_invite_next_after', 0);

  testWidgets('nothing on the first frame; a useful act brings one sheet',
      (tester) async {
    await app(tester);
    expect(sheet, findsNothing);
    markNotificationWorthyAct(api);
    markNotificationWorthyAct(api);
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    await act(tester);
    expect(sheet, findsOneWidget);
    await press(tester, accept);
    expect(enables, 1);
    await act(tester);
    expect(sheet, findsNothing);
  });

  testWidgets('never in the middle of a flow: it waits for the main tab',
      (tester) async {
    await app(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('A flow'))));
    await tester.pumpAndSettle();
    await act(tester);
    expect(sheet, findsNothing);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
  });

  testWidgets('"Not now" asks once more, after 14 days and another act',
      (tester) async {
    await app(tester);
    await act(tester);
    await press(tester, later);
    await act(tester);
    expect(sheet, findsNothing, reason: 'too soon');
    await wait();
    await app(tester);
    expect(sheet, findsNothing, reason: 'the days alone are not an act');
    await act(tester);
    expect(sheet, findsOneWidget);
    await press(tester, later);
    await wait();
    await act(tester);
    expect(sheet, findsNothing, reason: 'two refusals end it');
  });

  testWidgets('a phone asked by the old version counts its days from now',
      (tester) async {
    final prefs = SharedPreferencesAsync();
    await prefs.setBool('notification_invite_shown', true);
    final before = DateTime.now();
    // Opening the app is enough; no act yet.
    await app(tester);
    final next = await prefs.getInt('notification_invite_next_after');
    expect(await prefs.getInt('notification_invite_declines'), 1);
    expect(next,
        greaterThanOrEqualTo(before.add(notificationInviteCooldown).millisecondsSinceEpoch));
    await act(tester);
    expect(sheet, findsNothing);
    await wait();
    await act(tester);
    expect(sheet, findsOneWidget);
    await press(tester, later);
    await wait();
    await act(tester);
    expect(sheet, findsNothing);
  });

  testWidgets('never when the phone is already registered', (tester) async {
    registration = {'platform': 'ANDROID'};
    await app(tester);
    await act(tester);
    expect(sheet, findsNothing);
  });

  testWidgets(
      'signing out with the sheet up records nothing and does not block the next',
      (tester) async {
    await app(tester);
    await act(tester);
    expect(sheet, findsOneWidget);
    // The app is rebuilt for another session: the sheet never answers.
    api.setAuthToken('fictional-second');
    await app(tester);
    expect(sheet, findsNothing, reason: 'the first member\'s act is not theirs');
    expect(await SharedPreferencesAsync().getInt('notification_invite_declines'),
        isNull);
    await act(tester);
    expect(sheet, findsOneWidget);
  });

  testWidgets('an answer given after the session ended is nobody\'s',
      (tester) async {
    await app(tester);
    await act(tester);
    api.setAuthToken('fictional-second');
    await press(tester, accept);
    expect(enables, 0);
    expect(await SharedPreferencesAsync().getBool('notification_invite_done'),
        isNull);
  });

  testWidgets('the listener goes with the page', (tester) async {
    await app(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await act(tester);
    expect(tester.takeException(), isNull);
    expect(sheet, findsNothing);
  });
}
