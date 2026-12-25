// EASY-EVENTS: the changed screens at 320 px with 2x text, both languages and looks.
// ignore_for_file: depend_on_referenced_packages, prefer_const_constructors, prefer_const_literals_to_create_immutables
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/calendar_audience_picker.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/events/event_roster_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/home/home_feed_models.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';

const _event = <String, dynamic>{
  'id': 'event',
  'title': 'Made-up family puja',
  'eventType': 'GENERAL_EVENT',
  'location': 'Fictional garden',
  'description': '',
  'audienceScope': 'INVITED_ONLY',
  'lifecycleState': 'ACTIVE',
  'createdByUserId': 'host',
  'canManage': true,
  'version': 2,
  'startsAt': '2999-01-02T22:30:00Z',
  'myRsvp': 'INVITED',
};

GenealogyApiService _api({int saveStatus = 500, bool manage = true}) {
  final api = GenealogyApiService(client: MockClient((request) async {
    final path = request.url.path;
    if (request.method == 'PATCH') return jsonResponse({}, saveStatus);
    if (path.endsWith('/remind')) {
      return jsonResponse({'errorCode': 'REMINDER_QUIET_HOURS'}, 409);
    }
    if (path.endsWith('/roster')) {
      return jsonResponse({
        'eventId': 'event',
        'people': [
          {'personId': 'p-1', 'displayName': 'Asha Made-up', 'response': 'GOING', 'hasApp': true, 'answeredForOldTime': true},
          {'personId': 'p-2', 'displayName': 'Member', 'response': 'INVITED', 'hasApp': true},
          {'personId': 'p-3', 'displayName': 'Bina Made-up', 'response': 'INVITED', 'hasApp': false},
        ],
      });
    }
    if (path.endsWith('/photos')) {
      return jsonResponse({'items': [], 'nextBefore': null});
    }
    if (path == '/calendar/events') return jsonResponse([_event]);
    return jsonResponse({..._event, 'canManage': manage});
  }))
    ..setAuthToken('mock-access');
  addTearDown(api.dispose);
  return api;
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  for (final look in looks) {
    final ne = look.language == 'ne';
    Future<void> show(WidgetTester tester, Widget home, {double height = 900}) async {
      await pumpSmall(tester, home,
          language: look.language, dark: look.dark, height: height);
      await tester.pumpAndSettle();
    }

    testWidgets('event page with your time ${look.name}', (tester) async {
      await show(tester, CalendarEventDetailScreen(api: _api(), eventId: 'event'),
          height: 1500);
      expect(tester.takeException(), isNull);
      await picture(tester, 'ee-event-${look.name}');
    });

    testWidgets('event page of a guest ${look.name}', (tester) async {
      await show(tester,
          CalendarEventDetailScreen(api: _api(manage: false), eventId: 'event'),
          height: 1700);
      expect(tester.takeException(), isNull);
      await picture(tester, 'ee-guest-${look.name}');
    });

    testWidgets('home reply card ${look.name}', (tester) async {
      const item = FamilyDateItem(
        kind: FamilyDateKind.event,
        id: 'event',
        title: 'Made-up family puja',
        nepalDateYmd: '2999-01-03',
        daysAway: 5,
        startsAt: '2999-01-02T22:30:00Z',
        myRsvp: 'INVITED',
        rawEvent: _event,
      );
      await show(
          tester,
          Scaffold(
              body: ListView(padding: const EdgeInsets.all(12), children: [
            HomeNeedsReplySection(
              api: _api(),
              onAnswered: () {},
              onAnswerEvent: (_, __) async => true,
              items: [
                NeedsReplyItem(
                    id: 'event',
                    kind: NeedsReplyKind.eventInvite,
                    title: 'Made-up family puja',
                    event: item),
              ],
              onTapItem: (_) {},
              onSeeAll: () {},
            ),
          ])));
      expect(tester.takeException(), isNull);
      await picture(tester, 'ee-home-ask-${look.name}');
      await tester.tap(find.byKey(const ValueKey('home-rsvp-event-GOING')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'ee-home-sent-${look.name}');
    });

    testWidgets('edit box: guests row and a failed save ${look.name}',
        (tester) async {
      final api = _api();
      await show(
          tester,
          Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () =>
                          manageCalendarEvent(context, api, _event),
                      child: const Text('edit')))),
          height: 1600);
      await tester.tap(find.text('edit'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(
          FilledButton, ne ? 'सुरक्षित गर्नुहोस्' : 'Save');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'ee-edit-failed-${look.name}');
    });

    testWidgets('guest picker ${look.name}', (tester) async {
      await show(
          tester, CalendarAudiencePicker(api: _api(), editingGuests: true));
      expect(tester.takeException(), isNull);
      await picture(tester, 'ee-guests-${look.name}');
    });

    testWidgets('edit box: changed by someone else ${look.name}',
        (tester) async {
      final api = _api(saveStatus: 409);
      await show(
          tester,
          Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () =>
                          manageCalendarEvent(context, api, _event),
                      child: const Text('edit')))),
          height: 640);
      await tester.tap(find.text('edit'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(
          FilledButton, ne ? 'सुरक्षित गर्नुहोस्' : 'Save');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
          find.byKey(const ValueKey('calendar-copy-typed')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calendar-copy-typed')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await picture(tester, 'ee-edit-conflict-${look.name}');
    });

    testWidgets('guest picker with today\'s guests ${look.name}',
        (tester) async {
      await show(
          tester,
          CalendarAudiencePicker(
              api: _api(),
              editingGuests: true,
              initial: AudienceChoice(type: 'PEOPLE', people: [
                for (final (id, name) in [
                  ('p-1', 'Asha Made-up'),
                  ('p-2', ne ? 'सदस्य' : 'Member'),
                  ('p-3', 'Bina Fictional-Longname')
                ])
                  PersonSummary(
                      id: id,
                      primaryNameNepali: name,
                      primaryNameEnglish: name,
                      gender: Gender.other,
                      livingStatus: LivingStatus.living),
              ])));
      expect(tester.takeException(), isNull);
      await picture(tester, 'ee-guests-full-${look.name}');
    });

    testWidgets('guest list ${look.name}', (tester) async {
      final api = _api();
      await show(
          tester,
          EventRosterScreen(
              api: api,
              event: {..._event, 'createdByUserId': api.chatAccountId}),
          height: 1300);
      final remind = find.byKey(const ValueKey('roster-remind'));
      if (remind.evaluate().isNotEmpty) {
        await tester.tap(remind);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      await picture(tester, 'ee-roster-${look.name}');
    });
  }
}
