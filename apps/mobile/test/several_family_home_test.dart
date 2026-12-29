import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/widgets/messages_icon_button.dart';
import 'package:kashyap_mobile/screens/home/several_family_home.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/home_preloader.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/stale_notice.dart';
import 'support/pictures.dart';
import 'several_family_foundation_test.dart' as f;

http.Response answer(Object? value, [int status = 200]) => http.Response(
  jsonEncode(value), status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

// All names and content here are fictional. No civil or ritual date is guessed.
Map<String, Object?> item(String id, String family, String title,
        {String kind = 'EVENT'}) => {
  'id': id, 'familyId': family, 'familyName': family == f.a ? 'Karki family' : 'Adhikari family',
  'kind': kind, 'title': title, 'date': null,
};
Map<String, Object?> page(List<Object?> rows, {String? cursor, bool unavailable = false}) => {
  'status': unavailable ? 'unavailable' : 'available', 'items': rows, 'nextCursor': cursor,
};
Map<String, Object?> home({bool failedNews = false, bool more = false, bool ne = false}) => {
  'families': [
    {'id': f.a, 'nameEnglish': 'Karki family', 'nameNepali': 'कार्की परिवार', 'letter': 'K', 'pictureUrl': null},
    {'id': f.b, 'nameEnglish': 'Adhikari family', 'nameNepali': 'अधिकारी परिवार', 'letter': 'A', 'pictureUrl': null},
  ],
  'comingDates': page(more ? [item('event-more', f.b, 'Another gathering')] : [
    item('event-a', f.a, ne ? 'परिवारको भेटघाट' : 'Family gathering'),
    item('event-b', f.b, ne ? 'निराको भेटघाट' : 'Nira’s gathering'),
  ], cursor: more ? null : 'opaque/+ date'),
  'news': page(failedNews ? [] : [
    {...item('post-a', f.a, ne ? 'आँगन सफा गरियो।' : 'We cleaned the courtyard.', kind: 'POST'), 'authorName': ne ? 'तारा कार्की' : 'Tara Karki'},
    {...item('post-b', f.b, ne ? 'भेटघाटको खबर' : 'News of our gathering', kind: 'POST'), 'authorName': ne ? 'निरा अधिकारी' : 'Nira Adhikari'},
  ], unavailable: failedNews),
  'openRequests': page([item('request-b', f.b, ne ? 'मीरा अधिकारी' : 'Mira Adhikari', kind: 'ADDITION_TO_CONFIRM')]),
  'unread': {'status': 'available', 'notifications': 7, 'chat': 2, 'families': [
    {'familyId': f.a, 'notifications': 3, 'chat': 1}, {'familyId': f.b, 'notifications': 4, 'chat': 1},
  ]},
  'unavailable': [if (failedNews) 'news'],
};

class Server {
  Server({this.enabled = true, this.families = 2, this.oldServer = false, this.failedNews = false, this.ne = false, this.allCursors = false, this.failedUnread = false});
  final bool enabled, oldServer, failedNews, ne, allCursors, failedUnread;
  final int families;
  bool offline = false, staleCursor = false;
  Completer<http.Response>? hold;
  final paths = <String>[];
  final headers = <String?>[];
  final seen = MemoryLastSeenStore();
  late final GenealogyApiService api = f.makeApi((request) async {
    final uri = request.url;
    paths.add('${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}');
    headers.add(request.headers['x-family-id']);
    if (offline) throw const SocketException('Offline');
    if (uri.path == '/me/home') {
      if (oldServer) return answer({'message': 'Not Found'}, 404);
      if (hold != null) return hold!.future;
      if (uri.queryParameters.containsKey('datesCursor')) {
        if (staleCursor) return answer({'message': 'Invalid cursor'}, 400);
        expect(uri.queryParameters['datesCursor'], 'opaque/+ date');
        return answer(home(more: true, ne: ne));
      }
      final value = home(failedNews: failedNews, ne: ne);
      if (failedUnread) {
        value['unread'] = {'status': 'unavailable', 'families': [], 'notifications': null, 'chat': null};
      }
      if (allCursors) {
        for (final entry in {'news': 'newsCursor', 'openRequests': 'requestsCursor'}.entries) {
          if (uri.queryParameters.containsKey(entry.value)) {
            expect(uri.queryParameters[entry.value], 'opaque-${entry.key}');
            value[entry.key] = page([item('more-${entry.key}', f.b, 'More ${entry.key}', kind: entry.key == 'news' ? 'POST' : 'ADDITION_TO_CONFIRM')]);
          } else {
            value[entry.key] = {...value[entry.key] as Map, 'nextCursor': 'opaque-${entry.key}'};
          }
        }
      }
      return answer(value);
    }
    return answer(switch (uri.path) {
      '/auth/mfa/status' => {'required': false},
      '/profile/me' => {'personId': 'fictional-a', 'onboarding': {'completed': true}},
      '/capabilities' => {'severalFamilies': enabled},
      '/families/mine' => f.directory(families),
      '/calendar/events' => [],
      '/life/birthdays/upcoming' => {'enabled': false, 'items': []},
      '/genealogy/link-requests' => {'incoming': [], 'outgoing': []},
      '/change-requests/to-confirm' || '/chat/newly-joined' || '/cultural/content/published' => [],
      '/community/posts' => {'items': [], 'nextCursor': null},
      '/community/audience' => {'audience': 'FAMILY'},
      '/calendar/events/event-b' => {'title': ne ? 'निराको भेटघाट' : 'Nira’s gathering', 'location': 'Fictional hall'},
      _ => {'id': 'fictional-a', 'primaryNameEnglish': 'Mira Karki', 'livingStatus': 'LIVING', 'parents': [], 'children': [], 'spouses': [], 'siblings': [], 'ancestors': []},
    });
  }, seen: seen);
}

Widget dashboard(GenealogyApiService api) => HomeDashboard(
  api: api, useSliverList: true, directory: const [], onPerson: (_) {}, onTree: (_) {},
  onCalendar: () {}, onNotices: () {}, onCulture: () {}, onProfile: () {},
  headerActions: const [Icon(Icons.notifications_outlined), Icon(Icons.chat_outlined)],
);
Future<void> showHome(WidgetTester tester, Server server, {bool dark = false, double scale = 1}) async {
  await pumpSmall(tester, Scaffold(body: dashboard(server.api),
    bottomNavigationBar: HeritageNavigation(selected: AppTab.home, onSelect: (_) {})),
    language: server.ne ? 'ne' : 'en', dark: dark, width: 390, height: 844, scale: scale);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  test('R14 several Home replaces legacy startup requests with one account feed', () async {
    final s = Server();
    final preload = HomePreloader.of(s.api);
    await preload.start();
    expect(s.paths, ['/auth/mfa/status', '/profile/me', '/capabilities', '/families/mine', '/me/home?limit=20']);
    expect(s.headers.every((header) => header == null), isTrue);
    expect(preload.firstViewReady.value, isTrue);
    expect(await preload.useSeveralHome(), isTrue);
    expect(s.paths.length, 5);
  });
  test('R14 one family and switch off retain the complete version 57 request list', () async {
    final before = Server(enabled: false, families: 1), one = Server(families: 1), off = Server(enabled: false);
    for (final s in [before, one, off]) {
      await HomePreloader.of(s.api).start();
      await Future<void>.delayed(Duration.zero);
    }
    const legacy = [
      '/auth/mfa/status', '/profile/me', '/capabilities', '/genealogy/people/fictional-a',
      '/life/birthdays/upcoming?days=30', '/calendar/events', '/genealogy/link-requests?relations=all',
      '/community/posts?limit=2', '/cultural/content/published',
      '/genealogy/people/fictional-a/tree?ancestorGenerations=2&descendantGenerations=2',
      '/change-requests/to-confirm', '/chat/newly-joined', '/families/mine',
      '/elder-answers/home', '/cultural/content/questions/this-week', '/community/audience',
    ];
    for (final s in [before, one, off]) {
      expect(s.paths, unorderedEquals(legacy));
      expect(s.headers.every((header) => header == null), isTrue);
    }
  });
  test('R14 older server 404 falls back once to legacy loaders', () async {
    final s = Server(oldServer: true);
    await HomePreloader.of(s.api).start();
    expect(await HomePreloader.of(s.api).useSeveralHome(), isFalse);
    expect(s.paths.where((path) => path.startsWith('/me/home')), hasLength(1));
    expect(s.paths, contains('/calendar/events'));
    expect(s.paths, contains('/community/posts?limit=2'));
  });
  testWidgets('R14 real Home bell and chat use aggregate counts without old requests', (tester) async {
    final s = Server();
    await HomePreloader.of(s.api).start();
    await pumpSmall(tester, PersonSearchScreen(apiService: s.api),
        language: 'en', dark: false, width: 390, height: 844, scale: 1);
    await tester.pumpAndSettle();
    expect(find.byType(SeveralFamilyHome), findsOneWidget);
    expect(s.paths, isNot(contains('/chat/conversations')));
    expect(s.paths, isNot(contains('/notifications?limit=1')));
    expect(tester.widget<MessagesIconButton>(find.byType(MessagesIconButton).first).unreadCount, 2);
    expect(s.paths.where((p) => p == '/me/home?limit=20'), hasLength(1));
    expect(tester.takeException(), isNull);
  });
  testWidgets('R14 one family keeps the legacy Home widgets', (tester) async {
    final s = Server(families: 1);
    await showHome(tester, s);
    expect(find.byType(SeveralFamilyHome), findsNothing);
    expect(find.byKey(const Key('home-date')), findsOneWidget);
    expect(s.paths.where((p) => p.startsWith('/me/home')), isEmpty);
    expect(s.paths, contains('/calendar/events'));
    expect(s.paths, contains('/community/posts?limit=2'));
    expect(tester.takeException(), isNull);
  });
  testWidgets('R14 two families render in actual Home without legacy cards or requests', (tester) async {
    final s = Server();
    await showHome(tester, s);
    expect(find.byType(SeveralFamilyHome), findsOneWidget);
    expect(find.text('Karki family'), findsWidgets);
    expect(find.text('Adhikari family'), findsWidgets);
    expect(find.text('Family gathering'), findsOneWidget);
    expect(find.text('Notifications: 7 · Chat: 2'), findsOneWidget);
    expect(find.byKey(const Key('home-date')), findsOneWidget);
    expect(s.paths.where((p) => p.startsWith('/me/home')), hasLength(1));
    expect(s.paths, isNot(contains('/calendar/events')));
    expect(tester.takeException(), isNull);
  });
  testWidgets('R14 unavailable news keeps coming dates and requests', (tester) async {
    final s = Server(failedNews: true);
    await showHome(tester, s);
    expect(find.text('Family gathering'), findsOneWidget);
    expect(find.text('This information is unavailable right now.'), findsOneWidget);
    expect(find.text('Mira Adhikari'), findsOneWidget);
    expect(find.text('We cleaned the courtyard.'), findsNothing);
  });
  testWidgets('R14 more uses the list cursor and appends only that list', (tester) async {
    final s = Server();
    await showHome(tester, s);
    await tester.tap(find.byKey(const ValueKey('more-comingDates')));
    await tester.pumpAndSettle();
    expect(find.text('Another gathering'), findsOneWidget);
    expect(find.text('Family gathering'), findsOneWidget);
    expect(find.text('We cleaned the courtyard.'), findsOneWidget);
    expect(s.paths.where((p) => p.contains('datesCursor=')), hasLength(1));
    expect(find.byKey(const ValueKey('more-comingDates')), findsNothing);
  });
  for (final entry in {'news': 'newsCursor', 'openRequests': 'requestsCursor'}.entries) {
    testWidgets('R14 ${entry.key} owns its opaque cursor', (tester) async {
      final s = Server(allCursors: true);
      await showHome(tester, s);
      final more = find.byKey(ValueKey('more-${entry.key}'));
      await Scrollable.ensureVisible(tester.element(more), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('More ${entry.key}'), findsOneWidget);
      expect(find.text('Family gathering'), findsOneWidget);
      expect(s.paths.where((p) => p.contains('${entry.value}=')), hasLength(1));
    });
  }
  testWidgets('R14 unavailable counters say unavailable without hiding the dates', (tester) async {
    final s = Server(failedUnread: true);
    await showHome(tester, s);
    expect(find.text('Unread counts are unavailable right now.'), findsOneWidget);
    expect(find.text('Family gathering'), findsOneWidget);
    expect(find.text('Notifications: 0 · Chat: 0'), findsNothing);
  });
  testWidgets('R14 stale cursor refreshes from first page', (tester) async {
    final s = Server()..staleCursor = true;
    await showHome(tester, s);
    await tester.tap(find.byKey(const ValueKey('more-comingDates')));
    await tester.pumpAndSettle();
    expect(s.paths.where((p) => p == '/me/home?limit=20'), hasLength(2));
    expect(find.text('Family gathering'), findsOneWidget);
  });
  testWidgets('R14 opening the other family uses its header without selecting it', (tester) async {
    final s = Server();
    await showHome(tester, s);
    expect(s.api.familyPlaces.chosenFamilyId, f.a);
    await tester.tap(find.text('Nira’s gathering'));
    await tester.pumpAndSettle();
    final index = s.paths.indexOf('/calendar/events/event-b');
    expect(index, greaterThanOrEqualTo(0));
    expect(s.headers[index], f.b);
    expect(s.api.familyPlaces.chosenFamilyId, f.a);
    expect(find.text('Fictional hall'), findsOneWidget);
  });
  testWidgets('R14 switching during aggregate loading preserves account rows', (tester) async {
    final s = Server();
    await s.api.familyPlaces.capability(true);
    await s.api.familyPlaces.acceptDirectory(f.directory());
    s.hold = Completer<http.Response>();
    await pumpSmall(tester, Scaffold(body: dashboard(s.api)), language: 'en', dark: false);
    await tester.pump();
    await s.api.familyPlaces.choose(f.b);
    s.hold!.complete(answer(home()));
    await tester.pumpAndSettle();
    expect(find.text('Family gathering'), findsOneWidget);
    expect(find.text('Nira’s gathering'), findsOneWidget);
    expect(s.api.familyPlaces.chosenFamilyId, f.b);
    expect(s.paths, isNot(contains('/calendar/events')));
  });
  testWidgets('R14 offline copy stays visible with the normal offline line and refresh', (tester) async {
    final s = Server();
    await showHome(tester, s);
    await tester.pumpWidget(const SizedBox.shrink());
    HomePreloader.of(s.api).clear();
    s.offline = true;
    await showHome(tester, s);
    expect(find.text('Family gathering'), findsOneWidget);
    expect(find.byType(StaleNotice), findsOneWidget);
    s.offline = false;
    final refresh = tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
    await tester.pumpAndSettle();
    await refresh;
    expect(find.byType(StaleNotice), findsNothing);
  });
  for (final ne in [false, true]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('R14 Home ${ne ? 'Nepali dark' : 'English light'} text $scale', (tester) async {
        final s = Server(ne: ne);
        await showHome(tester, s, dark: ne, scale: scale);
        expect(find.text(ne ? 'कार्की परिवार' : 'Karki family'), findsWidgets);
        expect(find.text(ne ? 'अधिकारी परिवार' : 'Adhikari family'), findsWidgets);
        expect(find.text(ne ? 'आउने कार्यक्रम' : 'Coming up'), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (scale == 1 && pictureDir.isNotEmpty) {
          tester.view.devicePixelRatio = 2;
          tester.view.physicalSize = const Size(780, 1688);
          await tester.pumpAndSettle();
          final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            await Directory(pictureDir).create(recursive: true);
            await File('$pictureDir/home-${ne ? 'ne' : 'en'}.png').writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      });
    }
  }
}
