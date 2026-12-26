import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/localization/calendar_labels.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'calendar_composition_test.dart' show openEventActions;
import 'native_session_test.dart' show jsonResponse;

Map<String, dynamic> _event(
        {String id = 'event-1',
        String scope = 'COMMUNITY',
        bool canManage = false}) =>
    {
      'id': id,
      'title': 'Fictional gathering',
      'eventType': 'GENERAL_EVENT',
      'audienceScope': scope,
      'canManage': canManage,
      'version': 1,
      'lifecycleState': 'ACTIVE',
      'startsAt': '2093-12-23T20:23:11.803Z',
      'location': 'Fictional hall',
      'rsvpCounts': {'going': 2, 'maybe': 1, 'declined': 0},
      'myRsvp': 'GOING',
    };

Widget _app(Widget home, {String locale = 'en'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

GenealogyApiService _api(List<Map<String, dynamic>> events) {
  final api = GenealogyApiService(
      client: MockClient((_) async => jsonResponse(events)))
    ..setAuthToken('mock-access');
  addTearDown(api.dispose);
  return api;
}

void _noRawText(WidgetTester tester) {
  final raw = RegExp(
      r'\d{4}-\d{2}-\d{2}T|COMMUNITY\b|PRIVATE\b|INVITED_ONLY|GENERAL_EVENT|PENDING\b|PARENTS\b');
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    expect(raw.hasMatch(text.data ?? ''), isFalse, reason: text.data);
  }
}

void main() {
  for (final locale in ['en', 'ne']) {
    testWidgets('private event shows no replies or counts ($locale)',
        (tester) async {
      await tester.pumpWidget(_app(
          CalendarEventsScreen(apiService: _api([_event(scope: 'PRIVATE')])),
          locale: locale));
      await tester.pumpAndSettle();
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.textContaining(calendarLabels(nepali: locale == 'ne')['attendance']!),
          findsNothing);
      expect(find.text(locale == 'ne' ? 'तपाईं मात्र' : 'Only you'),
          findsOneWidget);
      _noRawText(tester);
    });
  }

  testWidgets('shared event card is in words with one selected reply',
      (tester) async {
    await tester.pumpWidget(
        _app(CalendarEventsScreen(apiService: _api([_event()]))));
    await tester.pumpAndSettle();
    expect(find.text('Everyone in the community'), findsOneWidget);
    // "Nepal time" is added only when the phone is in another time zone.
    final outside = DateTime.parse('2093-12-23T20:23:11.803Z')
            .toLocal()
            .timeZoneOffset !=
        const Duration(minutes: 345);
    expect(
        find.textContaining(
            'Thu, 24 Dec 2093 · 2:08\u00A0AM${outside ? ' · Nepal\u00A0time' : ''}'),
        findsOneWidget);
    expect(find.byType(Chip), findsNothing);
    expect(
        tester
            .widget<ChoiceChip>(
                find.byKey(const ValueKey('rsvp-event-1-GOING')))
            .selected,
        isTrue);
    expect(find.text('Can’t go'), findsOneWidget);
    _noRawText(tester);
  });

  testWidgets('only an organizer gets the event menu', (tester) async {
    await tester.pumpWidget(_app(CalendarEventsScreen(
        apiService: _api([
      _event(canManage: true),
      _event(id: 'event-2'),
    ]))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('event-actions-event-2')), findsNothing);
    expect(find.text('Edit event'), findsNothing);
    await openEventActions(tester);
    expect(find.text('Edit event'), findsOneWidget);
    expect(find.text('Cancel event'), findsOneWidget);
    expect(find.text('Propose annual reminder'), findsNothing);
  });

  testWidgets('recover entry appears only with a pending creation',
      (tester) async {
    await tester
        .pumpWidget(_app(CalendarEventsScreen(apiService: _api([]))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('calendar-more')));
    await tester.pumpAndSettle();
    expect(find.text('Find events by year and month'), findsOneWidget);
    expect(find.text(calendarLabels()['resolveCreate']!), findsNothing);
  });

  testWidgets('a missing title is shown at its field and scrolled into view',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester
        .pumpWidget(_app(CalendarEventsScreen(apiService: _api([]))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('calendar-add')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tithi'), findsNothing);
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('calendar-title'));
    expect(tester.widget<TextField>(title).decoration!.errorText,
        'Enter a title');
    expect(title.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a quick choice fills the title and never replaces typed words',
      (tester) async {
    await tester
        .pumpWidget(_app(CalendarEventsScreen(apiService: _api([]))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('calendar-add')));
    await tester.pumpAndSettle();
    String title() => tester
        .widget<TextField>(find.byKey(const ValueKey('calendar-title')))
        .controller!
        .text;
    Future<void> pick(String id) async {
      await tester.ensureVisible(find.byKey(ValueKey('calendar-quick-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('calendar-quick-$id')));
      await tester.pumpAndSettle();
    }

    final more = find.byKey(const ValueKey('calendar-more-options'));
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    await pick('wedding');
    expect(title(), 'Wedding');
    await pick('gathering');
    expect(title(), 'Gathering');
    // The choice already says the type, so no second box asks for it.
    expect(find.text('Community meeting'), findsNothing);
    expect(find.text('General event'), findsNothing);
    await pick('other');
    expect(title(), isEmpty);
    expect(find.text('General event'), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('calendar-title')), 'Sita’s big day');
    await pick('puja');
    expect(title(), 'Sita’s big day');
  });

  testWidgets('event list fits a small screen with large Nepali text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_app(
        CalendarEventsScreen(apiService: _api([_event(canManage: true)])),
        locale: 'ne'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('friendly time is never ISO', () {
    final now = DateTime.utc(2026, 12, 24, 12);
    String at(Duration age, {bool nepali = false}) => friendlyRelative(
        now.subtract(age).toIso8601String(),
        nepali: nepali,
        now: now);
    expect(at(const Duration(minutes: 5)), '5 minutes ago');
    expect(at(const Duration(minutes: 5), nepali: true), '५ मिनेट अघि');
    expect(at(const Duration(hours: 24)), 'Yesterday');
    expect(at(const Duration(days: 4)), '20 Dec 2026');
    // What happened is told on the phone's clock; here a phone set to Nepal.
    phoneOffsetAt = (_) => const Duration(hours: 5, minutes: 45);
    addTearDown(resetPhoneOffset);
    expect(friendlyDateTime('2026-12-23T20:23:11.803Z', nepali: false),
        '24 Dec 2026, 2:08\u00A0AM');
    expect(friendlyDateTime('not a time', nepali: false), 'Time unavailable');
  });
}
