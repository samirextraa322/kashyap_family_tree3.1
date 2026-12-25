import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/localization/calendar_labels.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'calendar_composition_test.dart' show tapEventAction;
import 'native_session_test.dart' show jsonResponse;

void main() {
  testWidgets('cancelling from detail preserves its route and reloads manager history', (tester) async {
    var cancelled = false;
    final service = GenealogyApiService(client: MockClient((request) async {
      final event = {'id': 'event-1', 'title': 'Fictional gathering',
        'eventType': 'GENERAL_EVENT', 'audienceScope': 'PRIVATE',
        'version': cancelled ? 3 : 2, 'canManage': true,
        'lifecycleState': cancelled ? 'CANCELLED' : 'ACTIVE'};
      if (request.method == 'POST') {
        expect(request.url.path, '/calendar/events/event-1/cancel');
        expect(jsonDecode(request.body), {'version': 2, 'reason': 'Fictional cancellation'});
        cancelled = true;
        return jsonResponse({...event, 'version': 3, 'lifecycleState': 'CANCELLED'});
      }
      if (request.url.path.endsWith('/history')) { return jsonResponse([
        {'version': cancelled ? 3 : 2,
          'action': cancelled ? 'CALENDAR_EVENT_CANCELLED' : 'CALENDAR_EVENT_UPDATED'}]); }
      return jsonResponse(request.url.path == '/calendar/events' ? [event] : event);
    }))..setAuthToken('mock-access');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CalendarEventsScreen(apiService: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fictional gathering'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel event'));
    // The detail shows an active operation while its dialog is open.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byKey(const ValueKey('calendar-title')), 'Fictional cancellation');
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel the event'));
    await tester.pumpAndSettle();
    expect(cancelled, isTrue);
    await tester.tap(find.byKey(const ValueKey('detail-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Event history'));
    await tester.pumpAndSettle();
    expect(find.text('Update 3 · Cancelled'), findsOneWidget);
  });
  testWidgets('organizer cancellation sends current version and disables RSVP after reload', (tester) async {
    var cancelled = false;
    final service = GenealogyApiService(client: MockClient((request) async {
      if (request.method == 'POST') {
        expect(request.url.path, '/calendar/events/event-1/cancel');
        expect(jsonDecode(request.body), {'version': 2, 'reason': 'Fictional cancellation'});
        cancelled = true;
        return jsonResponse({});
      }
      return jsonResponse([{'id': 'event-1', 'title': 'Fictional gathering', 'audienceScope': 'COMMUNITY',
        'version': cancelled ? 3 : 2, 'canManage': true, 'lifecycleState': cancelled ? 'CANCELLED' : 'ACTIVE'}]);
    }))..setAuthToken('mock-access');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CalendarEventsScreen(apiService: service)));
    await tester.pumpAndSettle();
    await tapEventAction(tester, calendarLabels()['cancel']!);
    await tester.enterText(find.byType(TextField), 'Fictional cancellation');
    await tester.tap(find.text('Cancel the event'));
    await tester.pumpAndSettle();
    expect(cancelled, isTrue);
    expect(find.text(calendarLabels()['cancelled']!), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('rsvp-event-1-GOING'))).onSelected, isNull);
    expect(find.byKey(const ValueKey('event-actions-event-1')), findsNothing);
    expect(find.text(calendarLabels()['edit']!), findsNothing);
  });

  testWidgets('ordinary invitee has RSVP controls but no organizer controls', (tester) async {
    final service = GenealogyApiService(client: MockClient((_) async => jsonResponse([
      {'id': 'event-2', 'title': 'Fictional invitation', 'audienceScope': 'INVITED_ONLY', 'version': 1, 'canManage': false,
        'lifecycleState': 'ACTIVE', 'myRsvp': 'INVITED'}
    ])))..setAuthToken('mock-access');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CalendarEventsScreen(apiService: service)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('event-actions-event-2')), findsNothing);
    expect(find.text(calendarLabels()['edit']!), findsNothing);
    expect(find.text(calendarLabels()['cancel']!), findsNothing);
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('rsvp-event-2-GOING'))).onSelected, isNotNull);
  });
  testWidgets('calendar browser carries exact older-page cursor and resets on source filters', (tester) async {
    final queries=<Map<String,String>>[];
    final service=GenealogyApiService(client:MockClient((request)async{
      queries.add(request.url.queryParameters);
      final older=request.url.queryParameters.containsKey('before');
      return jsonResponse({'items':[{'title':older?'Earlier fictional event':'Latest fictional event','eventType':'GENERAL_EVENT','audienceScope':'COMMUNITY','lifecycleState':'ACTIVE','solarDate':'2083-05-15'}],'nextBefore':older?null:'9007199254740993'});
    }))..setAuthToken('mock-access');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CalendarBrowseScreen(api:service)));await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Show more'));await tester.tap(find.text('Show more'));await tester.pumpAndSettle();
    expect(queries.last['before'],'9007199254740993');expect(find.text('Earlier fictional event'),findsOneWidget);
    expect(find.text('Latest fictional event'),findsOneWidget);
    expect(find.text('Show more'),findsNothing);
    final year = find.byKey(const ValueKey('calendar-filter-year'));
    await tester.ensureVisible(year);
    expect(find.byType(TextField), findsNothing,
        reason: '2058-11-23 cannot be submitted as a year');
    final selector = tester.widget<DropdownButtonFormField<int>>(year);
    expect(selector.initialValue, 0);
    selector.onChanged!(2091);
    await tester.pump();
    expect(queries.length, 2);
    selector.onChanged!(2083);
    await tester.pump();
    await tester.ensureVisible(find.text('Show events'));await tester.tap(find.text('Show events'));await tester.pumpAndSettle();
    expect(queries.last,{'yearBs':'2083'});expect(find.text('Latest fictional event'),findsOneWidget);
  });

  testWidgets('browse displays Nepal midnight while preserving BS and undated Tithi', (tester) async {
    final service = GenealogyApiService(client: MockClient((_) async => jsonResponse({
      'items': [
        {'title':'AD boundary', 'startsAt':'2026-12-31T18:25:00Z'},
        {'title':'BS source', 'solarDate':'2083-05-15'},
        {'title':'Tithi source', 'tithiYearBs':2083, 'tithiMonthBs':5, 'tithiPaksha':'SHUKLA', 'tithiNumber':3},
      ].map((e) => {...e, 'eventType':'GENERAL_EVENT', 'audienceScope':'COMMUNITY', 'lifecycleState':'ACTIVE'}).toList(),
      'nextBefore':null,
    })))..setAuthToken('mock-access');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CalendarBrowseScreen(api:service)));
    await tester.pumpAndSettle();
    // Both calendars in words, no zone code.
    expect(find.textContaining('1 Jan 2027 · 12:10\u00A0AM'), findsOneWidget);
    expect(find.textContaining('UTC'), findsNothing);
    expect(find.textContaining('15 Bhadra 2083 BS · '), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Bhadra 2083 BS · Shukla Paksha 3 · Tithi conversion unavailable'), 200, scrollable:find.byWidgetPredicate((w)=>w is Scrollable && w.axisDirection==AxisDirection.down));
    expect(find.text('Bhadra 2083 BS · Shukla Paksha 3 · Tithi conversion unavailable'), findsOneWidget);
    expect(find.textContaining('2026-12-31T18:25'), findsNothing);
  });

  for (final (locale, cancelledWord) in [('en', 'Cancelled'), ('ne', 'रद्द भएको')]) {
    testWidgets('browse is in date order and marks cancelled events ($locale)', (tester) async {
      final service = GenealogyApiService(client: MockClient((_) async => jsonResponse({
        'items': [
          {'title':'Third', 'startsAt':'2027-03-01T10:00:00Z'},
          {'title':'Tithi only', 'tithiYearBs':2083, 'tithiMonthBs':5, 'tithiNumber':3},
          {'title':'First', 'solarDate':'2083-05-15'},
          {'title':'Second', 'startsAt':'2026-12-31T10:00:00Z', 'lifecycleState':'CANCELLED'},
        ].map((e) => {'eventType':'GENERAL_EVENT', 'audienceScope':'COMMUNITY', 'lifecycleState':'ACTIVE', ...e}).toList(),
        'nextBefore':null,
      })))..setAuthToken('mock-access');
      addTearDown(service.dispose);
      await tester.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
          locale: Locale(locale),
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CalendarBrowseScreen(api: service)));
      await tester.pumpAndSettle();
      final tops = [for (final title in ['First', 'Second', 'Third', 'Tithi only']) tester.getTopLeft(find.text(title)).dy];
      expect(tops, [...tops]..sort());
      expect(find.text(cancelledWord), findsOneWidget);
      expect(find.descendant(of: find.widgetWithText(ListTile, 'Second'), matching: find.text(cancelledWord)), findsOneWidget);
    });
  }
}
