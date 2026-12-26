import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/person_invitation_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/my_photo_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/start/waiting_screen.dart';
import 'package:kashyap_mobile/screens/community/community_filters.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/look/sideways_fade.dart';
import 'package:kashyap_mobile/widgets/no_family_yet.dart';
import 'package:kashyap_mobile/widgets/person_avatar.dart';

import 'join_29_test.dart' show server, search, waitingItem, key;
import 'native_session_test.dart' show jsonResponse;
import 'start_right_test.dart' show press, show;
import 'support/gallery_api.dart';
import 'support/pictures.dart';

/// Fictional people only. `--dart-define=UI_SNAPSHOT_DIR=…` writes pictures.

Widget waiting(List<Map<String, dynamic>> items, {DateTime? now}) =>
    WaitingScreen(
        api: server(items: items).api(),
        now: () => now ?? DateTime.utc(2026, 12, 21, 6));

Widget sheetOpener(Map<String, dynamic> person) => Builder(builder: (context) {
      final made = server();
      final answers = made.on!;
      made.on = (request) => request.url.path == '/profile/me'
          ? jsonResponse(person)
          : answers(request);
      return Scaffold(
          body: Center(
              child: TextButton(
                  key: const Key('open'),
                  onPressed: () => askRelativeForCode(context, made.api()),
                  child: const Text('open'))));
    });

void main() {
  setUpAll(loadFonts);
  tearDown(resetPhoneOffset);

  group('1: one name for the family code', () {
    testWidgets('the box and its button say family code', (tester) async {
      await show(tester, search(server().api()));
      expect(find.text('Family code'), findsOneWidget);
      await press(tester, key('family-code-use'));
      expect(find.textContaining('type the family code'), findsOneWidget);
    });

    testWidgets('the admin\'s code is told apart from it', (tester) async {
      await show(tester, search(server().api()));
      expect(find.textContaining('invitation code'), findsNothing);
      expect(find.text('Use the admin’s code'), findsOneWidget);
    });
  });

  group('2: the search says it first', () {
    testWidgets('before any name, with the code box above the search',
        (tester) async {
      // No name on the account, so nothing has been searched.
      final s = server();
      final answers = s.on!;
      s.on = (request) => request.url.path == '/profile/me'
          ? jsonResponse({})
          : answers(request);
      await show(tester, search(s.api()));
      expect(find.text(
              'Relatives show only after a family code. Put it in first, then search.'),
          findsOneWidget);
      expect(find.textContaining('Search for your name'), findsNothing);
      expect(tester.getTopLeft(key('family-code-input')).dy,
          lessThan(tester.getTopLeft(key('family-search-query')).dy));
      // Nothing typed, nothing said about anybody.
      expect(find.text('Nobody to show yet.'), findsNothing);
      await tester.enterText(key('family-search-query'), 'Hari');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('Nobody to show yet.'), findsOneWidget);
      expect(key('family-code-input'), findsOneWidget);
    });

    testWidgets('a code that works brings the ordinary words back',
        (tester) async {
      var sees = false;
      final s = server();
      final answers = s.on!;
      s.on = (request) {
        if (request.url.path == '/genealogy/family-codes/redeem') {
          sees = true;
          return jsonResponse({});
        }
        if (request.url.path == '/newcomers/waiting') {
          return jsonResponse({'items': [], 'seesFamily': sees});
        }
        return answers(request);
      };
      await show(tester, search(s.api()));
      await tester.enterText(key('family-code-input'), 'ABCD-EFGH');
      await press(tester, key('family-code-use'));
      expect(find.text('Family code accepted.'), findsOneWidget);
      expect(key('family-code-input'), findsNothing);
      expect(find.textContaining('Search for your name'), findsOneWidget);
    });

    testWidgets('asking a relative says it first too', (tester) async {
      await show(tester,
          LinkRequestCreateScreen(api: server().api(), ownPersonId: null));
      expect(key('family-code-input'), findsOneWidget);
      expect(tester.getTopLeft(key('family-code-input')).dy,
          lessThan(tester.getTopLeft(key('link-search')).dy));
    });
  });

  group('3: the waiting page', () {
    testWidgets('the day in both calendars', (tester) async {
      await show(tester, waiting([waitingItem()]));
      expect(find.textContaining('Waiting since 5 Poush · 20 Dec.'),
          findsOneWidget);
    });

    testWidgets('the two days: a promise before, then only what is true',
        (tester) async {
      await show(tester, waiting([waitingItem()]));
      expect(find.textContaining('nobody answers in 2 days'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await show(
          tester, waiting([waitingItem()], now: DateTime.utc(2026, 12, 26)));
      expect(find.textContaining('nobody answers'), findsNothing);
      expect(find.textContaining('admins have been told'), findsNothing);
      expect(find.textContaining('No answer yet.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await show(
          tester,
          waiting([
            {...waitingItem(), 'adminToo': true}
          ], now: DateTime.utc(2026, 12, 26)));
      expect(find.text('The family admins have been told.'), findsOneWidget);
    });

    testWidgets('the two buttons say different things', (tester) async {
      await show(
          tester,
          waiting([
            waitingItem(remind: {'left': 3})
          ]));
      expect(find.text('Remind them'), findsOneWidget);
      expect(find.text('Send them a message yourself'), findsOneWidget);
      expect(find.text('Tell them'), findsNothing);
    });

    testWidgets('calendar and photo are rows to tap', (tester) async {
      await show(tester, waiting([waitingItem()]));
      await press(tester, key('waiting-photo'));
      expect(find.byType(MyPhotoScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await press(tester, key('waiting-calendar'));
      expect(find.byType(CalendarEventsScreen), findsOneWidget);
    });
  });

  group('4: ask a relative', () {
    testWidgets('a soft box with a pencil, and the app is chosen next',
        (tester) async {
      await show(tester, sheetOpener({}));
      await press(tester, key('open'));
      final box = tester.widget<TextField>(key('ask-code-text')).decoration!;
      expect(box.filled, isTrue);
      expect(box.enabledBorder!.borderSide, BorderSide.none);
      expect(box.focusedBorder!.borderSide, BorderSide.none);
      expect(key('ask-code-edit'), findsOneWidget);
      expect(find.text('Choose an app and send'), findsOneWidget);
    });

    test('the name as written in the app\'s language, never made up', () {
      final both = {
        'personalProfile': {'fullName': 'Sarita Test'},
        'person': {
          'primaryNameNepali': 'सरिता परीक्षण',
          'primaryNameEnglish': 'Sarita Test'
        }
      };
      expect(recordedName(both, nepali: true), 'सरिता परीक्षण');
      expect(recordedName(both, nepali: false), 'Sarita Test');
      for (final missing in ['', 'अज्ञात', null]) {
        expect(
            recordedName({
              'personalProfile': {'fullName': 'Sarita Test'},
              'person': {'primaryNameNepali': missing}
            }, nepali: true),
            'Sarita Test');
      }
    });
  });

  group('5: which time is "your time"', () {
    test('the offset is said, and no place is guessed', () {
      for (final (offset, zone) in [
        (const Duration(hours: 3), 'UTC+3'),
        (const Duration(hours: 5, minutes: 30), 'UTC+5:30'),
        (const Duration(hours: -4), 'UTC-4'),
        (Duration.zero, 'UTC+0'),
      ]) {
        phoneOffsetAt = (_) => offset;
        expect(yourTimeLine('2027-01-02T10:00:00Z', nepali: false),
            startsWith('Your time ($zone): '));
      }
      phoneOffsetAt = (_) => const Duration(hours: 5, minutes: 45);
      expect(yourTimeLine('2027-01-02T10:00:00Z', nepali: false), isNull);
    });

    test('another day than in Nepal is dated in both calendars', () {
      phoneOffsetAt = (_) => const Duration(hours: 3);
      // 00:45 on 6 Poush in Nepal, still 5 Poush in the Gulf.
      expect(yourTimeLine('2026-12-20T19:00:00Z', nepali: false),
          'Your time (UTC+3): 5 Poush · Sun 20 Dec, 10:00\u00A0PM');
      expect(yourTimeLine('2026-12-20T19:00:00Z', nepali: true),
          'तपाईंको समय (UTC+३): ५ पुस · आइत २० डिसेम्बर, राति\u00A0१०:००');
      // The same day: the date above already says it.
      expect(yourTimeLine('2026-12-20T10:00:00Z', nepali: false),
          'Your time (UTC+3): Sun 20 Dec, 1:00\u00A0PM');
    });
  });

  group('6: one colour for one person', () {
    Color faceColour(WidgetTester tester) => (tester
            .widget<Container>(find.descendant(
                of: find.byType(HeritageAvatar),
                matching: find.byType(Container)))
            .decoration! as BoxDecoration)
        .color!;

    testWidgets('in English and in Nepali', (tester) async {
      final api = server().api();
      // Names whose colours differ when taken from the letters.
      expect(HeritageAvatar.colorsFor('Maya Test'),
          isNot(HeritageAvatar.colorsFor('माया परीक्षण')));
      for (final build in <Widget Function(String)>[
        (name) => PersonAvatar(
            api: api, personId: 'person-7', name: name, photoVersion: null),
        (name) => MemberAvatar(
            api: api, photo: const {'personId': 'person-7'}, name: name),
      ]) {
        final seen = <Color>{};
        for (final name in ['Maya Test', 'माया परीक्षण']) {
          await show(tester, Center(child: build(name)));
          seen.add(faceColour(tester));
        }
        expect(seen, {HeritageAvatar.colorsFor('person-7').$1});
      }
    });
  });

  for (final look in looks) {
    for (final (size, width, scale) in const [
      ('390', 390.0, 1.0),
      ('320', 320.0, 1.3),
    ]) {
      testWidgets('pictures ${look.name} $size', (tester) async {
        phoneOffsetAt = (_) => const Duration(hours: 3);
        Future<void> shoot(Widget page, String name,
            {double height = 844, Future<void> Function()? then}) async {
          await pumpSmall(tester, page,
              language: look.language,
              dark: look.dark,
              width: width,
              height: height,
              scale: scale);
          await tester.pumpAndSettle();
          await then?.call();
          expect(tester.takeException(), isNull, reason: name);
          await picture(tester, '$name-${look.name}-$size');
          await tester.pumpWidget(const SizedBox());
        }

        await shoot(search(server().api()), 'search-no-code', height: 1100);
        await shoot(
            LinkRequestCreateScreen(api: server().api(), ownPersonId: null),
            'add-relative-no-code',
            height: 1100);
        final items = [
          waitingItem(
              name: {'en': 'Hari Test', 'ne': 'हरि परीक्षण'},
              remind: {'left': 3}),
        ];
        await shoot(waiting(items), 'waiting', height: 1100);
        await shoot(
            waiting([
              {...items.single, 'adminToo': true},
              waitingItem(kind: 'ADD_ME', who: 'ADMIN'),
            ], now: DateTime.utc(2026, 12, 27)),
            'waiting-late',
            height: 1600);
        await shoot(sheetOpener({
          'personalProfile': {'fullName': 'Sarita Test'},
          'person': {
            'primaryNameNepali': 'सरिता परीक्षण',
            'primaryNameEnglish': 'Sarita Test'
          }
        }), 'ask-sheet', height: 700, then: () => press(tester, key('open')));
        await shoot(
            FamilyStep(
                api: server().api(),
                canAddChild: false,
                onFind: () {},
                onDone: () {}),
            'question');
        await shoot(
            PersonInvitationScreen(api: server().api()), 'admin-code');
        final fixture = GalleryFixture(nepali: look.language == 'ne');
        final gallery = GalleryApi(fixture: fixture, signedIn: true);
        addTearDown(gallery.dispose);
        await shoot(CommunityScreen(apiService: gallery), 'community');
        await shoot(PersonSearchScreen(apiService: gallery), 'home-your-time',
            height: 2200);
        await shoot(
            CalendarEventDetailScreen(
                api: gallery, eventId: GalleryFixture.gatheringEventId),
            'event-your-time',
            height: 1900);
        await shoot(
            Scaffold(
                body: SafeArea(
                    child: Column(children: [
              for (final (id, name) in [
                ('person-1', look.language == 'ne' ? 'माया परीक्षण' : 'Maya Test'),
                ('person-2', look.language == 'ne' ? 'निशा परीक्षण' : 'Nisha Test'),
                ('person-3', look.language == 'ne' ? 'अनिल परीक्षण' : 'Anil Test'),
              ])
                ListTile(
                    leading: HeritageAvatar(name: name, personId: id),
                    title: Text(name)),
            ]))),
            'faces',
            height: 320);
      });
    }
  }

  test('7: the app\'s own labels say फोटो', () {
    final old = [
      for (final file in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart')))
        for (final line in file.readAsLinesSync())
          // Help is still found by either word.
          if (line.contains('तस्बिर') && !line.contains('keywordsNe')) line
    ];
    expect(old, isEmpty);
  });

  group('8: more chips to the side', () {
    testWidgets('the edge fades only while there is more', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: CommunityFilterChips(
                  selected: CommunityFilter.all, onSelected: (_) {}))));
      await tester.pumpAndSettle();
      SidewaysFadeState state() => tester.state(find.byType(SidewaysFade));
      expect((state().before, state().after), (false, true));
      await tester.drag(
          find.byType(SingleChildScrollView), const Offset(-2000, 0));
      await tester.pumpAndSettle();
      expect((state().before, state().after), (true, false));
    });
  });
}
