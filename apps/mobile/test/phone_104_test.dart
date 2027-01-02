// PHONE-104: the app feels quick on a cheap phone with a slow connection.
// The server is made up (support/slow_server.dart): 300 ms an answer, six at a
// time, on the test's own clock. Only made-up names.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/messages_icon_button.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart' show loadFonts;
import 'support/slow_server.dart';

const _home = ValueKey('home-dashboard');
const _linkRequests = '/genealogy/link-requests?relations=all';

Future<void> wait(WidgetTester tester, [int ms = 4000]) async {
  for (var t = 0; t < ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The app, signed in, opened on Home with a phone-sized screen.
Future<SlowServer> open(WidgetTester tester,
    {GalleryFixture? fixture, bool settle = true}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final server = SlowServer(fixture: fixture);
  final api = server.api(tester);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 100));
    api.dispose();
  });
  await tester.pumpWidget(KashyapApp(
      apiService: api,
      initialToken: galleryToken(GalleryFixture.meUserId),
      initialThemeMode: ThemeMode.light,
      initialLocale: const Locale('en'),
      loadSavedLanguage: () async => 'en'));
  if (settle) await wait(tester);
  return server;
}

Future<void> tab(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(ValueKey('tab-$name')));
  await tester.pump();
}

Iterable<String> paths(SlowServer server) => server.log.map((e) => e.path);

Finder scrollableOf(Finder page) =>
    find.descendant(of: page, matching: find.byType(Scrollable)).first;

double offsetOf(WidgetTester tester, Finder page) =>
    tester.state<ScrollableState>(scrollableOf(page)).position.pixels;

Future<void> away(WidgetTester tester, SlowServer server) async {
  final binding = tester.binding;
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  await tester.pump(const Duration(minutes: 2));
  server.mark();
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

http.Response reply(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json; charset=utf-8'});

/// Somebody waits for this member's yes to add a child.
const _addition = {
  'id': 'cr-1',
  'type': 'ADD_CHILD',
  'targetIsYou': true,
  'requesterName': {'en': 'Sita Adhikari'},
  'personName': {'en': 'Tara'},
};

class _Pushes implements PushInboxEventSource {
  final tapped = StreamController<void>.broadcast(sync: true);
  final arrived = StreamController<void>.broadcast(sync: true);
  @override
  Future<bool> initialOpen() async => false;
  @override
  Stream<void> get opened => tapped.stream;
  @override
  Stream<void> get foreground => arrived.stream;
}

/// Home is left, and comes back with [answer] for what it asks then.
Future<void> leaveAndReturn(WidgetTester tester, SlowServer server,
    http.Response? Function(http.Request) answer) async {
  await tab(tester, 'events');
  await wait(tester, 1500);
  server.answer = answer;
  await tab(tester, 'home');
  await wait(tester);
}

final _notice = find.byKey(const ValueKey('stale-notice'));

void main() {
  setUpAll(loadFonts);

  testWidgets('a lost "to confirm" leaves its card, said to be from earlier',
      (tester) async {
    http.Response? good(http.Request request) =>
        request.url.path == '/change-requests/to-confirm'
            ? reply([_addition])
            : null;
    final server = await open(tester, settle: false);
    server.answer = good;
    await wait(tester);
    expect(find.textContaining('Wants to add Tara'), findsOneWidget);
    expect(_notice, findsNothing);

    await leaveAndReturn(
        tester,
        server,
        (request) => request.url.path == '/change-requests/to-confirm'
            ? reply({}, 500)
            : null);
    expect(find.textContaining('Wants to add Tara'), findsOneWidget);
    expect(_notice, findsOneWidget);

    // Left and opened again while still lost: still said.
    await leaveAndReturn(tester, server, server.answer!);
    expect(_notice, findsOneWidget);

    await leaveAndReturn(tester, server, good);
    expect(find.textContaining('Wants to add Tara'), findsOneWidget);
    expect(_notice, findsNothing);
  });

  testWidgets('a lost review count is not none, and is said to be old',
      (tester) async {
    http.Response? family(http.Request request) =>
        switch (request.url.path) {
          '/families/mine' => reply({
              'canStartFamily': false,
              'families': [
                {
                  'familyId': 'fam-1',
                  'nameEnglish': 'Adhikari Family',
                  'role': 'ADMIN',
                  'isActive': true,
                  'memberCount': 4,
                  'peopleCount': 4,
                }
              ]
            }),
          '/me/open-reports' => reply({'items': [], 'total': 2}),
          '/claims/to-decide' || '/change-requests/to-decide' => reply([]),
          _ => null,
        };
    final server = await open(tester, settle: false);
    server.answer = family;
    await wait(tester);
    expect(find.byType(HomeToReviewCard), findsOneWidget);
    expect(_notice, findsNothing);

    await leaveAndReturn(
        tester,
        server,
        (request) => request.url.path == '/me/open-reports'
            ? reply({}, 500)
            : family(request));
    expect(
        tester
            .widget<HomeToReviewCard>(find.byType(HomeToReviewCard))
            .reported,
        2);
    expect(_notice, findsOneWidget);
    expect(find.byKey(const ValueKey('review-count-unavailable')), findsNothing);

    await leaveAndReturn(tester, server, family);
    expect(find.byType(HomeToReviewCard), findsOneWidget);
    expect(_notice, findsNothing);
  });

  testWidgets('remembered Events and News say so when they cannot refresh',
      (tester) async {
    final server = await open(tester);
    for (final page in ['events', 'community']) {
      server.answer = null;
      await tab(tester, page);
      await wait(tester);
      await tab(tester, 'home');
      await wait(tester);
      server.answer = (_) => reply({}, 500);
      await tab(tester, page);
      await wait(tester);
      expect(_notice, findsOneWidget, reason: page);
    }
  });

  testWidgets('a push or a chat message ends the sharing of older questions',
      (tester) async {
    final server = await open(tester);
    final api = tester.widget<HomeDashboard>(find.byKey(_home)).api;
    final pushes = _Pushes();
    final router = NativePushInboxRouter(api, pushes);
    await router.start();
    addTearDown(router.close);
    await tester.tap(find.byType(MessagesIconButton));
    await wait(tester, 2000);
    await tester.tap(find.text('Family gathering').first);
    await wait(tester, 2000);

    final signals = <String, void Function()>{
      'a push while open': () => pushes.arrived.add(null),
      'a tapped push': () => pushes.tapped.add(null),
      'a chat frame': () => server.chat!
          .send({'type': 'subscribe', 'conversationId': 'made-up'}),
    };
    for (final signal in signals.entries) {
      server.mark();
      final before = api.requestJson('/calendar/events');
      signal.value();
      await tester.pump();
      final after = api.requestJson('/calendar/events');
      await wait(tester, 800);
      await Future.wait([before, after]);
      expect(paths(server).where((p) => p == '/calendar/events'), hasLength(2),
          reason: signal.key);
    }
  });

  for (final refused in [true, false]) {
    testWidgets(
        refused
            ? 'a refused profile leaves nothing of the remembered person'
            : 'moved to another person: nothing of the old one stays',
        (tester) async {
      final server = await open(tester, settle: false);
      server.answer = (request) =>
          request.url.path == '/change-requests/to-confirm'
              ? reply([_addition])
              : null;
      await wait(tester);
      expect(find.textContaining('Nisha'), findsWidgets);
      expect(find.textContaining('Wants to add Tara'), findsOneWidget);

      final moved = {
        ...server.fixture.myProfile,
        'personId': 'p-new',
        'person': {'id': 'p-new', 'primaryNameEnglish': 'Maya'},
      };
      // Everything else is lost, so nothing new can cover the old.
      await leaveAndReturn(
          tester,
          server,
          (request) => request.url.path == '/profile/me'
              ? (refused ? reply({}, 403) : reply(moved))
              : reply({}, 500));
      for (final old in ['Nisha', 'Wants to add Tara', 'Hari', 'Krishna']) {
        expect(find.textContaining(old), findsNothing, reason: old);
      }
    });
  }

  testWidgets('cold start: each question once, none for what Home does not show',
      (tester) async {
    final server = await open(tester);
    expect(server.repeated, isEmpty, reason: server.report());
    expect(paths(server), isNot(contains('/genealogy/search?page=1&limit=20')));
    expect(paths(server), isNot(contains('/genealogy/relations')));
    expect(server.log.length, 19, reason: server.report());
    expect(server.lastDone, 1500, reason: server.report());
  });

  testWidgets('cold start: the first screen is asked for before what is below',
      (tester) async {
    final server = await open(tester);
    int sent(String path) =>
        server.log.firstWhere((e) => e.path == path).sent!;
    for (final path in [
      '/calendar/events',
      _linkRequests,
      '/change-requests/to-confirm',
      '/genealogy/people/p-maya',
    ]) {
      expect(sent(path), 600, reason: '$path\n${server.report()}');
    }
    expect(sent('/cultural/content/published'), 900, reason: server.report());
  });

  testWidgets('the search opens with its names, asked for only then',
      (tester) async {
    final server = await open(tester);
    server.mark();
    await tester.tap(find.byKey(const ValueKey('home-search-button')));
    await wait(tester, 2000);
    expect(paths(server), contains('/genealogy/search?page=1&limit=20'));
    expect(find.byKey(const ValueKey('people-result-p-hari')), findsOneWidget);
  });

  testWidgets('typing on a slow line sends the first and the newest words only',
      (tester) async {
    final server = await open(tester);
    await tester.tap(find.byKey(const ValueKey('home-search-button')));
    await wait(tester, 2000);
    server.mark();
    for (final typed in ['H', 'Ha', 'Har', 'Hari']) {
      await tester.enterText(
          find.byKey(const Key('family-search-query')), typed);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await wait(tester, 2000);
    expect(paths(server).where((p) => p.startsWith('/genealogy/search?')), [
      contains('query=H&'),
      contains('query=Hari&'),
    ], reason: server.report());
  });

  testWidgets(
      'back on Home: the same page in the same place at once, then asked anew',
      (tester) async {
    final server = await open(tester);
    await tester.drag(scrollableOf(find.byKey(_home)), const Offset(0, -500));
    await tester.pump(const Duration(seconds: 1));
    final left = offsetOf(tester, find.byKey(_home));
    expect(left, greaterThan(100));
    await tab(tester, 'events');
    await wait(tester, 1500);
    server.mark();
    await tab(tester, 'home');
    // The first frame: the same place, nothing waiting.
    expect(offsetOf(tester, find.byKey(_home)), closeTo(left, 1));
    expect(server.log.where((e) => e.done != null), isEmpty);
    await wait(tester);
    expect(offsetOf(tester, find.byKey(_home)), closeTo(left, 1));
    // What matters is asked again, and nothing waits for the profile.
    for (final path in [
      _linkRequests,
      '/change-requests/to-confirm',
      '/calendar/events',
      '/genealogy/people/p-maya',
    ]) {
      expect(paths(server), contains(path), reason: server.report());
    }
    expect(server.log.map((e) => e.asked).reduce((a, b) => a > b ? a : b),
        lessThan(300),
        reason: server.report());
    expect(server.repeated, isEmpty, reason: server.report());
  });

  testWidgets('back on Community: the posts and the place at once',
      (tester) async {
    final server = await open(tester);
    await tab(tester, 'community');
    await wait(tester);
    final page = find.byType(Scaffold).last;
    await tester.drag(find.textContaining('Morning walk'), const Offset(0, -300));
    await tester.pump(const Duration(seconds: 1));
    final left = offsetOf(tester, page);
    expect(left, greaterThan(100));
    await tab(tester, 'home');
    await wait(tester);
    server.mark();
    await tab(tester, 'community');
    expect(find.textContaining('Old Bhaktapur photos'), findsOneWidget);
    expect(offsetOf(tester, find.byType(Scaffold).last), closeTo(left, 1));
    await wait(tester, 1000);
    expect(paths(server).where((p) => p.startsWith('/community/posts?')),
        hasLength(1),
        reason: server.report());
  });

  testWidgets('back on Events: the dates in the first frame', (tester) async {
    final server = await open(tester);
    await tab(tester, 'events');
    await wait(tester);
    await tab(tester, 'home');
    await wait(tester);
    server.mark();
    await tab(tester, 'events');
    expect(find.text('Family lunch'), findsOneWidget);
    await wait(tester, 1000);
    expect(paths(server), contains('/calendar/events'));
  });

  testWidgets('coming back to the app asks again what waits for a yes',
      (tester) async {
    final server = await open(tester);
    await away(tester, server);
    await wait(tester);
    expect(paths(server), contains(_linkRequests), reason: server.report());
    expect(paths(server), contains('/change-requests/to-confirm'),
        reason: server.report());
    expect(server.repeated, isEmpty, reason: server.report());
  });

  testWidgets('the same question at the same moment is sent once',
      (tester) async {
    final server = SlowServer();
    final api = server.api(tester);
    addTearDown(api.dispose);
    api.setAuthToken(galleryToken(GalleryFixture.meUserId));
    Future<dynamic> ask() => api.requestJson('/calendar/events');
    final both = [ask(), ask()];
    await wait(tester, 500);
    await Future.wait(both);
    expect(server.log, hasLength(1));

    // After a change the old question may not answer the new one.
    server.mark();
    final before = ask();
    final change = api.requestJson('/calendar/events/e1/rsvp',
        method: 'POST', data: {'response': 'YES'});
    final after = ask();
    change.ignore();
    await wait(tester, 500);
    await Future.wait([before, after]);
    expect(paths(server).where((p) => p == '/calendar/events'), hasLength(2),
        reason: server.report());

    // Another account never shares the first one's question.
    server.mark();
    final mine = ask()..ignore();
    api.setAuthToken(galleryToken('another-made-up-account'));
    final theirs = ask();
    await wait(tester, 500);
    await theirs;
    await expectLater(mine, throwsStateError);
    expect(server.log, hasLength(2));
  });

  testWidgets('what pages remember goes with the account and with a refusal',
      (tester) async {
    final server = SlowServer();
    final api = server.api(tester);
    addTearDown(api.dispose);
    api.setAuthToken(galleryToken(GalleryFixture.meUserId));
    void keep() => api.pageMemory.keep('page', 'Maya', api.pageMemory.epoch);

    keep();
    api.setAuthToken(galleryToken('another-made-up-account'));
    expect(api.pageMemory.read<String>('page'), isNull);

    // A page opened before cannot put its words back afterwards.
    final old = api.pageMemory.epoch;
    await api.clearLocalFamilyData();
    api.pageMemory.keep('page', 'Maya', old);
    expect(api.pageMemory.read<String>('page'), isNull);

    keep();
    server.answer = (_) => http.Response(jsonEncode({}), 403);
    final refused = api.requestJson('/community/posts?limit=2')..ignore();
    await wait(tester, 500);
    await expectLater(refused, throwsA(anything));
    expect(api.pageMemory.read<String>('page'), isNull);
  });

  testWidgets('a new unread number does not redraw the page', (tester) async {
    final server = await open(tester);
    final home = tester.widget(find.byKey(_home));
    server.answer = (request) => request.url.path == '/chat/conversations'
        ? http.Response(
            jsonEncode([
              {'id': 'c1', 'unreadCount': 7}
            ]),
            200)
        : null;
    (tester.widget<HomeDashboard>(find.byKey(_home)).api).chatReads.value++;
    await wait(tester, 1000);
    expect(
        tester
            .widget<MessagesIconButton>(find.byType(MessagesIconButton))
            .unreadCount,
        7);
    expect(identical(tester.widget(find.byKey(_home)), home), isTrue);
  });

  testWidgets('typing a message does not redraw the messages', (tester) async {
    await open(tester);
    await tester.tap(find.byType(MessagesIconButton));
    await wait(tester, 2000);
    await tester.tap(find.text('Family gathering').first);
    await wait(tester, 2000);
    final message = find.byKey(const ValueKey('chat-message-m3'));
    final any = message.evaluate().isNotEmpty
        ? message
        : find.byWidgetPredicate((w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('chat-message-'));
    final before = tester.widget(any.last);
    await tester.enterText(find.byType(TextField).last, 'Namaste');
    await tester.pump();
    expect(identical(tester.widget(any.last), before), isTrue);
    expect(find.byTooltip('Send message'), findsOneWidget);
  });

  testWidgets('the open chat list is not redrawn when nothing is new',
      (tester) async {
    final server = await open(tester);
    // The made-up family dates its messages from the moment it is asked.
    final fixed = await GalleryApi.answer(server.fixture,
        http.Request('GET', Uri.parse('https://made.up/chat/conversations')));
    server.answer = (request) =>
        request.url.path == '/chat/conversations' ? fixed : null;
    await tester.tap(find.byType(MessagesIconButton));
    await wait(tester, 2000);
    final row = find.text('Family gathering').first;
    final before = tester.widget(row);
    server.mark();
    await wait(tester, 9000);
    expect(paths(server), contains('/chat/conversations'));
    expect(identical(tester.widget(row), before), isTrue);
  });

  testWidgets('a photo in a small circle is decoded small', (tester) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final photo = MemoryImage(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhWpVXQAAAABJRU5ErkJggg=='));
    await tester.pumpWidget(MaterialApp(
        home: Center(
            child: HeritageAvatar(name: 'Maya', size: 40, photo: photo))));
    final drawn = tester.widget<Image>(find.byType(Image)).image;
    expect(drawn, isA<ResizeImage>());
    expect((drawn as ResizeImage).width, 80);
  });
}
