// START-89: one test per repair to a newcomer's first ten minutes, in both
// languages, on a 320 px phone. Everyone and every family here is made up.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, pumpSmall;

final _token =
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'sita-test'})))}.s';

Map<String, dynamic> _request({String status = 'WAITING'}) => {
      'id': 'req-1', 'familyId': 'fam-test', 'codeId': 'code-test',
      'familyNameEnglish': 'Test family', 'familyNameNepali': 'परीक्षण परिवार',
      'accountId': 'sita-test', 'applicantName': 'Sita Test',
      'kind': 'CLAIM_EXISTING', 'status': status,
      'targetPersonId': 'sita', 'targetPersonName': 'Sita Test',
      'createdAt': '2026-12-28T10:00:00.000Z',
    };

Map<String, dynamic> get _tree => {
      'familyId': 'fam-test', 'familyNameEnglish': 'Test family',
      'familyNameNepali': 'परीक्षण परिवार', 'peopleCount': 3,
      'nodes': [
        {'id': 'hari', 'name': 'Hari Test', 'state': 'FREE', 'generation': 1,
          'parentIds': [], 'spouseIds': []},
        {'id': 'sita', 'name': 'Sita Test', 'state': 'WAITING',
          'generation': 2, 'parentIds': ['hari'], 'spouseIds': []},
        {'id': 'ramesh', 'name': 'Ramesh Test', 'state': 'JOINED',
          'generation': 2, 'parentIds': ['hari'], 'spouseIds': []},
      ],
    };

GenealogyApiService _api({bool signedIn = true, bool asked = false}) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    signInDraftStore: MemorySignInDraftStore(),
    client: MockClient((request) async {
      switch (request.url.path) {
        case '/capabilities':
          return jsonResponse({'familyCodes': true, 'familyCodeJoin': true,
            'relativeInvites': true, 'familiesStart': true});
        case '/auth/email/request':
          return jsonResponse({'otpSessionId': 'made-up'});
        case '/family-code-join/preview':
          return jsonResponse({'familyId': 'fam-test',
            'familyNameEnglish': 'Test family',
            'familyNameNepali': 'परीक्षण परिवार',
            'inviterFirstName': 'Ramesh', 'peopleCount': 3,
            'stage': 'STAGE_0'});
        case '/family-code-join/me':
          return jsonResponse({'items': [_request()]});
        case '/newcomers/waiting':
          return jsonResponse(
              {'items': [], 'seesFamily': false, 'adminAfterDays': 2});
        case '/relative-invitations/progress':
          return jsonResponse({'progress': !asked ? null : {
            'status': 'WAITING',
            'person': {'nameNe': 'निशा परीक्षण', 'nameEn': 'Nisha Test'},
            'inviter': {'nameNe': 'माया परीक्षण', 'nameEn': 'Maya Test'},
          }});
        case '/profile/me':
          return jsonResponse({'personId': null,
            'roles': ['REGISTERED_USER'],
            'personalProfile': {'fullName': 'Nisha Test'}});
        case '/community/audience':
          return jsonResponse({'canChooseRelatives': true});
        case '/community/posts':
          return jsonResponse({'items': [], 'nextCursor': null});
      }
      return http.Response('{}', 404);
    }),
  );
  if (signedIn) api.setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

Finder _key(String value) => find.byKey(ValueKey(value));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _show(WidgetTester tester, Widget page, String language,
    {double scale = 2}) async {
  await pumpSmall(tester, page, language: language, dark: false, scale: scale);
  await _settle(tester);
}

Future<void> _press(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await _settle(tester);
  await tester.tap(_key(key));
  await _settle(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 2));
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  for (final language in ['en', 'ne']) {
    final ne = language == 'ne';

    testWidgets('each sign-in step starts at its heading ($language)',
        (tester) async {
      await _show(
          tester,
          SignInScreen(
              apiService: _api(signedIn: false),
              passwordSignIn: true,
              onSignedIn: () {},
              onLanguageSelected: (_) {},
              hasSignedInBefore: () async => false),
          language);
      double offset() => tester
          .state<ScrollableState>(find
              .ancestor(
                  of: _key('sign-in-email'), matching: find.byType(Scrollable))
              .first)
          .position
          .pixels;
      await _press(tester, 'sign-in-create');
      // A focused box may nudge the page by a few pixels; the heading stays.
      expect(offset(), lessThan(40));
      await tester.enterText(_key('sign-in-email'), 'sita@example.test');
      await _press(tester, 'sign-in-submit');
      expect(
          tester
              .state<ScrollableState>(find
                  .ancestor(
                      of: _key('sign-in-code'),
                      matching: find.byType(Scrollable))
                  .first)
              .position
              .pixels,
          lessThan(40));
      await _close(tester);
    });

    testWidgets('large text puts the two beginnings first ($language)',
        (tester) async {
      await _show(tester,
          StartChoiceScreen(onInvited: () {}, onStartNew: () {}), language);
      expect(
          find.textContaining(
              ne ? 'सबै परिवारको स्वागत' : 'Every family is welcome'),
          findsNothing);
      expect(tester.getRect(_key('start-choice-invited')).top, lessThan(400));
      await _close(tester);
      // With usual text the welcome stays.
      await _show(tester,
          StartChoiceScreen(onInvited: () {}, onStartNew: () {}), language,
          scale: 1);
      expect(
          find.textContaining(
              ne ? 'सबै परिवारको स्वागत' : 'Every family is welcome'),
          findsOneWidget);
      await _close(tester);
    });

    testWidgets('the birth date example is shown whole ($language)',
        (tester) async {
      await _show(
          tester,
          PersonalProfileOnboarding(
              api: _api(),
              profile: const {},
              onCompleted: (_) {},
              onSignOut: () async {}),
          language);
      await tester.enterText(_key('onboarding-name'), 'Sita Test');
      await _press(tester, 'onboarding-next');
      final example = tester.renderObject<RenderParagraph>(find.descendant(
          of: find.textContaining(ne ? 'साल महिना' : 'Year month day'),
          matching: find.byType(RichText)));
      expect(example.didExceedMaxLines, isFalse);
      await tester.enterText(_key('onboarding-birth'), '1958-03-04');
      await _settle(tester);
      // The hidden example leaves no room behind it.
      final box = tester.getSize(find.descendant(
          of: _key('onboarding-birth'),
          matching: find.byType(InputDecorator)));
      final typed = tester.getSize(find.descendant(
          of: _key('onboarding-birth'), matching: find.byType(EditableText)));
      expect(box.height - typed.height, lessThan(120));
      await _close(tester);
    });

    testWidgets('a code that is found shows what to do next ($language)',
        (tester) async {
      await _show(tester, EnterFamilyCodeScreen(api: _api()), language);
      await tester.enterText(_key('fcjoin-code-input'), 'BNS4K7QX');
      await _settle(tester);
      expect(tester.getRect(_key('fcjoin-see-tree')).bottom,
          lessThanOrEqualTo(640));
      expect(
          tester
              .widget<TextField>(_key('fcjoin-code-input'))
              .focusNode!
              .hasFocus,
          isFalse);
      expect(find.text(ne ? 'कोड लेख्न बाकसहरू थिच्नुहोस्' : 'Tap the boxes to type'),
          findsNothing);
      await _close(tester);
    });

    testWidgets('waiting as "this is me", the tree shows that place ($language)',
        (tester) async {
      await _show(
          tester,
          HalfApprovedShell(
              api: _api(),
              initialRequest: FamilyCodeJoinRequest.fromJson(_request()),
              initialTab: AppTab.tree,
              initialTree: FamilyCodeNamesTree.fromJson(_tree),
              initialPosts: const [],
              initialEvents: const [],
              enablePolling: false,
              onApproved: () {},
              onEnded: (_) {},
              onSignOut: () async {}),
          language);
      final viewer = tester.getRect(_key('fcjoin-tree-viewer'));
      expect(viewer.contains(tester.getCenter(_key('fcjoin-node-sita'))), isTrue);
      await _close(tester);
    });

    testWidgets('with large text the waiting words have the card ($language)',
        (tester) async {
      await _show(
          tester,
          HalfApprovedShell(
              api: _api(),
              initialRequest: FamilyCodeJoinRequest.fromJson(_request()),
              initialTab: AppTab.home,
              initialTree: FamilyCodeNamesTree.fromJson(_tree),
              initialPosts: const [],
              initialEvents: const [],
              enablePolling: false,
              onApproved: () {},
              onEnded: (_) {},
              onSignOut: () async {}),
          language);
      final words = find.textContaining(
          ne ? 'तपाईंको अनुरोध पठाइयो' : 'your request is waiting');
      expect(tester.getSize(words).width, greaterThan(200));
      await _close(tester);
    });

    testWidgets('an empty feed has one write button over none ($language)',
        (tester) async {
      await _show(tester, CommunityScreen(apiService: _api()), language);
      expect(_key('community-write'), findsOneWidget);
      expect(_key('community-empty-write'), findsNothing);
      await _close(tester);
      await _show(tester, CommunityScreen(apiService: _api()), language,
          scale: 1);
      expect(_key('community-empty-write'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('after "yes, this is me" the tree does not ask again '
        '($language)', (tester) async {
      await _show(
          tester,
          PersonSearchScreen(
              apiService: _api(asked: true),
              findFamilyOnOpen: true,
              canFindFamily: true),
          language,
          scale: 1);
      expect(
          find.textContaining(ne
              ? 'हामीले माया परीक्षणलाई सोध्यौं'
              : 'We asked Maya Test'),
          findsOneWidget);
      expect(_key('family-code-box'), findsNothing);
      expect(_key('family-search-query'), findsNothing);
      await _close(tester);
    });
  }
}
