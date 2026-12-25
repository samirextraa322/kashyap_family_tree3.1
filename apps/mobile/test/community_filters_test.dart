import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'support/gallery_api.dart' show GallerySessionStore;

/// Made-up posts only.
Map<String, dynamic> _post(String id, String category) => {
      'id': id,
      'title': 'Words $id',
      'content': 'Words $id',
      'category': category,
      'moderationStatus': 'PUBLISHED',
      'author': {'nameEnglish': 'Maya Sample', 'nameNepali': 'माया नमूना'},
      'createdAt': '2026-12-20T08:00:00Z',
      'likesCount': 0,
      'commentsCount': 0,
      'canDelete': false,
      'canModerate': false,
    };

class _Server {
  _Server(this.posts);

  List<Map<String, dynamic>> posts;
  List<String> roles = const ['REGISTERED_USER'];
  final asked = <String>[];
  final sent = <Map<String, dynamic>>[];

  /// Held answers and refusals, by the category asked for.
  final held = <String, Completer<void>>{};
  final failing = <String>{};
  int page = 50;

  GenealogyApiService api() {
    final api = GenealogyApiService(
        sessionStore: GallerySessionStore(), client: MockClient(_handle));
    api.setAuthToken(
        'header.${base64Url.encode(utf8.encode('{"sub":"u"}'))}.signature');
    addTearDown(api.dispose);
    return api;
  }

  http.Response _json(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status,
          headers: {'content-type': 'application/json; charset=utf-8'});

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path;
    if (path == '/profile/me') return _json({'roles': roles});
    if (path == '/community/audience') {
      return _json({'canChooseRelatives': true});
    }
    if (path.endsWith('/capabilities')) return _json({});
    if (path != '/community/posts') return _json({});
    if (request.method == 'POST') {
      sent.add(jsonDecode(request.body) as Map<String, dynamic>);
      return _json({'id': 'new', 'moderationStatus': 'PENDING'}, 201);
    }
    final query = request.url.queryParameters;
    final category = query['category'] ?? '';
    asked.add(request.url.query);
    await held[category]?.future;
    if (failing.contains(category)) return _json({}, 500);
    final of = category.split(',');
    final found = [
      for (final post in posts)
        if (category.isEmpty || of.contains(post['category'])) post
    ];
    if (query['queue'] == 'true') return _json(found);
    final from = int.parse(query['cursor'] ?? '0');
    final to = (from + page).clamp(0, found.length);
    return _json({
      'items': found.sublist(from, to),
      'nextCursor': to < found.length ? '$to' : null,
    });
  }
}

Widget _app(_Server server) =>
    MaterialApp(home: CommunityScreen(apiService: server.api()));

Future<void> _pump(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(widget);
  await tester.pumpAndSettle();
}

Finder _chip(String name) => find.byKey(ValueKey('community-filter-$name'));

Future<void> _choose(WidgetTester tester, String name,
    {bool settle = true}) async {
  await tester.ensureVisible(_chip(name));
  await tester.pumpAndSettle();
  await tester.tap(_chip(name));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('community-write')));
  await tester.pumpAndSettle();
}

void main() {
  List<Map<String, dynamic>> mixed() => [
        _post('talk', 'DISCUSSION'),
        _post('memory', 'MEMORY'),
        _post('lost', 'MISSING_PERSON'),
        _post('room', 'PROPERTY_ROOM'),
        _post('news', 'ANNOUNCEMENT'),
      ];

  testWidgets('no share box: the chips come first and ask the server',
      (tester) async {
    final server = _Server(mixed());
    await _pump(tester, _app(server));
    expect(find.text('Share with your family'), findsNothing);
    for (final name in [
      'all',
      'announcements',
      'events',
      'memories',
      'traditions',
      'achievements',
      'help'
    ]) {
      expect(_chip(name), findsOneWidget);
    }
    expect(server.asked.last, isNot(contains('category')));
    await _choose(tester, 'help');
    expect(Uri.splitQueryString(server.asked.last)['category'],
        'ASSISTANCE,MISSING_PERSON,PROPERTY_ROOM');
    expect(find.text('Words lost'), findsOneWidget);
    expect(find.text('Words room'), findsOneWidget);
    expect(find.text('Words talk'), findsNothing);
  });

  testWidgets('a post says its type; ordinary talk says none', (tester) async {
    await _pump(tester, _app(_Server(mixed().take(2).toList())));
    expect(find.byKey(const ValueKey('post-type-memory')), findsOneWidget);
    expect(find.byKey(const ValueKey('post-type-talk')), findsNothing);
  });

  testWidgets('an empty filter says so and offers to write one',
      (tester) async {
    await _pump(tester, _app(_Server([])));
    await _choose(tester, 'memories');
    expect(find.text('No memories yet'), findsOneWidget);
    await tester.tap(find.text('Write a memory'));
    await tester.pumpAndSettle();
    expect(find.byType(CommunityPostEditor), findsOneWidget);
    expect(find.byKey(const ValueKey('new-post-type')), findsOneWidget);
    expect(find.byKey(const ValueKey('new-post-audience')), findsOneWidget);
  });

  testWidgets('a slow answer for an earlier filter never replaces a newer one',
      (tester) async {
    final server = _Server(mixed());
    await _pump(tester, _app(server));
    final slow = server.held['MEMORY'] = Completer<void>();
    await _choose(tester, 'memories', settle: false);
    await _choose(tester, 'announcements', settle: false);
    await tester.pumpAndSettle();
    slow.complete();
    await tester.pumpAndSettle();
    expect(find.text('Words news'), findsOneWidget);
    expect(find.text('Words memory'), findsNothing);
  });

  testWidgets('a filter that fails keeps the chips and can be tried again',
      (tester) async {
    final server = _Server(mixed())..failing.add('MEMORY');
    await _pump(tester, _app(server));
    await _choose(tester, 'memories');
    expect(_chip('all'), findsOneWidget);
    expect(find.text('No memories yet'), findsNothing);
    server.failing.clear();
    await tester.tap(find.byKey(const ValueKey('community-list-retry')));
    await tester.pumpAndSettle();
    expect(find.text('Words memory'), findsOneWidget);
  });

  testWidgets('older posts of a filter are asked for by cursor, and pull '
      'reads the same filter again', (tester) async {
    final server = _Server([
      for (var i = 0; i < 3; i++) _post('m$i', 'MEMORY'),
    ])..page = 2;
    await _pump(tester, _app(server));
    await _choose(tester, 'memories');
    expect(find.text('Words m2'), findsNothing);
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('community-more')), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('community-more')));
    await tester.pumpAndSettle();
    expect(server.asked.last, contains('category=MEMORY&cursor=2'));
    await tester.scrollUntilVisible(find.text('Words m2'), 200,
        scrollable: find.byType(Scrollable).first);
    server.asked.clear();
    await tester.fling(find.byType(ListView), const Offset(0, 3000), 3000);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(server.asked, isNotEmpty);
    expect(server.asked.every((q) => q.contains('category=MEMORY')), isTrue);
  });

  testWidgets('a post the filter would hide opens all posts and says so',
      (tester) async {
    final server = _Server(mixed());
    await _pump(tester, _app(server));
    await _choose(tester, 'announcements');
    await _openSheet(tester);
    await tester.tap(find.byKey(const ValueKey('community-write-memory')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('new-post-content')), 'A made-up memory');
    await tester.ensureVisible(find.byKey(const ValueKey('new-post-send')));
    await tester.tap(find.byKey(const ValueKey('new-post-send')));
    await tester.pumpAndSettle();
    expect(server.sent.single['category'], 'MEMORY');
    expect(find.byKey(const ValueKey('community-showed-all')), findsOneWidget);
    expect(server.asked.last, isNot(contains('category')));
  });

  testWidgets('the sheet puts the filter\'s row first; announcing needs the '
      'right', (tester) async {
    final server = _Server(mixed());
    await _pump(tester, _app(server));
    await _openSheet(tester);
    for (final name in ['post', 'photo', 'memory', 'event']) {
      expect(find.byKey(ValueKey('community-write-$name')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('community-write-announcement')),
        findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await _choose(tester, 'memories');
    await _openSheet(tester);
    double top(String name) =>
        tester.getTopLeft(find.byKey(ValueKey('community-write-$name'))).dy;
    expect(top('memory'), lessThan(top('post')));
  });

  testWidgets('an administrator may announce', (tester) async {
    final server = _Server(mixed())..roles = const ['CENTRAL_ADMIN'];
    await _pump(tester, _app(server));
    await _openSheet(tester);
    await tester
        .tap(find.byKey(const ValueKey('community-write-announcement')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-post-type')), findsOneWidget);
    expect(find.text('Announcement'), findsOneWidget);
  });

  testWidgets('no write button on the review list or over the keyboard',
      (tester) async {
    final server = _Server(mixed())..roles = const ['COMMUNITY_MODERATOR'];
    await _pump(tester, _app(server));
    expect(find.byKey(const ValueKey('community-write')), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.reset);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('community-write')), findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Moderation'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('community-write')), findsNothing);
    expect(_chip('all'), findsNothing);
  });

  testWidgets('the word leaves going down and comes back going up',
      (tester) async {
    await _pump(
        tester,
        _app(_Server([
          for (var i = 0; i < 12; i++) _post('p$i', 'DISCUSSION'),
        ])));
    final button = find.byKey(const ValueKey('community-write'));
    final wide = tester.getSize(button).width;
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    final narrow = tester.getSize(button);
    expect(narrow.width, lessThan(wide));
    expect(narrow.width, greaterThanOrEqualTo(48));
    expect(narrow.height, greaterThanOrEqualTo(48));
    await tester.drag(find.byType(ListView), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(tester.getSize(button).width, wide);
  });

  for (final (size, scale) in [
    (const Size(320, 640), 1.0),
    (const Size(320, 640), 1.3),
    (const Size(390, 844), 1.0),
    (const Size(390, 844), 1.3),
  ]) {
    testWidgets(
        'the button never rests on a heart, comment or menu '
        '(${size.width}, ${scale}x)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final server = _Server([
        for (var i = 0; i < 4; i++) _post('p$i', 'MEMORY'),
      ]);
      await _pump(tester, _app(server));
      final button = find.byKey(const ValueKey('community-write'));
      Rect of(Finder f) => tester.getRect(f);
      void clear(String where) {
        final list = of(find.byType(ListView));
        for (final id in ['p0', 'p1', 'p2', 'p3']) {
          for (final key in ['post-like-$id', 'post-comments-$id']) {
            final found = find.byKey(ValueKey(key));
            if (found.evaluate().isEmpty || !of(found).overlaps(list)) continue;
            expect(of(button).overlaps(of(found)), isFalse,
                reason: '$where: $key');
          }
        }
        expect(of(button).bottom, lessThanOrEqualTo(list.bottom));
      }

      clear('top');
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      // The end moves as the last posts are laid out.
      for (var i = 0; i < 4; i++) {
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pumpAndSettle();
      }
      clear('end');
      expect(of(find.byKey(const ValueKey('post-like-p3'))).bottom,
          lessThanOrEqualTo(of(button).top),
          reason: 'the last post scrolls clear');
      expect(tester.takeException(), isNull);
    });
  }
}
