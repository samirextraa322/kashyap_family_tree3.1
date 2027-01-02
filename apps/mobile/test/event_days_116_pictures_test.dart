// Pictures of the DAYS-116 pages, written only with
// --dart-define=UI_SNAPSHOT_DIR=…. Everybody in them is invented.
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/events/days/day_editor.dart';
import 'package:kashyap_mobile/screens/events/days/event_days_edit_screen.dart';
import 'package:kashyap_mobile/screens/events/days/event_days_roster_screen.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/services/event_days.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'support/days_server.dart';
import 'support/pictures.dart';

const sizes = [
  (name: '360', width: 360.0, height: 780.0, scale: 1.0),
  (name: '412', width: 412.0, height: 915.0, scale: 1.0),
  (name: '360x2', width: 360.0, height: 780.0, scale: 2.0),
];

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  setUpAll(loadFonts);

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key)).first;
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> scrollBy(WidgetTester tester, double by) async {
    await tester.drag(find.byType(Scrollable).first, Offset(0, -by),
        warnIfMissed: false);
    await tester.pumpAndSettle();
  }

  for (final look in looks) {
    for (final size in sizes) {
      final tag = '${look.name}-${size.name}';

      Future<void> show(WidgetTester tester, Widget home) async {
        await pumpSmall(tester, home,
            language: look.language,
            dark: look.dark,
            width: size.width,
            height: size.height,
            scale: size.scale);
        await tester.runAsync(() async {
          final element = tester.element(find.byType(MaterialApp));
          await precacheImage(
              const AssetImage('assets/heritage/window.jpg'), element);
        });
        await tester.pumpAndSettle();
      }

      GenealogyApiService fake({bool manage = false}) {
        final server = DaysServer(manage: manage);
        server.days[1]['answerFor'] = [
          {'personId': 'p-hari', 'response': 'INVITED', 'partySize': null}
        ];
        server.days[2]['myResponse'] = 'GOING';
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
        return api;
      }

      testWidgets('event page $tag', (tester) async {
        await show(tester,
            CalendarEventDetailScreen(api: fake(manage: true), eventId: 'wedding'));
        await picture(tester, 'page-a-$tag');
        await scrollBy(tester, size.height * .7);
        await picture(tester, 'page-b-$tag');
        await scrollBy(tester, size.height * .7);
        await picture(tester, 'page-c-$tag');
      });

      testWidgets('making an event $tag', (tester) async {
        await show(tester, CalendarEventsScreen(apiService: fake()));
        await tester.tap(find.byKey(const ValueKey('calendar-add')));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byType(TextField).first,
            look.language == 'ne' ? 'आशाको विवाह' : 'A made-up wedding');
        await tap(tester, 'calendar-many-days');
        await tester.ensureVisible(
            find.byKey(const ValueKey('calendar-one-day')));
        await tester.pumpAndSettle();
        await picture(tester, 'new-a-choice-$tag');
        await tap(tester, 'calendar-audience-community');
        await tester.ensureVisible(
            find.byKey(const ValueKey('day-template-t1')));
        await tester.pumpAndSettle();
        await picture(tester, 'new-b-start-$tag');
        await tap(tester, 'day-template-WEDDING_4_DAYS');
        await tap(tester, 'calendar-create-save');
        await picture(tester, 'new-c-card-$tag');
        await tap(tester, 'day-date-0');
        await tap(tester, 'family-date-choose');
        await tester.ensureVisible(
            find.byKey(const ValueKey('day-card-1')));
        await tester.pumpAndSettle();
        await picture(tester, 'new-d-card-$tag');
        await tester.ensureVisible(find.byKey(const ValueKey('day-add')));
        await tester.pumpAndSettle();
        await picture(tester, 'new-e-end-$tag');
        await tap(tester, 'calendar-create-save');
        await picture(tester, 'new-f-keep-$tag');
      });

      testWidgets('change the programs $tag', (tester) async {
        final server = DaysServer(manage: true);
        final api = server.api();
        addTearDown(api.dispose);
        await show(tester, EventDaysEditScreen(api: api, event: server.detail));
        await picture(tester, 'edit-a-$tag');
        await tap(tester, 'day-guests-0');
        await tap(tester, 'day-some');
        await tap(tester, 'day-guest-p-sita');
        await picture(tester, 'edit-b-guests-$tag');
      });

      testWidgets('who is coming $tag', (tester) async {
        final server = DaysServer(manage: true);
        final api = server.api();
        addTearDown(api.dispose);
        await show(
            tester, EventDaysRosterScreen(api: api, event: server.detail));
        await tap(tester, 'days-roster-open-d2');
        await picture(tester, 'roster-$tag');
      });

      testWidgets('list and month $tag', (tester) async {
        await show(tester, CalendarEventsScreen(apiService: fake()));
        await picture(tester, 'list-$tag');
        await show(tester, const SizedBox());
        await show(tester, NepaliCalendarScreen(api: fake()));
        await picture(tester, 'month-a-$tag');
        await scrollBy(tester, size.height * .55);
        await picture(tester, 'month-b-$tag');
      });

      testWidgets('keep dialog $tag', (tester) async {
        final server = DaysServer();
        final api = server.api();
        addTearDown(api.dispose);
        await show(
            tester,
            Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        key: const ValueKey('go'),
                        onPressed: () => offerToKeepTemplate(
                            context, EventDaysApi(api), null, [DayDraft()]),
                        child: const Text('go')))));
        await tap(tester, 'go');
        await picture(tester, 'keep-$tag');
      });
    }
  }
}
