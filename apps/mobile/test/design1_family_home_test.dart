import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/widgets/messages_icon_button.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/calendar_event_card.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/family_events_screen.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/look/arch_frame.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';
import 'package:kashyap_mobile/widgets/person_avatar.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

/// 24 Dec 2026, 11:45 in Nepal.
final _now = DateTime.utc(2026, 12, 24, 6);

String _jwt(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

/// Refuses the live chat socket at once, so no test opens a real connection.
class _NoSocketApi extends GenealogyApiService {
  _NoSocketApi({super.sessionStore, super.chatOutboxStore, super.client});

  @override
  Future<ChatConnection> openChatConnection() async =>
      throw StateError('No live chat socket in tests');
}

Map<String, dynamic> _event(String id, String title, String? startsAt,
        {bool allDay = false, String? rsvp}) =>
    {
      'id': id,
      'title': title,
      'startsAt': startsAt,
      'isAllDay': allDay,
      'audienceScope': 'COMMUNITY',
      'lifecycleState': 'ACTIVE',
      'location': 'Fictional hall',
      'myRsvp': rsvp,
    };

Map<String, dynamic> _birthday(String id, String name, String date) => {
      'personId': id,
      'displayName': name,
      'date': date,
      'daysAway': 0,
    };

class _Backend {
  bool linked = true;
  List<dynamic> claims = [];
  List<Map<String, dynamic>> events = [];
  List<Map<String, dynamic>> birthdays = [];
  bool birthdaysEnabled = true;
  int birthdayStatus = 200;
  int eventStatus = 200;
  int chatStatus = 200;
  int directStatus = 201;
  int unread = 0;
  String name = 'Sita Sharma';
  String? avatar;
  List<Map<String, dynamic>> children = [];
  Completer<void>? hold;
  final writes = <String>[];

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (request.method != 'GET') writes.add('${request.method} $path');
    if (path == '/profile/me') {
      return jsonResponse({
        'id': 'me-user',
        'personId': linked ? 'p-me' : null,
        if (avatar != null) 'avatarAssetId': avatar,
        'person': linked
            ? {'primaryNameEnglish': name, 'primaryNameNepali': 'सीता शर्मा'}
            : null,
      });
    }
    // Somebody a message cannot reach has not joined here.
    if (path == '/chat/reach/p-1') {
      return jsonResponse({'action': 'INVITE'});
    }
    if (path == '/claims/mine') {
      return jsonResponse({'items': claims, 'nextCursor': null});
    }
    if (path == '/genealogy/people/p-me') {
      return jsonResponse({
        'id': 'p-me',
        'primaryNameNepali': 'सीता शर्मा',
        'primaryNameEnglish': name,
        'gender': 'FEMALE',
        'livingStatus': 'LIVING',
        'children': children,
      });
    }
    if (path == '/genealogy/people/p-me/tree') {
      return jsonResponse({
        'id': 'p-me',
        'nameNepali': 'सीता',
        'nameEnglish': name,
        'gender': 'FEMALE',
        'generation': 4,
        'livingStatus': 'LIVING',
        'spouses': [],
        'children': [],
        'ancestors': [],
        'hasMoreAncestors': false,
        'hasMoreDescendants': false,
      });
    }
    if (path == '/genealogy/search') {
      return jsonResponse({'items': [], 'total': 0, 'page': 1, 'limit': 20});
    }
    if (path == '/life/birthdays/upcoming') {
      await hold?.future;
      return jsonResponse(
          {'enabled': birthdaysEnabled, 'items': birthdays}, birthdayStatus);
    }
    if (path == '/calendar/events') {
      await hold?.future;
      return jsonResponse(events, eventStatus);
    }
    if (path == '/chat/conversations') {
      if (request.method == 'POST') {
        return jsonResponse({
          'id': 'conversation-1',
          'type': 'DIRECT',
          'title': 'Fictional relative',
          'isParticipant': true,
        }, directStatus);
      }
      return jsonResponse([
        {'id': 'a', 'type': 'DIRECT', 'unreadCount': unread},
        {'id': 'b', 'type': 'DIRECT', 'unreadCount': 0},
      ], chatStatus);
    }
    return jsonResponse([]);
  }

  GenealogyApiService api({bool signedIn = true}) {
    final api = _NoSocketApi(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient(handle),
    );
    if (signedIn) api.setAuthToken(_jwt('me-user'));
    addTearDown(api.dispose);
    return api;
  }
}

Widget _app(Widget home, {Locale locale = const Locale('en')}) => MaterialApp(
      theme: AppTheme.theme,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

Widget _home(GenealogyApiService api, {Locale locale = const Locale('en')}) =>
    _app(
      Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: HomeDashboard(
            api: api,
            now: () => _now,
            directory: const [],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {},
            onFindFamily: () {},
            onViewVerification: () {},
          ),
        ),
      ),
      locale: locale,
    );

Finder _tab(String label) => find.descendant(
    of: find.byType(HeritageNavigation), matching: find.text(label));

Finder _inNext(Finder matching) => find.descendant(
    of: find.byKey(const ValueKey('home-next-card')), matching: matching);

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

double _y(WidgetTester tester, Finder finder) => tester.getTopLeft(finder).dy;

void main() {
  testWidgets('a birthday shows the name in the chosen language', (tester) async {
    final date = nepalTodayDate().add(const Duration(days: 2));
    final item = parseUpcomingBirthdays({
      'enabled': true,
      'items': [
        {
          'personId': 'p1',
          'date': date.toIso8601String().substring(0, 10),
          'displayName': 'जमुना नमुना',
          'displayNameNepali': 'जमुना नमुना',
          'displayNameEnglish': 'Jamuna Namuna',
        }
      ],
    }).items.single;
    for (final language in ['en', 'ne']) {
      late String title;
      await tester.pumpWidget(Localizations(
        locale: Locale(language),
        delegates: const [
          DefaultWidgetsLocalizations.delegate,
        ],
        child: Builder(builder: (context) {
          title = item.displayTitle(context);
          return const SizedBox();
        }),
      ));
      expect(title, language == 'en' ? 'Jamuna Namuna' : 'जमुना नमुना');
    }
  });

  group('the day changes without opening the page again', () {
    // 23:59 in Nepal on 24 Dec 2026.
    final beforeMidnight = DateTime.utc(2026, 12, 24, 18, 14);
    late DateTime clock;

    _Backend backend() => _Backend()
      ..events = [
        _event('e1', 'Fictional gathering', '2026-12-25T06:00:00.000Z')
      ];
    Widget home(GenealogyApiService api) => _app(Scaffold(
          body: SingleChildScrollView(
            child: HomeDashboard(
              api: api,
              now: () => clock,
              directory: const [],
              onPerson: (_) {},
              onTree: (_) {},
              onCalendar: () {},
              onNotices: () {},
              onCulture: () {},
              onProfile: () {},
              onFindFamily: () {},
              onViewVerification: () {},
            ),
          ),
        ));
    Finder words(String text) => find.textContaining(text, findRichText: true);

    testWidgets('Home, coming back to the app while the server is silent',
        (tester) async {
      clock = beforeMidnight;
      final server = backend();
      await tester.pumpWidget(home(server.api()));
      await tester.pumpAndSettle();
      expect(words('Thu, 24 Dec'), findsOneWidget);
      expect(words('Tomorrow'), findsWidgets);
      server.hold = Completer<void>();
      clock = DateTime.utc(2026, 12, 25, 2);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      // The page's own date line, and the next event's Nepali and Western date.
      expect(words('10 Poush · Fri, 25 Dec'), findsWidgets);
      expect(words('Tomorrow'), findsNothing);
      expect(words('Today'), findsWidgets);
      server.hold!.complete();
      await tester.pumpAndSettle();
      await _finish(tester);
    });

    testWidgets('Events, left open over midnight', (tester) async {
      clock = beforeMidnight;
      final server = backend()
        ..birthdays = [_birthday('p1', 'Fictional Hari', '2026-12-24')];
      await tester.pumpWidget(
          _app(FamilyEventsScreen(api: server.api(), now: () => clock)));
      await tester.pumpAndSettle();
      expect(find.text('Tomorrow'), findsWidgets);
      expect(words('Fictional Hari'), findsWidgets);
      server.hold = Completer<void>();
      clock = clock.add(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 2));
      expect(find.text('Tomorrow'), findsNothing);
      expect(find.text('Today'), findsWidgets);
      // Yesterday's birthday is over.
      expect(words('Fictional Hari'), findsNothing);
      server.hold!.complete();
      await tester.pumpAndSettle();
      await _finish(tester);
    });

    testWidgets('the calendar page moves on only from today', (tester) async {
      clock = beforeMidnight;
      final api = _Backend().api();
      await tester.pumpWidget(
          _app(NepaliCalendarScreen(api: api, now: () => clock)));
      await tester.pumpAndSettle();
      expect(find.textContaining('9 Poush 2083 BS'), findsOneWidget);
      clock = clock.add(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 2));
      await tester.pumpAndSettle();
      expect(find.textContaining('10 Poush 2083 BS'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bs-calendar-day-2083-09-05')));
      await tester.pumpAndSettle();
      clock = clock.add(const Duration(days: 1));
      await tester.pump(const Duration(days: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('5 Poush 2083 BS'), findsOneWidget);
      await _finish(tester);
    });
  });

  testWidgets('tabs are in order and each opens its own page', (tester) async {
    final api = _Backend().api();
    await tester.pumpWidget(_app(PersonSearchScreen(apiService: api)));
    await tester.pumpAndSettle();
    var right = 0.0;
    for (final name in ['Home', 'Events', 'Tree', 'Community', 'Profile']) {
      final left = tester.getRect(_tab(name)).left;
      expect(left, greaterThan(right), reason: name);
      right = left;
    }
    expect(find.byType(HomeDashboard), findsOneWidget);
    expect(find.byTooltip('Messages'), findsOneWidget);
    expect(find.byTooltip('Calendar'), findsNothing);

    await tester.tap(_tab('Events'));
    await tester.pumpAndSettle();
    expect(find.byType(FamilyEventsScreen), findsOneWidget);
    expect(find.byTooltip('Messages'), findsOneWidget);

    await tester.tap(_tab('Tree'));
    await tester.pumpAndSettle();
    expect(find.byType(ReadOnlyTreeScreen), findsOneWidget);
    expect(find.byTooltip('Messages'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(_tab('Community'));
    await tester.pumpAndSettle();
    expect(find.byType(CommunityScreen), findsOneWidget);
    expect(find.byTooltip('Messages'), findsOneWidget);

    await tester.tap(_tab('Profile'));
    await tester.pumpAndSettle();
    expect(find.byType(MemberAccountScreen), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('bar selection follows the position among visible tabs',
      (tester) async {
    AppTab? picked;
    await tester.pumpWidget(_app(Scaffold(
      bottomNavigationBar: HeritageNavigation(
        selected: AppTab.home,
        tabs: appTabs.reversed.toList(),
        onSelect: (tab) => picked = tab,
      ),
    )));
    // Home is last here, and still the chosen one.
    expect(tester.getSemantics(find.byKey(const ValueKey('tab-home'))),
        isSemantics(isSelected: true, label: 'Home\nTab 5 of 5'));
    await tester.tap(find.text('Events'));
    expect(picked, AppTab.events);
  });

  testWidgets('a hidden tab opens as its own page instead', (tester) async {
    final api = _Backend().api();
    await tester.pumpWidget(_app(PersonSearchScreen(
      apiService: api,
      tabs: appTabs.where((entry) => entry.tab != AppTab.events).toList(),
    )));
    await tester.pumpAndSettle();
    expect(_tab('Events'), findsNothing);
    final all = find.byKey(const ValueKey('home-all-events'));
    await tester.ensureVisible(all);
    await tester.tap(all);
    await tester.pumpAndSettle();
    expect(find.byType(FamilyEventsScreen), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _finish(tester);
  });

  group('Messages icon', () {
    Finder badge(String text) => find.descendant(
        of: find.byType(MessagesIconButton), matching: find.text(text));
    const badgeKey = ValueKey('messages-unread-badge');

    testWidgets('shows unread, and reloads after returning from Messages',
        (tester) async {
      final backend = _Backend()..unread = 3;
      await tester
          .pumpWidget(_app(PersonSearchScreen(apiService: backend.api())));
      await tester.pumpAndSettle();
      expect(badge('3'), findsOneWidget);

      await tester.tap(find.byTooltip('Messages'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      backend.unread = 5;
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(badge('5'), findsOneWidget);
      await _finish(tester);
    });

    for (final entry in {
      'nothing unread': (0, 200, true),
      'a failed request': (4, 500, true),
      'not admitted': (4, 403, true),
      'signed out': (4, 200, false),
    }.entries) {
      testWidgets('has no badge and no error with ${entry.key}',
          (tester) async {
        final (unread, status, signedIn) = entry.value;
        final backend = _Backend()
          ..unread = unread
          ..chatStatus = status;
        await tester.pumpWidget(_app(
            PersonSearchScreen(apiService: backend.api(signedIn: signedIn))));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Messages'), findsOneWidget);
        expect(find.byKey(badgeKey), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        await _finish(tester);
      });
    }
  });

  group('Events tab', () {
    Widget screen(GenealogyApiService api, DateTime now) =>
        _app(FamilyEventsScreen(api: api, now: () => now));

    testWidgets('lists in date order and regroups across Nepal midnight',
        (tester) async {
      final backend = _Backend()
        ..events = [
          _event('later', 'Later gathering', '2027-01-05T04:15:00Z'),
          _event('next', 'Next gathering', '2026-12-25T04:15:00Z',
              rsvp: 'GOING'),
          _event('week', 'Week gathering', '2026-12-28T04:15:00Z'),
        ]
        ..birthdays = [_birthday('p-1', 'Hari Prasad', '2026-12-25')];
      final api = backend.api();
      // Tall enough to build every row at once.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 2000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      // 23:59 on 24 December in Nepal.
      await tester
          .pumpWidget(screen(api, DateTime.utc(2026, 12, 24, 18, 14)));
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsNothing);
      final order = [
        'Tomorrow',
        'Hari Prasad',
        'Next gathering',
        'This week',
        'Week gathering',
        'Later',
        'Later gathering',
      ];
      for (var i = 1; i < order.length; i++) {
        expect(_y(tester, find.text(order[i - 1])),
            lessThan(_y(tester, find.text(order[i]))),
            reason: order[i]);
      }

      // 00:00 on 25 December in Nepal.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester
          .pumpWidget(screen(api, DateTime.utc(2026, 12, 24, 18, 15)));
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Tomorrow'), findsNothing);
      expect(find.text('Going'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Your reply: Going')),
          findsOneWidget);
      expect(find.text('Send wishes'), findsOneWidget);
      expect(find.byKey(const ValueKey('events-add')), findsOneWidget);
    });

    testWidgets('says when there are no dates', (tester) async {
      await tester.pumpWidget(screen(_Backend().api(), _now));
      await tester.pumpAndSettle();
      expect(find.text('No family dates coming up'), findsOneWidget);
    });

    testWidgets('offers retry when events fail and keeps birthdays',
        (tester) async {
      final backend = _Backend()
        ..eventStatus = 500
        ..birthdays = [_birthday('p-1', 'Hari Prasad', '2026-12-25')];
      await tester.pumpWidget(screen(backend.api(), _now));
      await tester.pumpAndSettle();
      expect(find.text('Events are temporarily unavailable.'), findsOneWidget);
      expect(find.text('Hari Prasad'), findsOneWidget);
      expect(find.byKey(const ValueKey('events-add')), findsNothing);
      backend.eventStatus = 200;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Events are temporarily unavailable.'), findsNothing);
    });

    testWidgets('switches to the calendar and back', (tester) async {
      await tester.pumpWidget(screen(_Backend().api(), _now));
      await tester.pumpAndSettle();
      expect(find.byType(NepaliCalendarScreen), findsNothing);
      // The chosen side is a whole pill, not a segment with a square edge.
      expect(
          tester
              .widget<Material>(find.byKey(const ValueKey('events-upcoming')))
              .shape,
          const StadiumBorder());
      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();
      expect(find.byType(NepaliCalendarScreen), findsOneWidget);
      // One header, and no bar above it.
      expect(find.byType(PageHeader), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      await tester.scrollUntilVisible(find.text('On this day'), 200,
          scrollable: find.descendant(
              of: find.byType(NepaliCalendarScreen),
              matching: find.byType(Scrollable)));
      expect(find.text('On this day'), findsOneWidget);
      expect(find.text('Day agenda'), findsNothing);

      await tester.scrollUntilVisible(find.text('Upcoming'), -200,
          scrollable: find.descendant(
              of: find.byType(NepaliCalendarScreen),
              matching: find.byType(Scrollable)));
      await tester.ensureVisible(find.text('Upcoming'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Upcoming'));
      await tester.pumpAndSettle();
      expect(find.byType(NepaliCalendarScreen), findsNothing);
    });
  });

  group('Home', () {
    testWidgets('shows the Bansaj mark without the guidance card when linked',
        (tester) async {
      await tester.pumpWidget(_home(_Backend().api()));
      await tester.pumpAndSettle();
      expect(find.text('Bansaj'), findsOneWidget);
      expect(find.byKey(const Key('home-greeting')), findsNothing);
      expect(find.text('9 Poush'), findsOneWidget);
      expect(find.text('Thu, 24 Dec'), findsOneWidget);
      expect(find.text('2083 BS'), findsOneWidget);
      expect(find.textContaining('Checking'), findsNothing);
      expect(find.byKey(const ValueKey('home-guidance')), findsNothing);
      expect(find.byKey(const ValueKey('home-add-family')), findsOneWidget);
      expect(find.text('Messages'), findsNothing);
    });

    testWidgets('keeps the brand mark on one line on a narrow phone',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(_home(
          (_Backend()..name = 'Bishweshwarprasadnarayan Sharma').api()));
      await tester.pumpAndSettle();
      final brand = find.byKey(const Key('home-brand'));
      expect(brand, findsOneWidget);
      expect(tester.getSize(brand).height, lessThan(48));
      expect(tester.takeException(), isNull);
    });

    testWidgets('keeps the guidance card when not linked', (tester) async {
      await tester.pumpWidget(_home((_Backend()..linked = false).api()));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-guidance')), findsOneWidget);
      expect(find.text('Find my family'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-add-family')), findsNothing);
    });

    testWidgets('keeps the review status while pending', (tester) async {
      final backend = _Backend()
        ..linked = false
        ..claims = [
          {'id': 'claim', 'status': 'PENDING_TIER1'}
        ];
      await tester.pumpWidget(_home(backend.api()));
      await tester.pumpAndSettle();
      expect(find.text('Check my request'), findsOneWidget);
    });

    testWidgets('asks a signed-out visitor to sign in', (tester) async {
      await tester.pumpWidget(_home(_Backend().api(signedIn: false)));
      await tester.pumpAndSettle();
      expect(find.text('Sign in for family events and messages.'),
          findsOneWidget);
      expect(find.text('Coming up'), findsNothing);
      expect(find.byKey(const ValueKey('home-next-card')), findsNothing);
    });

    for (final entry in {
      'birthday today before an event tomorrow': (
        '2026-12-24',
        '2026-12-25T04:15:00Z',
        'Fictional birthday',
        'Today · Birthday'
      ),
      'event today before a birthday tomorrow': (
        '2026-12-25',
        '2026-12-24T12:15:00Z',
        'Fictional gathering',
        'Today'
      ),
      // 18:30 UTC is already 25 December in Nepal.
      'event after Nepal midnight counts as tomorrow': (
        '2026-12-26',
        '2026-12-24T18:30:00Z',
        'Fictional gathering',
        'Tomorrow'
      ),
    }.entries) {
      testWidgets('next card: ${entry.key}', (tester) async {
        final (birthday, start, title, label) = entry.value;
        final backend = _Backend()
          ..birthdays = [_birthday('p-1', 'Fictional birthday', birthday)]
          ..events = [_event('e-1', 'Fictional gathering', start)];
        await tester.pumpWidget(_home(backend.api()));
        await tester.pumpAndSettle();
        expect(_inNext(find.text(title)), findsOneWidget);
        expect(_inNext(find.text(label)), findsOneWidget);
      });
    }

    testWidgets('today/tomorrow shows only days 0 and 1 and never leaks age or year',
        (tester) async {
      final backend = _Backend()
        ..birthdays = [
          for (var i = 0; i < 6; i++)
            {
              ..._birthday('p-$i', 'Relative $i', '2026-12-${25 + i}'),
              'age': 71,
              'birthYear': 1955,
            }
        ];
      await tester.pumpWidget(_home(backend.api()));
      await tester.pumpAndSettle();
      expect(_inNext(find.text('Relative 0')), findsOneWidget);
      expect(find.text('Relative 3'), findsNothing);
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        expect(text.data ?? '', isNot(contains('1955')));
        expect(text.data ?? '', isNot(contains('71')));
      }
    });

    for (final entry in {'disabled': (false, 200), 'failing': (true, 500)}
        .entries) {
      testWidgets('shows events only when birthdays are ${entry.key}',
          (tester) async {
        final (enabled, status) = entry.value;
        final backend = _Backend()
          ..birthdaysEnabled = enabled
          ..birthdayStatus = status
          ..birthdays = [_birthday('p-1', 'Hidden birthday', '2026-12-24')]
          ..events = [
            _event('e-1', 'Fictional gathering', '2026-12-25T04:15:00Z')
          ];
        await tester.pumpWidget(_home(backend.api()));
        await tester.pumpAndSettle();
        expect(find.text('Hidden birthday'), findsNothing);
        expect(find.text('Fictional gathering'), findsOneWidget);
        expect(find.textContaining('unavailable'), findsNothing);
      });
    }

    testWidgets('card with a birthday shows the round photo of the person',
        (tester) async {
      final backend = _Backend()
        ..birthdays = [_birthday('p-1', 'Hari Prasad', '2026-12-25')];
      await tester.pumpWidget(_home(backend.api()));
      await tester.pumpAndSettle();
      expect(_inNext(find.byType(RoundFrame)), findsOneWidget);
      expect(_inNext(find.text('Tomorrow · Birthday')), findsOneWidget);
      // The day before there is nothing to wish yet.
      expect(_inNext(find.text('Send wishes')), findsNothing);
      expect(_inNext(find.text('See Hari')), findsOneWidget);
    });

    testWidgets('the round frame shows the real photo the server allowed',
        (tester) async {
      final backend = _Backend()
        ..birthdays = [
          {..._birthday('p-1', 'Hari Prasad', '2026-12-25'), 'photoVersion': 'v1'}
        ];
      await tester.pumpWidget(_home(backend.api()));
      await tester.pumpAndSettle();
      final face = tester.widget<PersonAvatar>(_inNext(find.byType(PersonAvatar)));
      expect(face.personId, 'p-1');
      expect(face.photoVersion, 'v1');
      final frame = tester.getSize(_inNext(find.byType(RoundFrame)));
      expect(frame.width, frame.height);
      // Small beside the name, with room for one thin ring only.
      expect(frame.width, lessThanOrEqualTo(96));
      expect(tester.widget<RoundFrame>(_inNext(find.byType(RoundFrame))).size,
          lessThan(100));
    });

    testWidgets('family comes before the news, each with what they are to me',
        (tester) async {
      final backend = _Backend()
        ..children = [
          {
            'id': 'link-1',
            'relationshipKey': 'child',
            'targetPersonId': 'p-c',
            'person': {
              'id': 'p-c',
              'primaryNameNepali': 'माया शर्मा',
              'primaryNameEnglish': 'Maya Sharma',
              'gender': 'FEMALE',
              'livingStatus': 'LIVING',
              'generation': 5,
            },
          }
        ];
      await tester.pumpWidget(_home(backend.api()));
      await tester.pumpAndSettle();
      expect(find.text('Maya'), findsOneWidget);
      expect(find.text('Child'), findsOneWidget);
      expect(find.text('Generation 5'), findsNothing);
      expect(_y(tester, find.text('Coming up')),
          lessThan(_y(tester, find.text('My family'))));
      expect(_y(tester, find.text('My family')),
          lessThan(_y(tester, find.text('Family news'))));
    });

    testWidgets('a later event appears in Coming up when nothing is today/tomorrow',
        (tester) async {
      final backend = _Backend()
        ..events = [
          _event('e-1', 'Fictional gathering', '2027-01-02T04:15:00Z')
        ];
      await tester.pumpWidget(_home(backend.api()));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-next-card')), findsOneWidget);
      expect(find.text('Fictional gathering'), findsOneWidget);
      expect(find.byType(RoundFrame), findsNothing);
    });

    testWidgets('an empty month shows the Family news composer and Our roots',
        (tester) async {
      await tester.pumpWidget(_home(_Backend().api()));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-composer')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-our-roots')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-next-card')), findsNothing);
    });

    testWidgets('drops dates that arrive after the session changed',
        (tester) async {
      final backend = _Backend()
        ..hold = Completer<void>()
        ..events = [
          _event('e-1', 'Private gathering', '2026-12-25T04:15:00Z')
        ];
      final api = backend.api();
      await tester.pumpWidget(_home(api));
      await tester.pump();
      api.setAuthToken(_jwt('someone-else'));
      backend.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Private gathering'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Send wishes', () {
    Future<_Backend> open(WidgetTester tester, int status) async {
      final backend = _Backend()
        ..directStatus = status
        ..birthdays = [_birthday('p-1', 'Hari Prasad', '2026-12-24')];
      await tester.pumpWidget(_home(backend.api()));
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('home-next-action'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('wishes-sheet')), findsOneWidget);
      expect(backend.writes, isEmpty);
      return backend;
    }

    Future<_Backend> send(WidgetTester tester, int status) async {
      final backend = await open(tester, status);
      final button = find.byKey(const Key('wishes-send'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      return backend;
    }

    testWidgets('one Send sends the chosen wish, then the day says so',
        (tester) async {
      final backend = await send(tester, 201);
      expect(backend.writes, [
        'POST /chat/conversations',
        'POST /chat/conversations/conversation-1/messages',
      ]);
      expect(find.byKey(const Key('wishes-sheet')), findsNothing);
      expect(find.text('Wishes sent'), findsOneWidget);
      expect(find.text('Send wishes'), findsNothing);
    });

    testWidgets('own words open the chat with the wish typed and nothing sent',
        (tester) async {
      final backend = await open(tester, 201);
      final own = find.byKey(const Key('wishes-own'));
      await tester.ensureVisible(own);
      await tester.tap(own);
      await tester.pumpAndSettle();
      expect(find.byType(ChatConversationScreen), findsOneWidget);
      final field = tester.widget<TextField>(find.descendant(
          of: find.byType(ChatConversationScreen),
          matching: find.byType(TextField)));
      expect(field.controller!.text, 'Happy birthday!');
      expect(backend.writes, ['POST /chat/conversations']);
      await _finish(tester);
    });

    testWidgets('a refusal offers Invite', (tester) async {
      await send(tester, 400);
      expect(find.textContaining('cannot be messaged yet'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cannot-message-invite')));
      await tester.pumpAndSettle();
      expect(find.byType(AccessInviteScreen), findsOneWidget);
    });

    testWidgets('a server failure keeps the sheet and asks to try again',
        (tester) async {
      await send(tester, 500);
      expect(find.text('Your wishes were not sent. Please try again.'),
          findsOneWidget);
      expect(find.textContaining('cannot be messaged yet'), findsNothing);
      expect(find.byKey(const Key('wishes-send')), findsOneWidget);
    });
  });

  testWidgets('an all-day date never claims a time', (tester) async {
    final event = _event('e-1', 'All day', '2026-12-24T18:15:00Z',
        allDay: true);
    final item = parseUpcomingEvents([event], now: _now).single;
    late String row, card;
    await tester.pumpWidget(_app(Builder(builder: (context) {
      row = item.formattedDate(context);
      card = calendarEventDateLine(context, event);
      return const SizedBox.shrink();
    })));
    expect(row, '10 Poush · Fri, 25 Dec');
    expect(card, '10 Poush 2083 BS · Fri, 25 Dec 2026');
  });

  for (final language in ['en', 'ne']) {
    for (final quiet in [true, false]) {
      testWidgets('quiet cards fit 360 at 1.5 ($language, event: $quiet)',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 640);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final backend = _Backend()
          ..name = 'Bishnu Prasad Kashyap Adhikari Upadhyaya Sharma'
          ..events = [
            if (quiet)
              _event(
                  'e-1',
                  'विष्णु प्रसाद कश्यप अधिकारी उपाध्याय शर्माको जन्मोत्सव',
                  '2027-01-02T04:15:00Z')
          ];
        await tester
            .pumpWidget(_home(backend.api(), locale: Locale(language)));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home-feed-top')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('360x640 at 1.5 does not overflow ($language)',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const long = 'Bishnu Prasad Kashyap Adhikari Upadhyaya Sharma';
      const nepali = 'विष्णु प्रसाद कश्यप अधिकारी उपाध्याय शर्माको जन्मोत्सव';
      final today = nepalTodayDate();
      final date = today.toIso8601String().substring(0, 10);
      final backend = _Backend()
        ..name = long
        ..unread = 120
        ..birthdays = [
          _birthday('p-1', long, date),
          _birthday('p-2', nepali, date),
        ]
        ..events = [_event('e-1', nepali, '${date}T12:15:00Z')];
      await tester.pumpWidget(_app(
          PersonSearchScreen(apiService: backend.api()),
          locale: Locale(language)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final page = find.byType(Scrollable).first;
      await tester.drag(page, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.drag(page, const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.descendant(
          of: find.byType(HeritageNavigation),
          matching: find.byWidgetPredicate(
            (widget) => widget is AppIcon && widget.glyph == AppGlyph.event)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _finish(tester);
    });
  }
}
