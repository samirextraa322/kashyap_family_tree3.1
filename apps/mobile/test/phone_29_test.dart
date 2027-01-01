import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community/community_filters.dart';
import 'package:kashyap_mobile/screens/cultural_content_screen.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/start/waiting_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

// What a tester found with version 29 on a phone. Made-up people only.

const _token = 'header.eyJzdWIiOiJ1LTEifQ.signature';

typedef _Handle = FutureOr<Object?> Function(http.Request request);

/// Answers from [answers] by path (with its query, or without); else 404.
GenealogyApiService _api(Map<String, Object?> answers,
    {List<String>? posts, _Handle? on, MemorySignInDraftStore? draft}) {
  final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      signInDraftStore: draft ?? MemorySignInDraftStore(),
      client: MockClient((request) async {
        final special = await on?.call(request);
        if (special is http.Response) return special;
        if (request.method != 'GET') {
          posts?.add(request.url.path);
          return jsonResponse({'status': 'ASKED'});
        }
        final path = request.url.path;
        final key = '$path${request.url.hasQuery ? '?${request.url.query}' : ''}';
        final answer = answers[key] ?? answers[path];
        return answer == null
            ? jsonResponse({'message': 'no'}, 404)
            : jsonResponse(answer);
      }))
    ..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

const _notices = {
  'items': [
    {
      'id': 'n-1',
      'category': 'WORKFLOW',
      'action': 'FAMILY_ADD_TO_CONFIRM',
      'destination': '/link-requests',
      'settled': true,
      'message': 'x',
      'messageNe': 'यो अनुरोध फिर्ता लिइयो। तपाईंले केही गर्नुपर्दैन।',
      'messageEn':
          'This request was taken back. You do not need to do anything.',
      'createdAt': '2026-12-26T10:13:00.000Z',
      'readAt': null,
    }
  ],
  'unreadCount': 1,
  'nextCursor': null,
};

const _toConfirm = [
  {
    'id': 'a-1',
    'group': 1,
    'type': 'ADD_PARENT',
    'requesterName': {'en': 'Maya Fictional', 'ne': 'माया काल्पनिक'},
    'personName': {'en': 'Parbati Fictional', 'ne': 'पार्वती काल्पनिक'},
    'targetName': {'en': 'Govinda Fictional', 'ne': 'गोविन्द काल्पनिक'},
  }
];

Map<String, Object?> _home() => {
      '/profile/me': {
        'personId': 'p-1',
        'person': {
          'primaryNameNepali': 'गोविन्द काल्पनिक',
          'primaryNameEnglish': 'Govinda Fictional'
        },
      },
      '/change-requests/to-confirm': _toConfirm,
      '/genealogy/link-requests': {'incoming': [], 'outgoing': []},
    };

Widget _dashboard(GenealogyApiService api) => Scaffold(
        body: HomeDashboard(
      api: api,
      directory: const [],
      useSliverList: true,
      onPerson: (_) {},
      onTree: (_) {},
      onCalendar: () {},
      onNotices: () {},
      onCulture: () {},
      onProfile: () {},
    ));

const _waitingRow = {
  'id': 'w-1',
  'type': 'ADD_PARENT',
  'personId': 'p-1',
  'name': {'en': 'Sarita Fictional', 'ne': 'सरिता काल्पनिक'},
  'gender': 'FEMALE',
  'livingStatus': 'LIVING',
  'waitingFor': 'ADMIN',
  'canConfirm': [],
  'canAsk': [
    {
      'personId': 'p-2',
      'name': {'en': 'Govinda Fictional', 'ne': 'गोविन्द काल्पनिक'}
    }
  ],
};

const _change = {
  'id': 'w-1',
  'requesterUserId': 'u-1',
  'type': 'ADD_PARENT',
  'status': 'PENDING',
  'confirmation': 'ADMIN',
  'proposedChanges': {
    'primaryNameEnglish': 'Sarita Fictional',
    'primaryNameNepali': 'सरिता काल्पनिक',
    'gender': 'FEMALE'
  },
  'createdAt': '2026-12-26T10:13:00.000Z',
};

const _links = {
  'incoming': [],
  'outgoing': [
    {
      'id': 'l-1',
      'kind': 'parent_child',
      'parentPersonId': 'p-9',
      'childPersonId': 'p-1',
      'parentNames': {'en': 'Anil Fictional', 'ne': 'अनिल काल्पनिक'},
      'viewerSide': 'child',
      'parentRole': 'BIOLOGICAL',
      'status': 'withdrawn',
      'alreadyConnected': true,
      'parentAcceptedAt': null,
      'childAcceptedAt': '2026-12-20T00:00:00.000Z',
    }
  ]
};

Map<String, Object?> _article(String id, String slug, String title) => {
      'id': id,
      'slug': slug,
      'title_nepali': title,
      'title_english': title,
      'content_nepali': 'काल्पनिक',
      'content_english': 'Made up',
      'published_at': '2026-12-25T10:00:00.000Z',
    };

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Every look at both widths; [name] is the file's first part.
void _pictures(String name, Widget Function() page,
    {Future<void> Function(WidgetTester)? then}) {
  for (final look in looks) {
    for (final width in const [320.0, 390.0]) {
      testWidgets('picture $name ${look.name} ${width.toInt()}',
          (tester) async {
        await pumpSmall(tester, page(),
            language: look.language,
            dark: look.dark,
            width: width,
            height: 800,
            scale: width == 320 ? 1.3 : 1);
        await _settle(tester);
        if (then != null) await then(tester);
        expect(tester.takeException(), isNull);
        await picture(tester, '$name-${look.name}-${width.toInt()}');
      });
    }
  }
}

Future<void> _show(WidgetTester tester, Widget page,
    {double width = 390, double height = 800}) async {
  await pumpSmall(tester, page,
      language: 'en', dark: false, width: width, height: height, scale: 1);
  await _settle(tester);
}

void main() {
  setUpAll(loadFonts);
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized()
      .defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null));

  testWidgets('1. a settled notice opens no other page', (tester) async {
    final api = _api({'/notifications': _notices});
    await _show(tester, NotificationInboxScreen(apiService: api));
    await tester.tap(find.textContaining('was taken back'));
    await _settle(tester);
    expect(find.byType(LinkRequestsScreen), findsNothing);
    expect(find.byType(NotificationInboxScreen), findsOneWidget);
  });

  testWidgets('2. Check my request shows what is open, not "nothing"',
      (tester) async {
    final api = _api({
      '/newcomers/waiting': {'items': []},
      '/change-requests': [_change],
      '/genealogy/link-requests': {'incoming': [], 'outgoing': []},
      '/claims/mine': [],
    });
    await _show(tester, WaitingScreen(api: api));
    expect(find.textContaining('Nothing is waiting'), findsNothing);
    expect(find.text('Add a parent: Sarita Fictional'), findsOneWidget);
  });

  testWidgets('2. a failed second read never says "nothing"', (tester) async {
    final api = _api({'/newcomers/waiting': {'items': []}});
    await _show(tester, WaitingScreen(api: api));
    expect(find.textContaining('Nothing is waiting'), findsNothing);
    expect(find.byKey(const Key('waiting-others-failed')), findsOneWidget);
  });

  testWidgets('2. open addition rows name who can answer when known',
      (tester) async {
    final api = _api({
      '/newcomers/waiting': {'items': []},
      '/change-requests': [
        {..._change, 'id': 'w-rel', 'confirmation': 'RELATIVE'},
        {..._change, 'id': 'w-admin'},
        {..._change, 'id': 'w-anon'},
      ],
      '/change-requests/my-waiting': [
        {
          ..._waitingRow,
          'id': 'w-rel',
          'waitingFor': 'RELATIVE',
          'canConfirm': [
            {
              'personId': 'p-3',
              'name': {'en': 'Maya Gurung', 'ne': 'माया गुरुङ'}
            }
          ],
          'canAsk': [],
        },
        {
          ..._waitingRow,
          'id': 'w-admin',
          'waitingFor': 'ADMIN',
          'canConfirm': [],
          'canAsk': [
            {
              'personId': 'p-4',
              'name': {'en': 'Pemba Sherpa', 'ne': 'पेम्बा शेर्पा'}
            }
          ],
        },
        {
          ..._waitingRow,
          'id': 'w-anon',
          'waitingFor': 'ADMIN',
          'canConfirm': [],
          'canAsk': [],
        },
      ],
      '/genealogy/link-requests': {'incoming': [], 'outgoing': []},
      '/claims/mine': [],
    });
    await _show(tester, WaitingScreen(api: api));
    expect(find.text('Waiting for Maya Gurung'), findsOneWidget);
    expect(
        find.text(
            'Waiting for a family admin · Pemba Sherpa can also say yes'),
        findsOneWidget);
    expect(find.text('Waiting for a family admin'), findsOneWidget);
  });

  testWidgets('3. an addition waiting for my yes is on Home with both names',
      (tester) async {
    final api = _api(_home());
    await _show(tester, _dashboard(api), height: 1200);
    expect(find.text('Needs your reply'), findsOneWidget);
    expect(find.text('Maya Fictional'), findsOneWidget);
    expect(find.textContaining('Wants to add Parbati Fictional'),
        findsOneWidget);
    expect(find.textContaining('Parent of Govinda Fictional'), findsOneWidget);
  });

  test('4. what happened is told on the phone’s own clock', () {
    phoneOffsetAt = (_) => const Duration(hours: 5, minutes: 30);
    addTearDown(resetPhoneOffset);
    expect(friendlyDateTime('2026-12-26T10:28:00.000Z', nepali: false),
        '26 Dec 2026, 3:58\u00A0PM');
  });

  testWidgets('5. an older addition can be chased from its request page',
      (tester) async {
    final posts = <String>[];
    final api = _api({
      '/change-requests/w-1': _change,
      '/change-requests/my-waiting': [_waitingRow],
      '/genealogy/people/p-1': {
        'id': 'p-1',
        'primaryNameNepali': 'माया',
        'primaryNameEnglish': 'Maya Fictional',
        'gender': 'FEMALE',
        'livingStatus': 'LIVING'
      },
    }, posts: posts);
    await _show(tester, MyChangeRequestsScreen(api: api, initialId: 'w-1'));
    expect(find.textContaining('Govinda Fictional can also say yes'),
        findsOneWidget);
    expect(posts, isEmpty);
    final remind = find.text('Remind Govinda Fictional');
    await tester.ensureVisible(remind);
    await _settle(tester);
    await tester.tap(remind);
    await _settle(tester);
    expect(posts.first, '/change-requests/w-1/ask-relatives');
  });

  testWidgets('6. a connection no longer needed is not listed as open',
      (tester) async {
    final api = _api({
      '/profile/me': {'personId': 'p-1'},
      '/genealogy/link-requests': _links,
      '/change-requests/to-confirm': [],
    });
    await _show(tester, LinkRequestsScreen(api: api));
    expect(find.text('Finished'), findsOneWidget);
    expect(find.textContaining('is already connected with you'),
        findsOneWidget);
    expect(find.text('Withdraw'), findsNothing);
    expect(find.text('Withdrawn'), findsNothing);
  });

  group('7. the admin’s e-mail after the hourly sign-out', () {
    Future<String?> after(
        {required String reason, bool signOut = false}) async {
      final draft = MemorySignInDraftStore();
      var expired = false;
      final api = _api({'/profile/me': {}}, draft: draft, on: (request) {
        if (request.url.path == '/auth/native/refresh') {
          return jsonResponse({'reason': reason}, 401);
        }
        if (request.url.path == '/auth/logout') return jsonResponse({});
        if (request.url.path == '/auth/email/password/login') {
          return jsonResponse({'accessToken': _token, 'refreshToken': 'r' * 64});
        }
        if (expired) return jsonResponse({}, 401);
        return null;
      });
      await api.signInWithPassword('admin@example.test', 'not-a-real-one',
          platform: 'android');
      await api.rememberSignInEmail('admin@example.test');
      if (signOut) {
        await api.logout();
      } else {
        expired = true;
        try {
          await api.requestJson('/anything');
        } catch (_) {}
      }
      return draft.value;
    }

    test('is filled in, and nothing else', () async {
      final value = await after(reason: 'ADMIN_LIMIT');
      expect(SignInDraft.parse(value)!.destination, 'admin@example.test');
      expect(value, isNot(contains('not-a-real-one')));
    });
    test('is not kept after another kind of end', () async {
      expect(await after(reason: 'SECURITY'), isNull);
    });
    test('is not kept after signing out by hand', () async {
      expect(await after(reason: 'ADMIN_LIMIT', signOut: true), isNull);
    });
  });

  testWidgets('8. a chosen filter half outside the row comes into view',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 700);
    addTearDown(tester.view.reset);
    var chosen = CommunityFilter.all;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (context, set) => CommunityFilterChips(
                    selected: chosen,
                    onSelected: (filter) => set(() => chosen = filter))))));
    final chip = find.byKey(const ValueKey('community-filter-memories'));
    // A screen that ends half way across the chip, as on the tester's phone.
    final edge = tester.getRect(chip).center.dx.floorToDouble();
    tester.view.physicalSize = Size(edge, 700);
    await tester.pumpAndSettle();
    expect(tester.getRect(chip).right, greaterThan(edge));
    await tester.tapAt(tester.getRect(chip).centerLeft + const Offset(8, 0));
    await tester.pumpAndSettle();
    expect(chosen, CommunityFilter.memories);
    expect(tester.getRect(chip).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(chip).right, lessThanOrEqualTo(edge));
  });

  testWidgets('9. the sign-in page asks for dark letters on its pale sky',
      (tester) async {
    await _show(tester,
        SignInScreen(apiService: _api({}), onSignedIn: () {}));
    final bars = tester
        .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
            find.byType(AnnotatedRegion<SystemUiOverlayStyle>))
        .map((region) => region.value.statusBarIconBrightness);
    expect(bars, contains(Brightness.dark));
  });

  testWidgets('10. an article that came with the app shows no date',
      (tester) async {
    final api = _api({
      '/cultural/content/published': [
        _article('c-1', 'learn-dashain', 'Dashain'),
        _article('c-2', 'our-own-story', 'A family story'),
      ]
    });
    await _show(tester, CulturalContentScreen(apiService: api));
    expect(find.text('10 Poush 2083 BS · 25 Dec 2026 AD'), findsOneWidget);
  });

  for (final name in const [
    'Hari Prasad Adhikari (Fictional)',
    'Krishna Bahadur Adhikari (Fictional)',
  ]) {
    testWidgets('11. $name stands whole on its tree card', (tester) async {
      await _show(
        tester,
        Scaffold(
            body: Center(
                child: SizedBox(
                    width: treeCardWidth,
                    child: TreePerson(
                        name: name,
                        avatar: const CircleAvatar(radius: 24),
                        lines: const ['Grandfather'],
                        semanticsLabel: name,
                        tapKey: const Key('card'),
                        onTap: () {})))));
      expect(
          tester
              .renderObject<RenderParagraph>(find.text(name))
              .didExceedMaxLines,
          isFalse);
    });
  }

  group('pictures', () {
    _pictures('home-needs-reply', () => _dashboard(_api(_home())));
    _pictures('notices',
        () => NotificationInboxScreen(apiService: _api({'/notifications': _notices})));
    _pictures(
        'waiting',
        () => WaitingScreen(
                api: _api({
              '/newcomers/waiting': {'items': []},
              '/change-requests': [_change],
              '/genealogy/link-requests': {'incoming': [], 'outgoing': []},
              '/claims/mine': [],
            })));
    _pictures(
        'request-remind',
        () => MyChangeRequestsScreen(
            initialId: 'w-1',
            api: _api({
              '/change-requests/w-1': _change,
              '/change-requests/my-waiting': [_waitingRow],
            })));
    _pictures(
        'connections',
        () => LinkRequestsScreen(
                api: _api({
              '/profile/me': {'personId': 'p-1'},
              '/genealogy/link-requests': _links,
              '/change-requests/to-confirm': _toConfirm,
            })));
    _pictures('sign-in',
        () => SignInScreen(apiService: _api({}), onSignedIn: () {}));
    _pictures(
        'culture',
        () => CulturalContentScreen(
                apiService: _api({
              '/cultural/content/published': [
                _article('c-1', 'learn-dashain', 'Dashain'),
                _article('c-2', 'our-own-story', 'A family story'),
              ]
            })));
    _pictures(
        'chips',
        () => Scaffold(
            body: Padding(
                padding: const EdgeInsets.only(top: 60),
                child: CommunityFilterChips(
                    selected: CommunityFilter.memories,
                    onSelected: (_) {}))));
    _pictures(
        'tree-cards',
        () => Scaffold(
                body: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final name in const [
                'Hari Prasad Adhikari (Fictional)',
                'Krishna Bahadur Adhikari (Fictional)',
                'हरि प्रसाद अधिकारी (काल्पनिक)'
              ])
                Padding(
                    padding: const EdgeInsets.all(8),
                    child: SizedBox(
                        width: treeCardWidth,
                        child: TreePerson(
                            name: name,
                            avatar: const CircleAvatar(radius: 24),
                            lines: const ['Grandfather'],
                            semanticsLabel: name,
                            tapKey: Key(name),
                            onTap: () {}))),
            ]))));
  });
}
