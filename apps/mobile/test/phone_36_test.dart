import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/add_close_family_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_ask_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/help_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_name_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_photo_place_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/start/start_family_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';
import 'package:kashyap_mobile/widgets/look/quiet_loading.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'start_family_test.dart' show Families;
import 'support/pictures.dart';

// Regression tests and pictures for phone round 36 (Motorola, dark, English,
// sideways 2712x1220 -> 904x407 logical). Fictional data only.

const _token = 'header.eyJzdWIiOiJ1LTEifQ.signature';
const _prefix = String.fromEnvironment('PIC_PREFIX', defaultValue: 'after');
const _sidewaysSize = Size(904, 407);
const _sidewaysPadding = EdgeInsets.only(right: 30, top: 8, bottom: 16);

Widget _shell(
  Widget home, {
  String language = 'en',
  bool dark = true,
  EdgeInsets padding = EdgeInsets.zero,
  double textScale = 1,
}) =>
    RepaintBoundary(
      key: const Key('picture-capture'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        locale: Locale(language),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(
              padding: padding,
              viewPadding: padding,
              textScaler: TextScaler.linear(textScale),
              disableAnimations: true,
            ),
            child: child!,
          );
        },
        home: home,
      ),
    );

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _settle(WidgetTester tester, {int ticks = 10}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

GenealogyApiService _mockApi(
  Future<http.Response> Function(http.Request request) handler,
) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    signInDraftStore: MemorySignInDraftStore(),
    client: MockClient(handler),
  )..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

Map<String, Object?> _person(String id, String en, String ne,
        {String gender = 'MALE'}) =>
    {
      'id': id,
      'primaryNameEnglish': en,
      'primaryNameNepali': ne,
      'gender': gender,
      'livingStatus': 'LIVING',
      'parents': [],
      'spouses': [],
      'children': [],
    };

Map<String, Object?> _treeNode() => {
      'id': 'me',
      'primaryNameEnglish': 'Hari Test',
      'primaryNameNepali': 'हरि काल्पनिक',
      'gender': 'MALE',
      'livingStatus': 'LIVING',
      'generation': 0,
      'spouses': [
        {
          'id': 'sp-1',
          'primaryNameEnglish': 'Sita Test',
          'primaryNameNepali': 'सीता काल्पनिक',
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
        }
      ],
      'ancestors': [
        {
          'id': 'f-1',
          'primaryNameEnglish': 'Ram Test',
          'primaryNameNepali': 'राम काल्पनिक',
          'gender': 'MALE',
          'livingStatus': 'LIVING',
          'generation': -1,
          'ancestors': [],
          'spouses': [],
          'children': [],
        },
        {
          'id': 'm-1',
          'primaryNameEnglish': 'Gita Test',
          'primaryNameNepali': 'गीता काल्पनिक',
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
          'generation': -1,
          'ancestors': [],
          'spouses': [],
          'children': [],
        },
      ],
      'children': [
        {
          'id': 'c-1',
          'primaryNameEnglish': 'Kiran Test',
          'primaryNameNepali': 'किरण काल्पनिक',
          'gender': 'MALE',
          'livingStatus': 'LIVING',
          'generation': 1,
          'ancestors': [],
          'spouses': [],
          'children': [],
        }
      ],
    };

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
  });

  group('Item 1: cold start slow server feedback', () {
    testWidgets('shows calm line at 4s and slower line at 12s (en)',
        (tester) async {
      _setViewport(tester, _sidewaysSize);
      await tester.pumpWidget(_shell(const StartPage(), language: 'en'));
      await tester.pump();
      expect(find.text('Connecting…'), findsNothing);
      expect(
        find.text('This is taking longer than usual. Check your internet.'),
        findsNothing,
      );
      await picture(tester, '$_prefix-start-0s-en-dark');

      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Connecting…'), findsOneWidget);
      await picture(tester, '$_prefix-start-4s-en-dark');

      await tester.pump(const Duration(seconds: 8));
      expect(
        find.text('This is taking longer than usual. Check your internet.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('start-page-retry')), findsNothing);
      await picture(tester, '$_prefix-start-12s-en-dark');
    });

    testWidgets('shows Try again at 12s when retry is safe and resets state',
        (tester) async {
      _setViewport(tester, _sidewaysSize);
      var retries = 0;
      await tester.pumpWidget(
        _shell(StartPage(onRetry: () => retries++), language: 'en'),
      );
      await tester.pump(const Duration(seconds: 12));
      final retryBtn = find.byKey(const Key('start-page-retry'));
      expect(retryBtn, findsOneWidget);
      await picture(tester, '$_prefix-start-12s-retry-en-dark');
      await tester.tap(retryBtn);
      await tester.pump();
      expect(retries, 1);
      expect(find.text('Connecting…'), findsOneWidget);
      expect(find.byKey(const Key('start-page-retry')), findsNothing);
    });

    testWidgets('shows Nepali calm lines at 4s and 12s (ne)', (tester) async {
      _setViewport(tester, _sidewaysSize);
      await tester.pumpWidget(_shell(const StartPage(), language: 'ne'));
      await tester.pump();
      expect(find.text('जोडिँदैछ…'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('जोडिँदैछ…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      expect(
        find.text('सामान्यभन्दा अलि ढिलो भइरहेको छ। इन्टरनेट जाँच गर्नुहोस्।'),
        findsOneWidget,
      );
    });
  });

  group('Item 2: See my family tree opens the Tree tab', () {
    testWidgets('goes to Tree tab with bottom bar and back goes to Home',
        (tester) async {
      _setViewport(tester, const Size(412, 915));
      final s = Families();
      s.also = (request) {
        if (request.url.path == '/genealogy/people/me/tree') {
          return jsonResponse(_treeNode());
        }
        if (request.url.path == '/genealogy/persons') {
          return jsonResponse({'items': []});
        }
        if (request.url.path == '/chat/conversations') {
          return jsonResponse([]);
        }
        if (request.url.path == '/notifications') {
          return jsonResponse({'items': [], 'unreadCount': 0});
        }
        if (request.url.path == '/profile/me') {
          return jsonResponse({
            'id': 'u-1',
            'personId': 'me',
            'onboarding': {
              'required': true,
              'completed': true,
              'familyStatus': 'LINKED',
            },
          });
        }
        if (request.url.path == '/genealogy/people/me') {
          return jsonResponse(_person('me', 'Hari Test', 'हरि काल्पनिक'));
        }
        return null;
      };
      await tester.pumpWidget(
        _shell(
          PersonSearchScreen(apiService: s.api),
          language: 'en',
        ),
      );
      await _settle(tester);

      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(nav.push(
        MaterialPageRoute<String>(
          builder: (_) => StartFamilyScreen(api: s.api),
        ),
      ));
      await _settle(tester);
      await tester.ensureVisible(find.byKey(const Key('family-name-skip-bottom')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('family-name-skip-bottom')));
      await _settle(tester);
      await tester.ensureVisible(find.byKey(const Key('photo-place-skip-bottom')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('photo-place-skip-bottom')));
      await _settle(tester);
      expect(s.made, isTrue);

      await tester.ensureVisible(find.byKey(const Key('first-people-finish')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('first-people-finish')));
      await _settle(tester, ticks: 20);

      // Should now be on the Tree tab inside PersonSearchScreen (with bottom bar).
      expect(find.byType(StartFamilyScreen), findsNothing);
      expect(find.byType(HeritageNavigation), findsOneWidget);
      expect(find.byType(ReadOnlyTreeScreen), findsOneWidget);
      final tree = tester.widget<ReadOnlyTreeScreen>(
        find.byType(ReadOnlyTreeScreen),
      );
      expect(tree.asTab, isTrue);

      // Back from Tree tab returns to Home tab.
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.byType(ReadOnlyTreeScreen), findsNothing);
      expect(find.byType(HeritageNavigation), findsOneWidget);
    });
  });

  group('Items 3 & 4: My relatives rename and slim icons', () {
    GenealogyApiService profileApi() => _mockApi((request) async {
          if (request.url.path == '/capabilities') {
            return jsonResponse({
              'familyCodes': true,
              'relativeInvites': true,
              'familiesStart': true,
              'familiesConnect': true,
            });
          }
          if (request.url.path == '/profile/me') {
            return jsonResponse({
              'id': 'u-1',
              'personId': 'me',
              'person': {
                'id': 'me',
                'primaryNameEnglish': 'Hari Test',
                'primaryNameNepali': 'हरि काल्पनिक',
              },
            });
          }
          if (request.url.path == '/genealogy/people/me') {
            return jsonResponse(_person('me', 'Hari Test', 'हरि काल्पनिक'));
          }
          if (request.url.path == '/our-roots') {
            return jsonResponse({});
          }
          return jsonResponse({'items': []});
        });

    testWidgets('profile tile is My relatives, group row is My family with subtitle & slim icon',
        (tester) async {
      _setViewport(tester, const Size(412, 915));
      await tester.pumpWidget(
        _shell(MemberAccountScreen(api: profileApi()), language: 'en'),
      );
      await _settle(tester);

      final relativesTile = find.byKey(const ValueKey('profile-family'));
      expect(
        find.descendant(of: relativesTile, matching: find.text('My relatives')),
        findsOneWidget,
      );

      final groupRow = find.byKey(const ValueKey('profile-family-group'));
      await tester.ensureVisible(groupRow);
      await tester.pump();
      expect(
        find.descendant(of: groupRow, matching: find.text('My family')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: groupRow,
          matching: find.text('Name, admins, connected families'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: groupRow, matching: find.byType(AppIcon)),
        findsWidgets,
      );
      final linkRow = tester.widget<LinkRow>(groupRow);
      expect(linkRow.glyph, isNotNull);
      expect(linkRow.icon, isNull);
      await picture(tester, '$_prefix-profile-en-dark');
    });

    testWidgets('MyFamilyScreen title is My relatives / मेरा नातेदार and Our roots uses AppIcon',
        (tester) async {
      _setViewport(tester, const Size(412, 915));
      await tester.pumpWidget(
        _shell(MyFamilyScreen(api: profileApi()), language: 'en'),
      );
      await _settle(tester);
      expect(find.text('My relatives'), findsOneWidget);
      final rootsTile = find.ancestor(
        of: find.text('Our roots'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: rootsTile, matching: find.byType(AppIcon)),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: rootsTile,
          matching: find.byIcon(Icons.menu_book_outlined),
        ),
        findsNothing,
      );
      await picture(tester, '$_prefix-relatives-en-dark');

      await tester.pumpWidget(
        _shell(MyFamilyScreen(api: profileApi()), language: 'ne'),
      );
      await _settle(tester);
      expect(find.text('मेरा नातेदार'), findsOneWidget);
    });

    testWidgets('Help add-relative button points to My relatives',
        (tester) async {
      final addRelative = helpGroups
          .expand((g) => g.items)
          .firstWhere((item) => item.id == 'add-relative');
      expect(addRelative.buttonEn, 'Open “My relatives”');
      expect(addRelative.buttonNe, '“मेरा नातेदार” खोल्नुहोस्');
    });

    testWidgets('FamilyGroupScreen title remains My family', (tester) async {
      _setViewport(tester, const Size(412, 915));
      final api = _mockApi((request) async {
        if (request.url.path == '/capabilities') {
          return jsonResponse({'familiesStart': true, 'familiesConnect': false});
        }
        if (request.url.path == '/families/mine') {
          return jsonResponse({'families': [], 'canStartFamily': true});
        }
        return jsonResponse({});
      });
      await tester.pumpWidget(_shell(FamilyGroupScreen(api: api)));
      await _settle(tester);
      expect(find.text('My family'), findsOneWidget);
    });
  });

  group('Item 5: sideways symmetric gaps with one-sided cut-out', () {
    void expectSymmetric(WidgetTester tester, Finder target, {required String name}) {
      final rect = tester.getRect(target);
      final leftGap = rect.left;
      final rightGap = _sidewaysSize.width - rect.right;
      expect(
        (leftGap - rightGap).abs(),
        lessThanOrEqualTo(1.0),
        reason: '$name should be symmetric sideways (left=$leftGap, right=$rightGap)',
      );
      expect(
        rightGap,
        greaterThanOrEqualTo(_sidewaysPadding.right),
        reason: '$name must stay clear of right cut-out',
      );
    }

    testWidgets('FamilyNameScreen step 1 is balanced sideways', (tester) async {
      _setViewport(tester, _sidewaysSize);
      await tester.pumpWidget(
        _shell(
          FamilyNameScreen(
            onContinue: (_) {},
            onSkip: () {},
            onBack: () {},
          ),
          padding: _sidewaysPadding,
        ),
      );
      await _settle(tester);
      await picture(tester, '$_prefix-start-step1-sideways-dark');
      expectSymmetric(
        tester,
        find.byKey(const Key('family-name-preview')),
        name: 'FamilyNameScreen',
      );
    });

    testWidgets('FamilyPhotoPlaceScreen step 2 is balanced sideways',
        (tester) async {
      _setViewport(tester, _sidewaysSize);
      await tester.pumpWidget(
        _shell(
          FamilyPhotoPlaceScreen(
            askPhoto: false,
            onContinue: (_, __) {},
            onSkip: () {},
            onBack: () {},
          ),
          padding: _sidewaysPadding,
        ),
      );
      await _settle(tester);
      await picture(tester, '$_prefix-start-step2-sideways-dark');
      expectSymmetric(
        tester,
        find.byKey(const Key('photo-place-continue')),
        name: 'FamilyPhotoPlaceScreen',
      );
    });

    testWidgets('ConnectAskScreen is balanced sideways', (tester) async {
      _setViewport(tester, _sidewaysSize);
      final api = _mockApi((_) async => jsonResponse({}));
      await tester.pumpWidget(
        _shell(
          ConnectAskScreen(
            api: api,
            activeFamily: Family.fromJson({
              'familyId': 'fam-1',
              'nameEnglish': 'Test Family',
              'nameNepali': 'काल्पनिक परिवार',
              'originPlace': 'Pokhara',
              'role': 'OWNER',
              'isActive': true,
              'personId': 'me',
              'peopleCount': 3,
              'memberCount': 2,
              'admins': [],
              'additionsCountAtOnce': false,
            }),
          ),
          padding: _sidewaysPadding,
        ),
      );
      await _settle(tester);
      await picture(tester, '$_prefix-connect-ask-sideways-dark');
      expectSymmetric(
        tester,
        find.byKey(const Key('connect-make-code')),
        name: 'ConnectAskScreen',
      );
    });
  });

  group('Item 6: compact Tree tab when height < 500', () {
    GenealogyApiService treeApi() => _mockApi((request) async {
          if (request.url.path == '/genealogy/people/me/tree') {
            return jsonResponse(_treeNode());
          }
          if (request.url.path == '/change-requests/waiting') {
            return jsonResponse({'items': []});
          }
          if (request.url.path.contains('/recorded-children')) {
            return jsonResponse({'childIds': []});
          }
          return jsonResponse({'items': []});
        });

    testWidgets('sideways 904x407 uses compact header without picture and round add button',
        (tester) async {
      _setViewport(tester, _sidewaysSize);
      await tester.pumpWidget(
        _shell(
          ReadOnlyTreeScreen(
            apiService: treeApi(),
            rootPersonId: 'me',
            myPersonId: 'me',
            asTab: true,
          ),
          padding: _sidewaysPadding,
        ),
      );
      await _settle(tester, ticks: 12);
      await picture(tester, '$_prefix-tree-sideways-dark');

      expect(find.byType(PageHeader), findsNothing);
      final viewer =
          tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      viewer.transformationController!.value = Matrix4.identity()
        ..translateByDouble(-600, -600, 0, 1);
      await _settle(tester, ticks: 6);
      final addBtn = find.byKey(const ValueKey('tree-add'));
      final findMeBtn = find.byKey(const ValueKey('tree-find-me'));
      expect(addBtn, findsOneWidget);
      expect(findMeBtn, findsOneWidget);
      final addRect = tester.getRect(addBtn);
      final findMeRect = tester.getRect(findMeBtn);
      // Round button beside Find me instead of wide full-width bar.
      expect(addRect.width, lessThan(80));
      expect((addRect.center.dy - findMeRect.center.dy).abs(), lessThan(4));
      expect(addRect.right, lessThanOrEqualTo(findMeRect.left));
    });

    testWidgets('upright 412x915 keeps compact PageHeader and round 56px Add relative FAB',
        (tester) async {
      _setViewport(tester, const Size(412, 915));
      await tester.pumpWidget(
        _shell(
          ReadOnlyTreeScreen(
            apiService: treeApi(),
            rootPersonId: 'me',
            myPersonId: 'me',
            asTab: true,
          ),
        ),
      );
      await _settle(tester, ticks: 12);
      expect(find.byType(PageHeader), findsOneWidget);
      final viewer =
          tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      viewer.transformationController!.value = Matrix4.identity()
        ..translateByDouble(-600, -600, 0, 1);
      await _settle(tester, ticks: 6);
      final addRect = tester.getRect(find.byKey(const ValueKey('tree-add')));
      final findMeRect =
          tester.getRect(find.byKey(const ValueKey('tree-find-me')));
      expect(addRect.width, 56);
      expect(addRect.height, 56);
      expect(findMeRect.bottom, lessThanOrEqualTo(addRect.top));
    });
  });

  group('Item 7: Close family loads in parallel', () {
    testWidgets('does not block form on loadActiveFamily and fetches parents in parallel',
        (tester) async {
      _setViewport(tester, const Size(412, 915));
      final capsCompleter = Completer<http.Response>();
      var inFlightParents = 0;
      var maxInFlightParents = 0;

      final api = _mockApi((request) async {
        final path = request.url.path;
        if (path == '/profile/me') {
          return jsonResponse({'id': 'u-1', 'personId': 'me'});
        }
        if (path == '/genealogy/people/me') {
          return jsonResponse({
            ..._person('me', 'Hari Test', 'हरि काल्पनिक'),
            'parents': [
              {
                'targetPersonId': 'f-1',
                'person': _person('f-1', 'Ram Test', 'राम काल्पनिक'),
              },
              {
                'targetPersonId': 'm-1',
                'person': _person('m-1', 'Gita Test', 'गीता काल्पनिक',
                    gender: 'FEMALE'),
              },
            ],
          });
        }
        if (path == '/genealogy/people/f-1' || path == '/genealogy/people/m-1') {
          inFlightParents++;
          if (inFlightParents > maxInFlightParents) {
            maxInFlightParents = inFlightParents;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
          inFlightParents--;
          return jsonResponse(_person(
            path.endsWith('f-1') ? 'f-1' : 'm-1',
            path.endsWith('f-1') ? 'Ram Test' : 'Gita Test',
            path.endsWith('f-1') ? 'राम काल्पनिक' : 'गीता काल्पनिक',
            gender: path.endsWith('f-1') ? 'MALE' : 'FEMALE',
          ));
        }
        if (path == '/capabilities') {
          return capsCompleter.future;
        }
        if (path == '/change-requests/waiting' ||
            path.startsWith('/change-requests')) {
          return jsonResponse({'items': []});
        }
        return jsonResponse({'items': []});
      });

      await tester.pumpWidget(_shell(AddCloseFamilyScreen(api: api, focus: 'f')));
      await _settle(tester, ticks: 12);

      // Form should be visible even though /capabilities has not answered yet.
      expect(find.byKey(const Key('family-known-f')), findsOneWidget);
      expect(maxInFlightParents, 2);

      capsCompleter.complete(jsonResponse({'familiesStart': true}));
      await _settle(tester);
    });
  });
}
