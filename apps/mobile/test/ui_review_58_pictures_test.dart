import 'dart:convert';
import 'dart:io';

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
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;
import 'several_family_foundation_test.dart' as f;
import 'several_family_owner_render_test.dart' show ownerDirectory;
import 'support/gallery_api.dart' show GallerySessionStore;
import 'support/pictures.dart' show loadFonts, looks, picture, pictureDir;
import 'tree_navigation_test.dart' show TreeApi, node;

const _prefix = String.fromEnvironment('UI_SNAP_PREFIX', defaultValue: 'snap');

String _jwt(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

Future<void> _pumpLook(
  WidgetTester tester,
  Widget child, {
  required String language,
  required bool dark,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(RepaintBoundary(
    key: const Key('picture-capture'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.tabLook(AppTheme.light),
      darkTheme: AppTheme.tabLook(AppTheme.dark),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(2.0),
          disableAnimations: true,
        ),
        child: inner!,
      ),
      home: child,
    ),
  ));
}

void main() {
  setUpAll(loadFonts);

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  for (final look in looks) {
    testWidgets('ui58 pictures ${look.name}', (tester) async {
      if (pictureDir.isEmpty) return;

      // 1. Profile / My families + FamilyPlaceTitle (F1, F12)
      final placesApi = f.makeApi((_) async => jsonResponse({'items': []}));
      addTearDown(placesApi.dispose);
      await ownerDirectory(placesApi);
      await _pumpLook(
        tester,
        Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FamilyPlaceTitle(api: placesApi, legacy: const Text('Legacy')),
                  const SizedBox(height: 16),
                  Expanded(child: FamilyPlacesView(api: placesApi, profile: true)),
                ],
              ),
            ),
          ),
        ),
        language: look.language,
        dark: look.dark,
      );
      await tester.pumpAndSettle();
      await picture(tester, '$_prefix-families-${look.name}');

      // 2. Waiting screen (F9)
      await _pumpLook(
        tester,
        HalfApprovedShell(
          api: placesApi,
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
        language: look.language,
        dark: look.dark,
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -1000));
      await tester.pumpAndSettle();
      await picture(tester, '$_prefix-waiting-${look.name}');

      // 3. Tree (F2, F3, F4, F5, F6) — near zoom with honorifics
      final treeApi = TreeApi();
      addTearDown(treeApi.dispose);
      treeApi.response = (_) async => node(
            look.language == 'ne' ? 'माया अधिकारी' : 'Maya Adhikari',
            ancestors: [
              node(look.language == 'ne'
                  ? 'श्री गोविन्द अधिकारी'
                  : 'Mr Govinda Adhikari'),
              node(look.language == 'ne'
                  ? 'स्व. सरिता अधिकारी'
                  : 'Late Sarita Adhikari'),
            ],
            spouses: [
              node(look.language == 'ne'
                  ? 'डा. अनिल कार्की'
                  : 'Dr Anil Karki'),
            ],
            children: [
              node(look.language == 'ne'
                  ? 'श्रीमती सीता थापा'
                  : 'Mrs Sita Thapa'),
              node(look.language == 'ne'
                  ? 'श्री हरि अधिकारी'
                  : 'Mr Hari Adhikari'),
            ],
          );
      await _pumpLook(
        tester,
        ReadOnlyTreeScreen(apiService: treeApi, rootPersonId: 'maya'),
        language: look.language,
        dark: look.dark,
      );
      await tester.pumpAndSettle();
      await picture(tester, '$_prefix-tree-near-${look.name}');

      // 3b. Tree far zoom (F4)
      const farPlan = TreePlan(
        Size(1280, 1280),
        {
          'p1': Rect.fromLTWH(460, 180, 104, 120),
          'p2': Rect.fromLTWH(600, 180, 104, 120),
          'me': Rect.fromLTWH(460, 400, 104, 120),
          'sp': Rect.fromLTWH(600, 400, 104, 120),
          'c1': Rect.fromLTWH(460, 620, 104, 120),
          'c2': Rect.fromLTWH(600, 620, 104, 120),
        },
        [],
        bands: [
          TreeBand(-1, 120, 340),
          TreeBand(0, 360, 560),
          TreeBand(1, 580, 820),
        ],
      );
      TreePerson farPerson(String id, String name,
              {String? you, String? memory}) =>
          TreePerson(
            personId: id,
            name: name,
            avatar: const SizedBox.shrink(),
            semanticsLabel: name,
            tapKey: ValueKey('far-$id'),
            onTap: () {},
            you: you,
            memory: memory,
          );
      final farDrawn = TreeDrawn(
        plan: farPlan,
        people: {
          'p1': farPerson('p1', 'Govinda Adhikari', memory: 'In memory'),
          'p2': farPerson('p2', 'Sarita Adhikari'),
          'me': farPerson(
            'me',
            'Maya Adhikari',
            you: look.language == 'ne' ? 'तपाईं' : 'You',
          ),
          'sp': farPerson('sp', 'Anil Karki'),
          'c1': farPerson('c1', 'Sita Adhikari'),
          'c2': farPerson('c2', 'Hari Adhikari'),
        },
        order: {'p1': 0, 'p2': 1, 'me': 2, 'sp': 3, 'c1': 4, 'c2': 5},
      );
      const farScale = 0.25;
      final farMatrix = Matrix4.diagonal3Values(farScale, farScale, 1);
      await _pumpLook(
        tester,
        Scaffold(
          body: Builder(builder: (context) {
            final colors = context.colors;
            return Transform(
              transform: farMatrix,
              child: CustomPaint(
                size: farPlan.size,
                painter: TreeBandsPainter(
                  plan: farPlan,
                  view: farMatrix,
                  viewport: const Size(320, 640),
                  sideways: false,
                  dark: look.dark,
                  nepali: look.language == 'ne',
                  isSelf: true,
                  focusName: 'Maya',
                  labelStyle: Theme.of(context).textTheme.bodySmall,
                ),
                foregroundPainter: TreeFarPainter(
                  drawn: farDrawn,
                  area: Offset.zero & farPlan.size,
                  scale: farScale,
                  soft: colors.stone,
                  ink: colors.text,
                  accent: colors.accent,
                  ground: colors.surface,
                  brightness: look.dark ? Brightness.dark : Brightness.light,
                  scaler: MediaQuery.textScalerOf(context),
                ),
              ),
            );
          }),
        ),
        language: look.language,
        dark: look.dark,
      );
      await tester.pumpAndSettle();
      await picture(tester, '$_prefix-tree-far-${look.name}');

      // 4. Home (F10)
      final homeApi = f.makeApi((request) async {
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
                  'familyName':
                      look.language == 'ne' ? 'कार्की परिवार' : 'Karki family',
                  'kind': 'EVENT',
                  'title': look.language == 'ne'
                      ? 'परिवारको भेटघाट'
                      : 'Family gathering',
                  'date': null,
                }
              ],
              'nextCursor': 'next-1',
            },
            'news': {'status': 'available', 'items': [], 'nextCursor': null},
            'openRequests': {
              'status': 'available',
              'items': [],
              'nextCursor': null
            },
            'unread': {
              'status': 'available',
              'notifications': 0,
              'chat': 0,
              'families': []
            },
            'unavailable': [],
          });
        }
        return jsonResponse({});
      });
      addTearDown(homeApi.dispose);
      await ownerDirectory(homeApi);
      await _pumpLook(
        tester,
        Scaffold(
          body: SeveralFamilyHome(
            api: homeApi,
            header: const SizedBox(height: 12),
            onEvents: () {},
          ),
        ),
        language: look.language,
        dark: look.dark,
      );
      await tester.pumpAndSettle();
      final coming = find.text(
        look.language == 'ne' ? 'आउने कार्यक्रम' : 'Coming up',
      );
      if (coming.evaluate().isNotEmpty) {
        await Scrollable.ensureVisible(tester.element(coming), alignment: 0.05);
      }
      await tester.pumpAndSettle();
      await picture(tester, '$_prefix-home-${look.name}');

      // 5. Community offline notice (F11)
      var offline = false;
      final commApi = GenealogyApiService(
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
                    'title': look.language == 'ne' ? 'आँगनमा चिया' : 'Courtyard tea',
                    'content':
                        look.language == 'ne' ? 'आँगनमा चिया' : 'Courtyard tea',
                    'category': 'NEWS',
                    'moderationStatus': 'PUBLISHED',
                    'author': {
                      'nameEnglish': 'Maya Sample',
                      'nameNepali': 'माया नमूना'
                    },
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
      addTearDown(commApi.dispose);
      await _pumpLook(
        tester,
        CommunityScreen(
          apiService: commApi,
          now: () => DateTime(2026, 12, 20, 10, 30),
        ),
        language: look.language,
        dark: look.dark,
      );
      await tester.pumpAndSettle();
      offline = true;
      await tester.drag(find.byType(ListView).first, const Offset(0, 300));
      await tester.pumpAndSettle();
      await picture(tester, '$_prefix-community-${look.name}');

      // 6. Chat list unread badge (F15)
      final chat = FakeChatConnection();
      final chatApi = ChatTestApi(
        chat,
        MockClient((request) async {
          if (request.url.path == '/chat/conversations') {
            return http.Response(
              jsonEncode([
                {
                  'id': 'c1',
                  'title': look.language == 'ne' ? 'कार्की परिवार' : 'Karki Family',
                  'type': 'GROUP',
                  'unreadCount': 5,
                  'isMuted': false,
                  'lastMessage': {
                    'content': look.language == 'ne' ? 'नमस्ते' : 'Namaste',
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
      addTearDown(chatApi.dispose);
      await _pumpLook(
        tester,
        ChatScreen(apiService: chatApi),
        language: look.language,
        dark: look.dark,
      );
      await tester.pumpAndSettle();
      await picture(tester, '$_prefix-chat-${look.name}');
    });
  }
}
