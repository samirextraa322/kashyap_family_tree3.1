// FIX-106: a page opened before a change does not put its old content back,
// and a quiet refresh takes away at once what the server no longer has.
// Made-up server and names only.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/home/elder_question_source.dart';
import 'package:kashyap_mobile/screens/home/home_feed_controller.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/native_push_lifecycle.dart';
import 'package:kashyap_mobile/widgets/messages_icon_button.dart';
import 'package:kashyap_mobile/services/page_memory.dart';
import 'package:kashyap_mobile/widgets/elder_stories.dart';

import 'native_push_lifecycle_test.dart' show FakePushSource;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'phone_104_test.dart'
    show away, offsetOf, open, reply, tab, wait;
import 'support/pictures.dart' show loadFonts;

GenealogyApiService _apiOf(WidgetTester tester) =>
    tester.widget<KashyapApp>(find.byType(KashyapApp)).apiService!;

class _NoQuestion implements ElderQuestionSource {
  @override
  Future<ElderQuestion?> fetchWeeklyQuestion() async => null;
}

Map<String, dynamic> _link(String id, [String status = 'parent_pending']) => {
      'id': id,
      'parentPersonId': 'p-hari',
      'childPersonId': 'p-maya',
      'viewerSide': 'child',
      'parentRole': 'FATHER',
      'status': status,
      'parentNames': {'en': 'Hari Made-up'},
    };

Map<String, dynamic> _addition(String id, String name) => {
      'id': id,
      'type': 'ADD_CHILD',
      'targetIsYou': true,
      'requesterName': {'en': 'Sita Made-up'},
      'personName': {'en': name},
    };

void main() {
  setUpAll(loadFonts);

  test('F1 nothing noted before a change is kept after it', () {
    final memory = PageMemory();
    final old = memory.epoch;
    memory.changed();
    memory.keep('page', 'Maya', old);
    expect(memory.read<String>('page'), isNull);
    memory.keep('page', 'Maya', memory.epoch);
    expect(memory.read<String>('page'), 'Maya');
  });

  // Home is closed by going to Events; the other two by going to Home.
  for (final (page, key, other) in [
    ('home', 'home:null', 'events'),
    ('events', 'events:null', 'home'),
    ('community', 'community:null', 'home'),
  ]) {
    testWidgets('F1 $page open at a push is not remembered', (tester) async {
      await open(tester);
      if (page != 'home') {
        await tab(tester, page);
        await wait(tester);
      }
      final api = _apiOf(tester);
      // Without a change it is remembered.
      await tab(tester, other);
      await wait(tester);
      expect(api.pageMemory.read<Object>(key), isNotNull);
      await tab(tester, page);
      await wait(tester);
      api.newsArrived(push: true);
      await tab(tester, other);
      await wait(tester);
      expect(api.pageMemory.read<Object>(key), isNull);
    });
  }

  for (final page in ['events', 'community']) {
    testWidgets('F1 $page with a fresh answer after a push is remembered',
        (tester) async {
      final server = await open(tester);
      await tab(tester, page);
      await wait(tester);
      final api = _apiOf(tester);
      api.newsArrived(push: true);
      server.mark();
      if (page == 'events') {
        await away(tester, server);
      } else {
        // Pulled down to be read again.
        await tester.drag(
            find.textContaining('Morning walk'), const Offset(0, 500));
      }
      await wait(tester);
      final asked = server.log.map((e) => e.path).toList();
      await tab(tester, 'home');
      await wait(tester);
      expect(api.pageMemory.read<Object>('$page:null'), isNotNull,
          reason: asked.join('\n'));
    });
  }

  testWidgets('F1 an elder story asked for before a push is not remembered',
      (tester) async {
    final server = await open(tester, settle: false);
    server.answer = (request) => request.url.path == '/elder-answers/home'
        ? reply({
            'answer': {
              'id': 'a1',
              'questionId': 'q1',
              'questionNepali': 'पहिलो घर कस्तो थियो?',
              'elderPersonId': 'p1',
              'audience': 'FAMILY',
              'keptAt': '2027-01-01T00:00:00.000Z',
            }
          })
        : null;
    final api = _apiOf(tester);
    // The card is there and its question is on the way.
    for (var i = 0;
        i < 100 && find.byType(HomeElderStoryCard).evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(find.byType(HomeElderStoryCard), findsOneWidget);
    expect(api.pageMemory.read<Object>('elder-story:null'), isNull);
    api.newsArrived(push: true);
    await wait(tester);
    expect(server.log.map((e) => e.path), contains('/elder-answers/home'));
    expect(api.pageMemory.read<Object>('elder-story:null'), isNull);
  });

  final home = find.byKey(const ValueKey('home-dashboard'));

  testWidgets('Home keeps its place though alerts are registered at start',
      (tester) async {
    final server = await open(tester, settle: false);
    server.answer = (request) =>
        request.url.path == '/notifications/push-registration'
            ? reply({
                'registration': {'id': 'made-up'}
              })
            : null;
    // Home is already on its way when the registration goes out.
    for (var i = 0; i < 200 && home.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(home, findsOneWidget);
    final push = NativePushLifecycle(_apiOf(tester), FakePushSource());
    unawaited(push.enable());
    await wait(tester);
    expect(server.log.map((e) => '${e.method} ${e.path}'),
        contains('PUT /notifications/push-registration'));

    await tester.drag(home, const Offset(0, -300));
    await tester.pump(const Duration(seconds: 1));
    final left = offsetOf(tester, home);
    expect(left, greaterThan(100));
    await tab(tester, 'events');
    await wait(tester);
    await tab(tester, 'home');
    expect(offsetOf(tester, home), closeTo(left, 1));
    await wait(tester);
    unawaited(push.close());
    await wait(tester);
  });

  testWidgets('a read mark leaves Home remembered and the count right',
      (tester) async {
    var unread = 2;
    final server = await open(tester, settle: false);
    server.answer = (request) => switch (request.url.path) {
          '/chat/conversations' => reply([
              {'id': 'c1', 'unreadCount': unread, 'isParticipant': true}
            ]),
          '/notifications/n1/read' => reply({'id': 'n1'}),
          _ => null,
        };
    await wait(tester);
    final badge = find.descendant(
        of: find.byType(MessagesIconButton), matching: find.text('2'));
    expect(badge, findsOneWidget);
    final api = _apiOf(tester);

    // Asked before the mark and again right after it: not one shared answer.
    server.mark();
    unawaited(api.requestJson('/notifications?limit=1'));
    unawaited(api.requestJson('/notifications/n1/read', method: 'POST'));
    unawaited(api.requestJson('/notifications?limit=1'));
    await wait(tester, 100);
    expect(
        server.log.where((e) => e.path == '/notifications?limit=1').length, 2);
    await wait(tester);
    unread = 0;
    api.chatReads.value++;
    await wait(tester);
    expect(badge, findsNothing);

    await tab(tester, 'events');
    await wait(tester);
    expect(api.pageMemory.read<Object>('home:null'), isNotNull);
  });

  for (final (name, change) in <(String, void Function(GenealogyApiService))>[
    (
      'a like',
      (api) => unawaited(api.requestJson('/community/posts/p1/like',
          method: 'PUT', data: {'liked': true}))
    ),
    (
      'an answer to an event',
      (api) => unawaited(api.requestJson('/calendar/events/e1/rsvp',
          method: 'POST', data: {'response': 'ACCEPTED'}))
    ),
    ('a push', (api) => api.newsArrived(push: true)),
  ]) {
    testWidgets('$name still ends what Home remembers', (tester) async {
      final server = await open(tester);
      server.answer =
          (request) => request.method == 'GET' ? null : reply({});
      change(_apiOf(tester));
      await wait(tester);
      await tab(tester, 'events');
      await wait(tester);
      expect(_apiOf(tester).pageMemory.read<Object>('home:null'), isNull);
    });
  }

  test('only the named requests, by method and whole path, leave pages', () async {
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        client: MockClient((_) async => jsonResponse({})))
      ..setAuthToken(
          'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.s');
    addTearDown(api.dispose);
    Future<bool> kept(String method, String path) async {
      api.pageMemory.keep('page', 'Maya', api.pageMemory.epoch);
      await api.requestJson(path, method: method);
      return api.pageMemory.read<String>('page') != null;
    }

    for (final (method, path) in [
      ('PUT', '/notifications/push-registration'),
      ('DELETE', '/notifications/push-registration'),
      ('POST', '/notifications/n1/read'),
      ('POST', '/notifications/n1/unread'),
      ('POST', '/notifications/read-all'),
      ('POST', '/calendar/events/preview'),
      ('POST', '/genealogy/relations'),
    ]) {
      expect(await kept(method, path), isTrue, reason: '$method $path');
    }
    for (final (method, path) in [
      ('POST', '/notifications/push-registration'),
      ('POST', '/notifications/follows'),
      ('POST', '/notifications/n1/read/more'),
      ('PUT', '/notifications/n1/read'),
      ('POST', '/calendar/events/e1/preview'),
      ('POST', '/chat/conversations/c1/join'),
    ]) {
      expect(await kept(method, path), isFalse, reason: '$method $path');
    }
  });

  testWidgets('F2 scrolled down: gone and changed cards at once, new ones wait',
      (tester) async {
    var links = [_link('r-1'), _link('r-2')];
    var additions = [_addition('c-1', 'Tara'), _addition('c-2', 'Nima')];
    var joined = [
      {'personId': 'p-1', 'name': 'Dawa', 'canMessage': true},
    ];
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        client: MockClient((http.Request request) async =>
            switch (request.url.path) {
              '/genealogy/link-requests' =>
                jsonResponse({'incoming': links, 'outgoing': <Object>[]}),
              '/change-requests/to-confirm' => jsonResponse(additions),
              '/chat/newly-joined' => jsonResponse({'items': joined}),
              _ => jsonResponse({'message': 'Not found'}, 404),
            }))
      ..setAuthToken(
          'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.s');
    addTearDown(api.dispose);
    var below = false;
    final feed = HomeFeedController(
        api: api,
        elderQuestionSource: _NoQuestion(),
        treeGapStore: MemoryTreeGapDismissalStore(),
        isScrolledDown: () => below);
    addTearDown(feed.dispose);
    List<String> asking() => [
          for (final item in feed.needsReply(
              upcomingDates: const [], closeFamily: const [], nepali: false))
            '${item.id} ${item.subtitle}',
        ];
    Future<void> refresh() async {
      await tester.runAsync(() async {
        await feed.loadLinkRequests(quiet: true);
        await feed.loadNewlyJoined(quiet: true);
      });
    }

    await refresh();
    expect(feed.incomingLinks.map((l) => l.id), ['r-1', 'r-2']);
    expect(asking().where((line) => line.startsWith('c-')), hasLength(2));
    expect(feed.newlyJoined?.personId, 'p-1');

    // Withdrawn while the person reads further down, and nothing new.
    below = true;
    links = [_link('r-2')];
    additions = [_addition('c-2', 'Nima Renamed')];
    joined = [];
    await refresh();
    expect(feed.incomingLinks.map((l) => l.id), ['r-2']);
    expect(asking(), isNot(anyElement(startsWith('r-1'))));
    expect(asking(), isNot(anyElement(startsWith('c-1'))));
    expect(asking(), anyElement(contains('Nima Renamed')));
    expect(feed.newlyJoined, isNull);
    expect(feed.hasPendingUpdates, isFalse);

    // Withdrawn and new in one answer: the one leaves, the other waits.
    links = [_link('r-3')];
    additions = [_addition('c-3', 'Pema')];
    await refresh();
    expect(feed.incomingLinks, isEmpty);
    expect(asking(), isEmpty);
    expect(feed.hasPendingUpdates, isTrue);
    feed.applyPendingUpdates();
    expect(feed.incomingLinks.map((l) => l.id), ['r-3']);
    expect(asking(), anyElement(startsWith('c-3')));

    // A waiting card that is withdrawn again takes the button with it.
    links = [_link('r-3'), _link('r-4')];
    await refresh();
    expect(feed.hasPendingUpdates, isTrue);
    links = [_link('r-3')];
    await refresh();
    expect(feed.hasPendingUpdates, isFalse);
  });
}
