import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/events/calendar_event_history_screen.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'native_session_test.dart' show jsonResponse;

Future<void> openMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('detail-menu')));
  await tester.pumpAndSettle();
}

Future<void> openHistory(WidgetTester tester) async {
  await openMenu(tester);
  await tester.tap(find.text('Event history'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('manager cancellation reloads the authoritative cancelled history on a phone', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(411, 731);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var cancelled = false;
    final api = GenealogyApiService(client: MockClient((r) async {
      if (r.url.path.endsWith('/history')) {
        return jsonResponse([
          if (cancelled) {'version': 3, 'action': 'CALENDAR_EVENT_CANCELLED'},
          {'version': 2, 'action': 'CALENDAR_EVENT_UPDATED'},
          {'version': 1, 'action': 'CALENDAR_EVENT_CREATED'},
        ]);
      }
      return jsonResponse({
        'id': 'event', 'title': 'Updated synthetic calendar integration',
        'description': 'Synthetic event; no cultural calculations.',
        'location': 'Synthetic test venue', 'canManage': true,
        'startsAt': '2026-11-11T04:15:00Z',
        'rsvpCounts': {'going': 1, 'maybe': 0, 'declined': 0},
        'lifecycleState': cancelled ? 'CANCELLED' : 'ACTIVE',
      });
    }))..setAuthToken('mock');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: CalendarEventDetailScreen(
      api: api, eventId: 'event', onEdit: (_) async {},
      onCancel: (_) async { cancelled = true; },
    )));
    await tester.pumpAndSettle();
    await openMenu(tester);
    await tester.tap(find.text('Cancel event'));
    await tester.pumpAndSettle();
    expect(cancelled, isTrue);
    expect(find.byKey(const ValueKey('detail-rsvp-GOING')), findsNothing);
    await openHistory(tester);
    expect(find.text('Update 3 · Cancelled'), findsOneWidget);
  });
  testWidgets(
      'detail fetches manager history, uses RSVP endpoint and reloads authoritative state',
      (tester) async {
    final paths = <String>[];
    String? rsvp;
    final api = GenealogyApiService(client: MockClient((r) async {
      paths.add('${r.method} ${r.url.path}');
      if (r.method == 'POST') {
        expect(r.url.path, '/calendar/events/event/rsvp');
        rsvp = jsonDecode(r.body)['response'];
        return jsonResponse({'success': true, 'myRsvp': rsvp});
      }
      if (r.url.path.endsWith('/history')) {
        return jsonResponse([
          {
            'version': 1,
            'action': 'CALENDAR_EVENT_CREATED',
            'snapshot': {'private': 'must not render'}
          }
        ]);
      }
      if (r.url.path.endsWith('/roster')) {
        return jsonResponse({'eventId': 'event', 'people': []});
      }
      return jsonResponse({
        'id': 'event',
        'title': 'Synthetic event',
        'canManage': true,
        'myRsvp': rsvp,
        'lifecycleState': 'ACTIVE',
        'startsAt': '2999-11-10T04:15:00Z'
      });
    }))
      ..setAuthToken('mock');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CalendarEventDetailScreen(api: api, eventId: 'event')));
    await tester.pumpAndSettle();
    expect(find.textContaining('must not render'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('detail-rsvp-GOING')));
    await tester.pumpAndSettle();
    expect(rsvp, 'GOING');
    expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('detail-rsvp-GOING')))
            .selected,
        isTrue);
    // History is read only when its page is opened.
    await openHistory(tester);
    expect(find.byType(CalendarEventHistoryScreen), findsOneWidget);
    expect(find.text('Update 1 · Created'), findsOneWidget);
    expect(find.textContaining('must not render'), findsNothing);
    expect(paths, [
      'GET /calendar/events/event',
      'GET /calendar/events/event/roster',
      'POST /calendar/events/event/rsvp',
      'GET /calendar/events/event',
      'GET /calendar/events/event/roster',
      'GET /calendar/events/event/history'
    ]);
  });
  testWidgets(
      'invitee has no manager controls/history request and cancelled event has no RSVP',
      (tester) async {
    final api = GenealogyApiService(client: MockClient((r) async {
      expect(r.url.path, '/calendar/events/event');
      return jsonResponse({
        'id': 'event',
        'title': 'Synthetic event',
        'canManage': false,
        'lifecycleState': 'CANCELLED'
      });
    }))
      ..setAuthToken('mock');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CalendarEventDetailScreen(
            api: api,
            eventId: 'event',
            onEdit: (_) async {},
            onCancel: (_) async {})));
    await tester.pumpAndSettle();
    // A guest's menu only offers to report the event.
    await tester.tap(find.byKey(const ValueKey('detail-menu')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Report'), findsOneWidget);
    expect(find.text('Event history'), findsNothing);
    expect(find.text('Edit event'), findsNothing);
    expect(find.text('Cancel event'), findsNothing);
    expect(find.byKey(const ValueKey('detail-rsvp-GOING')), findsNothing);
  });
  testWidgets(
      'session replacement clears a late detail and makes no private history request',
      (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    final api = GenealogyApiService(client: MockClient((r) async {
      expect(r.url.path, '/calendar/events/event');
      return jsonResponse(await pending.future);
    }))
      ..setAuthToken('a');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CalendarEventDetailScreen(api: api, eventId: 'event')));
    api.setAuthToken('b');
    pending.complete(
        {'id': 'event', 'title': 'Old private event', 'canManage': true});
    await tester.pumpAndSettle();
    expect(find.text('Old private event'), findsNothing);
    expect(find.textContaining('Your sign-in changed'), findsOneWidget);
  });
  testWidgets('malformed detail cannot display cached or invented event fields',
      (tester) async {
    final api = GenealogyApiService(
        client: MockClient((_) async =>
            jsonResponse({'id': 'wrong', 'title': 'Do not display'})))
      ..setAuthToken('mock');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CalendarEventDetailScreen(api: api, eventId: 'event')));
    await tester.pumpAndSettle();
    expect(find.text('Do not display'), findsNothing);
    expect(find.textContaining('Event unavailable'), findsOneWidget);
  });

  testWidgets(
      'a phone away from Nepal shows its own time under Nepal time, worked out on the phone',
      (tester) async {
    // New York in winter: UTC-5. The date there is still the day before.
    phoneOffsetAt = (_) => const Duration(hours: -5);
    addTearDown(resetPhoneOffset);
    final api = GenealogyApiService(client: MockClient((r) async {
      expect(r.url.path, '/calendar/events/event');
      expect(r.url.queryParameters.containsKey('tz'), isFalse);
      return jsonResponse({
        'id': 'event',
        'title': 'Timed gathering',
        'canManage': false,
        'isAllDay': false,
        'lifecycleState': 'ACTIVE',
        'startsAt': '2027-01-02T22:30:00Z',
      });
    }))
      ..setAuthToken('mock');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CalendarEventDetailScreen(api: api, eventId: 'event')));
    await tester.pumpAndSettle();

    final nepalFinder = find.textContaining('3 Jan 2027 · 4:15\u00A0AM');
    final localFinder = find.byKey(const ValueKey('detail-device-local-time'));
    expect(nepalFinder, findsOneWidget);
    expect(find.text(
        'Your time (UTC-5): 18 Poush · Sat 2 Jan, 5:30\u00A0PM'), findsOneWidget);
    expect(tester.getTopLeft(nepalFinder).dy,
        lessThan(tester.getTopLeft(localFinder).dy));
  });

  testWidgets('no second line on Nepal time or for an all-day event',
      (tester) async {
    var allDay = false;
    final api = GenealogyApiService(
        client: MockClient((_) async => jsonResponse({
              'id': 'event',
              'title': 'Gathering',
              'canManage': false,
              'isAllDay': allDay,
              'lifecycleState': 'ACTIVE',
              'startsAt': '2026-11-10T04:15:00Z',
              if (allDay) 'solarDate': '2083-07-24',
            })))
      ..setAuthToken('mock');
    addTearDown(api.dispose);
    addTearDown(resetPhoneOffset);
    for (final (offset, whole) in const [
      (Duration(hours: 5, minutes: 45), false),
      (Duration(hours: -5), true),
    ]) {
      phoneOffsetAt = (_) => offset;
      allDay = whole;
      await tester.pumpWidget(MaterialApp(
          home: CalendarEventDetailScreen(
              key: ValueKey(whole), api: api, eventId: 'event')));
      await tester.pumpAndSettle();
      expect(find.text('Gathering'), findsOneWidget);
      expect(
          find.byKey(const ValueKey('detail-device-local-time')), findsNothing);
    }
  });
}
