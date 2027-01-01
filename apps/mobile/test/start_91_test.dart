// START-91: large text on the first page, true words while an admin has not
// answered, one waiting card, and "find yourself" opening on your own name.
// Everyone here is made up.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/family_code_join/find_yourself_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, pumpSmall;

final _token =
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'sita-test'})))}.s';

Map<String, dynamic> _request(String kind) => {
      'id': 'req-1', 'familyId': 'fam-test', 'codeId': 'code-test',
      'familyNameEnglish': 'Test family', 'familyNameNepali': 'परीक्षण परिवार',
      'accountId': 'sita-test', 'applicantName': 'Sita Test',
      'kind': kind, 'status': 'WAITING',
      if (kind == 'CLAIM_EXISTING') 'targetPersonId': 'sita',
      'createdAt': '2026-12-28T10:00:00.000Z',
    };

Map<String, dynamic> _tree(List<String> freeNames) => {
      'familyId': 'fam-test', 'familyNameEnglish': 'Test family',
      'familyNameNepali': 'परीक्षण परिवार', 'peopleCount': 3,
      'nodes': [
        {'id': 'hari', 'name': 'Hari Test', 'state': 'JOINED',
          'generation': 1, 'parentIds': [], 'spouseIds': []},
        for (final (i, name) in freeNames.indexed)
          {'id': 'free-$i', 'name': name, 'state': 'FREE', 'generation': 2,
            'parentIds': ['hari'], 'spouseIds': []},
      ],
    };

GenealogyApiService _api({
  bool signedIn = true,
  String myName = 'Sita Test',
  List<String> freeNames = const ['Ramesh Test', '  sita   test '],
}) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    signInDraftStore: MemorySignInDraftStore(),
    client: MockClient((request) async {
      switch (request.url.path) {
        case '/capabilities':
          return jsonResponse({'familyCodes': true, 'familyCodeJoin': true,
            'relativeInvites': true, 'familiesStart': true, 'qrJoin': true});
        case '/family-code-join/tree':
          return jsonResponse(_tree(freeNames));
        case '/newcomers/waiting':
          return jsonResponse({'items': [
            {'id': 'invite-1', 'kind': 'INVITE', 'state': 'WAITING',
              'since': '2026-12-28T10:00:00.000Z', 'who': 'RELATIVE',
              'name': {'nameNe': 'माया परीक्षण', 'nameEn': 'Maya Test'}}
          ], 'seesFamily': false, 'adminAfterDays': 2});
        case '/relative-invitations/progress':
          return jsonResponse({'progress': {
            'status': 'WAITING',
            'person': {'nameNe': 'निशा परीक्षण', 'nameEn': 'Nisha Test'},
            'inviter': {'nameNe': 'माया परीक्षण', 'nameEn': 'Maya Test'},
          }});
        case '/claims/mine':
          return jsonResponse({'items': []});
        case '/profile/me':
          return jsonResponse({'personId': null,
            'roles': ['REGISTERED_USER'],
            'personalProfile': {'fullName': myName}});
      }
      // The tree's address carries the family.
      if (request.url.path.endsWith('/tree')) {
        return jsonResponse(_tree(freeNames));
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

Future<void> _keyboard(WidgetTester tester) async {
  tester.view.viewInsets = const FakeViewPadding(bottom: 270);
  addTearDown(tester.view.resetViewInsets);
  await _settle(tester);
}

Future<void> _close(WidgetTester tester) async {
  tester.view.resetViewInsets();
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 2));
}

Widget _signIn() => SignInScreen(
    apiService: _api(signedIn: false),
    passwordSignIn: true,
    onSignedIn: () {},
    onLanguageSelected: (_) {},
    hasSignedInBefore: () async => false);

double _bottom(WidgetTester tester, String key) =>
    tester.getRect(_key(key)).bottom;

bool _typingIn(WidgetTester tester, String key) => tester
    .widget<EditableText>(
        find.descendant(of: _key(key), matching: find.byType(EditableText)))
    .focusNode
    .hasFocus;

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  for (final language in ['en', 'ne']) {
    final ne = language == 'ne';
    final slogan = ne ? 'परिवारको कुनै दिन' : 'Never miss a family day';

    for (final scale in [1.6, 2.0]) {
      testWidgets('both ways in are in one glance ($language, $scale)',
          (tester) async {
        await _show(tester, _signIn(), language, scale: scale);
        expect(_bottom(tester, 'sign-in-submit'), lessThanOrEqualTo(640));
        expect(_bottom(tester, 'sign-in-create'), lessThanOrEqualTo(640));
        expect(find.textContaining(slogan), findsNothing);
        await tester.tap(_key('sign-in-email'));
        await _keyboard(tester);
        expect(_typingIn(tester, 'sign-in-email'), isTrue);
        expect(_bottom(tester, 'sign-in-submit'), lessThanOrEqualTo(370));
        expect(_bottom(tester, 'sign-in-create'), lessThanOrEqualTo(370));
        expect(tester.takeException(), isNull);
        await _close(tester);
      });

      testWidgets('"send code" stays in view while typing ($language, $scale)',
          (tester) async {
        await _show(tester, _signIn(), language, scale: scale);
        await tester.ensureVisible(_key('sign-in-create'));
        await tester.tap(_key('sign-in-create'));
        await _settle(tester);
        expect(_bottom(tester, 'sign-in-submit'), lessThanOrEqualTo(640));
        await tester.tap(_key('sign-in-email'));
        await _keyboard(tester);
        expect(_typingIn(tester, 'sign-in-email'), isTrue);
        expect(_bottom(tester, 'sign-in-submit'), lessThanOrEqualTo(370));
        // The words about a family code are kept, after the button.
        expect(
            tester.getRect(_key('sign-in-code-later')).top,
            greaterThan(_bottom(tester, 'sign-in-submit')));
        await _close(tester);
      });
    }

    testWidgets('usual text keeps the slogan ($language)', (tester) async {
      await _show(tester, _signIn(), language, scale: 1);
      expect(find.textContaining(slogan), findsOneWidget);
      await _close(tester);
    });

    for (final kind in ['CLAIM_EXISTING', 'ADD_SELF']) {
      testWidgets('nothing says "in the tree" before a yes ($language, $kind)',
          (tester) async {
        await _show(
            tester,
            HalfApprovedShell(
                api: _api(),
                initialRequest:
                    FamilyCodeJoinRequest.fromJson(_request(kind)),
                initialTab: AppTab.tree,
                initialTree: FamilyCodeNamesTree.fromJson(
                    _tree(const ['Sita Test'])),
                initialPosts: const [],
                initialEvents: const [],
                enablePolling: false,
                onApproved: () {},
                onEnded: (_) {},
                onSignOut: () async {}),
            language,
            scale: 1);
        final untrue = find.textContaining(
            ne ? 'वृक्षमा हुनुहुन्छ' : 'You are in the tree');
        final said = find.text(kind == 'ADD_SELF'
            ? (ne ? 'तपाईंले आफूलाई थप्न भन्नुभएको छ' : 'You asked to be added')
            : (ne
                ? 'तपाईंले यो व्यक्ति आफू हुँ भन्नुभएको छ'
                : 'You asked to be this person'));
        expect(untrue, findsNothing);
        expect(said, findsOneWidget);
        expect(
            find.textContaining(ne ? 'जवाफ दिनुहुन्छ' : 'A family admin answers'),
            findsOneWidget);
        await tester.tap(_key('fcjoin-waiting-sheet-toggle'));
        await _settle(tester);
        expect(untrue, findsNothing);
        expect(said, findsOneWidget);
        await _close(tester);
      });
    }

    testWidgets('an awaited invitation is Home\'s one waiting card ($language)',
        (tester) async {
      await _show(
          tester,
          Scaffold(
              body: HomeDashboard(
                  api: _api(),
                  directory: const <PersonSummary>[],
                  onPerson: (_) {},
                  onTree: (_) {},
                  onCalendar: () {},
                  onNotices: () {},
                  onCulture: () {},
                  onProfile: () {},
                  onFindFamily: () {},
                  treeGapStore: MemoryTreeGapDismissalStore(),
                  useSliverList: true)),
          language,
          scale: 1);
      final check = ne ? 'मेरो अनुरोध हेर्नुहोस्' : 'Check my request';
      expect(find.text(check), findsOneWidget);
      for (final key in [
        'newcomer-asked',
        'newcomer-invited',
        'newcomer-start-family',
        'newcomer-scan-qr',
        'family-step-have-code',
      ]) {
        expect(find.byKey(Key(key), skipOffstage: false), findsNothing,
            reason: key);
      }
      // The other ways are one step further, so nobody is stuck.
      await tester.scrollUntilVisible(_key('newcomer-other-ways'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(_key('newcomer-other-ways'));
      await _settle(tester);
      expect(_key('family-step-have-code'), findsOneWidget);
      expect(_key('family-step-not-listed'), findsOneWidget);
      expect(_key('newcomer-scan-qr'), findsOneWidget);
      expect(_key('newcomer-start-family'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('the Tree tab keeps a quiet way to a code ($language)',
        (tester) async {
      await _show(
          tester,
          PersonSearchScreen(
              apiService: _api(),
              findFamilyOnOpen: true,
              canFindFamily: true),
          language,
          scale: 1);
      expect(_key('family-code-box'), findsNothing);
      await tester.ensureVisible(_key('family-search-use-code'));
      await tester.tap(_key('family-search-use-code'));
      await _settle(tester);
      expect(_key('family-code-box'), findsOneWidget);
      await _close(tester);
    });

    Widget findMe(GenealogyApiService api, List<String> free) =>
        FindYourselfScreen(
            api: api,
            familyId: 'fam-test',
            initialTree: FamilyCodeNamesTree.fromJson(_tree(free)));

    testWidgets('find yourself opens on your own name ($language)',
        (tester) async {
      const free = [
        'Ramesh Test', 'Gita Test', 'Bina Test', '  sita   test '
      ];
      await _show(tester, findMe(_api(), free), language);
      expect(_key('fcjoin-suggested'), findsOneWidget);
      expect(
          tester
              .getRect(_key('fcjoin-tree-viewer'))
              .contains(tester.getCenter(_key('fcjoin-node-free-3'))),
          isTrue);
      // Marked, never chosen.
      expect(_key('fcjoin-me-sheet'), findsNothing);
      await _close(tester);
    });

    testWidgets('two of the same name, or none, mark nothing ($language)',
        (tester) async {
      for (final free in [
        ['Sita Test', 'sita test'],
        ['Ramesh Test'],
      ]) {
        await _show(tester, findMe(_api(), free), language);
        expect(_key('fcjoin-suggested'), findsNothing);
        await _close(tester);
      }
    });

    testWidgets('the calendar choice is not cut at large text ($language)',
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
      await tester.ensureVisible(_key('onboarding-next'));
      await _settle(tester);
      await tester.tap(_key('onboarding-next'));
      await _settle(tester);
      final chosen = find.descendant(
          of: _key('birth-calendar-AD'),
          matching: find.textContaining(ne ? 'ईस्वी' : 'AD'));
      // A dense choice was as short as its letters, cutting their feet.
      expect(
          tester
              .getSize(find
                  .ancestor(of: chosen, matching: find.byType(IndexedStack))
                  .first)
              .height,
          greaterThanOrEqualTo(kMinInteractiveDimension));
      await _close(tester);
    });
  }
}
