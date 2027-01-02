// DAYS-116, the phone screens of events of several days (decision 33).
// The in-memory preferences come with shared_preferences.
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:kashyap_mobile/screens/calendar_event_card.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/events/days/day_editor.dart';
import 'package:kashyap_mobile/screens/events/days/event_days_edit_screen.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/event_days.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/several_events.dart';

import 'support/days_server.dart';
import 'support/pictures.dart';

Future<void> open(WidgetTester tester, Widget home,
    {double width = 390,
    double height = 844,
    double scale = 1,
    String language = 'en',
    bool dark = false}) async {
  await pumpSmall(tester, home,
      language: language,
      dark: dark,
      width: width,
      height: height,
      scale: scale);
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Object key) async {
  final finder = key is Finder ? key : find.byKey(ValueKey(key as String));
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Future<DaysServer> openEvent(WidgetTester tester,
    {bool manage = false,
    double width = 390,
    double scale = 1,
    DaysServer? server}) async {
  final fake = server ?? DaysServer(manage: manage);
  final api = fake.api();
  addTearDown(api.dispose);
  await open(
      tester, CalendarEventDetailScreen(api: api, eventId: 'wedding'),
      width: width, scale: scale, height: 2600);
  return fake;
}

Future<void> openCreate(WidgetTester tester, DaysServer server) async {
  final api = server.api();
  addTearDown(api.dispose);
  await open(tester, CalendarEventsScreen(apiService: api), height: 2600);
  await tester.tap(find.byKey(const ValueKey('calendar-add')));
  await tester.pumpAndSettle();
}

/// The day the picker opens on, chosen.
Future<void> chooseDayOne(WidgetTester tester) async {
  await tap(tester, 'day-date-0');
  await tap(tester, 'family-date-choose');
}

Finder says(String text) => find.textContaining(text);

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  setUpAll(loadFonts);

  group('rules', () {
    DayDraft draft(String? id, String name, {int? day, int? offset}) =>
        DayDraft(
            id: id,
            nameEnglish: name,
            offset: offset,
            date: day == null ? null : DateTime.utc(2027, 2, day));

    test('the first date fills the others; a chosen date stays', () {
      final days = [
        draft(null, 'a', offset: 0),
        draft(null, 'b', offset: 1),
        draft(null, 'c', offset: 3),
        draft(null, 'added'),
      ];
      days[2].date = DateTime.utc(2027, 2, 20);
      days[0].date = DateTime.utc(2027, 2, 10);
      fillFromFirst(days, 0);
      expect(days[1].date, DateTime.utc(2027, 2, 11));
      expect(days[2].date, DateTime.utc(2027, 2, 20));
      expect(days[3].date, isNull);
      // Filled ones follow a new first date, until changed by hand.
      days[0].date = DateTime.utc(2027, 2, 12);
      fillFromFirst(days, 0);
      expect(days[1].date, DateTime.utc(2027, 2, 13));
      days[1].date = DateTime.utc(2027, 2, 25);
      fillFromFirst(days, 1);
      days[0].date = DateTime.utc(2027, 2, 14);
      fillFromFirst(days, 0);
      expect(days[1].date, DateTime.utc(2027, 2, 25));
    });

    test('somebody else saved: what was typed stays, theirs is taken', () {
      final base = [draft('1', 'one', day: 1), draft('2', 'two', day: 2)];
      final mine = [base[0].copy()..place = 'my hall', base[1].copy(),
        draft(null, 'new', day: 3)];
      final server = [
        base[0].copy()..nameEnglish = 'renamed',
        draft('3', 'theirs', day: 4)
      ];
      final merged = mergeDays(base, mine, server);
      expect([for (final d in merged.days) d.nameEnglish],
          ['renamed', 'new', 'theirs']);
      expect(merged.days.first.place, 'my hall');
      expect(merged.lost, 0);
      final changed = mergeDays(
          base, [base[0].copy(), base[1].copy()..note = 'typed'], server);
      expect(changed.lost, 1);
      expect(changed.days.singleWhere((d) => d.note == 'typed').id, isNull);
    });

    test('a kept way has names and distances only', () {
      final days = [
        draft('1', 'one', day: 3)..place = 'hall',
        draft('2', 'two', day: 5)..guests = {'p'},
      ];
      expect(templateDays(days), [
        {'nameEnglish': 'one', 'offsetDays': 0},
        {'nameEnglish': 'two', 'offsetDays': 2},
      ]);
    });

    test('one entry, at the next program, past only when all are', () {
      final server = DaysServer();
      expect(calendarEventIsOver(server.event), isFalse);
      final upcoming = parseUpcomingEvents([server.event]);
      expect(upcoming, hasLength(1));
      expect(upcoming.single.nepalDateYmd, isoDay(2));
      expect(upcoming.single.programName(false), 'Wedding');
      expect(upcoming.single.venue, 'काल्पनिक भोज घर, ललितपुर');
      expect(parsePastEvents([server.event]), isEmpty);
      for (final day in server.days) {
        day['date'] = isoDay(-5);
        day['isPast'] = true;
      }
      expect(calendarEventIsOver(server.event), isTrue);
      expect(parsePastEvents([server.event]), hasLength(1));
    });

    test('a several-family row runs from its first to its last day', () {
      final row = SeveralEventItem.fromJson({
        'id': 'e',
        'familyId': 'f',
        'familyName': 'Kalpanik',
        'kind': 'EVENT',
        'date': '2027-02-10T04:15:00.000Z',
        'lastDate': '2027-02-13',
      })!;
      expect(row.span!['last'], {'date': '2027-02-13'});
      expect(SeveralEventItem.fromJson(row.toJson())!.lastDate, '2027-02-13');
    });
  });

  testWidgets('switch off: the event page and the form are as before',
      (tester) async {
    final server = DaysServer(on: false);
    await openEvent(tester, server: server);
    expect(find.byKey(const ValueKey('detail-rsvp-GOING')), findsOneWidget);
    expect(find.byKey(const ValueKey('days-coming-to-all')), findsNothing);
    expect(server.asked.where((a) => a.contains('/days')), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await openCreate(tester, DaysServer(on: false));
    expect(find.byKey(const ValueKey('calendar-many-days')), findsNothing);
    expect(find.byKey(const ValueKey('calendar-datetime')), findsOneWidget);
  });

  testWidgets('four days from a suggestion, saved and kept for next time',
      (tester) async {
    final server = DaysServer();
    await openCreate(tester, server);
    await tester.enterText(
        find.byType(TextField).first, 'A made-up wedding');
    expect(find.byKey(const ValueKey('calendar-one-day')), findsOneWidget);
    expect(server.asked, isNot(contains('GET /calendar/event-templates')));
    await tap(tester, 'calendar-many-days');
    expect(find.byKey(const ValueKey('calendar-datetime')), findsNothing);
    expect(find.byKey(const ValueKey('calendar-location')), findsNothing);
    await tap(tester, 'calendar-audience-community');
    expect(find.text('Our house wedding'), findsOneWidget);
    await tap(tester, 'day-template-WEDDING_4_DAYS');
    expect(find.byKey(const ValueKey('day-card-3')), findsOneWidget);

    // Saving without dates says so on the card and sends nothing.
    await tap(tester, 'calendar-create-save');
    expect(find.text('Choose the date.'), findsNWidgets(4));
    expect(server.sent, isEmpty);

    await chooseDayOne(tester);
    // Moved with buttons.
    await tap(tester, 'day-down-0');
    await tap(tester, 'day-up-1');
    await tester.enterText(
        find.byKey(const ValueKey('day-name-1')), 'Our own name');
    await tester.pumpAndSettle();
    await tap(tester, 'calendar-create-save');

    final body = server.sent.first.body;
    expect(server.sent.first.path, '/calendar/events');
    expect(body.containsKey('startsAt'), isFalse);
    expect(body.containsKey('location'), isFalse);
    expect(body.containsKey('reminderOffsets'), isFalse);
    final days = (body['days'] as List).cast<Map>();
    final dates = [for (final d in days) DateTime.parse(d['date'] as String)];
    expect([for (final d in dates) d.difference(dates.first).inDays],
        [0, 1, 2, 3]);
    expect(days[1]['nameEnglish'], 'Our own name');
    expect(days[1].containsKey('nameNepali'), isFalse);

    await tap(tester, 'keep-template-save');
    final kept = server.sent.last;
    expect(kept.path, '/calendar/event-templates');
    expect([for (final d in kept.body['days'] as List) d['offsetDays']],
        [0, 1, 2, 3]);
    expect((kept.body['days'] as List).first.keys, isNot(contains('date')));
  });

  testWidgets('a refused save keeps the form and never says saved',
      (tester) async {
    final server = DaysServer()
      ..answer = (request) => request.method == 'POST'
          ? ok({'errorCode': 'EVENT_DAYS_INVALID', 'message': 'raw'}, 400)
          : null;
    await openCreate(tester, server);
    await tester.enterText(find.byType(TextField).first, 'A made-up wedding');
    await tap(tester, 'calendar-many-days');
    await tap(tester, 'calendar-audience-community');
    await tap(tester, 'day-template-WEDDING_1_DAY');
    await chooseDayOne(tester);
    await tap(tester, 'calendar-create-save');
    expect(says('Something in the list of programs'), findsOneWidget);
    expect(find.byType(DayListEditor), findsOneWidget);
    expect(find.byKey(const ValueKey('keep-template-save')), findsNothing);
  });

  testWidgets('suggestions that do not load say so, and empty still works',
      (tester) async {
    final server = DaysServer()
      ..answer = (request) => request.url.path == '/calendar/event-templates'
          ? ok({'message': 'no'}, 500)
          : null;
    await openCreate(tester, server);
    await tap(tester, 'calendar-many-days');
    expect(says('The suggestions did not load.'), findsOneWidget);
    await tap(tester, 'day-template-none');
    expect(find.byKey(const ValueKey('day-card-0')), findsOneWidget);
  });

  testWidgets('each program has its own answer; past ones are quiet',
      (tester) async {
    final server = await openEvent(tester);
    expect(find.text('Blessing'), findsOneWidget);
    expect(find.text('Wedding'), findsOneWidget);
    expect(find.text('Welcome feast'), findsOneWidget);
    expect(says('Program 1 · Over'), findsOneWidget);
    expect(find.byKey(const ValueKey('day-rsvp-d1-GOING')), findsNothing);
    expect(find.byKey(const ValueKey('detail-rsvp-GOING')), findsNothing);
    // Nothing speaks of programs the reader does not see.
    expect(says('hidden'), findsNothing);
    expect(says('other program'), findsNothing);

    await tap(tester, 'day-rsvp-d2-MAYBE');
    expect(server.sent.single.path, '/calendar/events/wedding/days/d2/rsvp');
    expect(server.sent.single.body, {'response': 'MAYBE', 'seenVersion': 1});

    await tap(tester, 'days-coming-to-all');
    expect(server.sent.last.path, '/calendar/events/wedding/days/rsvp');
    expect(server.sent.last.body, {'response': 'GOING'});
  });

  testWidgets('a failed answer is said and not shown as given', (tester) async {
    final server = DaysServer()
      ..answer = (request) =>
          request.method == 'POST' ? ok({'message': 'raw'}, 500) : null;
    await openEvent(tester, server: server);
    await tap(tester, 'day-rsvp-d2-GOING');
    expect(find.text('Your reply was not saved. Please try again.'),
        findsOneWidget);
    expect(
        tester
            .widget<ChoiceChip>(
                find.byKey(const ValueKey('day-rsvp-d2-GOING')))
            .selected,
        isFalse);
  });

  testWidgets('a changed program is read again and said', (tester) async {
    final server = DaysServer();
    server.answer = (request) {
      if (request.method != 'POST') return null;
      server.days[1]['time'] = '16:00';
      return ok({'errorCode': 'EVENT_CHANGED', 'message': 'raw'}, 409);
    };
    await openEvent(tester, server: server);
    await tap(tester, 'day-rsvp-d2-GOING');
    expect(says('This program changed.'), findsOneWidget);
    expect(server.asked.where((a) => a == 'GET /calendar/events/wedding'),
        hasLength(2));
  });

  testWidgets('answering for a relative, for one program', (tester) async {
    final server = DaysServer();
    server.days[1]['answerFor'] = [
      {'personId': 'p-hari', 'response': 'INVITED', 'partySize': null}
    ];
    await openEvent(tester, server: server);
    await tap(
        tester,
        find.descendant(
            of: find.byKey(const ValueKey('day-answer-for-d2')),
            matching: find.byType(InkWell)));
    await tap(tester, find.text('Going').last);
    expect(server.sent.single.path, '/calendar/events/wedding/days/d2/rsvp');
    expect(server.sent.single.body,
        {'response': 'GOING', 'onBehalfOfPersonId': 'p-hari', 'seenVersion': 1});
  });

  testWidgets('a changed program is shown again before a relative’s answer',
      (tester) async {
    final server = DaysServer();
    server.days[1]['answerFor'] = [
      {'personId': 'p-hari', 'response': 'INVITED', 'partySize': null}
    ];
    server.answer = (request) {
      if (request.method != 'POST' || server.days[1]['version'] != 1) {
        return null;
      }
      server.days[1]
        ..['time'] = '16:45'
        ..['version'] = 2;
      return ok({'errorCode': 'EVENT_CHANGED', 'message': 'raw'}, 409);
    };
    await openEvent(tester, server: server);
    await tap(
        tester,
        find.descendant(
            of: find.byKey(const ValueKey('day-answer-for-d2')),
            matching: find.byType(InkWell)));
    String subject() => tester
        .widget<Text>(find.byKey(const ValueKey('answer-for-subject')))
        .data!;
    expect(subject(), contains('11:30'));
    await tap(tester, find.text('Going').last);
    expect(subject(), contains('4:45'));
    expect(server.sent, hasLength(1));
    await tap(tester, find.text('Going').last);
    expect(server.sent.last.body['seenVersion'], 2);
  });

  testWidgets('the organizer answers the program as it is now', (tester) async {
    final server = DaysServer(manage: true);
    server.answer = (request) {
      if (request.method != 'POST' || server.days[1]['version'] != 1) {
        return null;
      }
      server.days[1]
        ..['time'] = '16:45'
        ..['version'] = 2;
      return ok({'errorCode': 'EVENT_CHANGED', 'message': 'raw'}, 409);
    };
    await openEvent(tester, manage: true, server: server);
    await tap(tester, 'days-roster');
    await tap(tester, 'days-roster-open-d2');
    await tap(tester, 'day-roster-d2-p-hari-GOING');
    expect(server.sent.last.body['seenVersion'], 1);
    expect(says('4:45'), findsWidgets);
    await tap(tester, 'day-roster-d2-p-hari-GOING');
    expect(server.sent.last.body['seenVersion'], 2);
  });

  testWidgets('the organizer sees who comes to each program', (tester) async {
    final server = await openEvent(tester, manage: true);
    expect(server.asked.where((a) => a.contains('roster')), isEmpty);
    await tap(tester, 'days-roster');
    expect(find.byKey(const ValueKey('days-roster-d2')), findsOneWidget);
    await tap(tester, 'days-roster-open-d2');
    expect(find.text('Sita Kalpanik'), findsOneWidget);
    await tap(tester, 'day-roster-d2-p-hari-GOING');
    expect(server.sent.single.body,
        {'response': 'GOING', 'onBehalfOfPersonId': 'p-hari', 'seenVersion': 1});
  });

  testWidgets('somebody else changed the list: typed words stay',
      (tester) async {
    final server = DaysServer(manage: true);
    var first = true;
    server.answer = (request) {
      if (request.method != 'PUT' || !first) return null;
      first = false;
      server.scheduleVersion = 4;
      server.days[2]['nameEnglish'] = 'Renamed by another';
      return ok({'errorCode': 'EVENT_DAYS_CHANGED', 'message': 'raw'}, 409);
    };
    final api = server.api();
    addTearDown(api.dispose);
    await open(tester, EventDaysEditScreen(api: api, event: server.detail),
        height: 2600);
    await tester.enterText(
        find.byKey(const ValueKey('day-place-1')), 'A new made-up hall');
    await tester.pumpAndSettle();
    await tap(tester, 'days-save');
    expect(says('Somebody else changed the list.'), findsOneWidget);
    expect(find.text('A new made-up hall'), findsOneWidget);
    expect(find.text('Renamed by another'), findsOneWidget);
    await tap(tester, 'days-save');
    final body = server.sent.last.body;
    expect(body['scheduleVersion'], 4);
    expect((body['days'] as List)[1]['place'], 'A new made-up hall');
    expect((body['days'] as List)[1]['id'], 'd2');
  });

  testWidgets('choosing who is invited to one program', (tester) async {
    final server = DaysServer(manage: true);
    final api = server.api();
    addTearDown(api.dispose);
    await open(tester, EventDaysEditScreen(api: api, event: server.detail),
        height: 2600);
    await tap(tester, 'day-guests-1');
    await tap(tester, 'day-some');
    await tap(tester, 'day-guest-p-sita');
    await tap(tester, 'day-guests-done');
    await tap(tester, 'days-save');
    final days = server.sent.single.body['days'] as List;
    expect(days[1]['guestPersonIds'], ['p-sita']);
    expect(days[0].containsKey('guestPersonIds'), isFalse);
  });

  testWidgets('the list shows one entry with the next program',
      (tester) async {
    final server = DaysServer();
    final api = server.api();
    addTearDown(api.dispose);
    await open(tester, CalendarEventsScreen(apiService: api), height: 900);
    expect(find.byKey(const ValueKey('calendar-event-wedding')),
        findsOneWidget);
    expect(says('Next: Wedding'), findsOneWidget);
    expect(find.byKey(const ValueKey('rsvp-wedding-GOING')), findsNothing);
  });

  testWidgets('the month has one line over the days', (tester) async {
    for (final on in [true, false]) {
      final server = DaysServer(on: on);
      server.answer = (request) => request.url.path == '/calendar/period'
          ? ok({
              'items': request.url.queryParameters['view'] == 'MONTH'
                  ? [server.event]
                  : <Object>[],
              'days': <Object>[],
            })
          : null;
      final api = server.api();
      addTearDown(api.dispose);
      await open(tester, NepaliCalendarScreen(api: api), height: 1600);
      final lines = find.byWidgetPredicate((w) =>
          w.key is ValueKey &&
          '${(w.key! as ValueKey).value}'.startsWith('day-span-'));
      if (on) {
        // The named days only (yesterday, two and three days on), as far as
        // this month reaches; today has no program of the reader's.
        expect(lines.evaluate().length, inInclusiveRange(1, 3));
        expect(says('आशा र दीपकको विवाह'), findsNothing);
      } else {
        expect(lines, findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  // Made-up days inside one BS month: the 3rd, 4th and 7th of January.
  for (final withDates in [true, false]) {
    testWidgets(
        'the month marks only the reader’s days, ${withDates ? 'as listed' : 'without a list'}',
        (tester) async {
      Map<String, dynamic> on(int day) =>
          {'date': '2027-01-0$day', 'solarDate': null};
      final server = DaysServer();
      final event = {
        ...server.event,
        'schedule': {
          'dayCount': 3,
          'first': on(3),
          'last': on(7),
          'next': {...server.days[1], ...on(5)},
          if (withDates) 'dates': [on(3), on(4), on(7)],
        },
      };
      server.answer = (request) => request.url.path == '/calendar/period'
          ? ok({
              'items': request.url.queryParameters['view'] == 'MONTH' ||
                      withDates
                  ? [event]
                  : <Object>[],
              'days': <Object>[],
            })
          : null;
      final api = server.api();
      addTearDown(api.dispose);
      await open(tester,
          NepaliCalendarScreen(api: api, now: () => DateTime.utc(2027, 1, 2, 6)),
          height: 1600);
      String bs(int day) => BsDay.fromAd(DateTime.utc(2027, 1, day))!.iso;
      final marked = withDates ? [3, 4, 7] : [3, 5, 7];
      for (var day = 2; day <= 8; day++) {
        expect(find.byKey(ValueKey('day-span-${bs(day)}')),
            marked.contains(day) ? findsOneWidget : findsNothing,
            reason: 'January $day');
      }
      Positioned line(int day) =>
          tester.widget(find.byKey(ValueKey('day-span-${bs(day)}')));
      expect(line(7).left, greaterThan(0));
      if (withDates) {
        expect(line(3).right, 0);
        expect(line(4).left, 0);
        await tap(tester, 'bs-calendar-day-${bs(5)}');
        expect(says('आशा र दीपकको विवाह'), findsNothing);
        await tap(tester, 'bs-calendar-day-${bs(4)}');
        expect(says('आशा र दीपकको विवाह'), findsOneWidget);
      } else {
        expect(line(3).right, greaterThan(0));
      }
    });
  }

  testWidgets('320 wide with letters at twice the size', (tester) async {
    await openEvent(tester, manage: true, width: 320, scale: 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    final server = DaysServer(manage: true);
    final api = server.api();
    addTearDown(api.dispose);
    await open(tester, EventDaysEditScreen(api: api, event: server.detail),
        width: 320, scale: 2, height: 2600);
    expect(tester.takeException(), isNull);
  });
}
