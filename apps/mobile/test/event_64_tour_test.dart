// EVENT-64: Maya, 45, hosts one fictional puja for 40 fictional relatives.
// Dates are chosen by the real picker; BS/AD conversion belongs to the app.
// Each stop starts independently so a broken stop cannot hide the next one.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/calendar_audience_picker.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/events/event_roster_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

const _looks = [
  (name: 'ne-light', language: 'ne', dark: false, scale: 2.0),
  (name: 'en-dark', language: 'en', dark: true, scale: 2.0),
  (name: 'ne-light-1.6', language: 'ne', dark: false, scale: 1.6),
];

// Fictional server answers, never a cultural/calendar assertion.
class _Journey {
  _Journey({this.guest = false, this.empty = false}) {
    api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient(_answer),
    )..setAuthToken(
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': guest ? 'guest' : 'maya'})))}.s');
    addTearDown(api.dispose);
  }

  final bool guest;
  bool empty;
  bool offline = false;
  int saveStatus = 200;
  int writes = 0;
  String own = 'INVITED', mother = 'INVITED';
  late final GenealogyApiService api;
  // Relative instants keep replies available whenever the manager runs the tour.
  final start = DateTime.now().toUtc().add(const Duration(days: 7));
  Map<String, dynamic> extra = {};

  Map<String, dynamic> get event => {
        'id': 'puja-64',
        'title': 'Maya — fictional family puja',
        'description': 'Fictional gathering for 40 relatives.',
        'location': 'Fictional family hall',
        'eventType': 'GENERAL_EVENT',
        'audienceScope': 'INVITED_ONLY',
        'lifecycleState': 'ACTIVE',
        'createdByUserId': 'maya',
        'canManage': !guest,
        'version': 1,
        'noticeCount': 40,
        'startsAt': start.toIso8601String(),
        'myRsvp': own,
        'rsvpCounts': {'going': 12, 'maybe': 3, 'declined': 5, 'invited': 20},
        if (guest)
          'answerFor': [
            {
              'personId': 'mother',
              'displayName': 'Fictional mother',
              'response': mother,
              'isCloseRelative': true,
              'answeredByMe': mother != 'INVITED',
            }
          ],
        ...extra,
      };

  List<Map<String, dynamic>> get people => [
        for (var i = 0; i < 40; i++)
          {
            'personId': 'relative-$i',
            'displayName': 'Fictional relative ${i + 1}',
            'response': i < 12 ? 'GOING' : i < 15 ? 'MAYBE' : i < 20 ? 'DECLINED' : 'INVITED',
            'hasApp': true,
          },
      ];

  Future<http.Response> _answer(http.Request request) async {
    final path = request.url.path;
    if (request.method == 'PATCH') {
      writes++;
      if (offline) throw http.ClientException('offline');
      if (saveStatus != 200) return jsonResponse({}, saveStatus);
      extra.addAll(jsonDecode(request.body) as Map<String, dynamic>);
      return jsonResponse(event);
    }
    if (path.endsWith('/preview')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return jsonResponse({
        'previewId': 'fictional-preview',
        'selection': body['audienceSelection'],
        'expiresAt': DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
        'recipientCount': 40,
        'unclaimedPersonCount': 0,
        'recipients': [
          for (var i = 0; i < 40; i++)
            {'userId': 'account-$i', 'personId': 'relative-$i', 'name': 'Fictional relative ${i + 1}'},
        ],
      }, 201);
    }
    if (path.endsWith('/rsvp')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (body['onBehalfOfPersonId'] == 'mother') {
        mother = body['response'] as String;
      } else {
        own = body['response'] as String;
      }
      return jsonResponse({'success': true, 'myRsvp': own});
    }
    if (path.endsWith('/remind')) return jsonResponse({'sent': 20}, 201);
    if (path.endsWith('/roster')) return jsonResponse({'eventId': 'puja-64', 'people': people});
    if (path.endsWith('/photos')) return jsonResponse({'items': [], 'nextBefore': null});
    if (path == '/genealogy/branches') {
      return jsonResponse([{'id': 'branch', 'nameEnglish': 'Fictional branch', 'nameNepali': 'Fictional branch'}]);
    }
    if (path == '/calendar/events' && request.method == 'POST') {
      writes++;
      empty = false;
      extra.addAll(jsonDecode(request.body) as Map<String, dynamic>);
      return jsonResponse(event, 201);
    }
    if (path == '/calendar/events') return jsonResponse(empty ? [] : [event]);
    if (path == '/calendar/events/puja-64') return jsonResponse(event);
    if (path == '/calendar') {
      return jsonResponse({
        'days': [{'date': start.toIso8601String().substring(0, 10), 'count': 1}],
        'items': [event],
      });
    }
    return jsonResponse({}, 404);
  }
}

/// Scrolls like a person: far pages build their rows late, and the middle of
/// the screen is never under a bar.
Future<void> _tap(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -220), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target);
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _key(WidgetTester tester, String key) =>
    _tap(tester, find.byKey(ValueKey(key)));

Future<void> _fill(WidgetTester tester) async {
  await tester.enterText(find.byKey(const ValueKey('calendar-title')), 'Maya — fictional family puja');
  await tester.enterText(find.byKey(const ValueKey('calendar-location')), 'Fictional family hall');
  tester.testTextInput.hide();
  await tester.pumpAndSettle();
}

Future<void> _date(WidgetTester tester, {bool finish = true}) async {
  await _key(tester, 'calendar-datetime');
  if (!finish) return;
  await _key(tester, 'family-date-choose');
  await _tap(tester, find.text(MaterialLocalizations.of(tester.element(find.byType(TimePickerDialog))).okButtonLabel).last);
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  for (final look in _looks) {
    final ne = look.language == 'ne';
    Future<void> show(WidgetTester tester, Widget page) async {
      await pumpSmall(tester, page, language: look.language, dark: look.dark, scale: look.scale);
      await tester.pumpAndSettle();
    }

    Future<void> snap(WidgetTester tester, String step) async {
      await tester.pump(const Duration(seconds: 1));
      await picture(tester, '$step-${look.name}');
      expect(tester.takeException(), isNull);
    }

    Future<void> form(WidgetTester tester, _Journey story) async {
      await show(tester, CalendarEventsScreen(apiService: story.api));
      await _key(tester, 'calendar-add');
    }

    Future<void> detail(WidgetTester tester, _Journey story, {bool photos = false}) =>
        show(tester, CalendarEventDetailScreen(api: story.api, eventId: 'puja-64', showPhotos: photos));

    Future<void> edit(WidgetTester tester, _Journey story, {bool cancel = false}) async {
      await show(tester, CalendarEventDetailScreen(
        api: story.api, eventId: 'puja-64',
        onEdit: (event) => manageCalendarEvent(tester.element(find.byType(CalendarEventDetailScreen)), story.api, event),
        onCancel: (event) => manageCalendarEvent(tester.element(find.byType(CalendarEventDetailScreen)), story.api, event, cancel: true),
      ));
      await _key(tester, 'detail-menu');
      await _tap(tester, find.text(cancel ? (ne ? 'रद्द गर्नुहोस्' : 'Cancel event') : (ne ? 'सम्पादन' : 'Edit event')).last);
    }

    testWidgets('EVENT-64 01 empty Events ${look.name}', (tester) async {
      final story = _Journey(empty: true);
      await show(tester, CalendarEventsScreen(apiService: story.api));
      expect(find.byKey(const ValueKey('calendar-add')), findsOneWidget);
      await snap(tester, '01-empty-events');
    });

    testWidgets('EVENT-64 02 empty new event ${look.name}', (tester) async {
      await form(tester, _Journey(empty: true));
      expect(tester.widget<TextField>(find.byKey(const ValueKey('calendar-title'))).controller!.text, isEmpty);
      await snap(tester, '02-new-event');
    });

    testWidgets('EVENT-64 03 filled form ${look.name}', (tester) async {
      await form(tester, _Journey(empty: true));
      await _fill(tester);
      await _date(tester);
      await _tap(tester, find.byKey(const ValueKey('calendar-title')));
      tester.testTextInput.hide();
      await snap(tester, '03-filled-form');
    });

    testWidgets('EVENT-64 04 BS date with AD ${look.name}', (tester) async {
      await form(tester, _Journey(empty: true));
      await _date(tester, finish: false);
      expect(find.byKey(const ValueKey('family-date-choose')), findsOneWidget);
      await snap(tester, '04-date');
    });

    testWidgets('EVENT-64 05 choose family branch people ${look.name}', (tester) async {
      final story = _Journey();
      await show(tester, CalendarAudiencePicker(api: story.api));
      await snap(tester, '05-guests-family');
      // Reopen the real picker with a supplied previous selection, as Edit does.
      await tester.pumpWidget(const SizedBox.shrink());
      await show(tester, CalendarAudiencePicker(api: story.api, initial: AudienceChoice(type: 'PEOPLE', people: [
        PersonSummary(id: 'relative-0', primaryNameNepali: 'Fictional relative 1', primaryNameEnglish: 'Fictional relative 1', gender: Gender.other, livingStatus: LivingStatus.living),
      ])));
      await snap(tester, '05-guests-people');
    });

    testWidgets('EVENT-64 06 check recipients ${look.name}', (tester) async {
      final story = _Journey();
      await show(tester, CalendarAudiencePicker(api: story.api));
      await _key(tester, 'audience-check');
      expect(find.byKey(const Key('audience-use')), findsOneWidget);
      await snap(tester, '06-check-recipients');
    });

    testWidgets('EVENT-64 07 just sent ${look.name}', (tester) async {
      final story = _Journey(empty: true);
      await form(tester, story);
      await _fill(tester);
      await _date(tester);
      await _key(tester, 'calendar-choose-people');
      await _tap(tester, find.text(ne ? 'नजिक र टाढाका नातेदार' : 'Close and extended family'));
      await _key(tester, 'audience-check');
      await _key(tester, 'audience-use');
      await snap(tester, '07-before-sending');
      await _key(tester, 'calendar-create-save');
      expect(story.writes, 1);
      await snap(tester, '07-sent');
    });

    testWidgets('EVENT-64 08 organiser 12 yes 3 maybe 5 no 20 waiting ${look.name}', (tester) async {
      final story = _Journey();
      await detail(tester, story);
      await snap(tester, '08-organiser');
      await _tap(tester, find.byKey(const ValueKey('detail-create-event-group')));
      // A refused chat creation is separate from the attendance picture above.
    });

    testWidgets('EVENT-64 09 guest list ${look.name}', (tester) async {
      final story = _Journey();
      await show(tester, EventRosterScreen(api: story.api, event: story.event));
      await snap(tester, '09-guest-list');
    });

    testWidgets('EVENT-64 10 remind unanswered ${look.name}', (tester) async {
      final story = _Journey();
      await show(tester, EventRosterScreen(api: story.api, event: story.event));
      await _key(tester, 'roster-remind');
      await snap(tester, '10-remind-check');
      await _key(tester, 'roster-remind-yes');
      await snap(tester, '10-reminded');
    });

    testWidgets('EVENT-64 11 change time and guest notice ${look.name}', (tester) async {
      final story = _Journey();
      await edit(tester, story);
      await _tap(tester, find.descendant(of: find.byKey(const ValueKey('calendar-edit-pick')), matching: find.byType(InkWell)).first);
      await _key(tester, 'family-date-choose');
      await _tap(tester, find.text(MaterialLocalizations.of(tester.element(find.byType(TimePickerDialog))).okButtonLabel).last);
      await snap(tester, '11-change-time');
      await tester.pumpWidget(const SizedBox.shrink());
      final guest = _Journey(guest: true);
      guest.extra = {'changes': {'startsAt': {'old': guest.start.subtract(const Duration(hours: 1)).toIso8601String(), 'new': guest.start.toIso8601String()}}};
      await detail(tester, guest);
      await _tap(tester, find.byKey(const Key('event-venue')));
      await snap(tester, '11-guest-time-notice');
    });

    testWidgets('EVENT-64 12 guest and mother answers ${look.name}', (tester) async {
      final story = _Journey(guest: true);
      await detail(tester, story);
      await snap(tester, '12-guest-before');
      await _key(tester, 'detail-rsvp-GOING');
      expect(story.own, 'GOING');
      await snap(tester, '12-guest-after');
      await _key(tester, 'detail-answer-for-row');
      await snap(tester, '12-mother-before');
      await _key(tester, 'answer-for-mother-rsvp-GOING');
      expect(story.mother, 'GOING');
      await snap(tester, '12-mother-after');
    });

    testWidgets('EVENT-64 13 event chat link ${look.name}', (tester) async {
      final story = _Journey(guest: true);
      story.extra = {'eventChat': {'id': 'fictional-chat', 'title': 'Maya — fictional family puja', 'type': 'GROUP'}};
      await detail(tester, story);
      await tester.ensureVisible(find.byKey(const ValueKey('detail-event-chat')));
      await snap(tester, '13-event-chat');
    });

    testWidgets('EVENT-64 14 cancellation asks first ${look.name}', (tester) async {
      final story = _Journey();
      await edit(tester, story, cancel: true);
      expect(story.writes, 0);
      await snap(tester, '14-cancel-check');
    });

    testWidgets('EVENT-64 15 day after photos ${look.name}', (tester) async {
      final story = _Journey();
      // Same event revisited after its day; empty album is a real photos state.
      story.extra = {'startsAt': DateTime.now().toUtc().subtract(const Duration(days: 1)).toIso8601String()};
      await detail(tester, story, photos: true);
      await tester.ensureVisible(find.byKey(const ValueKey('event-photos-puja-64')));
      await snap(tester, '15-day-after-photos');
    });

    testWidgets('EVENT-64 16 offline save and server refusal ${look.name}', (tester) async {
      for (final offline in [true, false]) {
        final story = _Journey()..offline = offline..saveStatus = 403;
        await edit(tester, story);
        await tester.enterText(find.byKey(const ValueKey('calendar-title')), 'Maya — fictional puja updated');
        tester.testTextInput.hide();
        await _tap(tester, find.widgetWithText(FilledButton, ne ? 'सुरक्षित गर्नुहोस्' : 'Save'));
        expect(story.writes, 1);
        expect(tester.widget<TextField>(find.byKey(const ValueKey('calendar-title'))).controller!.text, 'Maya — fictional puja updated');
        await Scrollable.ensureVisible(tester.element(find.byKey(const ValueKey('calendar-edit-failure'))), alignment: 0.5);
        await snap(tester, offline ? '16-save-offline' : '16-save-refused');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      }
    });

    // NOT SHOWN HERE: one branch as guests, and the event on its calendar day
    // (calendar_audience_test.dart and nepali_calendar_screen_test.dart cover them).
  }
}
