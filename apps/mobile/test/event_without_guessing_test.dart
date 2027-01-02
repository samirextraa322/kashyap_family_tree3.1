// What a phone test found: an event should never leave anyone guessing.
// The in-memory preferences come with shared_preferences.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_audience_picker.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/events/event_roster.dart';
import 'package:kashyap_mobile/screens/home/home_feed_builder.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'calendar_composition_test.dart' show chooseDate, titleKey;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

String _token(String user) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': user})))}.sig';

Map<String, dynamic> _event([Map<String, dynamic> extra = const {}]) => {
      'id': 'event',
      'title': 'Fictional puja',
      'location': 'Fictional hall',
      'audienceScope': 'INVITED_ONLY',
      'lifecycleState': 'ACTIVE',
      'eventType': 'GENERAL_EVENT',
      'createdByUserId': 'host',
      'version': 1,
      'startsAt': '2027-01-02T04:15:00Z', // 10:00 in Nepal
      ...extra,
    };

/// A server holding one event which a test can change behind the page.
class _Server {
  _Server(this.event);
  Map<String, dynamic> event;
  final sent = <Map<String, dynamic>>[];
  String? refuse;

  Future<http.Response> handle(http.Request request) async {
    if (request.method == 'POST' && request.url.path.endsWith('/rsvp')) {
      sent.add(jsonDecode(request.body) as Map<String, dynamic>);
      return refuse == null
          ? jsonResponse({'success': true}, 201)
          : jsonResponse({'errorCode': refuse, 'message': 'no'}, 409);
    }
    if (request.url.path == '/calendar/events/event') {
      return jsonResponse(event);
    }
    return jsonResponse([]);
  }
}

GenealogyApiService _api(_Server server, {String user = 'guest'}) {
  final api = ChatTestApi(FakeChatConnection(), MockClient(server.handle))
    ..setAuthToken(_token(user));
  addTearDown(api.dispose);
  return api;
}

Widget _app(Widget home, {String locale = 'en'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

void _phone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 1400);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<GenealogyApiService> _open(WidgetTester tester, _Server server,
    {String user = 'guest', String locale = 'en'}) async {
  _phone(tester);
  final api = _api(server, user: user);
  await tester.pumpWidget(_app(
      CalendarEventDetailScreen(api: api, eventId: 'event'),
      locale: locale));
  await tester.pumpAndSettle();
  return api;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

final _going = find.byKey(const ValueKey('detail-rsvp-GOING'));
Finder get _news => find.byKey(const ValueKey('detail-news'));

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  testWidgets('E1: choosing people has its own button, and saving points to it',
      (tester) async {
    _phone(tester);
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.url.path == '/calendar/events/preview') {
        return jsonResponse({
          'previewId': 'p',
          'selection': {'type': 'DEFAULT'},
          'recipientCount': 1,
          'expiresAt': DateTime.now()
              .add(const Duration(minutes: 10))
              .toIso8601String(),
          'recipients': [
            {
              'userId': 'u',
              'personId': 'p1',
              'name': 'काल्पनिक हरि',
              'nameNepali': 'काल्पनिक हरि',
              'nameEnglish': 'Fictional Hari'
            }
          ],
        });
      }
      return jsonResponse([]);
    }))
      ..setAuthToken(_token('host'));
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(CalendarEventsScreen(apiService: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add event'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(titleKey), 'Fictional puja');
    await chooseDate(tester);
    final choose = find.byKey(const ValueKey('calendar-choose-people'));
    expect(choose, findsOneWidget);
    await _tap(tester, find.text('Save'));
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('calendar-chosen')),
            matching:
                find.text('Choose the family or people who should see it.')),
        findsOneWidget);
    await _tap(tester, choose);
    expect(find.text('Close and extended family'), findsOneWidget);
    expect(find.textContaining('close family'), findsNothing);
    // "Choose people" opens on choosing people; a group is one tap away.
    expect(find.byType(TextField), findsWidgets);
    await _tap(tester, find.text('Close and extended family'));
    await _tap(tester, find.byKey(const Key('audience-check')));
    expect(find.text('Fictional Hari'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('audience-use')));
    expect(find.byType(CalendarAudiencePicker), findsNothing);
    expect(find.text('Fictional Hari'), findsOneWidget);
    expect(find.textContaining('1 invited'), findsOneWidget);
    // EVENT-64: the button says that it tells people, and how many.
    expect(find.text('Invite 1 person'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    expect(find.text('Change'), findsOneWidget);
  });

  testWidgets('E2: coming back to the app or a new notice reads the event again',
      (tester) async {
    final server = _Server(_event());
    final api = await _open(tester, server);
    expect(find.textContaining('10:00\u00A0AM'), findsOneWidget);
    expect(_news, findsNothing);

    server.event = _event({'startsAt': '2027-01-02T16:15:00Z', 'version': 2});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('10:00\u00A0PM'), findsOneWidget);
    expect(find.text('The time changed'), findsOneWidget);

    server.event = _event({'lifecycleState': 'CANCELLED', 'version': 3});
    api.eventNotices.value++;
    await tester.pumpAndSettle();
    expect(find.text('This event is cancelled'), findsOneWidget);
    expect(_going, findsNothing);
  });

  testWidgets('E2: a page uncovered again reads the event again',
      (tester) async {
    final server = _Server(_event());
    await _open(tester, server);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    server.event = _event({'location': 'Fictional garden', 'version': 2});
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Venue: Fictional garden'), findsOneWidget);
    expect(find.text('The place changed'), findsOneWidget);
  });

  testWidgets('E2: a refused reply shows the event as it is and says why',
      (tester) async {
    final start = DateTime.now().toUtc().add(const Duration(days: 6));
    final server = _Server(_event({'startsAt': start.toIso8601String()}));
    await _open(tester, server);
    server
      ..refuse = 'EVENT_CANCELLED'
      ..event = _event({'lifecycleState': 'CANCELLED', 'version': 2});
    await _tap(tester, _going);
    expect(server.sent.single['seenVersion'], 1);
    expect(find.text('This event is cancelled'), findsOneWidget);
    expect(find.textContaining('could not save'), findsNothing);
  });

  testWidgets('E2: a reply to a changed time is refused and the change is named',
      (tester) async {
    // 09:45 in Nepal, so twelve hours later is still the same day there at any
    // hour this test runs; from noon on, "now" would move the date as well.
    final day = DateTime.now().toUtc().add(const Duration(days: 6));
    final start = DateTime.utc(day.year, day.month, day.day, 4);
    final server = _Server(_event({'startsAt': start.toIso8601String()}));
    await _open(tester, server);
    server
      ..refuse = 'EVENT_CHANGED'
      ..event = _event({'startsAt': start.add(const Duration(hours: 12)).toIso8601String(), 'version': 2});
    await _tap(tester, _going);
    expect(find.text('The time changed'), findsOneWidget);
    expect(_going, findsOneWidget);
  });

  testWidgets('E3, E8: what changed, the BS date and who invites, per language',
      (tester) async {
    final server = _Server(_event({
      'changes': {
        'startsAt': {
          'old': '2027-01-02T04:15:00Z',
          'new': '2027-01-02T16:15:00Z'
        },
        'location': {'old': 'Fictional hall', 'new': 'Fictional garden'},
      },
      'startsAt': '2027-01-02T16:15:00Z',
      'location': 'Fictional garden',
      'invitedBy': {
        'nameNepali': 'काल्पनिक आयोजक',
        'nameEnglish': 'Fictional Host'
      },
    }));
    await _open(tester, server);
    expect(find.text('Time: 10:00\u00A0AM is now 10:00\u00A0PM'), findsOneWidget);
    expect(find.text('Place: Fictional hall is now Fictional garden'),
        findsOneWidget);
    expect(find.text('Invited by Fictional Host'), findsOneWidget);
    // BS beside AD, from the calendar table.
    expect(find.textContaining('2083'), findsOneWidget);
    expect(find.textContaining('2 Jan 2027'), findsOneWidget);
  });

  testWidgets('E10: someone in the event chat can open it from the event',
      (tester) async {
    final server = _Server(_event({
      'eventChat': {'id': 'c1', 'title': 'Fictional puja', 'type': 'GROUP'},
      'canMessageOrganizer': true,
    }));
    await _open(tester, server);
    expect(find.byKey(const ValueKey('detail-event-chat')), findsOneWidget);
    expect(find.text('Message organizer'), findsOneWidget);
  });

  testWidgets('E11, E12: the reason is read; the organizer is not asked to reply',
      (tester) async {
    await _open(tester, _Server(_event()), user: 'host');
    expect(_going, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _open(
        tester,
        _Server(_event(
            {'lifecycleState': 'CANCELLED', 'cancellationReason': 'x'})));
    expect(find.text('Reason: x'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.eventOff), findsOneWidget);
  });

  test('E12: the organizer has nothing to answer on Home', () {
    final items = parseUpcomingEvents(
        [_event({'startsAt': '2027-01-02T04:15:00Z'})],
        now: DateTime.utc(2027, 1, 1));
    List<Object> waiting(String viewer) => buildNeedsReply(
        viewerId: viewer,
        upcomingDates: items,
        incomingLinkRequests: const [],
        outgoingLinkRequests: const [],
        closeFamily: const [],
        nepali: false);
    expect(waiting('guest'), hasLength(1));
    expect(waiting('host'), isEmpty);
  });

  testWidgets('E4, E11: cancelling says what happens and takes any reason',
      (tester) async {
    _phone(tester);
    Map<String, dynamic>? body;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.method == 'POST') {
        body = jsonDecode(request.body) as Map<String, dynamic>;
      }
      return jsonResponse({});
    }))
      ..setAuthToken(_token('host'));
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(Builder(
        builder: (context) => TextButton(
            onPressed: () => manageCalendarEvent(
                context, api, _event({'noticeCount': 2}),
                cancel: true),
            child: const Text('open')))));
    await _tap(tester, find.text('open'));
    expect(find.text('Cancel this event?'), findsOneWidget);
    expect(find.text('2 people will be told.'), findsOneWidget);
    expect(find.text('Keep it'), findsOneWidget);
    await tester.enterText(find.byKey(titleKey), 'x');
    await _tap(tester, find.text('Cancel the event'));
    expect(body, {'version': 1, 'reason': 'x'});
  });

  testWidgets('E6: the roster shows the app language', (tester) async {
    final person = EventRoster.fromJson({
      'people': [
        {
          'displayName': 'काल्पनिक हरि',
          'displayNameNepali': 'काल्पनिक हरि',
          'displayNameEnglish': 'Fictional Hari',
          'response': 'GOING',
          'hasApp': true,
        }
      ]
    }).people.single;
    for (final (locale, name) in [
      ('en', 'Fictional Hari'),
      ('ne', 'काल्पनिक हरि')
    ]) {
      await tester.pumpWidget(_app(
          Builder(builder: (context) => Text(person.displayNameFor(context)!)),
          locale: locale));
      await tester.pumpAndSettle();
      expect(find.text(name), findsOneWidget);
    }
  });

  testWidgets('E7: a chosen "Puja" is never shown as a general event',
      (tester) async {
    await _form(tester);
    await _tap(tester, find.byKey(const ValueKey('calendar-quick-puja')));
    await _tap(tester, find.byKey(const ValueKey('calendar-more-options')));
    expect(find.byKey(const ValueKey('calendar-event-type')), findsNothing);
    expect(find.textContaining('General event'), findsNothing);
  });

  testWidgets('E9: picking the date does not bring the keyboard back',
      (tester) async {
    await _form(tester);
    await tester.tap(find.byKey(titleKey));
    await tester.enterText(find.byKey(titleKey), 'Fictional puja');
    await tester.pump();
    bool typing() =>
        tester.widget<EditableText>(find.descendant(
            of: find.byKey(titleKey), matching: find.byType(EditableText)))
        .focusNode
        .hasFocus;
    expect(typing(), isTrue);
    await chooseDate(tester);
    expect(typing(), isFalse);
  });
}

/// The "Add event" form, open.
Future<void> _form(WidgetTester tester) async {
  _phone(tester);
  final api = GenealogyApiService(
      client: MockClient((request) async => jsonResponse([])))
    ..setAuthToken(_token('host'));
  addTearDown(api.dispose);
  await tester.pumpWidget(_app(CalendarEventsScreen(apiService: api)));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Add event'));
  await tester.pumpAndSettle();
}
