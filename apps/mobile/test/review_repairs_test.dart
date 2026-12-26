import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_password_screen.dart';
import 'package:kashyap_mobile/screens/events/calendar_event_history_screen.dart';
import 'package:kashyap_mobile/screens/household_map_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_claims_screen.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/look/calendar_day.dart';
import 'package:kashyap_mobile/widgets/look/page_action_button.dart';

import 'mobile_integration_corrections_test.dart' show token;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

Widget _app(
  Widget home, {
  String language = 'en',
  double textScale = 1.0,
}) =>
    MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    );

void main() {
  testWidgets(
      'point 4: PageActionButton stays at bottom right, never shrinks, slides on scroll',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final page = GlobalKey();
    final button = GlobalKey<PageActionButtonState>();
    await tester.pumpWidget(_app(
      Scaffold(
        floatingActionButton: PageActionButton(
          key: button,
          scroll: scroll,
          page: page,
          label: 'कार्यक्रम थप्नुहोस्',
          onPressed: () {},
          glyph: AppGlyph.eventAdd,
          buttonKey: const ValueKey('test-fab'),
          heroTag: 'test-fab',
          stepsAside: true,
        ),
        body: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            button.currentState?.scrolled(n);
            return false;
          },
          child: KeyedSubtree(
            key: page,
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.only(bottom: pageButtonRoom),
              children: const [
                SizedBox(height: 540),
                MetaData(
                  metaData: keepClearOfPageButton,
                  child: SizedBox(height: 80, width: double.infinity),
                ),
                SizedBox(height: 600),
              ],
            ),
          ),
        ),
      ),
      language: 'ne',
      textScale: 2.0,
    ));
    await tester.pumpAndSettle();
    final fab = find.byKey(const ValueKey('test-fab'));
    final atTop = tester.getRect(fab);
    expect(fab.hitTestable(), findsOneWidget);
    // Does not climb above the default bottom-right FAB slot over marked content.
    expect(atTop.right, closeTo(320 - 16, 1));
    expect(640 - atTop.bottom, lessThan(24));
    expect(tester.takeException(), isNull);

    // Scrolling down slides it away without shrinking its width.
    await tester.drag(find.byType(ListView), const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(fab.hitTestable(), findsNothing);
    expect(tester.getSize(fab).width, closeTo(atTop.width, 1));

    // Scrolling up returns it at bottom right with the same width.
    await tester.drag(find.byType(ListView), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(fab.hitTestable(), findsOneWidget);
    expect(tester.getRect(fab).bottom, closeTo(atTop.bottom, 1));
    expect(tester.getSize(fab).width, closeTo(atTop.width, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'point 5: calendar marks and lists birthdays only when enabled and covered',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixedNow = DateTime.utc(2026, 12, 25, 6);
    final birthdayDay = BsDay.fromAd(DateTime.utc(2026, 12, 27))!;
    var enabled = true;
    final api = GenealogyApiService(
      client: MockClient((request) async {
        if (request.url.path == '/life/birthdays/upcoming') {
          expect(request.url.queryParameters['days'], '30');
          return jsonResponse({
            'enabled': enabled,
            'items': enabled
                ? [
                    {
                      'personId': 'p-hari',
                      'displayName': 'Hari Adhikari',
                      'displayNameNepali': 'हरि अधिकारी',
                      'displayNameEnglish': 'Hari Adhikari',
                      'date': '2026-12-27',
                      'birthYear': 1978,
                    },
                    // Outside the 30-day window: must never be marked.
                    {
                      'personId': 'p-later',
                      'displayName': 'Too Far',
                      'date': '2027-02-20',
                    },
                  ]
                : <Object>[],
          });
        }
        return jsonResponse({'days': <Object>[], 'items': <Object>[]});
      }),
    )..setAuthToken('mock-access');
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(
      NepaliCalendarScreen(
        key: UniqueKey(),
        api: api,
        now: () => fixedNow,
      ),
    ));
    await tester.pumpAndSettle();

    final cellFinder = find.byKey(ValueKey('bs-calendar-day-${birthdayDay.iso}'));
    final cell = tester.widget<CalendarDay>(cellFinder);
    expect(cell.marked, isTrue);
    expect(cell.label, contains('Has birthdays'));

    await tester.tap(cellFinder);
    await tester.pumpAndSettle();
    expect(find.text('Hari Adhikari'), findsOneWidget);
    expect(find.text('Birthday'), findsOneWidget);
    expect(find.text('No family events for this day.'), findsNothing);
    expect(find.textContaining('1978'), findsNothing);
    expect(find.text('Too Far'), findsNothing);

    enabled = false;
    await tester.pumpWidget(_app(
      NepaliCalendarScreen(
        key: UniqueKey(),
        api: api,
        now: () => fixedNow,
      ),
    ));
    await tester.pumpAndSettle();
    final disabledCell = tester.widget<CalendarDay>(cellFinder);
    expect(disabledCell.marked, isFalse);
    expect(disabledCell.label, isNot(contains('Has birthdays')));
  });

  testWidgets(
      'point 8: HouseholdMapScreen drops grid painter and groups by district with units and Nepali digits',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = GenealogyApiService(
      client: MockClient((request) async {
        if (request.url.path == '/map/mine') {
          return http.Response('null', 200,
              headers: {'content-type': 'application/json'});
        }
        return jsonResponse({
          'data': [
            {
              'title': 'Bhaktapur',
              'district': 'Bhaktapur',
              'municipality': 'Bhaktapur',
              'approxLatitude': 27.7,
              'approxLongitude': 85.4,
              'totalHouseholds': 4,
            },
            {
              'district': 'Kaski',
              'approxLatitude': 28.2,
              'approxLongitude': 84.0,
              'totalHouseholds': 2,
            },
          ],
        });
      }),
    )..setAuthToken('map-session');
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(
      HouseholdMapScreen(apiService: api),
      language: 'ne',
      textScale: 2.0,
    ));
    await tester.pumpAndSettle();

    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.text('Bhaktapur'), findsOneWidget);
    expect(find.text('Kaski'), findsOneWidget);
    expect(find.text('४ घरपरिवार'), findsOneWidget);
    expect(find.text('२ घरपरिवार'), findsOneWidget);
    expect(find.textContaining('Bhaktapur · Bhaktapur'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'point 10: MyClaimsScreen shows sent date instead of raw id when server sends createdAt',
      (tester) async {
    final api = GenealogyApiService(
      client: MockClient((_) async => jsonResponse({
            'items': [
              {
                'id': '6f0c3b1e-1111-4222-8333-444455556666',
                'status': 'PENDING_TIER1',
                'createdAt': '2026-12-20T04:15:00Z',
              },
            ],
            'nextCursor': null,
          })),
    )..setAuthToken('member');
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(MyClaimsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.textContaining('6f0c3b1e'), findsNothing);
    expect(find.textContaining('20 Dec 2026'), findsOneWidget);
  });

  testWidgets(
      'point 10: MyChangeRequestsScreen resolves existing relative name on link proposals',
      (tester) async {
    final api = GenealogyApiService(
      client: MockClient((request) async {
        if (request.url.path == '/change-requests') {
          return jsonResponse([
            {
              'id': 'cr-1',
              'requesterUserId': 'owner',
              'type': 'ADD_CHILD',
              'status': 'PENDING',
              'targetPersonId': 'p-hari',
              'createdAt': '2026-12-20T04:15:00Z',
              'proposedChanges': {'childPersonId': 'p-child'},
            },
          ]);
        }
        if (request.url.path == '/genealogy/people/p-hari') {
          return jsonResponse({
            'id': 'p-hari',
            'primaryNameEnglish': 'Hari Adhikari',
            'primaryNameNepali': 'हरि अधिकारी',
            'gender': 'MALE',
            'livingStatus': 'LIVING',
          });
        }
        if (request.url.path == '/genealogy/people/p-child') {
          return jsonResponse({
            'id': 'p-child',
            'primaryNameEnglish': 'Nisha Adhikari',
            'primaryNameNepali': 'निशा अधिकारी',
            'gender': 'FEMALE',
            'livingStatus': 'LIVING',
          });
        }
        return jsonResponse({}, 404);
      }),
    )..setAuthToken(token('owner'));
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(MyChangeRequestsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nisha Adhikari'), findsOneWidget);
    expect(find.textContaining('Hari Adhikari'), findsOneWidget);
  });

  testWidgets(
      'point 14b: ChangePasswordScreen offers safe Link email button when unlinked',
      (tester) async {
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((request) async {
        if (request.url.path == '/auth/email/password') {
          return http.Response(
              jsonEncode({'available': false, 'set': false}), 200);
        }
        if (request.url.path == '/qr-join/me') {
          return http.Response(jsonEncode({'needsEmail': false}), 200);
        }
        return http.Response('{}', 200);
      }),
    )..setAuthToken(token('u-link'));
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(ChangePasswordScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Link an email first.'), findsOneWidget);
    final button = find.byKey(const Key('change-password-link-email'));
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    final signIn = tester.widget<SignInScreen>(find.byType(SignInScreen));
    expect(signIn.linkEmail, isTrue);
  });

  testWidgets(
      'point 15b: CalendarEventHistoryScreen shows Nepali BS date and System actor without raw actorId',
      (tester) async {
    final api = GenealogyApiService(
      client: MockClient((_) async => jsonResponse([
            {
              'version': 2,
              'action': 'CALENDAR_EVENT_UPDATED',
              'actorId': 'secret-actor-uuid',
              'actorKind': 'USER',
              'createdAt': '2026-12-20T04:15:00Z',
            },
            {
              'version': 1,
              'action': 'CALENDAR_EVENT_UPDATED',
              'actorId': null,
              'actorKind': 'SYSTEM',
              'createdAt': '2026-12-19T04:15:00Z',
            },
          ])),
    )..setAuthToken('mock');
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(
      CalendarEventHistoryScreen(api: api, eventId: 'evt-1'),
      language: 'ne',
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('५ पुस २०८३ वि.सं.'), findsOneWidget);
    expect(find.textContaining('प्रणाली'), findsOneWidget);
    expect(find.textContaining('secret-actor-uuid'), findsNothing);
  });

  testWidgets('the round button stays away while the list settles at its end',
      (tester) async {
    final button = GlobalKey<PageActionButtonState>();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_app(Scaffold(
      floatingActionButton: PageActionButton(
        key: button,
        scroll: scroll,
        page: GlobalKey(),
        label: 'Add event',
        onPressed: () {},
        glyph: AppGlyph.eventAdd,
        buttonKey: const ValueKey('settle-fab'),
        heroTag: 'settle-fab',
      ),
    )));
    final fab = find.byKey(const ValueKey('settle-fab'));
    void moved(double pixels, double by) =>
        button.currentState!.scrolled(ScrollUpdateNotification(
          metrics: FixedScrollMetrics(
              minScrollExtent: 0,
              maxScrollExtent: 649,
              pixels: pixels,
              viewportDimension: 600,
              axisDirection: AxisDirection.down,
              devicePixelRatio: 1),
          context: button.currentContext!,
          scrollDelta: by,
        ));
    moved(700, 700);
    await tester.pumpAndSettle();
    expect(fab.hitTestable(), findsNothing);
    // The list was shorter than it thought and moves back to its end.
    moved(649, -51);
    await tester.pumpAndSettle();
    expect(fab.hitTestable(), findsNothing);
    // A finger going up brings it back.
    moved(600, -49);
    await tester.pumpAndSettle();
    expect(fab.hitTestable(), findsOneWidget);
  });
}
