import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/account_deletion_screen.dart';
import 'package:kashyap_mobile/screens/authenticator_screen.dart';
import 'package:kashyap_mobile/screens/change_password_screen.dart';
import 'package:kashyap_mobile/screens/new_message_screen.dart';
import 'package:kashyap_mobile/screens/oem_battery_checklist_screen.dart';
import 'package:kashyap_mobile/screens/calendar_audience_picker.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/calendar_recurrence_screen.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/chat_group_management_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/chat_search_screen.dart';
import 'package:kashyap_mobile/screens/claim_profile_screen.dart';
import 'package:kashyap_mobile/screens/claim_status_screen.dart';
import 'package:kashyap_mobile/screens/comment_cases_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/events/calendar_event_history_screen.dart';
import 'package:kashyap_mobile/screens/member_disputes_screen.dart';
import 'package:kashyap_mobile/screens/cultural_content_screen.dart';
import 'package:kashyap_mobile/screens/device_sessions_screen.dart';
import 'package:kashyap_mobile/screens/event_card_preview_sheet.dart';
import 'package:kashyap_mobile/screens/family_book_screen.dart';
import 'package:kashyap_mobile/screens/follow_manager_screen.dart';
import 'package:kashyap_mobile/screens/household_map_screen.dart';
import 'package:kashyap_mobile/screens/kinship_path_sheet.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/memorial/memorial_form.dart';
import 'package:kashyap_mobile/screens/memorial/memorial_page.dart';
import 'package:kashyap_mobile/screens/memorial/shraddha_card.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_claims_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/my_requests_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/notification_settings_screen.dart';
import 'package:kashyap_mobile/screens/official_notices_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/our_roots_editor.dart';
import 'package:kashyap_mobile/screens/our_roots_screen.dart';
import 'package:kashyap_mobile/screens/write_article_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_invitation_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/policy_acknowledgements_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/services/article_writing.dart';
import 'package:kashyap_mobile/services/our_roots.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/appearance.dart';
import 'package:kashyap_mobile/widgets/family_date_picker.dart';
import 'package:kashyap_mobile/widgets/family_visibility_choice.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/look/event_share_card.dart';
import 'package:kashyap_mobile/widgets/person_finder.dart';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/services/oem_battery_service.dart';
import 'package:kashyap_mobile/services/review_features.dart';

import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'support/fake_voice_audio.dart';
import 'support/book_families.dart';
import 'support/gallery_api.dart';
import 'support/our_roots_api.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

const _snapshotDir = String.fromEnvironment('UI_SNAPSHOT_DIR');
const _captureKey = Key('gallery-capture');
const _phoneSize = Size(390, 844);
const _largePhoneSize = Size(360, 740);

/// `--dart-define=GALLERY_DARK=true` draws every shot in the dark theme, and
/// `GALLERY_SMALL=true` on a 320 px phone with text at twice the size.
const _dark = bool.fromEnvironment('GALLERY_DARK');
const _small = bool.fromEnvironment('GALLERY_SMALL');

Future<void> _loadGalleryFonts() async {
  await (FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
      .load();
  await (FontLoader('Mukta')
        ..addFont(rootBundle.load('assets/fonts/Mukta-Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-Medium.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-SemiBold.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-Bold.ttf')))
      .load();
  await (FontLoader('NotoSansDevanagari')
        ..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari.ttf')))
      .load();
}

Widget _galleryShell(
  Widget screen, {
  required Locale locale,
  double textScale = 1.0,
}) =>
    RepaintBoundary(
      key: _captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.theme,
        darkTheme: AppTheme.dark,
        themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) {
          final page = MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(_small ? 2 : textScale),
              disableAnimations: true,
            ),
            child: ReadingScope(child: child!),
          );
          // Only the dark set shows the Appearance choice, so the light set
          // stays comparable with earlier pictures.
          return _dark
              ? AppearanceScope(
                  mode: ThemeMode.dark, onSelected: (_) {}, child: page)
              : page;
        },
        home: screen,
      ),
    );

void _setSurface(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _precacheAssets(
  WidgetTester tester,
  List<String> assetPaths,
) async {
  if (assetPaths.isEmpty) {
    return;
  }
  final context = tester.element(find.byType(MaterialApp).first);
  await tester.runAsync(() async {
    for (final path in assetPaths) {
      await precacheImage(AssetImage(path), context);
    }
  });
}

Future<void> _capture(WidgetTester tester, String fileName) async {
  if (_snapshotDir.isEmpty) {
    return;
  }
  await tester.pumpAndSettle();
  // Pictures that came from the server are decoded outside the test clock.
  final memory = tester
      .widgetList<Image>(find.byType(Image))
      .where((image) =>
          image.image is MemoryImage || image.image is ResizeImage)
      .toList();
  if (memory.isNotEmpty) {
    final context = tester.element(find.byType(MaterialApp).first);
    await tester.runAsync(() async {
      for (final image in memory) {
        await precacheImage(image.image, context);
      }
    });
    await tester.pumpAndSettle();
  }
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_snapshotDir).create(recursive: true);
    await File('$_snapshotDir/$fileName.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Future<void> _tapTab(WidgetTester tester, String label) async {
  final target = find.descendant(
    of: find.byType(HeritageNavigation),
    matching: find.text(label),
  );
  await tester.tap(target);
  await tester.pumpAndSettle();
}

String _tabLabel(String code, String en, String ne) => code == 'ne' ? ne : en;

void _registerShot({
  required String name,
  required String code,
  required Future<void> Function(
    WidgetTester tester,
    GalleryFixture fixture,
    GalleryApi api,
  ) draw,
  GalleryHomeScenario homeScenario = GalleryHomeScenario.birthdayTomorrow,
  bool signedIn = true,
  Size size = _phoneSize,
  double textScale = 1.0,
  String suffix = '',
}) {
  final fileName = '$name-$code$suffix';
  testWidgets('gallery $fileName', (tester) async {
    _setSurface(tester, _small ? const Size(320, 700) : size);
    final fixture = GalleryFixture(
      nepali: code == 'ne',
      homeScenario: homeScenario,
    );
    final api = GalleryApi(fixture: fixture, signedIn: signedIn);
    addTearDown(api.dispose);
    // Tests paint every shadow as a solid black outline; a phone does not.
    debugDisableShadows = false;
    try {
      await draw(tester, fixture, api);
      await _capture(tester, fileName);
      await _unmount(tester);
    } finally {
      debugDisableShadows = true;
    }
  });
}

/// Sign-in needs an invite here, so the invite page offers email invites.
class _EnforcedGalleryApi extends GalleryApi {
  _EnforcedGalleryApi({required super.fixture});

  @override
  Future<Capabilities> capabilities() async => const Capabilities(
      bsConversionApproved: true, accessInvitesEnforced: true);
}

/// The gallery answers with family codes turned on, for a linked or new member.
class _CodeGalleryApi extends GalleryApi {
  _CodeGalleryApi({required super.fixture, required this.linked});

  final bool linked;

  @override
  Future<Capabilities> capabilities() async =>
      const Capabilities(bsConversionApproved: true, familyCodes: true);

  @override
  Future<Map<String, dynamic>> getMyProfile() async => {
        ...await super.getMyProfile(),
        if (!linked) 'personId': null,
      };

  @override
  Future<dynamic> requestJson(String path,
      {String method = 'GET',
      Map<String, dynamic>? data,
      String? boundAccountId}) async {
    const item = {
      'id': 'code-1',
      'expiresAt': '2027-01-07T06:00:00.000Z',
      'useCount': 2,
    };
    if (path == '/genealogy/family-codes/redeem') return {'redeemed': true};
    if (path == '/genealogy/family-codes/mine') {
      return {
        'items': [item]
      };
    }
    if (path == '/genealogy/family-codes') {
      return {...item, 'useCount': 0, 'code': 'ABCD-2345'};
    }
    return super.requestJson(path,
        method: method, data: data, boundAccountId: boundAccountId);
  }
}

/// The server with remembrance days on. Made-up names, days and places.
class _ShraddhaGalleryApi extends GalleryApi {
  _ShraddhaGalleryApi({required super.fixture, this.given = true});

  final bool given;

  @override
  Future<Capabilities> capabilities() async =>
      const Capabilities(bsConversionApproved: true, shraddhaReminders: true);

  @override
  Future<dynamic> requestJson(String path,
      {String method = 'GET',
      Map<String, dynamic>? data,
      String? boundAccountId}) async {
    final day = <String, dynamic>{
      'id': 'day-1',
      'version': 1,
      'calendar': 'BS',
      'dateBs': '2083-09-14',
      'dateAd': '2026-12-29',
      'daysAway': 5,
      'time': '10:30',
      'place': fixture.nepali ? 'पाटनको घर' : 'The house in Patan',
      'note': fixture.nepali
          ? 'आउन सक्नेहरू बिहानै आउनुहोला।'
          : 'Those who can, please come in the morning.',
      'audience': 'RELATIVES',
      'myReply': 'GOING',
      'canReply': true,
      'replies': {'going': 6, 'maybe': 2, 'declined': 1},
      'personId': GalleryFixture.bishnuPersonId,
      'displayNameNepali': 'विष्णु अधिकारी',
      'displayNameEnglish': 'Bishnu Adhikari',
    };
    if (path == '/life/shraddha/upcoming') {
      return {
        'enabled': true,
        'items': [if (given) day]
      };
    }
    if (path.startsWith('/life/shraddha/')) {
      return {
        'available': true,
        'remember': true,
        'canManage': true,
        'waiting': !given,
        'day': given ? day : null,
      };
    }
    return super.requestJson(path,
        method: method, data: data, boundAccountId: boundAccountId);
  }
}

/// A big family: parts are folded, and one distant relative is a name only.
class _FoldedTreeApi extends GalleryApi {
  _FoldedTreeApi({required super.fixture});

  @override
  Future<TreeNode> getTree(String personId,
      {int ancestors = 2, int descendants = 2}) async {
    TreeNode person(String id, String ne, String en, int generation,
            {int? up,
            int? down,
            bool nameOnly = false,
            List<TreeNode> ancestors = const [],
            List<TreeNode> spouses = const [],
            List<TreeNode> children = const []}) =>
        TreeNode(
            id: id,
            nameNepali: ne,
            nameEnglish: en,
            gender: Gender.other,
            livingStatus: LivingStatus.living,
            generation: generation,
            nameOnly: nameOnly,
            ancestors: ancestors,
            spouses: spouses,
            children: children,
            hasMoreAncestors: (up ?? 0) > 0,
            hasMoreDescendants: (down ?? 0) > 0,
            hiddenAncestors: up,
            hiddenChildren: down);
    return person('p-maya', 'माया शर्मा', 'Maya Sharma', 6, ancestors: [
      person('p-hari', 'हरि शर्मा', 'Hari Sharma', 5, up: 2, down: 3),
      person('p-sita', 'सीता शर्मा', 'Sita Sharma', 5, up: 2),
    ], spouses: [
      person('p-anil', 'अनिल अधिकारी', 'Anil Adhikari', 6, up: 2),
    ], children: [
      person('p-nisha', 'निशा अधिकारी', 'Nisha Adhikari', 7, down: 12),
      person('p-far', 'काल्पनिक टाढाको नातेदार', 'Fictional Distant Relative', 7,
          nameOnly: true),
    ]);
  }
}

void main() {
  if (_snapshotDir.isEmpty) {
    test(
      'look gallery skipped when UI_SNAPSHOT_DIR is empty',
      () {},
      skip: true,
    );
    return;
  }

  setUpAll(_loadGalleryFonts);

  for (final code in const ['en', 'ne']) {
    final locale = Locale(code);

    for (final (shotName, scenario) in const [
      ('70-home-feed-normal', GalleryHomeScenario.feedNormal),
      ('71-home-feed-few', GalleryHomeScenario.feedFewRelatives),
      ('72-home-feed-quiet', GalleryHomeScenario.feedNothingHappening),
      ('73-home-feed-new', GalleryHomeScenario.feedNewUser),
      ('74-home-feed-weak', GalleryHomeScenario.feedWeakInternet),
    ]) {
      _registerShot(
        name: shotName,
        code: code,
        homeScenario: scenario,
        draw: (tester, fixture, api) async {
          if (scenario == GalleryHomeScenario.feedWeakInternet) {
            await api.getMyProfile();
            await api.getCalendarEvents();
            await api.requestJson('/genealogy/people/${GalleryFixture.mePersonId}');
            await api.requestJson('/genealogy/link-requests');
            await api.requestJson('/community/posts?limit=10');
            await api.requestJson('/notifications/broadcasts');
            await api.requestJson('/cultural/content/published');
            fixture.offline = true;
          }
          await tester.pumpWidget(
            _galleryShell(
              PersonSearchScreen(
                apiService: api,
                onLanguageSelected: (_) {},
                onEnablePush: () async => true,
              ),
              locale: locale,
            ),
          );
          await _precacheAssets(tester, const ['assets/heritage/temple.jpg']);
        },
      );
    }

    _registerShot(
      name: '70b-home-feed-normal-scrolled',
      code: code,
      homeScenario: GalleryHomeScenario.feedNormal,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonSearchScreen(
              apiService: api,
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await _precacheAssets(tester, const ['assets/heritage/temple.jpg']);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -680));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '01-welcome',
      code: code,
      signedIn: false,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            SignInScreen(
              apiService: api,
              onSignedIn: () {},
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await _precacheAssets(tester, const ['assets/heritage/window.jpg']);
      },
    );

    _registerShot(
      name: '01b-password-sign-in',
      code: code,
      signedIn: false,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(
          SignInScreen(
            apiService: api,
            passwordSignIn: true,
            onSignedIn: () {},
            onLanguageSelected: (_) {},
          ),
          locale: locale,
        ));
        await _precacheAssets(tester, const ['assets/heritage/window.jpg']);
      },
    );

    _registerShot(
      name: '01c-forgot-password',
      code: code,
      signedIn: false,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(
          SignInScreen(
            apiService: api,
            passwordSignIn: true,
            onSignedIn: () {},
            onLanguageSelected: (_) {},
          ),
          locale: locale,
        ));
        await _precacheAssets(tester, const ['assets/heritage/window.jpg']);
        await tester.tap(find.byKey(const Key('sign-in-forgot')));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '01d-wrong-code',
      code: code,
      signedIn: false,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(
          SignInScreen(
            apiService: api,
            passwordSignIn: true,
            onSignedIn: () {},
            onLanguageSelected: (_) {},
          ),
          locale: locale,
        ));
        await _precacheAssets(tester, const ['assets/heritage/window.jpg']);
        final forgot = find.byKey(const Key('sign-in-forgot'));
        await tester.ensureVisible(forgot);
        await tester.tap(forgot);
        await tester.pumpAndSettle();
        final email = find.byKey(const Key('sign-in-email'));
        await tester.ensureVisible(email);
        await tester.enterText(email, 'maya@example.com');
        final submit = find.byKey(const Key('sign-in-submit'));
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        final codeField = find.byKey(const Key('sign-in-code'));
        await tester.ensureVisible(codeField);
        await tester.enterText(codeField, '123456');
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '02-sign-in-code',
      code: code,
      signedIn: false,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            SignInScreen(
              apiService: api,
              onSignedIn: () {},
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        final emailMethod = find.byKey(const Key('sign-in-email-method'));
        if (emailMethod.evaluate().isNotEmpty) {
          await tester.ensureVisible(emailMethod);
          await tester.tap(emailMethod);
          await tester.pumpAndSettle();
        }
        final email = find.byKey(const Key('sign-in-email'));
        await tester.ensureVisible(email);
        await tester.enterText(
          email,
          'maya.adhikari@example.com',
        );
        final submit = find.byKey(const Key('sign-in-submit'));
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '03-setup-photo',
      code: code,
      draw: (tester, fixture, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonalProfileOnboarding(
              api: api,
              profile: fixture.onboardingProfile,
              onCompleted: (_) {},
              onSignOut: () async {},
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        final next = find.byKey(const Key('onboarding-next'));
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '62-setup-birth',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(
            PersonalProfileOnboarding(
              api: api,
              profile: const {
                'personalProfile': {'fullName': 'Maya Adhikari'}
              },
              onCompleted: (_) {},
              onSignOut: () async {},
              onLanguageSelected: (_) {},
            ),
            locale: locale));
        await tester.pumpAndSettle();
        final next = find.byKey(const Key('onboarding-next'));
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('onboarding-birth')), '20400514');
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '04-home-birthday',
      code: code,
      homeScenario: GalleryHomeScenario.birthdayTomorrow,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonSearchScreen(
              apiService: api,
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await _precacheAssets(tester, const ['assets/heritage/temple.jpg']);
      },
    );

    _registerShot(
      name: '05-home-event',
      code: code,
      homeScenario: GalleryHomeScenario.quietEvent,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonSearchScreen(
              apiService: api,
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await _precacheAssets(tester, const ['assets/heritage/temple.jpg']);
      },
    );

    _registerShot(
      name: '06-home-empty',
      code: code,
      homeScenario: GalleryHomeScenario.empty,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonSearchScreen(
              apiService: api,
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await _precacheAssets(tester, const ['assets/heritage/temple.jpg']);
      },
    );

    _registerShot(
      name: '07-events-upcoming',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonSearchScreen(
              apiService: api,
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        await _tapTab(tester, _tabLabel(code, 'Events', 'कार्यक्रम'));
      },
    );

    _registerShot(
      name: '08-events-calendar',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonSearchScreen(
              apiService: api,
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        await _tapTab(tester, _tabLabel(code, 'Events', 'कार्यक्रम'));
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('events-view-switch')),
            matching: find.text(_tabLabel(code, 'Calendar', 'पात्रो')),
          ),
        );
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '09-event-page',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            CalendarEventDetailScreen(
              api: api,
              eventId: GalleryFixture.gatheringEventId,
            ),
            locale: locale,
          ),
        );
      },
    );

    _registerShot(
      name: '10-create-event',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            CalendarEventsScreen(apiService: api),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('calendar-add')));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '58-invite',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(CalendarAudiencePicker(api: api),
            locale: locale));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('audience-check')));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '59-invite-people',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(CalendarAudiencePicker(api: api),
            locale: locale));
        await tester.pumpAndSettle();
        final audiencePeople = find.byKey(const ValueKey('audience-PEOPLE'));
        await tester.ensureVisible(audiencePeople);
        // With large words the choice is taller than the room above the
        // bottom panel; a finger touches its first line, not its middle.
        await tester.tap(find
            .descendant(of: audiencePeople, matching: find.byType(Text))
            .first);
        await tester.pumpAndSettle();
        final finder = find.byKey(const Key('person-finder'));
        // With large words the box is below what a lazy list has built.
        await tester.scrollUntilVisible(finder, 200,
            scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(finder);
        await tester.enterText(finder, 'Adhikari');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        final firstPerson = find
            .descendant(
                of: find.byType(PersonFinder), matching: find.byType(ListTile))
            .first;
        await Scrollable.ensureVisible(tester.element(firstPerson),
            alignment: 0.2);
        await tester.pumpAndSettle();
        await tester.tap(firstPerson);
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '11-share-card',
      code: code,
      draw: (tester, fixture, _) async {
        await tester.pumpWidget(
          _galleryShell(
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    key: const Key('open-share-card'),
                    onPressed: () {
                      showEventCardPreview(
                        context,
                        event: fixture.gatheringEvent,
                      );
                    },
                    child: const Text('Preview'),
                  ),
                ),
              ),
            ),
            locale: locale,
          ),
        );
        await _precacheAssets(tester, const [eventCardHeroAsset]);
        await tester.tap(find.byKey(const Key('open-share-card')));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '60-event-saved',
      code: code,
      draw: (tester, fixture, _) async {
        await tester.pumpWidget(_galleryShell(
            Scaffold(
                body: EventCardPreviewSheet(
                    event: fixture.gatheringEvent, justSaved: true)),
            locale: locale));
        await _precacheAssets(tester, const [eventCardHeroAsset]);
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '61-edit-event',
      code: code,
      draw: (tester, fixture, api) async {
        await tester.pumpWidget(_galleryShell(
            Builder(
                builder: (context) => Scaffold(
                    body: Center(
                        child: TextButton(
                            key: const Key('open-edit'),
                            onPressed: () => manageCalendarEvent(
                                context, api, {
                              ...fixture.gatheringEvent,
                              'eventType': 'GENERAL_EVENT',
                            }),
                            child: const Text('Edit'))))),
            locale: locale));
        await tester.tap(find.byKey(const Key('open-edit')));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '63-wrong-link',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(
            MemberDisputesScreen(
                api: api, personId: GalleryFixture.bishnuPersonId),
            locale: locale));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '12-family-tree',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonSearchScreen(
              apiService: api,
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        await _tapTab(tester, _tabLabel(code, 'Tree', 'वंशवृक्ष'));
      },
    );

    _registerShot(
      name: '13-person-page',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonDetailScreen(
              personId: GalleryFixture.hariPersonId,
              apiService: api,
              viewerPersonId: GalleryFixture.mePersonId,
            ),
            locale: locale,
          ),
        );
      },
    );

    _registerShot(
      name: '14-deceased-person',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonDetailScreen(
              personId: GalleryFixture.bishnuPersonId,
              apiService: api,
              viewerPersonId: GalleryFixture.mePersonId,
            ),
            locale: locale,
          ),
        );
      },
    );

    _registerShot(
      name: '27-how-related',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(Scaffold(
              body: KinshipPathSheet(
                  api: api,
                  targetPersonId: 'p-devi',
                  targetDisplayName: _tabLabel(code, 'Devi Adhikari', 'देवी अधिकारी'),
                  onOpenFamilyConnections: () {})), locale: locale));
      },
    );

    _registerShot(
      name: '28-comments',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(CommunityCommentsScreen(api: api, post: {
              'id': 'post-1',
              'title': _tabLabel(code, 'Old Bhaktapur photos', 'भक्तपुर घरका पुराना तस्बिर'),
              'commentsEnabled': true,
              'moderationStatus': 'PUBLISHED',
            }), locale: locale));
      },
    );

    _registerShot(
      name: '29-settings',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(SettingsScreen(api: api), locale: locale));
      },
    );

    _registerShot(
      name: '30-change-request',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(ChangeRequestScreen(
                personId: GalleryFixture.hariPersonId,
                personName: _tabLabel(code, 'Hari Adhikari', 'हरि अधिकारी'),
                apiService: api), locale: locale));
      },
    );

    _registerShot(
      name: '31-add-relative',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(LinkRequestCreateScreen(api: api, ownPersonId: GalleryFixture.mePersonId), locale: locale));
      },
    );

    // Screens reached from the menu, a profile or Settings.
    final more = <String, Widget Function(GalleryFixture, GalleryApi)>{
      '40-claim-profile': (_, api) => ClaimProfileScreen(
          personId: GalleryFixture.hariPersonId,
          personName: _tabLabel(code, 'Hari Adhikari', 'हरि अधिकारी'),
          apiService: api),
      '41-my-requests': (_, api) => MyRequestsScreen(api: api),
      '41b-my-family': (_, api) => MyFamilyScreen(api: api),
      '42-my-claims': (_, api) => MyClaimsScreen(api: api),
      '43-my-changes': (_, api) => MyChangeRequestsScreen(api: api),
      '44-devices': (_, api) => DeviceSessionsScreen(apiService: api),
      '45-delete-account': (_, api) => AccountDeletionScreen(api: api),
      '46-following': (_, api) => FollowManagerScreen(apiService: api),
      '47-notices': (_, api) => OfficialNoticesScreen(apiService: api),
      '48-localities': (_, api) => HouseholdMapScreen(apiService: api),
      '49-new-group': (_, api) => PrivateChatGroupDialog(api: api),
      '51-repeating-events': (_, api) => CalendarRecurrenceScreen(api: api),
      '53-person-invitation': (_, api) => PersonInvitationScreen(api: api),
      '54-culture': (_, api) => CulturalContentScreen(apiService: api),
      '55-new-post': (_, api) => CommunityPostEditor(api: api),
      // Also drawn alone: at 2x text the navigation hides its labels.
      '15b-community-feed': (_, api) => CommunityScreen(apiService: api),
      '56-family-step': (_, api) =>
          FamilyStep(api: api, canAddChild: true, onDone: () {}),
      '57-policies': (_, api) => PolicyAcknowledgementsScreen(api: api),
      '80-claim-status': (_, api) =>
          ClaimStatusScreen(claimId: 'claim-corr-1', api: api),
      '81-comment-cases': (_, api) =>
          CommentCasesScreen(api: api, postId: 'post-1'),
      '82-event-history': (_, api) => CalendarEventHistoryScreen(
          api: api, eventId: GalleryFixture.gatheringEventId),
      '83-chat-group-info': (_, api) => ChatGroupManagementScreen(
          api: api, conversationId: GalleryFixture.groupConversationId),
    };
    for (final entry in more.entries) {
      _registerShot(
        name: entry.key,
        code: code,
        draw: (tester, fixture, api) async => tester.pumpWidget(
            _galleryShell(entry.value(fixture, api), locale: locale)),
      );
    }

    // OUR-ROOTS: every state of the page, then the page where one writes.
    for (final scene in RootsScene.values) {
      for (final part in const [0, 1, 2]) {
        if (part > 0 && scene == RootsScene.failing) continue;
        _registerShot(
          name: '90-roots-${scene.name}-$part',
          code: code,
          draw: (tester, fixture, _) async {
            final api = OurRootsApi(fixture: fixture, scene: scene);
            addTearDown(api.dispose);
            await tester.pumpWidget(
                _galleryShell(OurRootsScreen(api: api), locale: locale));
            await _precacheAssets(
                tester, const ['assets/heritage/temple.jpg']);
            await tester.pumpAndSettle();
            for (var i = 0; i < part; i++) {
              await tester.drag(find.byType(ListView), const Offset(0, -600));
              await tester.pumpAndSettle();
            }
          },
        );
      }
    }
    _registerShot(
      name: '91-roots-write',
      code: code,
      draw: (tester, fixture, _) async {
        final api = OurRootsApi(fixture: fixture);
        addTearDown(api.dispose);
        final roots = OurRoots.parse(await api.requestJson('/our-roots'));
        await tester.pumpWidget(_galleryShell(
            RootsTextEditor(
                api: api, topic: RootsTopic.kuldevta, vansha: roots.vansha!),
            locale: locale));
      },
    );
    _registerShot(
      name: '92-roots-gotra',
      code: code,
      draw: (tester, fixture, _) async {
        final api = OurRootsApi(fixture: fixture, scene: RootsScene.empty);
        addTearDown(api.dispose);
        await tester.pumpWidget(
            _galleryShell(OurRootsScreen(api: api), locale: locale));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('roots-ask-gotra')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('roots-ask-gotra')));
      },
    );

    _registerShot(
      name: '98-article-home-card',
      code: code,
      draw: (tester, fixture, _) async {
        final api = OurRootsApi(fixture: fixture)
          ..picture = File('assets/heritage/temple.jpg').readAsBytesSync();
        addTearDown(api.dispose);
        final articles =
            learnArticles(await api.requestJson(publishedArticlesPath));
        await tester.pumpWidget(_galleryShell(
            Scaffold(
                body: SafeArea(
                    child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                  for (final article in articles)
                    HomeCultureCard(
                        api: api, article: article, onRead: () {}),
                ]))),
            locale: locale));
      },
    );

    // ARTICLE-PHOTOS: the rows, an open article, and one that did not load.
    for (final (name, title, photo) in const [
      ('93-articles', null, 'temple'),
      ('94-article-wide', 'learn-gotra', 'temple'),
      ('95-article-tall', 'learn-gotra', 'window'),
      ('96-article-failed', 'learn-gotra', null),
      ('97-article-none', 'learn-dashain', 'temple'),
    ]) {
      _registerShot(
        name: name,
        code: code,
        draw: (tester, fixture, _) async {
          final api = OurRootsApi(fixture: fixture);
          if (photo != null) {
            api.picture =
                File('assets/heritage/$photo.jpg').readAsBytesSync();
          }
          addTearDown(api.dispose);
          await tester.pumpWidget(_galleryShell(
              CulturalContentScreen(apiService: api),
              locale: locale));
          await tester.pumpAndSettle();
          if (title != null) {
            await tester.ensureVisible(find.byKey(ValueKey('culture-$title')));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(ValueKey('culture-$title')));
          }
        },
      );
    }

    _registerShot(
      name: '99-article-writer-learn',
      code: code,
      draw: (tester, fixture, _) async {
        final api = OurRootsApi(fixture: fixture)
          ..writesArticles = true
          ..picture = File('assets/heritage/temple.jpg').readAsBytesSync();
        api.myArticles = [
          api.myArticle('back',
              note: code == 'ne' ? 'कुन साल हो, थप्नुहोस्।' : 'Please add the year.')
        ];
        addTearDown(api.dispose);
        await tester.pumpWidget(_galleryShell(
            OurRootsScreen(api: api, learnFirst: true),
            locale: locale));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView).first, const Offset(0, -260));
      },
    );
    for (final (name, down) in const [
      ('99b-article-write', false),
      ('99c-article-write-end', true),
    ]) {
      _registerShot(
        name: name,
        code: code,
        draw: (tester, fixture, _) async {
          final api = OurRootsApi(fixture: fixture);
          addTearDown(api.dispose);
          await tester.pumpWidget(_galleryShell(
              WriteArticleScreen(
                  api: api,
                  old: down
                      ? MyArticle.tryParse(api.myArticle('back', picture: 'photo'))
                      : null),
              locale: locale));
          await tester.pumpAndSettle();
          if (down) {
            await tester.ensureVisible(find.byKey(const Key('article-send')));
          }
        },
      );
    }

    // JOIN-CODE: family codes.
    _registerShot(
      name: '70-new-member-code',
      code: code,
      draw: (tester, fixture, _) async {
        final api = _CodeGalleryApi(fixture: fixture, linked: false);
        addTearDown(api.dispose);
        await tester.pumpWidget(_galleryShell(
            FamilyStep(api: api, canAddChild: false, onDone: () {}),
            locale: locale));
      },
    );
    _registerShot(
      name: '71-nobody-found-code',
      code: code,
      draw: (tester, fixture, _) async {
        final api = _CodeGalleryApi(fixture: fixture, linked: false);
        addTearDown(api.dispose);
        await tester.pumpWidget(_galleryShell(
            LinkRequestCreateScreen(api: api, ownPersonId: null),
            locale: locale));
        await tester.enterText(find.byKey(const Key('link-search')), 'zzzz');
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
    _registerShot(
      name: '72-code-accepted',
      code: code,
      draw: (tester, fixture, _) async {
        final api = _CodeGalleryApi(fixture: fixture, linked: false);
        addTearDown(api.dispose);
        await tester.pumpWidget(_galleryShell(
            FamilyStep(api: api, canAddChild: false, onDone: () {}),
            locale: locale));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('family-code-input')), 'ABCD-2345');
        await tester.ensureVisible(find.byKey(const Key('family-code-use')));
        await tester.tap(find.byKey(const Key('family-code-use')));
      },
    );
    _registerShot(
      name: '73-invite-code',
      code: code,
      draw: (tester, fixture, _) async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            inviteShareChannel, (_) async => true);
        final api = _CodeGalleryApi(fixture: fixture, linked: true);
        addTearDown(api.dispose);
        await tester.pumpWidget(
            _galleryShell(AccessInviteScreen(api: api), locale: locale));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('access-invite-share')));
      },
    );
    _registerShot(
      name: '74-my-family-codes',
      code: code,
      draw: (tester, fixture, _) async {
        final api = _CodeGalleryApi(fixture: fixture, linked: true);
        addTearDown(api.dispose);
        await tester.pumpWidget(
            _galleryShell(AccessInviteScreen(api: api), locale: locale));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
            find.byKey(const Key('family-code-cancel-code-1')), 300,
            scrollable: find.byType(Scrollable).first);
      },
    );

    for (final open in [false, true]) {
      _registerShot(
        name: open ? '34-event-photo' : '33-event-album',
        code: code,
        draw: (tester, fixture, api) async {
          fixture.eventPhotos = [
            for (final name in ['window', 'temple'])
              File('assets/heritage/$name.jpg').readAsBytesSync(),
          ];
          await tester.pumpWidget(
            _galleryShell(
              CalendarEventDetailScreen(
                  api: api, eventId: GalleryFixture.gatheringEventId),
              locale: locale,
            ),
          );
          await tester.pumpAndSettle();
          final tile = find.byKey(const ValueKey('event-photo-tile-1'));
          await tester.scrollUntilVisible(tile, 200,
              scrollable: find.byType(Scrollable).first);
          await tester.pumpAndSettle();
          if (open) await tester.tap(tile);
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(milliseconds: 300));
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 300)));
          }
          await tester.pump(const Duration(milliseconds: 300));
        },
      );
    }

    for (final (name, size, scale) in const [
      ('44-event-roster-card', _phoneSize, 1.0),
      ('45-event-roster', _phoneSize, 1.0),
      ('46-event-roster-small', Size(320, 640), 2.0),
      ('47-event-roster-card-small', Size(320, 640), 2.0),
    ]) {
      _registerShot(
        name: name,
        code: code,
        size: size,
        textScale: scale,
        draw: (tester, _, api) async {
          await tester.pumpWidget(
            _galleryShell(
              CalendarEventDetailScreen(
                  api: api, eventId: GalleryFixture.gatheringEventId),
              locale: locale,
              textScale: scale,
            ),
          );
          await tester.pumpAndSettle();
          final card = find.byKey(const ValueKey('detail-roster'));
          await tester.scrollUntilVisible(card, 120,
              scrollable: find.byType(Scrollable).first);
          await tester.ensureVisible(card);
          await tester.pumpAndSettle();
          if (!name.contains('card')) await tester.tap(card);
          await tester.pumpAndSettle();
        },
      );
    }

    _registerShot(
      name: '32-notification-settings',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(NotificationSettingsScreen(apiService: api), locale: locale));
      },
    );

    _registerShot(
      name: '25-date-picker',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    key: const Key('open-picker'),
                    onPressed: () => showFamilyDatePicker(
                      context,
                      initial: DateTime.utc(2027, 1, 2),
                      first: DateTime.utc(2026, 12, 24),
                      last: DateTime.utc(2030, 1, 1),
                    ),
                    child: const Text('·'),
                  ),
                ),
              ),
            ),
            locale: locale,
          ),
        );
        await tester.tap(find.byKey(const Key('open-picker')));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '26-tree-picture',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            ReadOnlyTreeScreen(
              rootPersonId: GalleryFixture.mePersonId,
              apiService: api,
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tree-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tree-share')));
        // In dark the tree is redrawn light before it is photographed.
        for (var i = 0; i < 4; i++) {
          await tester.pump();
          await tester.runAsync(() =>
              Future<void>.delayed(const Duration(milliseconds: 200)));
        }
        await tester.pumpAndSettle();
      },
    );

    for (final (suffix, size, scale) in [
      ('', _phoneSize, 1.0),
      ('-large-text', const Size(320, 700), 2.0),
    ]) {
      _registerShot(
        name: '27-family-book',
        code: code,
        size: size,
        textScale: scale,
        suffix: suffix,
        draw: (tester, _, __) async {
          await tester.pumpWidget(
            _galleryShell(
              FamilyBookScreen(
                apiService: BookApi(largeFamily()),
                focusId: 'p0',
                loaderPause: Duration.zero,
                now: DateTime.utc(2026, 12, 24, 12),
              ),
              locale: locale,
              textScale: scale,
            ),
          );
          await tester.pumpAndSettle();
        },
      );
      _registerShot(
        name: '28-tree-with-book',
        code: code,
        size: size,
        textScale: scale,
        suffix: suffix,
        draw: (tester, _, api) async {
          await tester.pumpWidget(
            _galleryShell(
              ReadOnlyTreeScreen(
                rootPersonId: GalleryFixture.mePersonId,
                apiService: api,
              ),
              locale: locale,
              textScale: scale,
            ),
          );
          await tester.pumpAndSettle();
        },
      );
      _registerShot(
        name: '29-tree-add-relative',
        code: code,
        size: size,
        textScale: scale,
        suffix: suffix,
        draw: (tester, _, api) async {
          await tester.pumpWidget(
            _galleryShell(
              ReadOnlyTreeScreen(
                rootPersonId: GalleryFixture.mePersonId,
                apiService: api,
              ),
              locale: locale,
              textScale: scale,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('tree-add')));
          await tester.pumpAndSettle();
        },
      );
    }

    _registerShot(
      name: '23-memorial-page',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            MemorialPage(
              api: api,
              personId: GalleryFixture.bishnuPersonId,
              name: _tabLabel(code, 'Bishnu Adhikari', 'विष्णु अधिकारी'),
            ),
            locale: locale,
          ),
        );
      },
    );

    _registerShot(
      name: '24-memorial-form',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            MemorialForm(
              api: api,
              personId: GalleryFixture.bishnuPersonId,
              personName: _tabLabel(code, 'Bishnu Adhikari', 'विष्णु अधिकारी'),
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        // Typed as plain numbers; older than the calendar table on purpose.
        await tester.enterText(
            find.byKey(const Key('memorial-birth-date-ad')), '19850514');
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '15-community',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonSearchScreen(
              apiService: api,
              onLanguageSelected: (_) {},
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        await _tapTab(tester, _tabLabel(code, 'Community', 'समुदाय'));
      },
    );

    // A new post: empty, then with words, a photo and "More" open.
    _registerShot(
      name: '55b-new-post-photo',
      code: code,
      draw: (tester, _, api) async {
        const channel = MethodChannel('kashyap/chat_attachments');
        final picture = base64Encode(
            File('assets/heritage/window.jpg').readAsBytesSync());
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
            (call) async => {'mimeType': 'image/jpeg', 'dataBase64': picture});
        addTearDown(() => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null));
        await tester.pumpWidget(
            _galleryShell(CommunityPostEditor(api: api), locale: locale));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const ValueKey('new-post-content')),
            _tabLabel(code, 'We are meeting at the old house on Saturday.',
                'शनिबार पुरानो घरमा भेट्दैछौँ।'));
        final add = find.byKey(const ValueKey('new-post-add-photo'));
        await tester.ensureVisible(add);
        await tester.tap(add);
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '16-messages',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            ChatScreen(apiService: api),
            locale: locale,
          ),
        );
      },
    );

    _registerShot(
      name: '17-group-chat',
      code: code,
      draw: (tester, fixture, api) async {
        await tester.pumpWidget(
          _galleryShell(
            ChatConversationScreen(
              api: api,
              conversation: fixture.groupConversation,
              userId: GalleryFixture.meUserId,
            ),
            locale: locale,
          ),
        );
        await tester.pump();
      },
    );

    _registerShot(
      name: '18-profile',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            PersonSearchScreen(
              apiService: api,
              onLanguageSelected: (_) {},
              onSignOut: () async {},
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        await _tapTab(tester, _tabLabel(code, 'Profile', 'प्रोफाइल'));
      },
    );

    _registerShot(
      name: '19-notifications',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            NotificationInboxScreen(apiService: api),
            locale: locale,
          ),
        );
      },
    );

    _registerShot(
      name: '20-invite-family',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            AccessInviteScreen(api: api),
            locale: locale,
          ),
        );
      },
    );

    _registerShot(
      name: '20b-invite-by-email',
      code: code,
      draw: (tester, fixture, _) async {
        final api = _EnforcedGalleryApi(fixture: fixture);
        addTearDown(api.dispose);
        await tester.pumpWidget(
            _galleryShell(AccessInviteScreen(api: api), locale: locale));
      },
    );

    _registerShot(
      name: '21-family-connections',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            LinkRequestsScreen(api: api),
            locale: locale,
          ),
        );
      },
    );

    _registerShot(
      name: '22-settings-privacy',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(
          _galleryShell(
            ProfilePrivacyScreen(apiService: api),
            locale: locale,
          ),
        );
      },
    );

    for (final (name, myId, list) in const [
      ('75-tree-folded', 'p-maya', false),
      ('76-tree-back-to-me', 'p-somebody-else', false),
      ('77-tree-name-only', 'p-maya', true),
    ]) {
      _registerShot(
        name: name,
        code: code,
        draw: (tester, fixture, _) async {
          final api = _FoldedTreeApi(fixture: fixture);
          addTearDown(api.dispose);
          await tester.pumpWidget(_galleryShell(
              ReadOnlyTreeScreen(
                  rootPersonId: 'p-maya', myPersonId: myId, apiService: api),
              locale: locale));
          await tester.pumpAndSettle();
          if (!list) return;
          await tester.tap(find.byKey(const ValueKey('tree-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tree-list')));
          await tester.pumpAndSettle();
          final far = find.byKey(const ValueKey('tree-node-p-far'));
          await tester.scrollUntilVisible(far, 150,
              scrollable: find
                  .descendant(
                      of: find.byType(ListView),
                      matching: find.byType(Scrollable))
                  .first);
          await tester.pumpAndSettle();
          await tester.tap(far);
          await tester.pumpAndSettle();
        },
      );
    }

    _registerShot(
      name: '78-privacy-choice',
      code: code,
      draw: (tester, _, api) async {
        await tester.pumpWidget(_galleryShell(
            ProfilePrivacyScreen(apiService: api),
            locale: locale));
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(
            tester.element(find.byType(FamilyVisibilityChoice)));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '79-connect-with-code',
      code: code,
      draw: (tester, fixture, _) async {
        final api = _CodeGalleryApi(fixture: fixture, linked: true);
        addTearDown(api.dispose);
        await tester.pumpWidget(_galleryShell(
            LinkRequestCreateScreen(
                api: api, ownPersonId: GalleryFixture.mePersonId),
            locale: locale));
      },
    );

    // Surfaces that dark mode touches and the shots above do not show.
    for (final (name, screen) in <(String, Widget Function(GalleryApi))>[
      ('64-change-password', (api) => ChangePasswordScreen(api: api)),
      ('65-battery-help', (_) => OemBatteryChecklistScreen(service: OemBatteryService())),
      ('66-new-message', (api) => NewMessageScreen(api: api)),
      (
        '67-extra-check',
        (api) => AuthenticatorScreen(
            apiService: api,
            manageCredentials: true,
            child: () => const SizedBox())
      ),
      (
        '68-empty-and-snack',
        (_) => Scaffold(
                body: Builder(
                    builder: (context) => ListView(children: [
                          const HeritageEmpty(
                              icon: AppGlyph.inbox, message: 'Nothing'),
                          TextButton(
                              key: const Key('show-snack'),
                              onPressed: () =>
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content: const Text('Saved'),
                                          action: SnackBarAction(
                                              label: 'Undo',
                                              onPressed: () {}))),
                              child: const Text('Show')),
                        ])))
      ),
    ]) {
      _registerShot(
        name: name,
        code: code,
        draw: (tester, _, api) async {
          const phone = MethodChannel('kashyap/oem_battery');
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(phone,
              (call) async => call.method == 'getDeviceBrand'
                  ? {'manufacturer': 'Xiaomi', 'brand': 'Redmi'}
                  : true);
          addTearDown(() => tester.binding.defaultBinaryMessenger
              .setMockMethodCallHandler(phone, null));
          await tester.pumpWidget(_galleryShell(screen(api), locale: locale));
          await tester.pumpAndSettle();
          final snack = find.byKey(const Key('show-snack'));
          if (snack.evaluate().isNotEmpty) await tester.tap(snack);
        },
      );
    }
  }

  for (final code in const ['en', 'ne']) {
    Future<void> show(WidgetTester tester, _ShraddhaGalleryApi api,
        Widget screen) async {
      addTearDown(api.dispose);
      await tester.pumpWidget(_galleryShell(screen, locale: Locale(code)));
      await tester.pumpAndSettle();
    }

    Widget person(_ShraddhaGalleryApi api) => PersonDetailScreen(
        personId: GalleryFixture.bishnuPersonId,
        apiService: api,
        viewerPersonId: GalleryFixture.mePersonId);

    _registerShot(
      name: '90-shraddha-home',
      code: code,
      draw: (tester, fixture, _) async {
        final api = _ShraddhaGalleryApi(fixture: fixture);
        await show(tester, api,
            PersonSearchScreen(apiService: api, onLanguageSelected: (_) {}));
        await _precacheAssets(tester, const ['assets/heritage/temple.jpg']);
        // The card sits above the birthdays and events; small phones scroll.
        await tester.scrollUntilVisible(
            find.byKey(const ValueKey('shraddha-reply-DECLINED')), 120,
            scrollable: find.byType(Scrollable).first);
        await Scrollable.ensureVisible(
            tester.element(find.byType(ShraddhaCard)),
            alignment: 0);
        await tester.pumpAndSettle();
      },
    );

    for (final (name, given) in const [
      ('91-shraddha-person', true),
      ('92-shraddha-waiting', false),
    ]) {
      _registerShot(
        name: name,
        code: code,
        draw: (tester, fixture, _) async {
          final api = _ShraddhaGalleryApi(fixture: fixture, given: given);
          await show(tester, api, person(api));
          await Scrollable.ensureVisible(
              tester.element(find.byKey(const Key('shraddha-section'))),
              alignment: 0);
          await tester.pumpAndSettle();
        },
      );
    }

    _registerShot(
      name: '93-shraddha-form',
      code: code,
      draw: (tester, fixture, _) async {
        final api = _ShraddhaGalleryApi(fixture: fixture);
        await show(tester, api, person(api));
        await tester.ensureVisible(find.byKey(const Key('shraddha-correct')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('shraddha-correct')));
        await tester.pumpAndSettle();
      },
    );

    _registerShot(
      name: '94-shraddha-memorial',
      code: code,
      draw: (tester, fixture, _) async {
        final api = _ShraddhaGalleryApi(fixture: fixture);
        await show(
            tester,
            api,
            MemorialPage(
              api: api,
              personId: GalleryFixture.bishnuPersonId,
              name: _tabLabel(code, 'Bishnu Adhikari', 'विष्णु अधिकारी'),
            ));
      },
    );
  }

  // Large-text Nepali checks (360x740, text scale 1.3).
  const ne = Locale('ne');

  _registerShot(
    name: '04-home-birthday',
    code: 'ne',
    size: _largePhoneSize,
    textScale: 1.3,
    suffix: '-large',
    homeScenario: GalleryHomeScenario.birthdayTomorrow,
    draw: (tester, _, api) async {
      await tester.pumpWidget(
        _galleryShell(
          PersonSearchScreen(
            apiService: api,
            onLanguageSelected: (_) {},
          ),
          locale: ne,
          textScale: 1.3,
        ),
      );
      await _precacheAssets(tester, const ['assets/heritage/temple.jpg']);
    },
  );

  _registerShot(
    name: '07-events-upcoming',
    code: 'ne',
    size: _largePhoneSize,
    textScale: 1.3,
    suffix: '-large',
    draw: (tester, _, api) async {
      await tester.pumpWidget(
        _galleryShell(
          PersonSearchScreen(
            apiService: api,
            onLanguageSelected: (_) {},
          ),
          locale: ne,
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();
      await _tapTab(tester, 'कार्यक्रम');
    },
  );

  _registerShot(
    name: '09-event-page',
    code: 'ne',
    size: _largePhoneSize,
    textScale: 1.3,
    suffix: '-large',
    draw: (tester, _, api) async {
      await tester.pumpWidget(
        _galleryShell(
          CalendarEventDetailScreen(
            api: api,
            eventId: GalleryFixture.gatheringEventId,
          ),
          locale: ne,
          textScale: 1.3,
        ),
      );
    },
  );

  _registerShot(
    name: '12-family-tree',
    code: 'ne',
    size: _largePhoneSize,
    textScale: 1.3,
    suffix: '-large',
    draw: (tester, _, api) async {
      await tester.pumpWidget(
        _galleryShell(
          PersonSearchScreen(
            apiService: api,
            onLanguageSelected: (_) {},
          ),
          locale: ne,
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();
      await _tapTab(tester, 'वंशवृक्ष');
    },
  );

  _registerShot(
    name: '17-group-chat',
    code: 'ne',
    size: _largePhoneSize,
    textScale: 1.3,
    suffix: '-large',
    draw: (tester, fixture, api) async {
      await tester.pumpWidget(
        _galleryShell(
          ChatConversationScreen(
            api: api,
            conversation: fixture.groupConversation,
            userId: GalleryFixture.meUserId,
          ),
          locale: ne,
          textScale: 1.3,
        ),
      );
      await tester.pump();
    },
  );

  _registerShot(
    name: '18-profile',
    code: 'ne',
    size: _largePhoneSize,
    textScale: 1.3,
    suffix: '-large',
    draw: (tester, _, api) async {
      await tester.pumpWidget(
        _galleryShell(
          PersonSearchScreen(
            apiService: api,
            onLanguageSelected: (_) {},
            onSignOut: () async {},
          ),
          locale: ne,
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();
      await _tapTab(tester, 'प्रोफाइल');
    },
  );
  for (final code in const ['en', 'ne']) {
    for (final (suffix, size, textScale) in const [('', _phoneSize, 1.0), ('-large', Size(320, 700), 2.0)]) {
      for (final state in const ['chat', 'recording']) {
        _registerShot(
          name: '17v-voice-$state',
          code: code,
          size: size,
          textScale: textScale,
          suffix: suffix,
          draw: (tester, _, __) async {
            final chat = FakeChatConnection();
            final api = ChatTestApi(chat, MockClient((_) async => http.Response('{}', 500)))
              ..caps = const Capabilities(chatVoiceMessages: true);
            api.setAuthToken('header.eyJzdWIiOiJ2aWV3ZXIifQ.signature');
            addTearDown(api.dispose);
            await tester.pumpWidget(_galleryShell(
              ChatConversationScreen(
                api: api,
                conversation: const {'id': 'c', 'title': 'Hajurbuwa', 'type': 'DIRECT', 'isParticipant': true},
                userId: 'viewer',
                voiceAudio: FakeVoiceAudio(),
              ),
              locale: Locale(code),
              textScale: textScale,
            ));
            await tester.pump();
            Map<String, dynamic> voice(String id, String sender, int sequence) => {
                  'id': id, 'senderUserId': sender, 'sequence': sequence, 'content': 'Voice message', 'isDeleted': false,
                  'readByUserIds': <String>[], 'deliveredToUserIds': <String>[],
                  'attachment': {'id': 'a$id', 'mimeType': 'audio/mp4', 'byteSize': 3, 'fileName': 'x.m4a', 'durationSeconds': 42},
                };
            chat.events.add({'type': 'snapshot', 'conversationId': 'c', 'typingUserIds': <String>[], 'messages': [voice('1', 'other', 1), voice('2', 'viewer', 2)]});
            await tester.pumpAndSettle();
            if (state == 'chat') {
              await tester.tap(find.byKey(const ValueKey('voice-play-1')));
            } else {
              await tester.tap(find.byKey(const Key('voice-record')));
              await tester.pump();
              await tester.pump(const Duration(seconds: 1));
            }
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
          },
        );
      }
    }
  }

  for (final code in const ['en', 'ne']) {
    for (final (suffix, size, textScale) in const [('', _phoneSize, 1.0), ('-large', Size(320, 700), 2.0)]) {
      _registerShot(
        name: '17e-reply-chat',
        code: code,
        size: size,
        textScale: textScale,
        suffix: suffix,
        draw: (tester, _, __) async {
          final chat = FakeChatConnection();
          final api = ChatTestApi(chat, MockClient((_) async => http.Response('[]', 200)));
          api.setAuthToken('header.eyJzdWIiOiJ2aWV3ZXIifQ.signature');
          addTearDown(api.dispose);
          await tester.pumpWidget(_galleryShell(
            ChatConversationScreen(
              api: api,
              conversation: {
                'id': 'c1',
                'title': code == 'ne' ? 'भक्तपुर परिवार' : 'Bhaktapur Family',
                'type': 'GROUP',
                'memberCount': 12,
                'isParticipant': true,
                'isMuted': true,
                'lastReadSequence': 2,
              },
              userId: 'viewer',
            ),
            locale: Locale(code),
            textScale: textScale,
          ));
          await tester.pump();
          chat.events.add({
            'type': 'snapshot',
            'conversationId': 'c1',
            'typingUserIds': <String>[],
            'messages': [
              {
                'id': '1',
                'senderUserId': 'asha',
                'senderName': 'Asha Test',
                'senderNameNepali': 'आशा परीक्षण',
                'sequence': 1,
                'content': code == 'ne' ? 'भोलि पूजा कति बजे छ?' : 'What time is the puja tomorrow?',
                'createdAt': DateTime.now().toUtc().toIso8601String(),
                'isDeleted': false,
                'readByUserIds': <String>[],
                'deliveredToUserIds': <String>[],
              },
              {
                'id': '2',
                'senderUserId': 'viewer',
                'sequence': 2,
                'content': code == 'ne' ? 'बिहान ८ बजे हुन्छ।' : 'It starts at 8 AM.',
                'createdAt': DateTime.now().toUtc().toIso8601String(),
                'isDeleted': false,
                'readByUserIds': ['asha'],
                'deliveredToUserIds': ['asha'],
                'replyTo': {
                  'id': '1',
                  'available': true,
                  'sequence': 1,
                  'senderUserId': 'asha',
                  'senderName': 'Asha Test',
                  'senderNameNepali': 'आशा परीक्षण',
                  'kind': 'TEXT',
                  'content': code == 'ne' ? 'भोलि पूजा कति बजे छ?' : 'What time is the puja tomorrow?',
                },
              },
              {
                'id': '3',
                'senderUserId': 'asha',
                'senderName': 'Asha Test',
                'senderNameNepali': 'आशा परीक्षण',
                'sequence': 3,
                'content': code == 'ne' ? 'धन्यवाद, म आइपुग्छु।' : 'Thank you, I will be there.',
                'createdAt': DateTime.now().toUtc().toIso8601String(),
                'isDeleted': false,
                'readByUserIds': <String>[],
                'deliveredToUserIds': <String>[],
                'replyTo': {'id': 'gone', 'available': false},
              },
            ],
          });
          await tester.pumpAndSettle();
          final replyTarget = find.byKey(const ValueKey('chat-message-3'));
          await tester.scrollUntilVisible(replyTarget, -150, scrollable: find.byType(Scrollable).first);
          await Scrollable.ensureVisible(tester.element(replyTarget), alignment: 0.5);
          await tester.pumpAndSettle();
          await tester.longPress(replyTarget);
          await tester.pumpAndSettle();
          await tester.tap(find.text(code == 'ne' ? 'जवाफ दिनुहोस्' : 'Reply'));
          await tester.pumpAndSettle();
        },
      );

      _registerShot(
        name: '17e-menu',
        code: code,
        size: size,
        textScale: textScale,
        suffix: suffix,
        draw: (tester, _, __) async {
          final chat = FakeChatConnection();
          final api = ChatTestApi(chat, MockClient((_) async => http.Response('[]', 200)));
          api.setAuthToken('header.eyJzdWIiOiJ2aWV3ZXIifQ.signature');
          addTearDown(api.dispose);
          await tester.pumpWidget(_galleryShell(
            ChatConversationScreen(
              api: api,
              conversation: {
                'id': 'c1',
                'title': code == 'ne' ? 'भक्तपुर परिवार' : 'Bhaktapur Family',
                'type': 'GROUP',
                'isParticipant': true,
              },
              userId: 'viewer',
            ),
            locale: Locale(code),
            textScale: textScale,
          ));
          await tester.pump();
          chat.events.add({
            'type': 'snapshot',
            'conversationId': 'c1',
            'typingUserIds': <String>[],
            'messages': [
              {
                'id': '1',
                'senderUserId': 'asha',
                'senderName': 'Asha Test',
                'senderNameNepali': 'आशा परीक्षण',
                'sequence': 1,
                'content': code == 'ne' ? 'नमस्ते सबैलाई!' : 'Hello everyone!',
                'createdAt': DateTime.now().toUtc().toIso8601String(),
                'isDeleted': false,
                'readByUserIds': <String>[],
                'deliveredToUserIds': <String>[],
              },
            ],
          });
          await tester.pumpAndSettle();
          await tester.longPress(find.byKey(const ValueKey('chat-message-1')));
          await tester.pumpAndSettle();
        },
      );

      _registerShot(
        name: '17e-search',
        code: code,
        size: size,
        textScale: textScale,
        suffix: suffix,
        draw: (tester, _, __) async {
          final api = ChatTestApi(
            FakeChatConnection(),
            MockClient((_) async => http.Response(
                  jsonEncode({
                    'items': [
                      {
                        'id': 's1',
                        'conversationId': 'c1',
                        'senderUserId': 'asha',
                        'senderName': 'Asha Test',
                        'senderNameNepali': 'आशा परीक्षण',
                        'sequence': 10,
                        'content': code == 'ne' ? 'दशैंको दिन बिहान ८ बजे भेटौं।' : 'Let us meet at 8 AM on Dashain morning.',
                        'createdAt': DateTime.now().toUtc().toIso8601String(),
                        'kind': 'TEXT',
                      },
                      {
                        'id': 's2',
                        'conversationId': 'c1',
                        'senderUserId': 'viewer',
                        'sequence': 4,
                        'content': code == 'ne' ? 'दशैंको शुभकामना सबैलाई!' : 'Happy Dashain to everyone!',
                        'createdAt': DateTime.now().subtract(const Duration(days: 3)).toUtc().toIso8601String(),
                        'kind': 'TEXT',
                      },
                    ],
                    'page': 1,
                    'hasMore': false,
                  }),
                  200,
                  headers: {'content-type': 'application/json; charset=utf-8'},
                )),
          );
          api.setAuthToken('header.eyJzdWIiOiJ2aWV3ZXIifQ.signature');
          addTearDown(api.dispose);
          await tester.pumpWidget(_galleryShell(
            ChatSearchScreen(
              api: api,
              conversationId: 'c1',
              conversationTitle: code == 'ne' ? 'भक्तपुर परिवार' : 'Bhaktapur Family',
              userId: 'viewer',
            ),
            locale: Locale(code),
            textScale: textScale,
          ));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('chat-search-input')),
            code == 'ne' ? 'दशैं' : 'Dashain',
          );
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
        },
      );

      _registerShot(
        name: '17e-mute',
        code: code,
        size: size,
        textScale: textScale,
        suffix: suffix,
        draw: (tester, _, __) async {
          final api = ChatTestApi(
            FakeChatConnection(),
            MockClient((_) async => http.Response('[]', 200)),
          );
          api.setAuthToken('header.eyJzdWIiOiJ2aWV3ZXIifQ.signature');
          addTearDown(api.dispose);
          await tester.pumpWidget(_galleryShell(
            ChatConversationScreen(
              api: api,
              conversation: {
                'id': 'c1',
                'title': code == 'ne' ? 'भक्तपुर परिवार' : 'Bhaktapur Family',
                'type': 'GROUP',
                'isParticipant': true,
                'isMuted': true,
              },
              userId: 'viewer',
            ),
            locale: Locale(code),
            textScale: textScale,
          ));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip(code == 'ne' ? 'कुराकानी विकल्पहरू' : 'Conversation options'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(code == 'ne' ? 'सूचना फेरि खोल्नुहोस्' : 'Turn notifications back on'));
          await tester.pumpAndSettle();
        },
      );

      _registerShot(
        name: '17e-muted-list',
        code: code,
        size: size,
        textScale: textScale,
        suffix: suffix,
        draw: (tester, _, __) async {
          final api = ChatTestApi(
            FakeChatConnection(),
            MockClient((req) async {
              if (req.url.path == '/chat/conversations') {
                return http.Response(
                  jsonEncode([
                    {
                      'id': 'c1',
                      'type': 'GROUP',
                      'title': code == 'ne' ? 'भक्तपुर परिवार समूह' : 'Bhaktapur Family Group',
                      'isParticipant': true,
                      'unreadCount': 5,
                      'isMuted': true,
                      'mutedForever': true,
                      'updatedAt': DateTime.now().toUtc().toIso8601String(),
                      'lastMessage': {
                        'text': code == 'ne' ? 'भोलि भेटौंला' : 'See you tomorrow',
                        'kind': 'TEXT',
                        'isMine': false,
                        'senderName': 'Asha Test',
                        'senderNameNepali': 'आशा परीक्षण',
                        'createdAt': DateTime.now().toUtc().toIso8601String(),
                      },
                    },
                    {
                      'id': 'c2',
                      'type': 'DIRECT',
                      'title': 'Private',
                      'partnerName': 'Bina Test',
                      'partnerNameNepali': 'बिना परीक्षण',
                      'isParticipant': true,
                      'unreadCount': 1,
                      'isMuted': false,
                      'updatedAt': DateTime.now().subtract(const Duration(hours: 2)).toUtc().toIso8601String(),
                    },
                  ]),
                  200,
                  headers: {'content-type': 'application/json; charset=utf-8'},
                );
              }
              return http.Response('{"id":"viewer"}', 200);
            }),
          );
          api.setAuthToken('header.eyJzdWIiOiJ2aWV3ZXIifQ.signature');
          addTearDown(api.dispose);
          await tester.pumpWidget(_galleryShell(
            ChatScreen(apiService: api),
            locale: Locale(code),
            textScale: textScale,
          ));
          await tester.pumpAndSettle();
        },
      );
    }
  }

}
