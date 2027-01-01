import 'dart:convert';
import 'package:kashyap_mobile/widgets/event_photos_section.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/events/event_text.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;

String _token() =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'member'})))}.signature';

Map<String, dynamic> _event([Map<String, dynamic> extra = const {}]) => {
      'id': 'event',
      'title': 'Fictional gathering',
      'description': 'Fictional private details',
      'location': 'Fictional hall',
      'audienceScope': 'COMMUNITY',
      'lifecycleState': 'ACTIVE',
      'startsAt': '2027-01-02T04:15:00Z',
      'myRsvp': 'MAYBE',
      'rsvpCounts': {'going': 7, 'maybe': 3, 'declined': 2},
      ...extra,
    };

Widget _app(Widget home, {String locale = 'en'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

/// Uses a fake chat connection, so no real socket is ever opened.
GenealogyApiService _api(Map<String, dynamic> event) {
  final api = ChatTestApi(
      FakeChatConnection(),
      MockClient((request) async => jsonResponse(
          request.url.path == '/calendar/events' ? [] : event)))
    ..setAuthToken(_token());
  addTearDown(api.dispose);
  return api;
}

Future<void> _open(WidgetTester tester, Map<String, dynamic> event,
    {String locale = 'en'}) async {
  await tester.pumpWidget(_app(
      CalendarEventDetailScreen(api: _api(event), eventId: 'event'),
      locale: locale));
  await tester.pumpAndSettle();
}

Finder _filled(String label) => find.ancestor(
    of: find.text(label), matching: find.bySubtype<FilledButton>());

void _phone(WidgetTester tester, double scale) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 640);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  test('countdown counts Nepal calendar days', () {
    // 25 Dec 2026, 00:30 in Nepal.
    final now = DateTime.utc(2026, 12, 24, 18, 45);
    String? at(String value, {bool nepali = false}) =>
        eventCountdown(value, nepali: nepali, now: now);
    expect(at('2026-12-25T12:00:00Z'), 'Today');
    expect(at('2026-12-25T18:30:00Z'), 'Tomorrow');
    expect(at('2026-12-30T04:15:00Z'), 'In 5 days');
    expect(at('2026-12-30T04:15:00Z', nepali: true), '५ दिनपछि');
    expect(at('2026-12-24T04:15:00Z'), 'Yesterday');
    expect(at('2026-12-30'), isNull);
    expect(eventCountdown(null, nepali: false, now: now), isNull);
  });

  testWidgets('EVENT-64 answers of others are not said as "I"', (tester) async {
    final soon = DateTime.now().toUtc().add(const Duration(days: 1));
    await _open(tester, _event({'startsAt': soon.toIso8601String()}),
        locale: 'ne');
    expect(find.text('उपस्थिति: ७ आउने · ३ सायद · २ आउन नसक्ने'), findsOneWidget);
    // The own answer keeps its own words.
    expect(find.text('जानेछु'), findsOneWidget);
  });

  testWidgets('the top shows when, where, the own reply and one count line',
      (tester) async {
    final soon = DateTime.now().toUtc().add(const Duration(days: 1));
    await _open(tester, _event({'startsAt': soon.toIso8601String()}));
    expect(find.byKey(const ValueKey('detail-countdown')), findsOneWidget);
    expect(find.text('Venue: Fictional hall'), findsOneWidget);
    expect(
        tester
            .widget<ChoiceChip>(
                find.byKey(const ValueKey('detail-rsvp-MAYBE')))
            .selected,
        isTrue);
    expect(find.text('Attendance: 7 Going · 3 Maybe · 2 Can’t go'),
        findsOneWidget);
    expect(find.text('Active'), findsNothing);
    final title = tester.getTopLeft(find.text('Fictional gathering')).dy;
    final venue = tester.getTopLeft(find.text('Venue: Fictional hall')).dy;
    final reply = tester
        .getTopLeft(find.byKey(const ValueKey('detail-rsvp-GOING')))
        .dy;
    expect(title, lessThan(venue));
    expect(venue, lessThan(reply));
  });

  testWidgets('an all-day event never shows a time', (tester) async {
    await _open(
        tester, _event({'isAllDay': true, 'startsAt': '2027-01-01T18:15:00Z'}));
    // The BS day from the calendar table stands beside the AD one.
    expect(find.textContaining('· 2 Jan 2027'), findsOneWidget);
    expect(find.textContaining('AM'), findsNothing);
  });

  testWidgets('a cancelled event has a banner and nothing to answer or share',
      (tester) async {
    await _open(tester,
        _event({'lifecycleState': 'CANCELLED', 'canManage': true}));
    expect(find.byKey(const ValueKey('detail-cancelled')), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byKey(const ValueKey('detail-share')), findsNothing);
    expect(find.byKey(const ValueKey('detail-create-event-group')),
        findsNothing);
    expect(find.byKey(const ValueKey('detail-countdown')), findsNothing);
  });

  testWidgets('organizer gets one Discuss button, invitee Message organizer',
      (tester) async {
    await _open(tester, _event({'canManage': true}));
    expect(_filled('Discuss this event'), findsOneWidget);
    expect(find.text('Message organizer'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, _event({'canMessageOrganizer': true}));
    expect(_filled('Message organizer'), findsOneWidget);
    expect(find.text('Discuss this event'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, _event());
    expect(find.bySubtype<FilledButton>(), findsNothing);
  });

  testWidgets('share asks first and sends only title, time and venue',
      (tester) async {
    // The sender is in Nepal: no zone words and no "My time" line.
    phoneOffsetAt = (_) => const Duration(hours: 5, minutes: 45);
    addTearDown(resetPhoneOffset);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, null));
    await _open(tester, _event());
    final share = find.byKey(const ValueKey('detail-share'));
    await tester.ensureVisible(share);
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(
        find.text('Anyone who gets this message can read the date and place.'),
        findsOneWidget);
    expect(calls, isEmpty);
    final textOnly = find.text('Send as text only');
    await tester.ensureVisible(textOnly);
    await tester.tap(textOnly);
    await tester.pumpAndSettle();
    expect(calls.single.method, 'shareText');
    expect(
        (calls.single.arguments as Map)['text'],
        'Fictional gathering\n'
        '18 Poush 2083 BS · Sat, 2 Jan 2027 · 10:00\u00A0AM\n'
        'Venue: Fictional hall\n'
        'Reply in the Bansaj app');
  });

  testWidgets('share text adds the download link only when one is set',
      (tester) async {
    late String without, withLink;
    await tester.pumpWidget(_app(Builder(builder: (context) {
      without = buildEventShareText(context, _event(), downloadUrl: '');
      withLink = buildEventShareText(context, _event(),
          downloadUrl: 'https://example.test/app');
      return const SizedBox.shrink();
    })));
    await tester.pumpAndSettle();
    expect(without, isNot(contains('Download')));
    expect(withLink, endsWith('\nDownload: https://example.test/app'));
    for (final secret in ['private details', 'Going', 'Attendance', 'COMMUNITY']) {
      expect(without, isNot(contains(secret)));
    }
  });

  for (final (locale, label) in [
    ('en', 'Tell others'),
    ('ne', 'अरूलाई पठाउनुहोस्'),
  ]) {
    testWidgets('telling others stands apart from the answers ($locale)',
        (tester) async {
      _phone(tester, 1);
      await _open(tester, _event(), locale: locale);
      final share = find.byKey(const ValueKey('detail-share'));
      await tester.ensureVisible(share);
      expect(find.descendant(of: share, matching: find.text(label)),
          findsOneWidget);
      // Below the photos, not right under the three answers.
      expect(tester.getTopLeft(share).dy,
          greaterThan(tester.getBottomLeft(find.byType(EventPhotosSection)).dy));
    });
  }

  testWidgets('a private event has no Share', (tester) async {
    await _open(tester, _event({'audienceScope': 'PRIVATE'}));
    expect(find.byKey(const ValueKey('detail-share')), findsNothing);
  });

  for (final locale in ['en', 'ne']) {
    testWidgets('long names and words fit 360 at 1.5 and scroll ($locale)',
        (tester) async {
      _phone(tester, 1.5);
      const long = 'विष्णु प्रसाद कश्यप अधिकारी उपाध्याय शर्माको जन्मोत्सव';
      await _open(
          tester,
          _event({
            'title': long,
            'location': 'Bishnu Prasad Kashyap Adhikari Upadhyaya Sharma house',
            'description': long,
            'startsAt': DateTime.now()
                .toUtc()
                .add(const Duration(days: 9))
                .toIso8601String(),
            'canManage': true,
            'canMessageOrganizer': true,
          }),
          locale: locale);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('detail-countdown')), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail-share')).hitTestable(),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final locale in ['en', 'ne']) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('event page fits a small phone ($locale, $scale)',
          (tester) async {
        _phone(tester, scale);
        await _open(
            tester, _event({'canManage': true, 'canMessageOrganizer': true}),
            locale: locale);
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(ListView), const Offset(0, -2000));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('detail-menu')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'create form keeps Save above the keyboard ($locale, $scale)',
          (tester) async {
        _phone(tester, scale);
        await tester.pumpWidget(_app(
            CalendarEventsScreen(apiService: _api(_event())),
            locale: locale));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('calendar-add')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('calendar-description')), findsNothing);
        expect(find.byKey(const ValueKey('calendar-event-type')), findsNothing);
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        await tester.pumpAndSettle();
        final save = find.byType(FilledButton);
        expect(tester.getBottomLeft(save).dy, lessThanOrEqualTo(360));
        expect(tester.getSize(save).width, 328);
        final more = find.byKey(const ValueKey('calendar-more-options'));
        await tester.ensureVisible(more);
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('calendar-description')),
            findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('what was typed under More options is kept when it is closed',
      (tester) async {
    await tester.pumpWidget(
        _app(CalendarEventsScreen(apiService: _api(_event()))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('calendar-add')));
    await tester.pumpAndSettle();
    final more = find.byKey(const ValueKey('calendar-more-options'));
    final description = find.byKey(const ValueKey('calendar-description'));
    Future<void> toggle() async {
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
    }

    await toggle();
    await tester.enterText(description, 'Fictional draft');
    await toggle();
    expect(description, findsNothing);
    await toggle();
    expect(tester.widget<TextField>(description).controller!.text,
        'Fictional draft');
  });
}
