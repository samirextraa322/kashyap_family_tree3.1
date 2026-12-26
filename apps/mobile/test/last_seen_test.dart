import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/family_events_screen.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

String jwt(String user) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': user})))}.s';

const _base = 'http://localhost:4000';

/// A small server which can be asleep, out of reach or refusing.
class Backend {
  bool offline = false;
  Completer<void>? hold;
  final refuse = <String, int>{};
  String name = 'Sita Testperson';
  String? personId = 'p-me';
  String eventTitle = 'Fictional gathering';
  final requests = <String>[];

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    requests.add('${request.method} $path');
    if (hold != null) await hold!.future;
    if (offline) throw http.ClientException('No network');
    final status = refuse[path];
    if (status != null) return jsonResponse({'message': 'no'}, status);
    final soon =
        DateTime.now().toUtc().add(const Duration(days: 3)).toIso8601String();
    final event = {
      'id': 'e-1',
      'title': eventTitle,
      'startsAt': soon,
      'audienceScope': 'COMMUNITY',
      'lifecycleState': 'ACTIVE',
      'contactPhone': '+9779800000000',
    };
    if (path == '/profile/me') {
      return jsonResponse({
        'id': 'u-1',
        'personId': personId,
        'email': 'private@example.test',
        'phoneNumber': '+9779800000000',
        'person': {'primaryNameEnglish': name, 'primaryNameNepali': name},
        'onboarding': {'required': true, 'completed': true},
      });
    }
    if (path == '/genealogy/people/p-me') {
      return jsonResponse({
        'id': 'p-me',
        'primaryNameNepali': name,
        'primaryNameEnglish': name,
        'email': 'private@example.test',
        'children': [
          {
            'id': 'r-1',
            'personId': 'p-kid',
            'person': {
              'id': 'p-kid',
              'primaryNameNepali': 'Kid Testperson',
              'primaryNameEnglish': 'Kid Testperson'
            }
          }
        ],
      });
    }
    if (path == '/genealogy/people/p-me/tree') {
      return jsonResponse(
          {'id': 'p-me', 'nameNepali': name, 'nameEnglish': name});
    }
    if (path == '/calendar/events') return jsonResponse([event]);
    if (path == '/calendar/events/e-1') return jsonResponse(event);
    if (path == '/calendar/period') {
      return jsonResponse(request.url.queryParameters['view'] == 'DAY'
          ? {
              'items': [event]
            }
          : {'days': []});
    }
    if (path == '/life/birthdays/upcoming') {
      return jsonResponse({'enabled': false});
    }
    if (path == '/notifications/broadcasts') return jsonResponse([]);
    return jsonResponse(<String, dynamic>{});
  }
}

GenealogyApiService service(Backend backend, LastSeenStore store,
        {String user = 'u-1', MemorySessionStore? session}) =>
    GenealogyApiService(
        baseUrl: _base,
        sessionStore: session ?? MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        lastSeenStore: store,
        client: MockClient(backend.handle))
      ..setAuthToken(jwt(user));

Widget app(Widget home) => MaterialApp(
    theme: AppTheme.light,
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: home);

Widget home(GenealogyApiService api) => Scaffold(
    body: SingleChildScrollView(
        child: HomeDashboard(
            api: api,
            directory: const [],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {})));

final _stale = find.byKey(const ValueKey('stale-notice'));

/// Opens [screen] once online, then leaves it so only the copy remains.
Future<void> seeOnce(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(app(screen));
  await tester.pumpAndSettle();
  await tester.pumpWidget(app(const SizedBox()));
}

void main() {
  late Backend backend;
  late MemoryLastSeenStore store;
  setUp(() {
    backend = Backend();
    store = MemoryLastSeenStore();
  });

  group('the copy', () {
    test('never holds contact details or sign-in data', () async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      await api.getMyProfile();
      await api.getPerson('p-me');
      await api.getCalendarEvents();
      expect(store.value, contains('Sita Testperson'));
      for (final secret in [
        'private@example.test',
        '9779800000000',
        'email',
        'phone',
        'Token'
      ]) {
        expect(store.value, isNot(contains(secret)));
      }
    });

    test('is wiped on sign out and shows nothing to the next account',
        () async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      await api.getMyProfile();
      final other = service(backend, store, user: 'u-2');
      addTearDown(other.dispose);
      expect(await other.lastSeen.get('/profile/me'), isNull);
      expect(store.value, isNull);
      await api.lastSeen.put('/profile/me', {'id': 'u-1'});
      await api.logout();
      expect(store.value, isNull);
    });

    test('is wiped by a new sign-in and by a refused session', () async {
      var refuse = false;
      final api = GenealogyApiService(
          baseUrl: _base,
          sessionStore: MemorySessionStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          lastSeenStore: store,
          client: MockClient((request) async {
            if (request.url.path == '/auth/native/verify') {
              return jsonResponse(
                  {'accessToken': jwt('u-1'), 'refreshToken': 'r'});
            }
            if (refuse) return jsonResponse({}, 401);
            return jsonResponse({'id': 'u-1', 'personId': 'p-me'});
          }));
      addTearDown(api.dispose);
      await api.verifyOtp('s', '000000');
      await api.getMyProfile();
      expect(store.value, isNotNull);
      await api.verifyOtp('s', '000000');
      expect(store.value, isNull);
      await api.getMyProfile();
      refuse = true;
      await expectLater(api.getMyProfile(), throwsA(anything));
      expect(store.value, isNull);
    });

    test('drops a refused person and event at once, wherever listed', () async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      await api.getPerson('p-me');
      await api.getCalendarEvents();
      await api.getCalendarEvent('e-1');
      await api.lastSeen.put('/genealogy/people/p-kid', {'id': 'p-kid'});
      backend.refuse['/genealogy/people/p-kid'] = 404;
      backend.refuse['/calendar/events/e-1'] = 403;
      await expectLater(api.getPerson('p-kid'), throwsException);
      await expectLater(api.getCalendarEvent('e-1'), throwsException);
      expect(store.value, isNot(contains('p-kid')));
      expect(store.value, isNot(contains('Fictional gathering')));
      expect(await api.lastSeen.get('/genealogy/people/p-me'), isNotNull);
    });

    test('forgets the family when the account is taken off its place in it',
        () async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      await api.requestJson('/profile/me');
      await api.requestJson('/genealogy/people/p-me');
      await api.requestJson('/calendar/events');
      expect(store.value, contains('Kid Testperson'));
      expect(store.value, contains('Fictional gathering'));

      backend.personId = null;
      await api.requestJson('/profile/me');

      expect(store.value, isNot(contains('Kid Testperson')));
      expect(store.value, isNot(contains('Fictional gathering')));
      expect((await api.lastSeen.get('/profile/me'))?.value['personId'], isNull);
    });

    test('a damaged or old-format copy is removed, not a crash', () async {
      for (final bad in [
        'not json',
        '{"version":0}',
        '{"version":1,"server":"$_base","owner":"u-1","entries":{"a":5}}'
      ]) {
        store.value = bad;
        final api = service(backend, store);
        expect(await api.lastSeen.get('a'), isNull);
        expect(store.value, isNull);
        api.dispose();
      }
    });

    test('keeps at most 2 MB and nothing older than 14 days', () async {
      var now = DateTime.utc(2027, 1, 1);
      final cache = LastSeenCache(
          store: store, server: _base, owner: () => 'u-1', now: () => now);
      for (var i = 0; i < 5; i++) {
        await cache.put('k$i', 'x' * (600 * 1024));
        now = now.add(const Duration(minutes: 1));
      }
      expect(utf8.encode(store.value!).length,
          lessThanOrEqualTo(LastSeenCache.maxBytes));
      expect(await cache.get('k0'), isNull);
      expect(await cache.get('k4'), isNotNull);
      await cache.put('huge', 'x' * (3 * 1024 * 1024));
      expect(await cache.get('huge'), isNull);
      now = now.add(const Duration(days: 15));
      expect(await cache.get('k4'), isNull);
    });
  });

  group('opening', () {
    test('with a copy the app does not wait for the sleeping server', () async {
      final session = MemorySessionStore()
        ..value = jsonEncode(
            {'accessToken': jwt('u-1'), 'refreshToken': 'refresh-1'});
      final first = service(backend, store);
      await first.getMyProfile();
      first.dispose();
      backend.hold = Completer<void>();
      backend.offline = true;
      final api = GenealogyApiService(
          baseUrl: _base,
          sessionStore: session,
          chatOutboxStore: MemoryChatOutboxStore(),
          lastSeenStore: store,
          client: MockClient(backend.handle));
      addTearDown(api.dispose);
      expect(
          await api.restoreSession().timeout(const Duration(seconds: 2)), true);
      expect(api.authToken, isNotNull);
      backend.hold!.complete();
      await pumpEventQueue();
      expect(session.value, contains('refresh-1'));
      expect(store.value, isNotNull);
    });

    testWidgets('Home draws the copy with no spinner, then swaps',
        (tester) async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      await seeOnce(tester, home(api));
      backend.hold = Completer<void>();
      backend.name = 'Gita Testperson';
      await tester.pumpWidget(app(home(api)));
      await tester.pump();
      await tester.pump();
      expect(find.text('Namaste, Sita'), findsOneWidget);
      expect(find.text('Kid'), findsOneWidget);
      expect(find.text('Fictional gathering'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      backend.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Namaste, Gita'), findsOneWidget);
      expect(_stale, findsNothing);
    });

    testWidgets('the very first picture of Home has the name and family',
        (tester) async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      await seeOnce(tester, home(api));
      backend.hold = Completer<void>();
      // One frame only: nothing the page waits for has answered yet.
      await tester.pumpWidget(app(home(api)));
      expect(find.text('Namaste, Sita'), findsOneWidget);
      expect(find.text('Kid'), findsOneWidget);
      backend.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Namaste, Sita'), findsOneWidget);
    });

    test('a first picture never comes from another account or a wiped copy',
        () async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      await api.getMyProfile();
      expect(await api.lastSeen.get('/profile/me'), isNotNull);
      expect(api.lastSeen.peek('/profile/me'), isNotNull);
      api.setAuthToken(jwt('u-2'));
      expect(api.lastSeen.peek('/profile/me'), isNull);
      api.setAuthToken(jwt('u-1'));
      unawaited(api.lastSeen.clear());
      expect(api.lastSeen.peek('/profile/me'), isNull);
    });

    testWidgets('Home keeps the copy with one line and retries on resume',
        (tester) async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      await seeOnce(tester, home(api));
      backend.offline = true;
      await tester.pumpWidget(app(home(api)));
      await tester.pumpAndSettle();
      expect(find.text('Namaste, Sita'), findsOneWidget);
      expect(find.text('Fictional gathering'), findsOneWidget);
      expect(_stale, findsOneWidget);
      expect(find.textContaining('Showing what was saved at'), findsOneWidget);
      expect(find.textContaining('couldn’t refresh'), findsNothing);
      backend.offline = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(_stale, findsNothing);
    });

    testWidgets('Events list and month show the copy when offline',
        (tester) async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      await seeOnce(tester, FamilyEventsScreen(api: api));
      await seeOnce(tester, NepaliCalendarScreen(api: api));
      backend.offline = true;
      await tester.pumpWidget(app(FamilyEventsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(find.text('Fictional gathering'), findsOneWidget);
      expect(_stale, findsOneWidget);
      await tester.pumpWidget(app(NepaliCalendarScreen(api: api)));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('Fictional gathering'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('an opened event is kept, and a reply offline says so',
        (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = service(backend, store);
      addTearDown(api.dispose);
      await seeOnce(
          tester, CalendarEventDetailScreen(api: api, eventId: 'e-1'));
      backend.offline = true;
      await tester.pumpWidget(
          app(CalendarEventDetailScreen(api: api, eventId: 'e-1')));
      await tester.pumpAndSettle();
      expect(find.text('Fictional gathering'), findsWidgets);
      expect(_stale, findsOneWidget);
      await tester.tap(find.text('Going'));
      await tester.pumpAndSettle();
      // WEAK-SIGNAL keeps an offline event reply and shows "Will be sent".
      expect(find.byKey(const ValueKey('event-rsvp-will-be-sent')),
          findsOneWidget);
      expect(find.text('Will be sent'), findsOneWidget);
      expect(backend.requests, contains('POST /calendar/events/e-1/rsvp'));
      // Refused later: the copy goes and nothing of the event stays on screen.
      backend.offline = false;
      backend.refuse['/calendar/events/e-1'] = 404;
      tester.widget<Semantics>(find.byKey(const ValueKey('refresh-action'))).properties.onTap!();
      await tester.pumpAndSettle();
      expect(find.text('Fictional gathering'), findsNothing);
      expect(store.value, isNot(contains('Fictional gathering')));
      await tester.pumpWidget(const SizedBox());
      api.dispose();
    });

    testWidgets('tree and person open from the copy; a refusal removes them',
        (tester) async {
      final api = service(backend, store);
      addTearDown(api.dispose);
      final tree = ReadOnlyTreeScreen(rootPersonId: 'p-me', apiService: api);
      final person = PersonDetailScreen(personId: 'p-me', apiService: api);
      await seeOnce(tester, tree);
      await seeOnce(tester, person);
      backend.offline = true;
      await tester.pumpWidget(app(tree));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sita'), findsWidgets);
      expect(_stale, findsOneWidget);
      await tester.pumpWidget(app(const SizedBox()));
      await tester.pumpWidget(app(person));
      await tester.pumpAndSettle();
      expect(find.text('Sita Testperson'), findsWidgets);
      expect(_stale, findsOneWidget);
      backend.offline = false;
      backend.refuse['/genealogy/people/p-me'] = 403;
      await tester.pumpWidget(app(const SizedBox()));
      await tester.pumpWidget(app(person));
      await tester.pumpAndSettle();
      expect(find.text('Sita Testperson'), findsNothing);
      expect(find.text('Person details unavailable.'), findsOneWidget);
      expect(store.value, isNot(contains('p-me/tree')));
    });
  });

  testWidgets('a finished member sees the app before the server answers',
      (tester) async {
    final api = service(backend, store);
    addTearDown(api.dispose);
    Widget gate() => PersonalProfileGate(
        api: api,
        onSignOut: () async {},
        content: (_, __) => const Scaffold(body: Text('The app')));
    await seeOnce(tester, gate());
    backend.hold = Completer<void>();
    backend.offline = true;
    await tester.pumpWidget(app(gate()));
    await tester.pump();
    await tester.pump();
    expect(find.text('The app'), findsOneWidget);
    backend.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('The app'), findsOneWidget);
    // Another account on the same phone starts with nothing.
    backend.hold = null;
    final other = service(backend, store, user: 'u-2');
    addTearDown(other.dispose);
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pumpWidget(app(home(other)));
    await tester.pumpAndSettle();
    expect(find.text('Namaste, Sita'), findsNothing);
    expect(find.text('Kid'), findsNothing);
    expect(_stale, findsNothing);
  });

  testWidgets('the sign-up draft survives leaving and goes when saved',
      (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = service(backend, store);
    addTearDown(api.dispose);
    Widget page() => PersonalProfileOnboarding(
        api: api,
        profile: const {},
        onCompleted: (_) {},
        onSignOut: () async {});
    await tester.pumpWidget(app(page()));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('onboarding-name')), 'Hari Testperson');
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('onboarding-birth')), '1990-01-02');
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pumpWidget(app(page()));
    await tester.pumpAndSettle();
    // It opens on the step that was left.
    expect(find.byKey(const Key('onboarding-name')), findsNothing);
    expect(find.text('1990-01-02'), findsOneWidget);
    backend.offline = true;
    await tester.tap(find.byKey(const Key('onboarding-save')));
    await tester.pumpAndSettle();
    expect(find.text('You are offline. Try again when you have internet.'),
        findsOneWidget);
    expect(store.value, contains('Hari Testperson'));
    backend.offline = false;
    // The saved answer is what ends the draft.
    final saved = GenealogyApiService(
        baseUrl: _base,
        chatOutboxStore: MemoryChatOutboxStore(),
        sessionStore: MemorySessionStore(),
        lastSeenStore: store,
        client: MockClient((_) async => jsonResponse({
              'onboarding': {'completed': true, 'familyStatus': 'UNLINKED'}
            })))
      ..setAuthToken(jwt('u-1'));
    addTearDown(saved.dispose);
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pumpWidget(app(PersonalProfileOnboarding(
        api: saved,
        profile: const {},
        onCompleted: (_) {},
        onSignOut: () async {})));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding-save')));
    await tester.pumpAndSettle();
    expect(store.value, isNot(contains('Hari Testperson')));
  });

  testWidgets('Upcoming / Calendar stacks whole words at 320 px and 2x',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = service(backend, store);
    addTearDown(api.dispose);
    await tester.pumpWidget(app(Builder(
        builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: FamilyEventsScreen(api: api)))));
    await tester.pumpAndSettle();
    final upcoming = tester.getRect(find.text('Upcoming'));
    final calendar = tester.getRect(find.text('Calendar'));
    expect(calendar.top, greaterThan(upcoming.bottom - 1));
    // One line each: no taller than a single line of this size.
    expect(upcoming.height, lessThan(60));
    expect(calendar.height, lessThan(60));
    expect(tester.takeException(), isNull);
  });
}
