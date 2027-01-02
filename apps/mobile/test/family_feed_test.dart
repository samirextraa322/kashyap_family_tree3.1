import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/community/community_refresh.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/home/elder_question_source.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/notification_settings_screen.dart';
import 'package:kashyap_mobile/screens/push_destination.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/community_media_cache.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';
import 'package:kashyap_mobile/services/photo_disk_cache.dart';
import 'package:kashyap_mobile/services/post_audience.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

final _start = DateTime.utc(2026, 12, 24, 6);
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

String _jwt(String user) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': user})))}.s';

Map<String, dynamic> post(
  String id, {
  int minutesAgo = 60,
  String? content,
  bool mine = false,
  String? audience,
  bool? reviewed,
  bool photo = false,
  int likes = 0,
}) =>
    {
      'id': id,
      'title': content ?? 'Fictional news $id',
      'content': content ?? 'Fictional news $id',
      'category': 'DISCUSSION',
      'authorName': mine ? 'Maya Sample' : 'Hari Sample',
      'authorUserId': mine ? 'u-maya' : 'u-hari',
      'createdAt':
          _start.subtract(Duration(minutes: minutesAgo)).toIso8601String(),
      'version': 1,
      'moderationStatus': 'PUBLISHED',
      'isLiked': false,
      'likesCount': likes,
      'commentsCount': 0,
      if (mine) 'canEdit': true,
      if (audience != null) 'audience': audience,
      if (reviewed != null) 'changesAreReviewed': reviewed,
      if (photo) 'media': {'assetId': 'asset-$id', 'mimeType': 'image/png'},
    };

class _Api extends GenealogyApiService {
  _Api({super.client, super.lastSeenStore, super.photoDiskStore})
      : super(
            sessionStore: MemorySessionStore(),
            chatOutboxStore: MemoryChatOutboxStore());

  @override
  Future<ChatConnection> openChatConnection() async =>
      throw StateError('No live chat in tests');
}

class _NoQuestion implements ElderQuestionSource {
  @override
  Future<ElderQuestion?> fetchWeeklyQuestion() async => null;
}

/// A small made-up server.
class Server {
  List<Map<String, dynamic>> posts = [];
  Object? audience = {'canChooseRelatives': true};
  int audienceStatus = 200;
  bool offline = false;
  int postStatus = 201;
  Map<String, dynamic> postAnswer = {};
  final refusedPosts = <String>{};
  List<Map<String, dynamic>> joined = [];
  List<Map<String, dynamic>> incoming = [];
  List<Map<String, dynamic>> inbox = [];
  Map<String, dynamic> preferences = {
    'inAppEnabled': true,
    'postAnswersEnabled': true,
  };
  final calls = <String>[];
  final bodies = <String, Map<String, dynamic>>{};

  int count(String call) => calls.where((c) => c == call).length;

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    final call = '${request.method} $path';
    calls.add(call);
    if (request.body.isNotEmpty) {
      final body = jsonDecode(request.body);
      if (body is Map<String, dynamic>) bodies[call] = body;
    }
    if (offline) throw http.ClientException('offline');
    if (path == '/community/audience') {
      return jsonResponse(audience ?? {}, audienceStatus);
    }
    final refused = RegExp(r'^/community/posts/([^/]+)').firstMatch(path);
    if (refused != null && refusedPosts.contains(refused.group(1))) {
      return jsonResponse({'message': 'Post not found'}, 404);
    }
    if (call == 'POST /community/posts') {
      if (postStatus != 201) return jsonResponse(postAnswer, postStatus);
      return jsonResponse(
          {'id': 'new', 'version': 1, 'moderationStatus': 'PUBLISHED'}, 201);
    }
    if (path == '/community/posts') {
      if (!request.url.queryParameters.containsKey('limit')) {
        return jsonResponse(posts);
      }
      final from = int.parse(request.url.queryParameters['cursor'] ?? '0');
      final to = from + int.parse(request.url.queryParameters['limit']!);
      return jsonResponse({
        'items': posts.sublist(
            from.clamp(0, posts.length), to.clamp(0, posts.length)),
        'nextCursor': to < posts.length ? '$to' : null,
      });
    }
    if (path.contains('/media/')) {
      return http.Response.bytes(_png, 200,
          headers: {'content-type': 'image/png'});
    }
    if (path.endsWith('/comments/browse')) {
      return jsonResponse({'items': const [], 'nextBefore': null});
    }
    if (request.method == 'GET' && refused != null) {
      return jsonResponse(posts.firstWhere((p) => p['id'] == refused.group(1)));
    }
    switch (path) {
      case '/profile/me':
        return jsonResponse({
          'id': 'u-maya',
          'personId': 'p-maya',
          'person': {
            'primaryNameEnglish': 'Maya Sample',
            'primaryNameNepali': 'माया नमूना',
          },
        });
      case '/genealogy/people/p-maya':
        return jsonResponse({
          'id': 'p-maya',
          'primaryNameEnglish': 'Maya Sample',
          'primaryNameNepali': 'माया नमूना',
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
        });
      case '/genealogy/people/p-maya/tree':
        return jsonResponse({
          'id': 'p-maya',
          'nameEnglish': 'Maya Sample',
          'nameNepali': 'माया नमूना',
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
          'spouses': const [],
          'children': const [],
          'ancestors': const [],
          'hasMoreAncestors': true,
          'hasMoreDescendants': false,
        });
      case '/life/birthdays/upcoming':
        return jsonResponse({'enabled': false, 'items': const []});
      case '/genealogy/link-requests':
        return jsonResponse({'incoming': incoming, 'outgoing': const []});
      case '/chat/newly-joined':
        return jsonResponse({'items': joined});
      case '/notifications/preferences':
        if (request.method == 'PATCH') {
          preferences = {...preferences, ...bodies[call]!};
        }
        return jsonResponse(preferences);
      case '/notifications/deliveries/11111111-1111-4111-8111-111111111111/target':
        return jsonResponse(
            {'kind': 'post', 'id': '22222222-2222-4222-8222-222222222222'});
      case '/notifications':
        return jsonResponse({'items': inbox, 'nextCursor': null});
      case '/chat/conversations':
        if (request.method == 'POST') {
          return jsonResponse({
            'id': 'conv-1',
            'type': 'DIRECT',
            'title': 'Sita Sample',
            'isParticipant': true,
          }, 201);
        }
    }
    return jsonResponse([]);
  }

  GenealogyApiService api({
    MemoryLastSeenStore? lastSeen,
    MemoryPhotoDiskStore? photos,
  }) {
    final api = _Api(
      client: MockClient(handle),
      lastSeenStore: lastSeen ?? MemoryLastSeenStore(),
      photoDiskStore: photos ?? MemoryPhotoDiskStore(),
    )..setAuthToken(_jwt('u-maya'));
    addTearDown(api.dispose);
    return api;
  }
}

Widget app(Widget home, {Locale locale = const Locale('en')}) => MaterialApp(
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

Widget homePage(GenealogyApiService api,
        {DateTime Function()? now, TreeGapDismissalStore? gaps}) =>
    Scaffold(
      body: HomeDashboard(
        api: api,
        directory: const [],
        useSliverList: true,
        now: now ?? () => _start,
        elderQuestionSource: _NoQuestion(),
        treeGapStore: gaps ?? MemoryTreeGapDismissalStore(),
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
      ),
    );

Future<void> scrollTo(WidgetTester tester, Finder what) async {
  await tester.scrollUntilVisible(what, 100,
      scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
}

void leave(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void comeBack(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

Future<void> openWrite(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Write'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('community-write-post')));
  await tester.pumpAndSettle();
}

Future<void> write(WidgetTester tester, String words) async {
  await openWrite(tester);
  await tester.enterText(
      find.byKey(const ValueKey('new-post-content')), words);
}

Future<void> openMenu(WidgetTester tester, String id) async {
  await tester.ensureVisible(find.byKey(ValueKey('post-menu-$id')));
  await tester.tap(find.byKey(ValueKey('post-menu-$id')));
  await tester.pumpAndSettle();
}

const relativesLine = 'Your relatives will see this.';
const everyoneLine = 'Your family will see this.';

void main() {
  group('Who sees a new post', () {
    testWidgets('my relatives are chosen, shown and sent', (tester) async {
      final server = Server();
      await tester.pumpWidget(app(CommunityScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      expect(find.text(relativesLine), findsNothing,
          reason: 'it is said where the post is written');
      await write(tester, 'Fictional words');
      expect(find.text(relativesLine), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('new-post-send')));
      await tester.pumpAndSettle();
      expect(server.bodies['POST /community/posts']!['audience'], 'RELATIVES');
    });

    testWidgets('everyone is one choice away, for this post only',
        (tester) async {
      final server = Server();
      await tester.pumpWidget(app(CommunityScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      await write(tester, 'Fictional words');
      await tester.tap(find.text(relativesLine));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Everyone in my family'));
      await tester.pumpAndSettle();
      expect(find.text(everyoneLine), findsOneWidget);
      expect(find.text('Fictional words'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('new-post-send')));
      await tester.pumpAndSettle();
      expect(server.bodies['POST /community/posts']!['audience'], 'EVERYONE');
      await openWrite(tester);
      expect(find.text(relativesLine), findsOneWidget,
          reason: 'the next post starts with relatives again');
    });

    for (final (reason, words) in [
      ('NOT_IN_TREE', 'You are not in the family tree yet'),
      ('PAGE_HIDDEN', 'Your page is set to "Only me"'),
    ]) {
      testWidgets('$reason: relatives cannot be chosen and one sentence says why',
          (tester) async {
        final server = Server()
          ..audience = {'canChooseRelatives': false, 'reason': reason};
        await tester.pumpWidget(app(CommunityScreen(apiService: server.api())));
        await tester.pumpAndSettle();
        await openWrite(tester);
        await tester.tap(find.text(everyoneLine));
        await tester.pumpAndSettle();
        expect(find.textContaining(words), findsOneWidget);
        await tester.tap(find.text('My relatives'));
        await tester.pumpAndSettle();
        expect(find.text('Who can see this?'), findsOneWidget,
            reason: 'the choice stays closed');
      });
    }

    testWidgets('a server that does not know audiences: everyone, as shown',
        (tester) async {
      final server = Server()..audienceStatus = 404;
      await tester.pumpWidget(app(CommunityScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      await write(tester, 'Fictional words');
      expect(find.text(everyoneLine), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('new-post-send')));
      await tester.pumpAndSettle();
      expect(server.bodies['POST /community/posts']!.containsKey('audience'),
          isFalse);
    });

    testWidgets('a post for relatives waits until the server knows audiences',
        (tester) async {
      final server = Server()..audienceStatus = 503;
      await tester.pumpWidget(app(CommunityScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      await write(tester, 'Fictional words');
      await tester.tap(find.byKey(const ValueKey('new-post-send')));
      await tester.pumpAndSettle();
      expect(server.count('POST /community/posts'), 0);
      expect(find.text('Fictional words'), findsOneWidget);

      // It turns out to be an old server: still not sent to everybody.
      server.audienceStatus = 404;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(server.count('POST /community/posts'), 0);
      expect(find.textContaining('relatives only is not possible'),
          findsOneWidget);
    });

    testWidgets('refused by the server: the words stay and can go to everyone',
        (tester) async {
      final server = Server()
        ..postStatus = 409
        ..postAnswer = {'code': 'NOT_IN_TREE', 'message': 'technical'};
      await tester.pumpWidget(app(CommunityScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      await write(tester, 'Fictional words');
      await tester.tap(find.byKey(const ValueKey('new-post-send')));
      await tester.pumpAndSettle();
      expect(find.textContaining('You are not in the family tree yet'),
          findsOneWidget);
      server.postStatus = 201;
      await tester.tap(find.text('Who can see it'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Everyone in my family'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(server.bodies['POST /community/posts']!['audience'], 'EVERYONE');
    });

    testWidgets('only the author sees the mark, and can change it later',
        (tester) async {
      final server = Server()
        ..posts = [
          post('mine', mine: true, audience: 'EVERYONE', reviewed: false),
          // A moderator is told the audience of others' posts too.
          post('other', audience: 'RELATIVES', minutesAgo: 90),
        ];
      await tester.pumpWidget(app(CommunityScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      expect(find.textContaining('· Whole family'), findsOneWidget);
      expect(find.textContaining('· Relatives'), findsNothing);
      await openMenu(tester, 'mine');
      await tester.tap(find.text('Who can see it'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('My relatives'));
      await tester.pumpAndSettle();
      expect(server.bodies['PUT /community/posts/mine/audience'],
          {'audience': 'RELATIVES'});
      expect(find.text('Now only your relatives can see it.'), findsOneWidget);
      await openMenu(tester, 'other');
      expect(find.text('Who can see it'), findsNothing);
    });

    testWidgets('Nepali words, one language at a time', (tester) async {
      final server = Server();
      await tester.pumpWidget(app(CommunityScreen(apiService: server.api()),
          locale: const Locale('ne')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('लेख्नुहोस्'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('community-write-post')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('तपाईंका आफन्तले यो देख्नेछन्।'));
      await tester.pumpAndSettle();
      expect(find.text('मेरा आफन्त'), findsOneWidget);
      expect(find.text('My relatives'), findsNothing);
    });
  });

  group('Copies on the phone', () {
    test('a refused photo takes the small and the big copy with it', () async {
      final server = Server();
      final photos = MemoryPhotoDiskStore();
      final api = server.api(photos: photos);
      final cache = CommunityPostMediaCache.of(api);
      await cache.load('p1', 'a1', variant: 'thumbnail');
      await cache.load('p1', 'a1', variant: 'display');
      await cache.load('p2', 'a2', variant: 'thumbnail');
      expect(await api.photoDiskCache.get('community:p1:a1:thumbnail'),
          isNotNull);

      server.refusedPosts.add('p1');
      await cache.load('p1', 'a-other', variant: 'thumbnail');
      expect(cache.peek('p1', 'a1', variant: 'thumbnail'), isNull);
      expect(cache.peek('p1', 'a1', variant: 'display'), isNull);
      expect(await api.photoDiskCache.get('community:p1:a1:thumbnail'), isNull);
      expect(await api.photoDiskCache.get('community:p2:a2:thumbnail'),
          isNotNull);
    });

    test('a refused post leaves the saved list and its photo', () async {
      final server = Server()..posts = [post('p1'), post('p2')];
      final api = server.api();
      const list = '/community/posts?limit=10';
      await api.requestJson(list);
      await CommunityPostMediaCache.of(api)
          .load('p1', 'asset-p1', variant: 'thumbnail');
      server.refusedPosts.add('p1');
      final gone = <String>[];
      api.gonePosts.listen(gone.add);
      await expectLater(
          api.requestJson('/community/posts/p1/comments/browse'), throwsA(anything));
      final saved = (await api.lastSeen.get(list))!.value as Map;
      expect([for (final p in saved['items'] as List) p['id']], ['p2']);
      expect(await api.photoDiskCache.get('community:p1:asset-p1:thumbnail'),
          isNull);
      expect(gone, ['p1']);
    });

    testWidgets('a post narrowed meanwhile leaves Home and the phone on refresh',
        (tester) async {
      var now = _start;
      final server = Server()
        ..posts = [post('stays'), post('narrowed', minutesAgo: 70, photo: true),
          post('oldest', minutesAgo: 80)];
      final api = server.api();
      await tester.pumpWidget(app(homePage(api, now: () => now)));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.text('Fictional news narrowed'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(await api.photoDiskCache.get('community:narrowed:asset-narrowed:thumbnail'),
          isNotNull);

      leave(tester);
      server.posts = [server.posts.first, server.posts.last];
      now = now.add(const Duration(minutes: 6));
      comeBack(tester);
      await tester.pumpAndSettle();
      expect(find.text('Fictional news narrowed'), findsNothing);
      expect(await api.photoDiskCache.get('community:narrowed:asset-narrowed:thumbnail'),
          isNull);
      expect(jsonEncode((await api.lastSeen.get('/community/posts?limit=2'))!.value),
          isNot(contains('narrowed')));
    });
  });

  group('Coming back to the app', () {
    test('which posts are gone, and which are only further down', () {
      final shown = [post('a', minutesAgo: 1), post('b', minutesAgo: 2),
        post('c', minutesAgo: 3), post('d', minutesAgo: 9)];
      final fresh = [post('n', minutesAgo: 0), post('a', minutesAgo: 1, likes: 4),
        post('c', minutesAgo: 3)];
      expect(postsNoLongerShown(shown, fresh, more: true), {'b'});
      expect(postsNoLongerShown(shown, fresh, more: false), {'b', 'd'});
      expect(hasNewPosts(shown, fresh), isTrue);
      final kept = refreshedInPlace(shown, fresh);
      expect([for (final p in kept) p['id']], ['a', 'c']);
      expect(kept.first['likesCount'], 4);
    });

    testWidgets('Home asks again after five minutes, not before',
        (tester) async {
      var now = _start;
      final server = Server()..posts = [post('p1')];
      await tester.pumpWidget(app(homePage(server.api(), now: () => now)));
      await tester.pumpAndSettle();
      final posts = server.count('GET /community/posts');
      final links = server.count('GET /genealogy/link-requests');

      leave(tester);
      now = now.add(const Duration(minutes: 4));
      comeBack(tester);
      await tester.pumpAndSettle();
      expect(server.count('GET /community/posts'), posts);

      leave(tester);
      now = now.add(const Duration(minutes: 5));
      comeBack(tester);
      await tester.pumpAndSettle();
      expect(server.count('GET /community/posts'), posts + 1);
      // What waits for a yes is asked again at every return, short or long.
      expect(server.count('GET /genealogy/link-requests'), links + 2);
    });

    testWidgets('a new post on Home waits when reading further down',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 700);
      addTearDown(tester.view.reset);
      var now = _start;
      final server = Server()
        ..posts = [for (var i = 1; i <= 14; i++) post('p$i', minutesAgo: i * 2)];
      await tester.pumpWidget(app(homePage(server.api(), now: () => now)));
      await tester.pumpAndSettle();
      // Home displays the newest 2 posts; scrolling to the bottom triggers anti-jump buffering.
      final reading = find.byKey(const ValueKey('home-our-roots'));
      await tester.scrollUntilVisible(reading, 150,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(reading);

      leave(tester);
      server.posts = [post('brand-new', minutesAgo: 0), ...server.posts];
      server.joined = [
        {'personId': 'p-sita', 'nameEnglish': 'Sita', 'canMessage': true}
      ];
      now = now.add(const Duration(minutes: 6));
      comeBack(tester);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(reading), before);

      await tester.tap(find.byKey(const ValueKey('home-feed-new-updates')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Fictional news brand-new'), 100,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Fictional news brand-new'), findsOneWidget);
    });

    testWidgets('the news page keeps its place and offers the new posts',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 700);
      addTearDown(tester.view.reset);
      var now = _start;
      final server = Server()
        ..posts = [for (var i = 1; i <= 14; i++) post('p$i', minutesAgo: i * 2)];
      await tester.pumpWidget(app(
          CommunityScreen(apiService: server.api(), now: () => now)));
      await tester.pumpAndSettle();
      final reading = find.text('Fictional news p8');
      await tester.scrollUntilVisible(reading, 150,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(reading);
      leave(tester);
      server.posts = [post('brand-new', minutesAgo: 0), ...server.posts];
      now = now.add(const Duration(minutes: 6));
      comeBack(tester);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(reading), before);
      await tester.tap(find.byKey(const ValueKey('community-new-posts')));
      await tester.pumpAndSettle();
      expect(find.text('Fictional news brand-new'), findsOneWidget);
      expect(find.byKey(const ValueKey('community-new-posts')), findsNothing);
    });

    testWidgets('words being typed are still there', (tester) async {
      var now = _start;
      final server = Server()..posts = [post('p1')];
      await tester.pumpWidget(app(
          CommunityScreen(apiService: server.api(), now: () => now)));
      await tester.pumpAndSettle();
      final asked = server.count('GET /community/posts');
      await write(tester, 'Half a sentence');
      leave(tester);
      server.posts = [post('p2', minutesAgo: 0), ...server.posts];
      now = now.add(const Duration(minutes: 20));
      comeBack(tester);
      await tester.pumpAndSettle();
      expect(find.text('Half a sentence'), findsOneWidget);
      expect(server.count('GET /community/posts'), asked + 1);
    });

    testWidgets('no signal on the way back: the posts stay', (tester) async {
      var now = _start;
      final server = Server()..posts = [post('p1')];
      await tester.pumpWidget(app(
          CommunityScreen(apiService: server.api(), now: () => now)));
      await tester.pumpAndSettle();
      leave(tester);
      server.offline = true;
      now = now.add(const Duration(minutes: 20));
      comeBack(tester);
      await tester.pumpAndSettle();
      expect(find.text('Fictional news p1'), findsOneWidget);
    });
  });

  group('Changing a post', () {
    for (final reviewed in [false, true]) {
      testWidgets('checked first: $reviewed', (tester) async {
        final server = Server()
          ..posts = [post('mine', mine: true, reviewed: reviewed)];
        await tester.pumpWidget(app(CommunityScreen(apiService: server.api())));
        await tester.pumpAndSettle();
        await openMenu(tester, 'mine');
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();
        final reason = find.widgetWithText(TextFormField, 'Edit reason');
        final note = find.text('This change is checked before others see it.');
        expect(reason, reviewed ? findsOneWidget : findsNothing);
        expect(note, reviewed ? findsOneWidget : findsNothing);
        await tester.enterText(
            find.byKey(const ValueKey('new-post-content')), 'New words');
        if (reviewed) await tester.enterText(reason, 'A fictional reason');
        await tester.tap(find.byKey(const ValueKey('new-post-send')));
        await tester.pumpAndSettle();
        final sent = server.bodies['PUT /community/posts/mine']!;
        expect(sent['content'], 'New words');
        expect(sent['reason'], reviewed ? 'A fictional reason' : null);
        expect(sent.containsKey('reason'), reviewed);
      });
    }

    testWidgets('a kind of post that is always checked says so', (tester) async {
      final server = Server();
      await tester.pumpWidget(app(CommunityPostEditor(
          api: server.api(), post: post('mine', mine: true, reviewed: false))));
      await tester.tap(find.byKey(const ValueKey('new-post-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discussion'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Assistance').last);
      await tester.pumpAndSettle();
      expect(find.text('This change is checked before others see it.'),
          findsOneWidget);
    });

    testWidgets('photo and place: no reason unless it is checked',
        (tester) async {
      final server = Server();
      final mine = post('mine', mine: true, reviewed: false);
      await tester
          .pumpWidget(app(CommunityImageEditor(api: server.api(), post: mine)));
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Add photo'), findsOneWidget);
      await tester.pumpWidget(app(CommunitySharingEditor(post: mine)));
      await tester.pumpAndSettle();
      expect(find.text('Sharing change reason'), findsNothing);
      await tester.scrollUntilVisible(find.text('Save sharing'), 100,
          scrollable: find.byType(Scrollable).first);
      expect(
          tester
              .widget<FilledButton>(find.ancestor(
                  of: find.text('Save sharing'),
                  matching: find.byType(FilledButton)))
              .onPressed,
          isNotNull);
    });
  });

  testWidgets('a reported post is gone for the reporter, who is told what happens',
      (tester) async {
    final server = Server()..posts = [post('p1'), post('p2', minutesAgo: 70)];
    await tester.pumpWidget(app(CommunityScreen(apiService: server.api())));
    await tester.pumpAndSettle();
    await openMenu(tester, 'p1');
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hurtful or rude'));
    await tester.pump();
    server.posts = [server.posts.last];
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(server.bodies['POST /community/posts/p1/flag'],
        {'reason': 'Hurtful or rude'});
    expect(find.text('Fictional news p1'), findsNothing);
    expect(find.textContaining('hidden for you'), findsOneWidget);
  });

  group('A relative joined', () {
    List<Map<String, dynamic>> two({bool canMessage = true}) => [
          {'personId': 'p-sita', 'nameEnglish': 'Sita', 'nameNepali': 'सीता', 'canMessage': canMessage},
          {'personId': 'p-ram', 'nameEnglish': 'Ram', 'nameNepali': 'राम', 'canMessage': canMessage},
        ];

    testWidgets('one card, which stays closed after closing', (tester) async {
      final server = Server()..joined = two();
      final gaps = MemoryTreeGapDismissalStore();
      await tester.pumpWidget(app(homePage(server.api(), gaps: gaps)));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('Sita joined'));
      expect(find.text('Ram joined'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('home-joined-close')));
      await tester.pumpAndSettle();
      expect(find.text('Sita joined'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app(homePage(server.api(), gaps: gaps)));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.byKey(const ValueKey('home-composer')));
      expect(find.text('Sita joined'), findsNothing);
    });

    testWidgets('Say namaste opens the chat with a ready line', (tester) async {
      final server = Server()..joined = two();
      await tester.pumpWidget(app(homePage(server.api())));
      await tester.pumpAndSettle();
      final greet = find.byKey(const ValueKey('home-joined-greet'));
      await scrollTo(tester, greet);
      await tester.tap(greet);
      await tester.pumpAndSettle();
      expect(server.bodies['POST /chat/conversations'],
          {'type': 'DIRECT', 'personId': 'p-sita'});
      expect(find.byType(ChatConversationScreen), findsOneWidget);
      expect(find.text('Namaste! Welcome to our family app.'), findsOneWidget);
    });

    testWidgets('no button where a chat is not allowed', (tester) async {
      final server = Server()..joined = two(canMessage: false);
      await tester.pumpWidget(app(homePage(server.api())));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('Sita joined'));
      expect(find.text('Say namaste'), findsNothing);
    });
  });

  group('The author hears back', () {
    const id = '22222222-2222-4222-8222-222222222222';

    testWidgets('the inbox line opens the post', (tester) async {
      final server = Server()
        ..posts = [post(id, mine: true, content: 'My fictional post')]
        ..inbox = [
          {
            'id': 'n1',
            'category': 'COMMUNITY',
            'action': 'COMMUNITY_POST_ANSWERED',
            'destination': '/community',
            'postId': id,
            'messageEn': '3 people answered your post',
            'messageNe': '३ जनाले तपाईंको पोस्टमा जवाफ दिनुभयो',
            'createdAt': _start.toIso8601String(),
          }
        ];
      await tester.pumpWidget(
          app(NotificationInboxScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3 people answered your post'));
      await tester.pumpAndSettle();
      expect(find.byType(CommunityCommentsScreen), findsOneWidget);
      expect(find.text('My fictional post'), findsOneWidget);
    });

    test('a tapped alert opens the post', () async {
      final server = Server()..posts = [post(id, mine: true)];
      final page = await pushDestination(server.api(), PushKind.other,
          deliveryId: '11111111-1111-4111-8111-111111111111');
      expect(page, isNotNull);
      server.refusedPosts.add(id);
      expect(
          await pushDestination(server.api(), PushKind.other,
              deliveryId: '11111111-1111-4111-8111-111111111111'),
          isNull,
          reason: 'the inbox, when the post cannot be seen any more');
    });

    testWidgets('the switch turns it off; older servers show none',
        (tester) async {
      final server = Server();
      await tester.pumpWidget(
          app(NotificationSettingsScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Answers to my posts'));
      await tester.tap(find.text('Answers to my posts'));
      await tester.pumpAndSettle();
      expect(server.bodies['PATCH /notifications/preferences'],
          {'postAnswersEnabled': false});

      server.preferences = {'inAppEnabled': true};
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
          app(NotificationSettingsScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      expect(find.text('Answers to my posts'), findsNothing);
    });
  });

  test('the choice belongs to one account', () async {
    final server = Server();
    final api = server.api();
    final choice = PostAudienceChoice.of(api);
    await choice.load();
    choice.pick(PostAudience.everyone);
    expect(choice.selected, PostAudience.everyone);
    api.setAuthToken(_jwt('u-other'));
    expect(choice.known, isFalse);
    expect(choice.selected, PostAudience.relatives);
  });
}
