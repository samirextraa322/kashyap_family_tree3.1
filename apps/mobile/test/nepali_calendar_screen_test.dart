import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'package:kashyap_mobile/widgets/look/quiet_loading.dart';
import 'package:kashyap_mobile/widgets/look/calendar_day.dart';

import 'native_session_test.dart' show jsonResponse;

void main() {
  testWidgets(
      'BS month distinguishes loading and empty, and marks Gregorian events',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 860);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final today = BsDay.today()!;
    final other = BsDay(today.year, today.month, today.day == 1 ? 2 : 1);
    final eventDate = other.ad!.toIso8601String().substring(0, 10);
    final gate = Completer<void>();
    final requests = <Uri>[];
    final api = GenealogyApiService(client: MockClient((request) async {
      requests.add(request.url);
      await gate.future;
      final query = request.url.queryParameters;
      final month = query['view'] == 'MONTH';
      return jsonResponse({
        'days': [
          if (month &&
              query['source'] == 'AD' &&
              eventDate.startsWith(query['date']!.substring(0, 7)))
            {'date': eventDate, 'count': 1},
        ],
        'items': [
          if (!month &&
              (query['date'] == eventDate || query['date'] == other.iso))
            {'id': 'fictional-event', 'title': 'Fictional family gathering'},
        ],
      });
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);

    await tester.pumpWidget(MaterialApp(home: NepaliCalendarScreen(api: api)));
    expect(find.byType(LoadingRows), findsOneWidget);
    expect(find.text('No family events for this day.'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('No family events for this day.'), findsOneWidget);
    expect(find.text('Fictional family gathering'), findsNothing);

    // Every Nepali day also shows its English date.
    for (var number = 1; number <= today.daysInMonth!; number++) {
      final day = BsDay(today.year, today.month, number);
      expect(tester.widget<Text>(find.byKey(ValueKey('ad-day-${day.iso}'))).data,
          '${day.ad!.day}');
    }

    final cell = find.byKey(ValueKey('bs-calendar-day-${other.iso}'));
    expect(tester.widget<Semantics>(cell).properties.label,
        contains('Has family events'));
    final requestCount = requests.length;
    await tester.tap(cell);
    await tester.pumpAndSettle();
    expect(find.text('Fictional family gathering'), findsOneWidget);
    expect(requests.skip(requestCount).map((r) => r.queryParameters['view']),
        ['DAY', 'DAY']);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('No family events for this day.'), findsOneWidget);
  });

  testWidgets('calendar failure offers a retry and hides server details',
      (tester) async {
    var unavailable = true;
    final api = GenealogyApiService(client: MockClient((_) async {
      if (unavailable) return http.Response('raw backend diagnostic', 500);
      return jsonResponse({'days': [], 'items': []});
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: NepaliCalendarScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Could not load family events.'), findsOneWidget);
    expect(find.text('No family events for this day.'), findsNothing);
    expect(find.textContaining('raw backend diagnostic'), findsNothing);
    unavailable = false;
    final retry = find.widgetWithText(TextButton, 'Retry');
    await tester.scrollUntilVisible(retry, 160);
    await tester.pumpAndSettle();
    await tester.tap(retry, warnIfMissed: true);
    await tester.pumpAndSettle();
    expect(find.text('No family events for this day.'), findsOneWidget);
  });

  testWidgets('one title opens the month choice, and days are readable',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 860);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final api = GenealogyApiService(
        client: MockClient((_) async => jsonResponse({'days': [], 'items': []})))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    Future<void> show(double scale) async {
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: NepaliCalendarScreen(
              api: api, now: () => DateTime.utc(2026, 12, 25, 6))));
      await tester.pumpAndSettle();
    }

    await show(1);
    expect(find.byType(DropdownButton<int>), findsNothing);
    final day = tester.widget<CalendarDay>(
        find.byKey(const ValueKey('bs-calendar-day-2083-09-10')));
    expect(day.selected && day.today, isTrue);
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('ad-day-2083-09-10')))
            .style!
            .fontSize,
        greaterThanOrEqualTo(13));
    await tester.tap(find.byKey(const ValueKey('calendar-choose-month')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('family-date-year-2083')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());

    // Large text keeps the big number; the English date is below the month.
    await show(2);
    expect(find.byKey(const ValueKey('ad-day-2083-09-10')), findsNothing);
    expect(find.textContaining('Fri, 25 Dec'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
