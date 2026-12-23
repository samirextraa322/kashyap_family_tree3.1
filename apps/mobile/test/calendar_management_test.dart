import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/localization/calendar_labels.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/calendar_period_screen.dart';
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
    await tester.tap(find.widgetWithText(FilledButton, calendarLabels()['save']!));
    await tester.pumpAndSettle();
    expect(cancelled, isTrue);
    await tester.tap(find.byKey(const ValueKey('detail-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Event history'));
    await tester.pumpAndSettle();
    expect(find.text('Version 3 · Cancelled'), findsOneWidget);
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
    await tester.tap(find.text(calendarLabels()['save']!));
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
    await tester.ensureVisible(find.text('Older calendar events'));await tester.tap(find.text('Older calendar events'));await tester.pumpAndSettle();
    expect(queries.last['before'],'9007199254740993');expect(find.text('Earlier fictional event'),findsOneWidget);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'Older calendar events')).onPressed,isNull);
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
    await tester.ensureVisible(find.text('Apply calendar filters'));await tester.tap(find.text('Apply calendar filters'));await tester.pumpAndSettle();
    expect(queries.last,{'yearBs':'2083'});expect(find.text('Latest fictional event'),findsOneWidget);
  });

  testWidgets('calendar opens the current Nepal month without a second action', (tester) async {
    final queries = <Map<String,String>>[];
    final service = GenealogyApiService(client: MockClient((request) async {
      final q = request.url.queryParameters;
      queries.add(q);
      return jsonResponse({
        'period': {'source': q['source'], 'view': q['view'], 'date': q['date']},
        'days': [{'date': q['date'], 'count': 0}],
        'items': [], 'undatedCount': 0, 'nextBefore': null,
      });
    }))..setAuthToken('mock-access');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CalendarPeriodScreen(api: service, loadCurrentMonth: true)));
    await tester.pumpAndSettle();
    final nepal = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 45));
    final today = nepal.toIso8601String().substring(0, 10);
    expect(queries.single, {'source':'AD','view':'MONTH','date':today});
    await tester.ensureVisible(find.byKey(ValueKey('calendar-day-$today')));
    // The "Today" button shares the label, so look for the marker in today's cell.
    expect(
        find.descendant(
            of: find.byKey(ValueKey('calendar-day-$today')),
            matching: find.text('Today')),
        findsOneWidget);
  });

  testWidgets('month cells open the source day and agenda retains exact composite cursor', (tester) async {
    final queries=<Map<String,String>>[];
    final service=GenealogyApiService(client:MockClient((request)async{
      final q=request.url.queryParameters;queries.add(q);
      return jsonResponse({'period':{'source':q['source'],'view':q['view'],'date':q['date'],'daysInMonth':31,'previousDate':'2026-09-01','nextDate':'2026-11-01'},'days':[{'date':'2026-10-06','count':2}],'undatedCount':0,'items':[{'id':'period-event','title':'Fictional source period','displayDate':'2026-10-06','startsAt':'2026-10-06T04:00:00Z','eventType':'GENERAL_EVENT','lifecycleState':'ACTIVE'}],'nextBefore':q.containsKey('before')?null:'2026-10-06|9007199254740993'});
    }))..setAuthToken('mock-access');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CalendarPeriodScreen(api:service)));await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField),'2026-10-06');
    await tester.ensureVisible(find.text('Show calendar period'));await tester.tap(find.text('Show calendar period'));await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('calendar-day-2026-10-06')));await tester.pumpAndSettle();await tester.tap(find.byKey(const ValueKey('calendar-day-2026-10-06')));await tester.pumpAndSettle();
    expect(queries.last,{'source':'AD','view':'DAY','date':'2026-10-06'});
    await tester.ensureVisible(find.byType(DropdownButtonFormField<String>).at(1));await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));await tester.pumpAndSettle();
    await tester.tap(find.text('Agenda for month').last);await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Show calendar period'));await tester.tap(find.text('Show calendar period'));await tester.pumpAndSettle();
    expect(queries.last['view'],'AGENDA');
    await tester.scrollUntilVisible(find.text('More period events'),250,scrollable:find.byWidgetPredicate((w)=>w is Scrollable && w.axisDirection==AxisDirection.down));await tester.tap(find.text('More period events'));await tester.pumpAndSettle();
    expect(queries.last['before'],'2026-10-06|9007199254740993');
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
    expect(find.text('2027-01-01 00:10 · Nepal UTC+05:45'), findsOneWidget);
    expect(find.text('15 Bhadra 2083 BS'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Bhadra 2083 BS · Shukla Paksha 3 · Tithi conversion unavailable'), 200, scrollable:find.byWidgetPredicate((w)=>w is Scrollable && w.axisDirection==AxisDirection.down));
    expect(find.text('Bhadra 2083 BS · Shukla Paksha 3 · Tithi conversion unavailable'), findsOneWidget);
    expect(find.textContaining('2026-12-31T18:25'), findsNothing);
  });

  testWidgets('period labels Nepal time without changing server day grouping or source query', (tester) async {
    final queries = <Map<String,String>>[];
    final service = GenealogyApiService(client:MockClient((request) async {
      queries.add(request.url.queryParameters);
      return jsonResponse({
        'period':{'source':'AD','view':'MONTH','date':'2027-01-01','previousDate':null,'nextDate':null},
        'days':[], 'undatedCount':0, 'nextBefore':null,
        'items':[{'title':'AD midnight','displayDate':'2027-01-01','startsAt':'2026-12-31T18:25:00Z','eventType':'GENERAL_EVENT','lifecycleState':'ACTIVE'}],
      });
    }))..setAuthToken('mock-access');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CalendarPeriodScreen(api:service)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2027-01-01');
    await tester.ensureVisible(find.text('Show calendar period'));
    await tester.tap(find.text('Show calendar period'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('2027-01-01 00:10 · Nepal UTC+05:45'), 200, scrollable:find.byWidgetPredicate((w)=>w is Scrollable && w.axisDirection==AxisDirection.down));
    expect(find.byWidgetPredicate((w) => w is Text && w.data == '2027-01-01'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '2027-01-01');
    expect(find.text('2027-01-01 00:10 · Nepal UTC+05:45'), findsOneWidget);
    expect(queries.single, {'source':'AD','view':'MONTH','date':'2027-01-01'});
  });

}
