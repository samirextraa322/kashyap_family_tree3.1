import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/screens/home/several_family_home.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/screens/tree_layout.dart';
import 'package:kashyap_mobile/screens/tree_zoom.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/family_places_view.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/stale_notice.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;
import 'several_family_foundation_test.dart' as f;
import 'several_family_owner_render_test.dart' show ownerDirectory;
import 'support/gallery_api.dart' show GallerySessionStore;
import 'support/pictures.dart' show loadFonts;
import 'tree_navigation_test.dart' show TreeApi, node;

class _CountedNamePerson extends TreePerson {
  _CountedNamePerson(this.reads)
      : super(
          name: 'Maya Sample',
          avatar: const SizedBox.shrink(),
          semanticsLabel: 'Maya Sample',
          tapKey: const ValueKey('sample'),
          onTap: () {},
        );

  final List<int> reads;

  @override
  String get name {
    reads[0]++;
    return super.name;
  }
}

Future<void> _pumpApp(
  WidgetTester tester,
  Widget child, {
  String language = 'ne',
  bool dark = false,
  double width = 320,
  double height = 640,
  double scale = 2.0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.tabLook(AppTheme.light),
    darkTheme: AppTheme.tabLook(AppTheme.dark),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    locale: Locale(language),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(scale),
        disableAnimations: true,
      ),
      child: inner!,
    ),
    home: child,
  ));
}

String _jwt(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

void main() {
  setUpAll(loadFonts);

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  // ── Finding 1 & Finding 12: FamilyPlacesView & FamilyPlaceTitle ────────────
  testWidgets('F1: My families header uses Wrap and keeps text readable at 320px 200%',
      (tester) async {
    final api = f.makeApi((_) async => jsonResponse({'items': []}));
    addTearDown(api.dispose);
    await ownerDirectory(api);

    await _pumpApp(
      tester,
      Scaffold(body: FamilyPlacesView(api: api, profile: true)),
      language: 'ne',
      width: 320,
      scale: 2.0,
    );
    await tester.pumpAndSettle();

    final heading = find.text('मेरा परिवारहरू');
    expect(heading, findsOneWidget);
    // Must live inside a Wrap so it is not crushed to 1 letter per line.
    expect(
      find.ancestor(of: heading, matching: find.byType(Wrap)),
      findsAtLeastNWidgets(1),
    );
    expect(tester.getSize(heading).width, greaterThan(150));
  });

  testWidgets('F1: FamilyPlaceTitle stacks Switch under family name at 320px 200%',
      (tester) async {
    final api = f.makeApi((_) async => jsonResponse({'items': []}));
    addTearDown(api.dispose);
    await ownerDirectory(api);

    await _pumpApp(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: FamilyPlaceTitle(api: api, legacy: const Text('Legacy')),
        ),
      ),
      language: 'ne',
      width: 320,
      scale: 2.0,
    );
    await tester.pumpAndSettle();

    final name = find.text('कार्की परिवार');
    final switchBtn = find.text('बदल्नुहोस्');
    expect(name, findsOneWidget);
    expect(switchBtn, findsOneWidget);
    expect(tester.getSize(name).width, greaterThan(120));
    expect(
      tester.getTopLeft(switchBtn).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(name).dy - 2),
    );
  });

  testWidgets('F12: waiting row shows पर्खँदै only once and Profile says अर्को परिवारमा जोडिनुहोस्',
      (tester) async {
    final api = f.makeApi((_) async => jsonResponse({'items': []}));
    addTearDown(api.dispose);
    await ownerDirectory(api);

    await _pumpApp(
      tester,
      Scaffold(body: FamilyPlacesView(api: api, profile: true)),
      language: 'ne',
      width: 390,
      scale: 1.0,
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('पर्खँदै'), findsOneWidget);
    expect(find.text('अर्को परिवारमा जोडिनुहोस्'), findsOneWidget);
    expect(find.text('अर्कोमा जोडिनुहोस्'), findsNothing);
  });

  // ── Finding 2: TreeEdges soft edge fade only (no floating arrows) ──────────
  testWidgets('F2: TreeEdges uses soft edge fades only without pill chevrons',
      (tester) async {
    final controller = TransformationController();
    addTearDown(controller.dispose);
    const plan = TreePlan(
      Size(1200, 400),
      {
        'a': Rect.fromLTWH(20, 40, 100, 120),
        'b': Rect.fromLTWH(900, 40, 100, 120),
      },
      [],
    );

    await _pumpApp(
      tester,
      Scaffold(
        body: SizedBox(
          width: 320,
          height: 400,
          child: TreeEdges(view: controller, plan: () => plan),
        ),
      ),
      language: 'en',
      width: 320,
      scale: 1.0,
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('tree-more-right')), findsOneWidget);
    expect(find.byType(AppIcon), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tree-more-right')),
        matching: find.byType(Container),
      ),
      findsNothing,
    );
  });

  // ── Finding 3: Zoom hint soft background, dismissed on zoom, room for + ───
  testWidgets('F3: zoom hint has a soft background and disappears after zooming',
      (tester) async {
    final api = TreeApi();
    addTearDown(api.dispose);
    api.response = (_) async => node(
          'Maya',
          ancestors: [node('Govinda')],
          children: [node('Sita'), node('Hari')],
        );

    await _pumpApp(
      tester,
      ReadOnlyTreeScreen(apiService: api, rootPersonId: 'maya'),
      language: 'en',
      width: 360,
      height: 640,
      scale: 1.0,
    );
    await tester.pumpAndSettle();

    final hint = find.text('Tap twice to make it bigger');
    expect(hint, findsOneWidget);
    expect(
      find.ancestor(of: hint, matching: find.byType(DecoratedBox)),
      findsAtLeastNWidgets(1),
    );

    final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    final margin = viewer.boundaryMargin;
    expect(margin.bottom, greaterThanOrEqualTo(320));
    expect(margin.right, greaterThanOrEqualTo(320));

    // Double-tap zooms in and dismisses the hint.
    await tester.tap(find.byKey(const ValueKey('tree-double-tap')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('tree-double-tap')));
    await tester.pumpAndSettle();

    expect(find.text('Tap twice to make it bigger'), findsNothing);
  });

  // ── Finding 4: Far zoom soft person colours & "You" clear of other dots ────
  test('F4: TreeFarPainter uses HeritageAvatar colors and places You clear of other dots',
      () {
    const meId = 'me';
    const childId = 'child';
    const deadId = 'dead';
    const plan = TreePlan(
      Size(800, 800),
      {
        deadId: Rect.fromLTWH(200, 40, 104, 120),
        meId: Rect.fromLTWH(200, 220, 104, 120),
        childId: Rect.fromLTWH(200, 400, 104, 120),
      },
      [],
    );
    TreePerson person(String id, String name, {String? you, String? memory}) =>
        TreePerson(
          personId: id,
          name: name,
          avatar: const SizedBox.shrink(),
          semanticsLabel: name,
          tapKey: ValueKey(id),
          onTap: () {},
          you: you,
          memory: memory,
        );
    final drawn = TreeDrawn(
      plan: plan,
      people: {
        deadId: person(deadId, 'Govinda Adhikari', memory: 'In memory'),
        meId: person(meId, 'Maya Adhikari', you: 'You'),
        childId: person(childId, 'Sita Adhikari'),
      },
      order: {deadId: 0, meId: 1, childId: 2},
    );
    final painter = TreeFarPainter(
      drawn: drawn,
      area: const Rect.fromLTWH(0, 0, 800, 800),
      scale: 0.25,
      soft: AppColors.light.stone,
      ink: AppColors.light.text,
      accent: AppColors.light.accent,
      ground: AppColors.light.surface,
      scaler: TextScaler.noScaling,
      brightness: Brightness.light,
    );

    final youBox = painter.youLabelRectForTest(meId)!;
    final childDot = plan.cards[childId]!;
    expect(
      youBox.overlaps(childDot),
      isFalse,
      reason: 'You pill ($youBox) must not overlap child dot ($childDot)',
    );
    expect(
      painter.dotColorForTest(drawn.people[deadId]!),
      HeritageAvatar.colorsFor('Govinda Adhikari', deceased: true).$1,
    );
    expect(
      painter.dotColorForTest(drawn.people[childId]!),
      isNot(equals(
        Color.alphaBlend(
          AppColors.light.text.withValues(alpha: .28),
          AppColors.light.surface,
        ),
      )),
    );
  });

  test('F4: TreeBandsPainter keeps generation labels readable at far zoom', () {
    const plan = TreePlan(
      Size(1200, 1200),
      {'a': Rect.fromLTWH(100, 200, 104, 120)},
      [],
      bands: [TreeBand(0, 100, 360)],
    );
    final painter = TreeBandsPainter(
      plan: plan,
      view: Matrix4.diagonal3Values(0.25, 0.25, 1),
      viewport: const Size(320, 640),
      sideways: false,
      dark: false,
      nepali: false,
      isSelf: true,
      focusName: 'Maya',
    );
    final rects = painter.labelRects(plan.size);
    expect(rects, isNotEmpty);
    // At 0.25 scale, rendered screen height must be at least 11 px (> 44 canvas px).
    expect(rects.first.height * 0.25, greaterThanOrEqualTo(11));
  });

  test('F4: crowded You label is omitted without losing screen-reader access', () {
    const plan = TreePlan(
      Size(1000, 1000),
      {
        'me': Rect.fromLTWH(400, 400, 104, 120),
        'above': Rect.fromLTWH(400, 240, 104, 120),
        'below': Rect.fromLTWH(400, 560, 104, 120),
        'left': Rect.fromLTWH(240, 400, 104, 120),
        'right': Rect.fromLTWH(560, 400, 104, 120),
      },
      [],
    );
    final tapped = <String>[];
    final drawn = TreeDrawn(
      plan: plan,
      people: {
        for (final id in plan.cards.keys)
          id: TreePerson(
            personId: id,
            name: 'Maya Sample',
            avatar: const SizedBox.shrink(),
            semanticsLabel: id == 'me' ? 'Maya Sample, You' : id,
            tapKey: ValueKey(id),
            onTap: () => tapped.add(id),
            you: id == 'me' ? 'You' : null,
          ),
      },
      order: {for (final id in plan.cards.keys) id: 0},
    );
    final painter = TreeFarPainter(
      drawn: drawn,
      area: Offset.zero & plan.size,
      scale: .25,
      soft: AppColors.light.stone,
      ink: AppColors.light.text,
      accent: AppColors.light.accent,
      ground: AppColors.light.surface,
      scaler: TextScaler.noScaling,
    );
    expect(painter.youLabelRectForTest('me'), isNull);
    final me = painter.semanticsBuilder(plan.size).singleWhere(
        (entry) => entry.properties.label == 'Maya Sample, You');
    expect(me.properties.button, isTrue);
    me.properties.onTap!();
    expect(tapped, ['me']);
  });

  test('F4: repeated far paints reuse person tints across painter instances', () {
    const plan = TreePlan(Size(300, 300),
        {'sample': Rect.fromLTWH(40, 40, 104, 120)}, []);
    final reads = [0];
    final drawn = TreeDrawn(
      plan: plan,
      people: {'sample': _CountedNamePerson(reads)},
      order: {'sample': 0},
    );
    void paint(double scale, Brightness brightness) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      TreeFarPainter(
        drawn: drawn,
        area: Offset.zero & plan.size,
        scale: scale,
        soft: AppColors.light.stone,
        ink: AppColors.light.text,
        accent: AppColors.light.accent,
        ground: AppColors.light.surface,
        scaler: TextScaler.noScaling,
        brightness: brightness,
      ).paint(canvas, plan.size);
      recorder.endRecording().dispose();
    }

    paint(.25, Brightness.light);
    expect(reads[0], 1);
    paint(.3, Brightness.light);
    expect(reads[0], 1, reason: 'Panning/zooming must not rehash person names');
    paint(.3, Brightness.dark);
    expect(reads[0], 2);
    paint(.25, Brightness.dark);
    expect(reads[0], 2);
  });

  // ── Finding 5: Gold stems leave a gap below text words ─────────────────────
  test('F5: touchBottomWords leaves at least a 5px gap below measured text', () {
    const plan = TreePlan(
      Size(400, 400),
      {
        'p': Rect.fromLTWH(100, 20, 104, 140),
        'c': Rect.fromLTWH(100, 240, 104, 120),
      },
      [],
      cells: {'p': TreeCell(110), 'c': TreeCell(110)},
    );
    const line = TreeLine(
      TreeLineKind.descent,
      ['p'],
      'c',
      [Offset(152, 160), Offset(152, 240)],
    );
    final fixed = touchBottomWordsForTest(line, plan);
    expect(fixed.points.first.dy, greaterThanOrEqualTo(20 + 110 + 5));
  });

  // ── Finding 6: Honorifics skipped for avatar initials ──────────────────────
  test('F6: HeritageAvatar.initialsFor skips Nepali and English honorifics', () {
    expect(HeritageAvatar.initialsFor('श्री कृष्णप्रसादशर्मा अधिकारी'), 'कृ');
    expect(HeritageAvatar.initialsFor('श्री हरिप्रसाद अधिकारी'), 'ह');
    expect(HeritageAvatar.initialsFor('श्रीमती सीता अधिकारी'), 'सी');
    expect(HeritageAvatar.initialsFor('सुश्री माया थापा'), 'मा');
    expect(HeritageAvatar.initialsFor('स्व. गोविन्द अधिकारी'), 'गो');
    expect(HeritageAvatar.initialsFor('स्व गोविन्द अधिकारी'), 'गो');
    expect(HeritageAvatar.initialsFor('डा. राम कार्की'), 'रा');
    expect(HeritageAvatar.initialsFor('Mr Hari Adhikari'), 'HA');
    expect(HeritageAvatar.initialsFor('Mr. Hari Adhikari'), 'HA');
    expect(HeritageAvatar.initialsFor('Mrs Sita Karki'), 'SK');
    expect(HeritageAvatar.initialsFor('Ms Maya Thapa'), 'MT');
    expect(HeritageAvatar.initialsFor('Dr Ram Rai'), 'RR');
    expect(HeritageAvatar.initialsFor('Dr. Ram Rai'), 'RR');
    expect(HeritageAvatar.initialsFor('Late Govinda Gurung'), 'GG');
    // Fallback if only an honorific is present.
    expect(HeritageAvatar.initialsFor('Mr.'), 'M');
    expect(HeritageAvatar.initialsFor('श्री'), 'श्री');
    // These are names, not transliterations to be stripped as titles.
    expect(HeritageAvatar.initialsFor('Shree Karki'), 'SK');
    expect(HeritageAvatar.initialsFor('Deva Thapa'), 'DT');
    expect(HeritageAvatar.initialsFor('देव थापा'), 'दे');
  });

  // ── Finding 9: Waiting screen demotes Cancel this request ──────────────────
  testWidgets('F9: cancel request is a quiet TextButton placed after Look around',
      (tester) async {
    final api = f.makeApi((_) async => jsonResponse({'items': []}));
    addTearDown(api.dispose);
    await ownerDirectory(api);

    await _pumpApp(
      tester,
      HalfApprovedShell(
        api: api,
        preserveExistingFamily: true,
        enablePolling: false,
        initialRequest: const FamilyCodeJoinRequest(
          id: 'req-1',
          familyId: f.b,
          familyNameEnglish: 'Adhikari family',
          familyNameNepali: 'अधिकारी परिवार',
          proposedName: 'Mira Adhikari',
          proposedNameLanguage: 'en',
          codeId: 'code-1',
          accountId: 'acc-1',
          kind: 'ADD_SELF',
          status: FamilyCodeJoinStatus.waiting,
          createdAt: '',
        ),
        initialTree: const FamilyCodeNamesTree(
          familyId: f.b,
          peopleCount: 0,
          nodes: [],
        ),
        initialPosts: const [],
        initialEvents: const [],
        onApproved: () {},
        onEnded: (_) {},
        onSignOut: () async {},
      ),
      language: 'en',
      width: 390,
      height: 844,
      scale: 1.0,
    );
    await tester.pumpAndSettle();

    final list = find.byType(ListView);
    await tester.drag(list, const Offset(0, -500));
    await tester.pumpAndSettle();

    final cancelBtn = find.widgetWithText(TextButton, 'Cancel this request');
    final lookAround = find.widgetWithText(TextButton, 'Look around the family');
    expect(find.widgetWithText(OutlinedButton, 'Cancel this request'), findsNothing);
    expect(cancelBtn, findsOneWidget);
    expect(lookAround, findsOneWidget);
    expect(
      tester.getTopLeft(cancelBtn).dy,
      greaterThan(tester.getBottomLeft(lookAround).dy),
    );
  });

  // ── Finding 10: Coming up differentiates See all vs More ───────────────────
  testWidgets('F10: Coming up does not duplicate See all and More', (tester) async {
    final api = f.makeApi((request) async {
      if (request.url.path == '/me/home') {
        return jsonResponse({
          'families': [
            {
              'id': f.a,
              'nameEnglish': 'Karki family',
              'nameNepali': 'कार्की परिवार',
              'letter': 'K',
              'pictureUrl': null,
            },
            {
              'id': f.b,
              'nameEnglish': 'Adhikari family',
              'nameNepali': 'अधिकारी परिवार',
              'letter': 'A',
              'pictureUrl': null,
            },
          ],
          'comingDates': {
            'status': 'available',
            'items': [
              {
                'id': 'e1',
                'familyId': f.a,
                'familyName': 'Karki family',
                'kind': 'EVENT',
                'title': 'Family gathering',
                'date': null,
              }
            ],
            'nextCursor': 'next-1',
          },
          'news': {'status': 'available', 'items': [], 'nextCursor': null},
          'openRequests': {'status': 'available', 'items': [], 'nextCursor': null},
          'unread': {'status': 'available', 'notifications': 0, 'chat': 0, 'families': []},
          'unavailable': [],
        });
      }
      return jsonResponse({});
    });
    addTearDown(api.dispose);
    await ownerDirectory(api);

    await _pumpApp(
      tester,
      Scaffold(
        body: SeveralFamilyHome(
          api: api,
          header: const SizedBox(height: 12),
          onEvents: () {},
        ),
      ),
      language: 'en',
      width: 390,
      height: 844,
      scale: 1.0,
    );
    await tester.pumpAndSettle();

    expect(find.text('All events'), findsOneWidget);
    expect(find.text('See all'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('more-comingDates')),
        matching: find.text('Show more'),
      ),
      findsOneWidget,
    );
  });

  // ── Finding 11: Community shows StaleNotice when offline refresh fails ─────
  testWidgets('F11: Community keeps loaded posts and shows StaleNotice when refresh fails',
      (tester) async {
    var offline = false;
    final api = GenealogyApiService(
      sessionStore: GallerySessionStore(),
      client: MockClient((request) async {
        if (request.url.path == '/profile/me') {
          return http.Response(
            jsonEncode({'id': 'viewer', 'roles': ['REGISTERED_USER']}),
            200,
          );
        }
        if (request.url.path == '/community/audience') {
          return http.Response(jsonEncode({'canChooseRelatives': true}), 200);
        }
        if (request.url.path.endsWith('/capabilities')) {
          return http.Response(jsonEncode({}), 200);
        }
        if (request.url.path == '/community/posts') {
          if (offline) throw const SocketException('Offline');
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'p1',
                  'title': 'Courtyard tea',
                  'content': 'Courtyard tea',
                  'category': 'NEWS',
                  'moderationStatus': 'PUBLISHED',
                  'author': {'nameEnglish': 'Maya Sample', 'nameNepali': 'माया नमूना'},
                  'createdAt': '2026-12-20T08:00:00Z',
                  'likesCount': 0,
                  'commentsCount': 0,
                  'canDelete': false,
                  'canModerate': false,
                }
              ],
              'nextCursor': null,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      }),
    )..setAuthToken(_jwt('u'));
    addTearDown(api.dispose);

    await _pumpApp(
      tester,
      CommunityScreen(
        apiService: api,
        now: () => DateTime(2026, 12, 20, 10, 30),
      ),
      language: 'en',
      width: 390,
      height: 844,
      scale: 1.0,
    );
    await tester.pumpAndSettle();
    expect(find.text('Courtyard tea'), findsOneWidget);
    expect(find.byType(StaleNotice), findsNothing);

    // Go offline and pull to refresh.
    offline = true;
    await tester.drag(find.byType(ListView).first, const Offset(0, 300));
    await tester.pumpAndSettle();

    expect(find.text('Courtyard tea'), findsOneWidget);
    expect(find.byType(StaleNotice), findsOneWidget);
  });

  // ── Finding 15: Chat unread badge size and scaling ─────────────────────────
  testWidgets('F15: Chat unread badge is at least 26x26 and scales up to 1.3x',
      (tester) async {
    final chat = FakeChatConnection();
    final api = ChatTestApi(
      chat,
      MockClient((request) async {
        if (request.url.path == '/chat/conversations') {
          return http.Response(
            jsonEncode([
              {
                'id': 'c1',
                'title': 'Karki Family',
                'type': 'GROUP',
                'unreadCount': 5,
                'isMuted': false,
                'lastMessage': {
                  'content': 'Namaste',
                  'createdAt': '2026-12-20T08:00:00Z',
                },
              }
            ]),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path == '/profile/me') {
          return http.Response(
            jsonEncode({'id': 'viewer', 'roles': ['REGISTERED_USER']}),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    )..setAuthToken(_jwt('viewer'));
    addTearDown(api.dispose);

    await _pumpApp(
      tester,
      ChatScreen(apiService: api),
      language: 'en',
      dark: true,
      width: 320,
      scale: 2.0,
    );
    await tester.pumpAndSettle();

    final badgeText = find.text('5');
    expect(badgeText, findsOneWidget);
    final textWidget = tester.widget<Text>(badgeText);
    expect(
      textWidget.textScaler?.scale(13) ?? 13,
      greaterThan(13),
      reason: 'Unread badge count should scale gently instead of TextScaler.noScaling',
    );
    expect(
      textWidget.textScaler!.scale(13),
      lessThanOrEqualTo(13 * 1.3 + 0.01),
    );
    final box = find.ancestor(of: badgeText, matching: find.byType(Container)).first;
    final size = tester.getSize(box);
    expect(size.width, greaterThanOrEqualTo(26));
    expect(size.height, greaterThanOrEqualTo(26));
  });
}
