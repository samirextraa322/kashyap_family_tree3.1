import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/home/elder_question_source.dart';
import 'package:kashyap_mobile/screens/home/home_feed_controller.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/home_preloader.dart';
import 'package:kashyap_mobile/services/json_decode.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_logo.dart';
import 'package:kashyap_mobile/widgets/look/opening.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore;
import 'support/pictures.dart' show loadFonts;

final _now = DateTime.utc(2026, 12, 28, 6);

String _jwt(String sub) {
  String enc(Map<String, Object> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${enc({'alg': 'none', 'typ': 'JWT'})}.${enc({'sub': sub})}.sig';
}

class _PretendServer {
  _PretendServer({
    this.linked = true,
    this.severalFamilies = false,
    this.familyStatus = 'LINKED',
    this.mfaRequired = false,
    this.mfaVerified = true,
    this.name = 'Maya Adhikari',
    this.delay = Duration.zero,
    this.refuseAllWith,
  });

  bool linked;
  final bool severalFamilies;
  final familyHeaders = <String?>[];
  String familyStatus;
  bool mfaRequired;
  bool mfaVerified;
  String? personId = 'p-maya';
  String name;
  Duration delay;
  int? refuseAllWith;
  final MemoryLastSeenStore lastSeenStore = MemoryLastSeenStore();

  final List<String> paths = [];
  final Map<String, int> counts = {};
  final List<DateTime> startedAt = [];
  final Map<String, Completer<http.Response>> holds = {};

  GenealogyApiService api({String? token}) {
    final svc = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      lastSeenStore: lastSeenStore,
      client: MockClient(_handle),
    );
    if (token != null) svc.setAuthToken(token);
    return svc;
  }

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path +
        (request.url.query.isEmpty ? '' : '?${request.url.query}');
    paths.add(path);
    familyHeaders.add(request.headers['x-family-id']);
    counts[path] = (counts[path] ?? 0) + 1;
    startedAt.add(DateTime.now());

    final held = holds[path];
    if (held != null) return held.future;
    if (delay > Duration.zero) await Future<void>.delayed(delay);

    http.Response ok(Object body) => http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
    http.Response err(int status, String code) => http.Response(
          jsonEncode({'errorCode': code, 'message': code}),
          status,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );

    if (refuseAllWith != null) {
      return err(refuseAllWith!, 'REFUSED');
    }

    if (request.url.path == '/auth/mfa/status') {
      return ok({
        'required': mfaRequired,
        'verified': mfaVerified,
        'enrolled': false,
        'eligible': false,
      });
    }
    if (request.url.path == '/capabilities') {
      return ok({
        'familyCodeJoin': true,
        if (severalFamilies) 'severalFamilies': true,
        'relativeInvites': false,
        'shraddhaReminders': false,
      });
    }
    if (request.url.path == '/profile/me') {
      return ok({
        'id': 'u-1',
        'personId': linked ? personId : null,
        'avatarAssetId': null,
        'onboarding': {
          'required': true,
          'completed': true,
          'familyStatus': linked ? familyStatus : 'UNLINKED',
        },
        'personalProfile': {'fullName': name},
        if (linked && personId != null)
          'person': {
            'id': personId,
            'primaryNameEnglish': name,
            'primaryNameNepali': name,
          },
      });
    }
    if (request.url.path == '/genealogy/people/$personId') {
      return ok({
        'id': personId,
        'primaryNameEnglish': name,
        'primaryNameNepali': name,
        'livingStatus': 'LIVING',
        'parents': <Object>[],
        'spouses': <Object>[],
        'children': <Object>[],
        'siblings': <Object>[],
      });
    }
    if (request.url.path == '/genealogy/people/$personId/tree') {
      return ok({
        'id': personId,
        'primaryNameEnglish': name,
        'primaryNameNepali': name,
        'livingStatus': 'LIVING',
        'spouses': <Object>[],
        'ancestors': <Object>[],
        'children': <Object>[],
      });
    }
    if (request.url.path == '/life/birthdays/upcoming') {
      return ok({'enabled': true, 'items': <Object>[]});
    }
    if (request.url.path == '/calendar/events') {
      return ok([
        {
          'id': 'ev-1',
          'title': 'Family dinner',
          'startsAt': _now.add(const Duration(days: 2)).toIso8601String(),
          'isAllDay': false,
          'audienceScope': 'FAMILY',
          'lifecycleState': 'PUBLISHED',
          'myRsvp': 'INVITED',
          'version': 1,
        }
      ]);
    }
    if (request.url.path == '/genealogy/link-requests') {
      return ok({'incoming': <Object>[], 'outgoing': <Object>[]});
    }
    if (request.url.path == '/change-requests/to-confirm') {
      return ok(<Object>[]);
    }
    if (request.url.path == '/relative-invitations') {
      return ok({'relatives': <Object>[], 'replies': <Object>[]});
    }
    if (request.url.path == '/chat/newly-joined') {
      return ok(<Object>[]);
    }
    if (request.url.path == '/families/mine') {
      return ok({
        'canStartFamily': false,
        'families': [
          {
            'familyId': 'fam-1',
            'nameEnglish': 'Adhikari Family',
            'role': 'MEMBER',
            'isActive': true,
            'memberCount': 4,
            'peopleCount': 4,
          }
        ],
      });
    }
    if (request.url.path == '/community/posts') {
      return ok({
        'items': [
          {
            'id': 'post-1',
            'content': 'Hello from $name',
            'createdAt': _now.toIso8601String(),
            'authorName': name,
            'likesCount': 0,
            'commentsCount': 0,
            'isLiked': false,
          }
        ],
        'nextCursor': null,
      });
    }
    if (request.url.path == '/community/audience') {
      return ok({'audience': 'FAMILY'});
    }
    if (request.url.path == '/cultural/content/published') {
      return ok([
        {
          'id': 'cult-1',
          'title_nepali': 'हाम्रो कथा',
          'title_english': 'Our story',
          'content_nepali': 'पाठ',
          'content_english': 'A short cultural note.',
          'provenance': 'Archive',
          'published_at': _now.toIso8601String(),
          'version': 1,
        }
      ]);
    }
    if (request.url.path == '/cultural/content/questions/this-week') {
      return ok({'question': null});
    }
    if (request.url.path == '/elder-answers/home') {
      return ok({'answer': null});
    }
    if (request.url.path == '/family-code-join/me') {
      return ok({'items': <Object>[]});
    }
    if (request.url.path == '/claims/mine') {
      return ok({'items': <Object>[]});
    }
    if (request.url.path == '/chat/conversations') {
      return ok(<Object>[]);
    }
    if (request.url.path == '/notifications') {
      return ok({'items': <Object>[], 'unreadCount': 0});
    }
    if (request.url.path == '/genealogy/search') {
      return ok({'items': <Object>[]});
    }
    return ok({});
  }
}

class _NullElderSource implements ElderQuestionSource {
  @override
  Future<ElderQuestion?> fetchWeeklyQuestion() async => null;
}

Widget _wrapHome(Widget child) => MaterialApp(
      theme: AppTheme.light,
      locale: const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: child,
    );

Future<void> _pumpFrames(WidgetTester tester, int ms) async {
  for (var elapsed = 0; elapsed < ms; elapsed += 16) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  setUpAll(loadFonts);

  testWidgets('early requests are made once with no duplicates across gates and Home',
      (tester) async {
    final server = _PretendServer();
    final api = server.api();
    addTearDown(api.dispose);

    await tester.pumpWidget(KashyapApp(
      apiService: api,
      initialToken: _jwt('acct-1'),
      initialThemeMode: ThemeMode.light,
      loadSavedLanguage: () async => 'en',
      openingPicture: false,
    ));
    await tester.pumpAndSettle();

    expect(server.counts['/auth/mfa/status'], 1);
    expect(server.counts['/profile/me'], 1);
    expect(server.counts['/genealogy/people/p-maya'], 1);
    expect(server.counts['/life/birthdays/upcoming?days=30'], 1);
    expect(server.counts['/calendar/events'], 1);
    expect(server.counts['/genealogy/link-requests?relations=all'], 1);
    expect(server.counts['/change-requests/to-confirm'], 1);
    expect(server.counts['/chat/newly-joined'], 1);
    expect(server.counts['/families/mine'], 1);
    expect(server.counts['/community/posts?limit=2'], 1);
    expect(server.counts['/cultural/content/published'], 1);
    expect(
      server.counts[
          '/genealogy/people/p-maya/tree?ancestorGenerations=2&descendantGenerations=2'],
      1,
    );
    expect(server.counts['/elder-answers/home'], 1);
  });

  test(
      'T15 capability on with one family keeps version 57 startup request count',
      () async {
    final before = _PretendServer(),
        enabled = _PretendServer(severalFamilies: true);
    final oldApi = before.api(token: _jwt('acct-1')),
        newApi = enabled.api(token: _jwt('acct-1'));
    addTearDown(oldApi.dispose);
    addTearDown(newApi.dispose);
    await HomePreloader.of(oldApi).start();
    await HomePreloader.of(newApi).start();
    await Future<void>.delayed(Duration.zero);
    expect(enabled.counts, before.counts);
    expect(enabled.paths.length, 16);
    expect(enabled.familyHeaders.every((header) => header == null), isTrue);
  });

  test('order and parallelism: Round 1 parallel, Round 2 starts without waiting for person',
      () async {
    final server = _PretendServer();
    final personGate = Completer<http.Response>();
    server.holds['/genealogy/people/p-maya'] = personGate;
    final api = server.api(token: _jwt('acct-1'));
    addTearDown(api.dispose);

    final preloader = HomePreloader.of(api);
    final started = preloader.start();
    // Wait a few microtasks for Round 1 -> Round 2 fan-out.
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Round 2 requests must already have started even though getPerson is still held.
    expect(server.counts['/community/posts?limit=2'], 1);
    expect(server.counts['/cultural/content/published'], 1);
    expect(server.counts['/calendar/events'], 1);
    expect(server.counts['/life/birthdays/upcoming?days=30'], 1);
    expect(server.counts['/genealogy/link-requests?relations=all'], 1);
    expect(
      server.counts[
          '/genealogy/people/p-maya/tree?ancestorGenerations=2&descendantGenerations=2'],
      1,
    );
    expect(preloader.firstViewReady.value, isFalse);
    expect(preloader.shouldHoldOpening, isTrue);

    personGate.complete(http.Response(
      jsonEncode({
        'id': 'p-maya',
        'primaryNameEnglish': 'Maya',
        'primaryNameNepali': 'Maya',
        'livingStatus': 'LIVING',
        'parents': <Object>[],
        'spouses': <Object>[],
        'children': <Object>[],
        'siblings': <Object>[],
      }),
      200,
      headers: {'content-type': 'application/json'},
    ));
    await started;
    expect(preloader.firstViewReady.value, isTrue);
    expect(preloader.shouldHoldOpening, isFalse);
  });

  test('early answers are for the first view only: later Home asks anew',
      () async {
    final server = _PretendServer();
    final preloader = HomePreloader.of(server.api(token: _jwt('user-maya')));
    var clock = _now;
    preloader.now = () => clock;
    await preloader.calendarEvents();
    clock = clock.add(const Duration(seconds: 19));
    await preloader.calendarEvents();
    expect(server.counts['/calendar/events'], 1);
    clock = clock.add(const Duration(seconds: 2));
    await preloader.calendarEvents();
    expect(server.counts['/calendar/events'], 2);
  });

  test('nothing is asked before the security check answered, unless saved',
      () async {
    final server = _PretendServer();
    final held = Completer<http.Response>();
    server.holds['/auth/mfa/status'] = held;
    final api = server.api(token: _jwt('user-maya'));
    unawaited(HomePreloader.of(api).start());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.paths, ['/auth/mfa/status']);
    held.complete(http.Response('{"message":"down"}', 503));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.paths, ['/auth/mfa/status']);
    expect(HomePreloader.of(api).shouldHoldOpening, isFalse);
  });

  test('only the first Home uses the early answers', () {
    final api = _PretendServer().api(token: _jwt('user-maya'));
    final preloader = HomePreloader.of(api);
    expect(preloader.takeFirstView(), isTrue);
    expect(preloader.takeFirstView(), isFalse);
    api.setAuthToken(_jwt('user-other'));
    expect(preloader.takeFirstView(), isTrue);
  });

  test('signed-out account makes zero requests and does not hold opening',
      () async {
    final server = _PretendServer();
    final api = server.api();
    addTearDown(api.dispose);

    final preloader = HomePreloader.of(api);
    await preloader.start();

    expect(server.paths, isEmpty);
    expect(preloader.shouldHoldOpening, isFalse);
  });

  test('refused token (401/403) throws away early answers and stops holding',
      () async {
    final server = _PretendServer(refuseAllWith: 401);
    final api = server.api(token: _jwt('acct-ended'));
    addTearDown(api.dispose);

    final preloader = HomePreloader.of(api);
    await preloader.start();

    expect(preloader.isLinked, isNot(true));
    expect(preloader.shouldHoldOpening, isFalse);
    expect(server.paths.any((p) => p.startsWith('/community/posts')), isFalse);
    expect(server.paths.any((p) => p.startsWith('/genealogy/people')), isFalse);
  });

  test('half-approved / unlinked account never requests linked-family data',
      () async {
    final server = _PretendServer(linked: false, familyStatus: 'UNLINKED');
    final api = server.api(token: _jwt('acct-half'));
    addTearDown(api.dispose);

    final preloader = HomePreloader.of(api);
    await preloader.start();

    expect(preloader.isLinked, isFalse);
    expect(preloader.shouldHoldOpening, isFalse);
    expect(preloader.firstViewReady.value, isTrue);
    expect(server.counts['/profile/me'], 1);
    expect(server.counts['/auth/mfa/status'], 1);
    expect(server.paths.any((p) => p.startsWith('/community/posts')), isFalse);
    expect(server.paths.any((p) => p.startsWith('/genealogy/')), isFalse);
    expect(server.paths.any((p) => p.startsWith('/families/')), isFalse);
    expect(server.paths.any((p) => p.startsWith('/calendar/events')), isFalse);
    expect(server.paths.any((p) => p.startsWith('/life/birthdays')), isFalse);
    expect(server.paths.any((p) => p.startsWith('/elder-answers')), isFalse);
  });

  test('MFA-required account never requests linked-family data', () async {
    final server = _PretendServer(mfaRequired: true, mfaVerified: false);
    final api = server.api(token: _jwt('acct-mfa'));
    addTearDown(api.dispose);

    final preloader = HomePreloader.of(api);
    await preloader.start();

    expect(preloader.mfaAllowed, isFalse);
    expect(preloader.shouldHoldOpening, isFalse);
    expect(server.paths.any((p) => p.startsWith('/community/posts')), isFalse);
    expect(server.paths.any((p) => p.startsWith('/genealogy/people')), isFalse);
  });

  test('account switch throws away previous account early answers', () async {
    final server = _PretendServer(name: 'Maya Account A');
    final api = server.api(token: _jwt('acct-a'));
    addTearDown(api.dispose);

    final preloader = HomePreloader.of(api);
    await preloader.start();
    expect((await preloader.myProfile())['personalProfile']['fullName'],
        'Maya Account A');

    // Switch to account B.
    server.name = 'Kiran Account B';
    server.personId = 'p-kiran';
    api.setAuthToken(_jwt('acct-b'));

    expect(preloader.started, isFalse);
    expect(preloader.personId, isNull);
    expect(preloader.shouldHoldOpening, isFalse);
    expect(api.lastSeen.peek('/profile/me'), isNull);

    await preloader.start();
    expect((await preloader.myProfile())['personalProfile']['fullName'],
        'Kiran Account B');
    expect(preloader.personId, 'p-kiran');
  });

  testWidgets('opening holds at most 2.5 s after the first frame in total',
      (tester) async {
    final appliedEvents = <bool>[];
    await tester.pumpWidget(_wrapHome(OpeningCurtain(
      session: OpeningSession(kind: OpeningKind.lamps),
      holdForHome: () => true,
      onCanApplyWork: appliedEvents.add,
      child: const Scaffold(
        body: Column(children: [
          PageHeader(child: AppLogo.brand()),
          Expanded(child: Center(child: Text('Home'))),
        ]),
      ),
    )));
    final curtain = find.byKey(const Key('opening-curtain'));
    expect(curtain, findsOneWidget);

    // At 1.5 s: still held at the lamps still moment (0.94), and work may apply.
    await _pumpFrames(tester, 1500);
    final painter = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<OpeningPainter>()
        .single;
    expect(painter.time.value * 1.8, closeTo(0.94, 0.01));
    expect(appliedEvents.last, isTrue);

    // Past 2.5 s total: hold releases and animation continues smoothly to end.
    await _pumpFrames(tester, 1200);
    expect(painter.time.value * 1.8, greaterThan(0.96));
    await _pumpFrames(tester, 1200);
    expect(curtain, findsNothing);
  });

  testWidgets('opening does not wait at all when Home is already ready',
      (tester) async {
    var readyChecks = 0;
    await tester.pumpWidget(_wrapHome(OpeningCurtain(
      session: OpeningSession(kind: OpeningKind.line),
      holdForHome: () {
        readyChecks++;
        return false;
      },
      child: const Scaffold(
        body: Column(children: [
          PageHeader(child: AppLogo.brand()),
          Expanded(child: Center(child: Text('Home'))),
        ]),
      ),
    )));
    await _pumpFrames(tester, 2000);
    expect(readyChecks, greaterThan(0));
    expect(find.byKey(const Key('opening-curtain')), findsNothing);
  });

  testWidgets('work gate delays applying preloaded results until still moment',
      (tester) async {
    final server = _PretendServer();
    final api = server.api(token: _jwt('acct-gate'));
    addTearDown(api.dispose);
    final preloader = HomePreloader.of(api);
    preloader.setCanApplyResults(false);

    var applied = false;
    unawaited(preloader.waitUntilCanApply().then((_) => applied = true));
    await tester.pump();
    expect(applied, isFalse);

    preloader.setCanApplyResults(true);
    await tester.pump();
    expect(applied, isTrue);
  });

  test('warm cache peek respects account and 1-day birthday freshness',
      () async {
    final server = _PretendServer();
    final api = server.api(token: _jwt('acct-cache'));
    addTearDown(api.dispose);

    // Prime cache via lastSeen.put.
    await api.lastSeen.put('/calendar/events', [
      {
        'id': 'ev-cached',
        'title': 'Cached dinner',
        'startsAt': _now.add(const Duration(days: 1)).toIso8601String(),
        'isAllDay': false,
        'audienceScope': 'FAMILY',
        'lifecycleState': 'PUBLISHED',
        'myRsvp': 'GOING',
        'version': 1,
      }
    ]);
    await api.lastSeen.put('/community/posts?limit=2', {
      'items': [
        {
          'id': 'post-cached',
          'content': 'Cached post',
          'createdAt': _now.toIso8601String(),
        }
      ],
      'nextCursor': null,
    });

    final dates = peekSavedFamilyDates(api, now: _now);
    expect(dates, isNotNull);
    expect(dates!.result.items.single.title, 'Cached dinner');

    final feed = HomeFeedController(
      api: api,
      elderQuestionSource: _NullElderSource(),
      treeGapStore: MemoryTreeGapDismissalStore(),
      now: () => _now,
    );
    addTearDown(feed.dispose);

    // Unlinked must not peek private posts.
    feed.startWithSaved(linked: false);
    expect(feed.posts, isEmpty);

    // Linked peeks cached posts synchronously.
    feed.startWithSaved(linked: true, myPersonId: 'p-maya');
    expect(feed.posts.single['id'], 'post-cached');
  });

  test('decodeJsonMaybeCompute handles both small and >20KB JSON payloads',
      () async {
    final small = jsonEncode({'ok': true, 'n': 1});
    expect(await decodeJsonMaybeCompute(small), {'ok': true, 'n': 1});

    final bigItems = [
      for (var i = 0; i < 400; i++)
        {'id': 'item-$i', 'text': 'Nepali Bansawali family entry number $i'}
    ];
    final big = jsonEncode({'items': bigItems});
    expect(utf8.encode(big).length, greaterThan(jsonComputeThresholdBytes));
    final decoded = await decodeJsonMaybeCompute(big) as Map<String, dynamic>;
    expect((decoded['items'] as List).length, 400);
  });

  testWidgets('late answers do not move Coming up card height', (tester) async {
    final server = _PretendServer();
    final eventsHold = Completer<http.Response>();
    server.holds['/calendar/events'] = eventsHold;
    final api = server.api(token: _jwt('acct-late'));
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrapHome(Scaffold(
      body: HomeDashboard(
        api: api,
        useSliverList: true,
        now: () => _now,
        directory: const [],
        elderQuestionSource: _NullElderSource(),
        treeGapStore: MemoryTreeGapDismissalStore(),
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
      ),
    )));
    await tester.pump();
    final familyBefore =
        tester.getTopLeft(find.byKey(const ValueKey('home-section-myFamily'))).dy;

    // Resolve with zero events: reserved 64px card swaps to 64px empty card, so
    // "My family" stays at the exact same vertical offset.
    eventsHold.complete(http.Response(
      jsonEncode(<Object>[]),
      200,
      headers: {'content-type': 'application/json'},
    ));
    await tester.pumpAndSettle();
    final familyAfter =
        tester.getTopLeft(find.byKey(const ValueKey('home-section-myFamily'))).dy;
    expect(familyAfter, familyBefore);
  });

  testWidgets(
      'Home builds section by section behind the curtain, never jumps >50ms, and finishes complete',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 2000);
    addTearDown(tester.view.reset);
    final server = _PretendServer();
    final api = server.api(token: _jwt('acct-staged'));
    addTearDown(api.dispose);
    final preloader = HomePreloader.of(api);

    // Prime warm cache so every Home section has data on frame 0.
    await api.lastSeen.put('/profile/me', {
      'id': 'u-1',
      'personId': 'p-maya',
      'avatarAssetId': null,
      'onboarding': {
        'required': true,
        'completed': true,
        'familyStatus': 'LINKED',
      },
      'personalProfile': {'fullName': 'Maya Adhikari'},
      'person': {
        'id': 'p-maya',
        'primaryNameEnglish': 'Maya Adhikari',
        'primaryNameNepali': 'माया अधिकारी',
      },
    });
    await api.lastSeen.put('/genealogy/people/p-maya', {
      'id': 'p-maya',
      'primaryNameEnglish': 'Maya Adhikari',
      'primaryNameNepali': 'माया अधिकारी',
      'livingStatus': 'LIVING',
      'parents': <Object>[],
      'spouses': <Object>[],
      'children': <Object>[],
      'siblings': <Object>[],
    });
    await api.lastSeen.put('/community/posts?limit=2', {
      'items': [
        {
          'id': 'post-1',
          'content': 'Warm family post',
          'createdAt': _now.toIso8601String(),
          'authorName': 'Maya Adhikari',
          'likesCount': 0,
          'commentsCount': 0,
          'isLiked': false,
        }
      ],
      'nextCursor': null,
    });

    // Measure single-frame (un-staged) Home build first.
    final fullWatch = Stopwatch()..start();
    await tester.pumpWidget(_wrapHome(Scaffold(
      body: HomeDashboard(
        api: api,
        useSliverList: true,
        now: () => _now,
        directory: const [],
        elderQuestionSource: _NullElderSource(),
        treeGapStore: MemoryTreeGapDismissalStore(),
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
      ),
    )));
    fullWatch.stop();
    await tester.pumpWidget(const SizedBox.shrink());

    // Now measure staged Home build behind an active OpeningCurtain.
    final curtainKey = GlobalKey<OpeningCurtainState>();
    final watch = Stopwatch()..start();
    await tester.pumpWidget(_wrapHome(OpeningCurtain(
      key: curtainKey,
      session: OpeningSession(kind: OpeningKind.lamps),
      onCanApplyWork: preloader.setCanApplyResults,
      child: Scaffold(
        body: HomeDashboard(
          api: api,
          useSliverList: true,
          now: () => _now,
          directory: const [],
          elderQuestionSource: _NullElderSource(),
          treeGapStore: MemoryTreeGapDismissalStore(),
          onPerson: (_) {},
          onTree: (_) {},
          onCalendar: () {},
          onNotices: () {},
          onCulture: () {},
          onProfile: () {},
        ),
      ),
    )));
    watch.stop();
    var longestStageUs = watch.elapsedMicroseconds;

    // Stage 0: header + Coming up built; below-fold sections deferred.
    expect(find.byKey(const ValueKey('home-header')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-section-nextInFamily')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('home-section-myFamily')), findsNothing);
    expect(find.byKey(const ValueKey('home-feed-top')), findsNothing);
    expect(find.byKey(const ValueKey('home-section-culture')), findsNothing);

    final painter = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<OpeningPainter>()
        .single;

    // Track worst single-frame animation jump across the whole opening,
    // including a fake 500ms frame while moving.
    var prev = painter.time.value * 1.8;
    var maxJump = 0.0;
    final sw1 = Stopwatch()..start();
    await tester.pump(const Duration(milliseconds: 16));
    sw1.stop();
    if (sw1.elapsedMicroseconds > longestStageUs) {
      longestStageUs = sw1.elapsedMicroseconds;
    }
    var cur = painter.time.value * 1.8;
    expect(cur, greaterThan(0));
    if (cur - prev > maxJump) maxJump = cur - prev;
    prev = cur;

    // Stage 1: My family built while moving; feed & roots wait for completion.
    expect(find.byKey(const ValueKey('home-section-myFamily')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-feed-top')), findsNothing);

    // Fake long build frame (500ms) while moving.
    await tester.pump(const Duration(milliseconds: 500));
    cur = painter.time.value * 1.8;
    if (cur - prev > maxJump) maxJump = cur - prev;
    prev = cur;

    for (var elapsed = 0; elapsed < 2200; elapsed += 16) {
      if (find.byKey(const Key('opening-curtain')).evaluate().isEmpty) break;
      final sw = Stopwatch()..start();
      await tester.pump(const Duration(milliseconds: 16));
      sw.stop();
      if (sw.elapsedMicroseconds > longestStageUs) {
        longestStageUs = sw.elapsedMicroseconds;
      }
      cur = painter.time.value * 1.8;
      if (cur - prev > maxJump) maxJump = cur - prev;
      prev = cur;
      if (find.byKey(const Key('opening-curtain')).evaluate().isNotEmpty) {
        expect(find.byKey(const ValueKey('home-feed-top')), findsNothing,
            reason: 'Below-fold sections must not build during the final motion');
        expect(find.byKey(const ValueKey('home-section-culture')), findsNothing);
      }
    }

    expect(maxJump, lessThanOrEqualTo(0.05));
    expect(find.byKey(const Key('opening-curtain')), findsNothing);
    // Home is completely built once the curtain finishes.
    await tester.pump();
    expect(find.byKey(const ValueKey('home-section-myFamily')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-feed-top')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-section-culture')), findsOneWidget);
    // Async rows before a card can change its index. Without the delegate's
    // key lookup Flutter discards that card's state instead of moving it.
    final homeSliver = tester.widget<SliverList>(find.byType(SliverList));
    final delegate = homeSliver.delegate as SliverChildBuilderDelegate;
    expect(
      delegate.findIndexByKey(const ValueKey('home-section-culture')),
      isNotNull,
      reason: 'Home cards retain state when earlier rows change',
    );
    // ignore: avoid_print
    print('HOME_BUILD_MEASUREMENT full_us=${fullWatch.elapsedMicroseconds} '
        'longest_stage_us=$longestStageUs '
        'max_anim_jump_ms=${(maxJump * 1000).toStringAsFixed(1)}');
  });

  testWidgets('tapping curtain early completes remaining Home sections at once',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 2000);
    addTearDown(tester.view.reset);
    final server = _PretendServer();
    final api = server.api(token: _jwt('acct-tap'));
    addTearDown(api.dispose);
    final preloader = HomePreloader.of(api);

    await tester.pumpWidget(_wrapHome(OpeningCurtain(
      session: OpeningSession(kind: OpeningKind.line),
      onCanApplyWork: preloader.setCanApplyResults,
      child: Scaffold(
        body: HomeDashboard(
          api: api,
          useSliverList: true,
          now: () => _now,
          directory: const [],
          elderQuestionSource: _NullElderSource(),
          treeGapStore: MemoryTreeGapDismissalStore(),
          onPerson: (_) {},
          onTree: (_) {},
          onCalendar: () {},
          onNotices: () {},
          onCulture: () {},
          onProfile: () {},
        ),
      ),
    )));
    expect(find.byKey(const ValueKey('home-section-culture')), findsNothing);
    await tester.tap(find.byKey(const Key('opening-curtain')));
    await tester.pump();
    expect(find.byKey(const Key('opening-curtain')), findsNothing);
    expect(find.byKey(const ValueKey('home-section-myFamily')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-feed-top')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-section-culture')), findsOneWidget);
  });

  testWidgets('initialLocale renders saved language on frame 1 with no flash',
      (tester) async {
    final api = _PretendServer().api();
    addTearDown(api.dispose);
    await tester.pumpWidget(KashyapApp(
      apiService: api,
      initialToken: _jwt('acct-ne'),
      initialLocale: const Locale('ne'),
      initialThemeMode: ThemeMode.light,
      openingPicture: false,
    ));
    // First frame already in Nepali, without waiting for async prefs read.
    expect(api.pushLanguage, 'ne');
    expect(
      Localizations.localeOf(tester.element(find.byType(Scaffold).first)),
      const Locale('ne'),
    );
    await tester.pumpAndSettle();
    expect(find.text('प्रोफाइल'), findsOneWidget);
    expect(find.text('Profile'), findsNothing);
  });

  test('benchmark: 300ms pretend server completes core first view in 2 rounds',
      () async {
    final server = _PretendServer(delay: const Duration(milliseconds: 300));
    final api = server.api(token: _jwt('acct-bench'));
    addTearDown(api.dispose);

    final watch = Stopwatch()..start();
    await HomePreloader.of(api).start();
    watch.stop();

    // 2 parallel rounds at 300ms each (~600ms), vs 6 sequential rounds (~1800ms).
    expect(watch.elapsedMilliseconds, lessThan(1100));
    expect(server.counts['/profile/me'], 1);
    expect(server.counts['/community/posts?limit=2'], 1);
    expect(server.counts['/calendar/events'], 1);
    // ignore: avoid_print
    print('HOME_PRELOAD_BENCHMARK_MS=${watch.elapsedMilliseconds} '
        'requests=${server.paths.length}');
  });
}
