import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/localization/calendar_labels.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'server_wait_test.dart' show hostPage;
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

void main() {
  testWidgets('WAKE-62 calendar shows saved events during gateway replay', (tester) async {
    var sleeping = false;
    var calls = 0;
    final service = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      lastSeenStore: MemoryLastSeenStore(),
      client: MockClient((_) async {
        calls++;
        return sleeping ? hostPage(503) : jsonResponse([
          {'id': 'fictional-event', 'title': 'Saved family gathering',
            'eventType': 'GENERAL_EVENT', 'audienceScope': 'INVITED_ONLY',
            'lifecycleState': 'ACTIVE'},
        ]);
      }),
    )..setAuthToken('h.eyJzdWIiOiJtZSJ9.s');
    addTearDown(service.dispose);
    await service.getCalendarEvents();
    sleeping = true;
    await tester.pumpWidget(MaterialApp(home: CalendarEventsScreen(apiService: service)));
    await tester.pumpAndSettle();
    expect(find.text('Saved family gathering'), findsOneWidget);
    final first = calls;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 3));
    }
    expect(calls, greaterThan(first));
    expect(find.text('Saved family gathering'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
    await tester.pump();
  });

  testWidgets('calendar bilingual selectors fit a narrow Android viewport',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final service = GenealogyApiService(
        client: MockClient((_) async => jsonResponse([])))
      ..setAuthToken('mock-access');
    addTearDown(service.dispose);
    await tester.pumpWidget(
        MaterialApp(home: CalendarEventsScreen(apiService: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(calendarLabels()['create']!));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final more = find.byKey(const ValueKey('calendar-more-options'));
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    final type = find.byKey(const ValueKey('calendar-event-type'));
    await tester.ensureVisible(type);
    await tester.tap(type);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text(calendarLabels()['communityMeeting']!).last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
