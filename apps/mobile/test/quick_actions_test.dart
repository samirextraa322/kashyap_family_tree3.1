import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/localization/calendar_labels.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/memorial/memorial_page.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'native_session_test.dart' show jsonResponse;

GenealogyApiService _api(List<http.Request> calls,
    [Object? Function(http.Request)? reply]) {
  final api = GenealogyApiService(client: MockClient((request) async {
    calls.add(request);
    return jsonResponse(reply?.call(request) ??
        (request.method == 'POST'
            ? {'id': 'event-new', 'version': 1}
            : const <dynamic>[]));
  }))
    ..setAuthToken('mock-access');
  addTearDown(api.dispose);
  return api;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('adding an event opens the form at once and returns the new id',
      (tester) async {
    final calls = <http.Request>[];
    final api = _api(calls);
    String? created = 'not finished';
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async =>
                        created = await addCalendarEvent(context, api),
                    child: const Text('Add'))))));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('calendar-title'));
    expect(title, findsOneWidget);
    await tester.enterText(title, 'Fictional picnic');
    await _tap(tester, find.byKey(const ValueKey('calendar-datetime')));
    await _tap(tester, find.byKey(const ValueKey('family-date-choose')));
    await _tap(tester, find.text('OK').last);
    await _tap(tester, find.byKey(const ValueKey('calendar-audience-community')));
    // EVENT-64: nobody is messaged for a whole-family event, and it says so.
    expect(find.textContaining('nobody gets a message'), findsOneWidget);
    await _tap(tester, find.text('Show to the family'));
    expect(find.text('Event saved. Tell your family.'), findsOneWidget);
    expect(find.textContaining('Fictional picnic'), findsWidgets);
    await _tap(tester, find.byKey(const ValueKey('event-card-close')));
    final posts = calls.where((call) => call.method == 'POST').toList();
    expect(posts, hasLength(1));
    expect((jsonDecode(posts.single.body) as Map)['title'], 'Fictional picnic');
    expect(created, 'event-new');
    expect(find.text('Add').hitTestable(), findsOneWidget);
  });

  testWidgets('a private event is saved without offering to share it',
      (tester) async {
    final api = _api([]);
    String? created;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async =>
                        created = await addCalendarEvent(context, api),
                    child: const Text('Add'))))));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('calendar-title')), 'Fictional secret');
    await _tap(tester, find.byKey(const ValueKey('calendar-datetime')));
    await _tap(tester, find.byKey(const ValueKey('family-date-choose')));
    await _tap(tester, find.text('OK').last);
    await _tap(tester, find.byKey(const ValueKey('calendar-private-event')));
    await _tap(tester, find.text(calendarLabels()['save']!));
    expect(created, 'event-new');
    expect(find.text('Event saved. Tell your family.'), findsNothing);
    expect(find.textContaining('Fictional secret'), findsNothing);
  });

  testWidgets('leaving the add form returns to the same screen',
      (tester) async {
    final calls = <http.Request>[];
    final api = _api(calls);
    String? created = 'not finished';
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async =>
                        created = await addCalendarEvent(context, api),
                    child: const Text('Add'))))));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(created, isNull);
    expect(calls.where((call) => call.method == 'POST'), isEmpty);
    expect(find.text('Add').hitTestable(), findsOneWidget);
  });

  testWidgets('a memorial offers this year’s day with the name filled in',
      (tester) async {
    final calls = <http.Request>[];
    final api = _api(
        calls,
        (request) => request.url.path.endsWith('/memorial')
            ? {
                'personId': 'person-1',
                'livingStatus': 'DECEASED',
                'deathDateAd': null,
                'deathDateBs': '1950-04-12',
                'biography': 'A fictional life.',
                'deathTithi': null,
                'createdAt': '2026-10-01T00:00:00Z',
              }
            : null);
    await tester.pumpWidget(MaterialApp(
        home: MemorialPage(
            api: api, personId: 'person-1', name: 'Fictional Elder')));
    await tester.pumpAndSettle();
    // The recorded Nepali date is written in words and never converted.
    expect(find.text('12 Shrawan 1950 BS'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('memorial-add-day')));
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('calendar-title')))
            .controller!
            .text,
        'Remembering Fictional Elder');
    // The family picks the day; none is suggested.
    expect(find.text('Tap to choose'), findsOneWidget);
  });
}
