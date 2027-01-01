import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/branches/branch_detail_screen.dart';
import 'package:kashyap_mobile/screens/branches/branch_done_screen.dart';
import 'package:kashyap_mobile/screens/branches/branch_outside_screen.dart';
import 'package:kashyap_mobile/screens/branches/branch_privacy_setting_screen.dart';
import 'package:kashyap_mobile/screens/branches/branches_list_screen.dart';
import 'package:kashyap_mobile/screens/branches/new_branch_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/family_branches.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'join_29_test.dart' show key;
import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'start_right_test.dart' show Server, press;
import 'support/pictures.dart';

Family _testFamily() => Family.fromJson(
      family(
        ne: 'गुरुङ परिवार',
        en: 'Gurung Family',
        place: 'Pokhara',
        members: 5,
        people: 140,
      ),
    );

Map<String, dynamic> _branchJson({
  String id = 'b-pokhara',
  String familyId = 'family-1',
  String? ne = 'पोखरा शाखा',
  String? en = 'Pokhara branch',
  bool isPrivate = false,
  int? peopleCount = 43,
  bool isMember = true,
  bool isAdmin = false,
  bool canManage = true,
  bool canOfferToLookAfter = false,
  bool needsSecondAdmin = false,
  int version = 1,
  List<Map<String, dynamic>>? admins,
  List<Map<String, dynamic>>? members,
  bool includeAncestor = true,
}) =>
    {
      'branchId': id,
      'familyId': familyId,
      'nameNepali': ne,
      'nameEnglish': en,
      'isPrivate': isPrivate,
      'firstAncestor': includeAncestor
          ? {
              'personId': 'p-hari',
              'nameNepali': 'हरि गुरुङ',
              'nameEnglish': 'Hari Gurung',
            }
          : null,
      'peopleCount': peopleCount,
      'isMember': isMember,
      'admins': admins ??
          [
            {
              'personId': 'p-mina',
              'nameNepali': 'मीना गुरुङ',
              'nameEnglish': 'Mina Gurung',
              'me': isAdmin,
            },
            {
              'personId': 'p-raju',
              'nameNepali': 'राजु गुरुङ',
              'nameEnglish': 'Raju Gurung',
              'me': false,
            },
          ],
      'needsSecondAdmin': needsSecondAdmin,
      'isAdmin': isAdmin,
      'canOfferToLookAfter': canOfferToLookAfter,
      'canManage': canManage,
      'version': version,
      if (members != null) 'members': members,
    };

Map<String, dynamic> _changeJson({
  String id = 'ch-1',
  String kind = 'CREATE',
  bool canUndo = true,
  int? peopleCount = 43,
  String? undoneAt,
}) =>
    {
      'changeId': id,
      'kind': kind,
      'branchNameNepali': 'पोखरा शाखा',
      'branchNameEnglish': 'Pokhara branch',
      'otherBranchNameNepali': null,
      'otherBranchNameEnglish': null,
      'peopleCount': peopleCount,
      'byNameNepali': 'सुमन गुरुङ',
      'byNameEnglish': 'Suman Gurung',
      'madeAt': '2026-12-20T06:00:00.000Z',
      'undoUntil': '2026-12-27T06:00:00.000Z',
      'undoneAt': undoneAt,
      'canUndo': canUndo,
    };

PersonSummary _person(String id, String ne, String en,
        {bool isClaimed = true}) =>
    PersonSummary(
      id: id,
      primaryNameNepali: ne,
      primaryNameEnglish: en,
      gender: Gender.other,
      livingStatus: LivingStatus.living,
      isClaimed: isClaimed,
      isArchived: false,
    );

void main() {
  setUpAll(loadFonts);

  group('Error mapping', () {
    test('maps every branch error code cleanly without leaking raw codes', () {
      const codes = [
        'BRANCH_PRIVATE',
        'BRANCH_PRIVACY_TOO_SOON',
        'BRANCH_CHANGED',
        'BRANCH_CHANGED_SINCE',
        'UNDO_CLOSED',
        'BRANCH_HAS_ADMIN',
        'BRANCH_ADMINS_DECIDE',
        'BRANCH_ADMIN_REQUIRED',
        'NOT_A_BRANCH_ADMIN',
        'NOT_A_BRANCH_MEMBER',
        'TOO_MANY_ADMINS',
        'TOO_MANY_BRANCHES',
        'BRANCH_FIRST_ANCESTOR',
        'BRANCH_STARTS_THERE',
        'BRANCH_NEEDS_DESCENDANTS',
        'SAME_BRANCH',
        'NAME_REQUIRED',
        'NAME_INVALID',
        'PRIVATE_REQUIRED',
        'MINOR_NOT_ALLOWED',
        'FAMILY_OWNER_REQUIRED',
        'FAMILY_BRANCH_NOT_FOUND',
        'BRANCH_CHANGE_NOT_FOUND',
        'BRANCH_OFFER_NOT_FOUND',
        'PERSON_NOT_FOUND',
        'FAMILY_NOT_FOUND',
      ];
      for (final code in codes) {
        final err = ApiRequestException(409, 'RAW_SERVER_MSG_$code', errorCode: code);
        final en = familyBranchError(err, nepali: false);
        final ne = familyBranchError(err, nepali: true);
        expect(en, isNot(contains('RAW_SERVER_MSG')), reason: code);
        expect(en, isNot(contains(code)), reason: code);
        expect(ne, isNot(contains('RAW_SERVER_MSG')), reason: code);
        expect(ne, isNot(contains(code)), reason: code);
        expect(ne.isNotEmpty, isTrue);
        expect(en.isNotEmpty, isTrue);
      }
    });
  });

  group('My family capability gate', () {
    testWidgets('switch off: no trace of branches row and no branches request',
        (tester) async {
      final server = Server();
      var branchCalls = 0;
      server.on = (req) {
        if (req.url.path == '/capabilities') {
          return jsonResponse({'familiesStart': true, 'familyBranches': false});
        }
        if (req.url.path == '/families/mine') {
          return jsonResponse({'families': [family()], 'canStartFamily': false});
        }
        if (req.url.path.contains('branch')) {
          branchCalls++;
          return jsonResponse({}, 404);
        }
        if (req.url.path.startsWith('/families/')) {
          return jsonResponse(family());
        }
        return null;
      };
      await pumpSmall(
        tester,
        FamilyGroupScreen(api: server.api()),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(key('family-branches-row'), findsNothing);
      expect(branchCalls, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('switch on: shows branches row and opens list screen',
        (tester) async {
      final server = Server();
      server.on = (req) {
        if (req.url.path == '/capabilities') {
          return jsonResponse({'familiesStart': true, 'familyBranches': true});
        }
        if (req.url.path == '/families/mine') {
          return jsonResponse({'families': [family()], 'canStartFamily': false});
        }
        if (req.url.path.endsWith('/branches')) {
          return jsonResponse({
            'familyId': 'family-1',
            'branches': [_branchJson()],
            'canCreate': true,
          });
        }
        if (req.url.path.startsWith('/families/')) {
          return jsonResponse(family());
        }
        return null;
      };
      await pumpSmall(
        tester,
        FamilyGroupScreen(api: server.api()),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(key('family-branches-row'), findsOneWidget);
      await press(tester, key('family-branches-row'));
      expect(find.byType(FamilyBranchesListScreen), findsOneWidget);
      expect(find.text('Pokhara branch'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Screen 1: FamilyBranchesListScreen', () {
    testWidgets('shows open + private hidden + member badges and admin website note',
        (tester) async {
      final server = Server();
      server.on = (req) {
        if (req.url.path.endsWith('/branches')) {
          return jsonResponse({
            'familyId': 'family-1',
            'canCreate': false,
            'branches': [
              _branchJson(
                id: 'b-1',
                ne: 'पोखरा शाखा',
                en: 'Pokhara branch',
                peopleCount: 43,
                isMember: true,
              ),
              _branchJson(
                id: 'b-2',
                ne: 'धरान शाखा',
                en: 'Dharan branch',
                isPrivate: true,
                peopleCount: null,
                isMember: false,
                admins: const [],
              ),
            ],
          });
        }
        return null;
      };
      await pumpSmall(
        tester,
        FamilyBranchesListScreen(api: server.api(), family: _testFamily()),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('पोखरा शाखा'), findsOneWidget);
      expect(find.text('४३ जना'), findsOneWidget);
      expect(find.text('तपाईं यहाँ हुनुहुन्छ'), findsOneWidget);
      expect(find.text('धरान शाखा'), findsOneWidget);
      expect(find.text('सदस्य लुकाइएका'), findsOneWidget);
      expect(find.text('निजी'), findsOneWidget);
      // Total people omitted when any branch is hidden.
      expect(find.textContaining('जम्मा २ शाखा'), findsOneWidget);
      expect(find.textContaining('१४०'), findsNothing);
      // Non-owner has no Create button.
      expect(key('branches-create'), findsNothing);
      expect(key('branches-owner-only-note'), findsOneWidget);
      expect(key('branch-admin-website-note'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('empty state: owner sees Make a branch; non-owner does not',
        (tester) async {
      final ownerServer = Server();
      ownerServer.on = (_) => jsonResponse({
            'familyId': 'family-1',
            'branches': [],
            'canCreate': true,
          });
      await pumpSmall(
        tester,
        FamilyBranchesListScreen(
            key: const ValueKey('owner'),
            api: ownerServer.api(),
            family: _testFamily()),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(key('branches-empty'), findsOneWidget);
      expect(key('branches-create-first'), findsOneWidget);
      expect(key('branch-admin-website-note'), findsOneWidget);

      final memberServer = Server();
      memberServer.on = (_) => jsonResponse({
            'familyId': 'family-1',
            'branches': [],
            'canCreate': false,
          });
      await pumpSmall(
        tester,
        FamilyBranchesListScreen(
            key: const ValueKey('member'),
            api: memberServer.api(),
            family: _testFamily()),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(key('branches-empty'), findsOneWidget);
      expect(key('branches-create-first'), findsNothing);
      expect(key('branches-owner-only-note'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('offline error retries cleanly and 320px/1.6x/sideways do not overflow',
        (tester) async {
      var calls = 0;
      final server = Server();
      server.on = (_) {
        calls++;
        if (calls == 1) throw http.ClientException('offline');
        return jsonResponse({
          'familyId': 'family-1',
          'branches': [_branchJson()],
          'canCreate': true,
        });
      };
      await pumpSmall(
        tester,
        FamilyBranchesListScreen(api: server.api(), family: _testFamily()),
        language: 'ne',
        dark: false,
        width: 320,
        height: 640,
        scale: 1.6,
      );
      await tester.pumpAndSettle();
      expect(key('branches-error'), findsOneWidget);
      await press(tester, key('branches-retry'));
      expect(find.text('पोखरा शाखा'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Sideways check.
      await pumpSmall(
        tester,
        FamilyBranchesListScreen(api: server.api(), family: _testFamily()),
        language: 'en',
        dark: true,
        width: 844,
        height: 390,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('account change clears loaded branches', (tester) async {
      final server = Server();
      server.on = (req) {
        if (req.url.path == '/auth/logout') return jsonResponse({});
        return jsonResponse({
          'familyId': 'family-1',
          'branches': [_branchJson()],
          'canCreate': true,
        });
      };
      final api = server.api();
      await pumpSmall(
        tester,
        FamilyBranchesListScreen(api: api, family: _testFamily()),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('Pokhara branch'), findsOneWidget);
      api.setAuthToken('other-account-token');
      await tester.pumpAndSettle();
      expect(find.text('Pokhara branch'), findsNothing);
      expect(find.text('Your sign-in changed.'), findsOneWidget);
    });
  });

  group('Screen 2: NewBranchScreen', () {
    testWidgets('previews descendants, warns below 2 admins, validates name, prevents double submit',
        (tester) async {
      final server = Server();
      var createCalls = 0;
      Map<String, dynamic>? sentBody;
      server.on = (req) {
        if (req.url.path.endsWith('/branches/preview')) {
          return jsonResponse({
            'peopleCount': 43,
            'byChild': [
              {
                'personId': 'c-1',
                'nameNepali': 'विष्णु गुरुङ',
                'nameEnglish': 'Bishnu Gurung',
                'peopleCount': 14,
              },
              {
                'personId': 'c-2',
                'nameNepali': 'लक्ष्मी गुरुङ',
                'nameEnglish': 'Laxmi Gurung',
                'peopleCount': 17,
              },
            ],
          });
        }
        if (req.url.path.endsWith('/branches') && req.method == 'POST') {
          createCalls++;
          sentBody = jsonDecode(req.body) as Map<String, dynamic>;
          return jsonResponse(_branchJson(en: 'Pokhara branch'), 201);
        }
        if (req.url.path.endsWith('/branch-changes')) {
          return jsonResponse({'changes': [_changeJson()]});
        }
        return null;
      };
      NewBranchResult? created;
      await pumpSmall(
        tester,
        NewBranchScreen(
          api: server.api(),
          family: _testFamily(),
          initialAncestor: _person('p-hari', 'हरि गुरुङ', 'Hari Gurung'),
          onCreated: (res) async => created = res,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('This moves 43 people'), findsOneWidget);
      // Warning below 2 admins, but does NOT disable confirm.
      expect(key('branch-needs-second-admin'), findsOneWidget);

      // Submit blank name -> inline error, no POST.
      await press(tester, key('new-branch-confirm'));
      expect(key('new-branch-name-error'), findsOneWidget);
      expect(createCalls, 0);

      // Enter English name only (one language is valid).
      await tester.enterText(key('new-branch-name-en'), 'Pokhara branch');
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('new-branch-confirm'));
      await tester.tap(key('new-branch-confirm'));
      await tester.tap(key('new-branch-confirm'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(createCalls, 1);
      expect(sentBody?['nameEnglish'], 'Pokhara branch');
      expect(sentBody?.containsKey('nameNepali'), isFalse);
      // The history response cannot identify this creation safely by name.
      expect(created, isNotNull);
      expect(created?.createChange, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('preview refusal shows plain message and disables confirm',
        (tester) async {
      final server = Server();
      server.on = (req) {
        if (req.url.path.endsWith('/branches/preview')) {
          return jsonResponse({
            'errorCode': 'BRANCH_NEEDS_DESCENDANTS',
            'message': 'raw server msg',
          }, 409);
        }
        return null;
      };
      await pumpSmall(
        tester,
        NewBranchScreen(
          api: server.api(),
          family: _testFamily(),
          initialAncestor: _person('p-solo', 'एकल सदस्य', 'Solo Member'),
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(key('new-branch-preview-error'), findsOneWidget);
      expect(find.textContaining('raw server msg'), findsNothing);
      final btn = tester.widget<FilledButton>(key('new-branch-confirm'));
      expect(btn.onPressed, isNull);
    });

    testWidgets('offline create shows honest message and disables blind retry',
        (tester) async {
      final server = Server();
      server.on = (req) {
        if (req.url.path.endsWith('/branches/preview')) {
          return jsonResponse({'peopleCount': 5, 'byChild': []});
        }
        if (req.url.path.endsWith('/branches') && req.method == 'POST') {
          throw http.ClientException('lost connection');
        }
        return null;
      };
      await pumpSmall(
        tester,
        NewBranchScreen(
          api: server.api(),
          family: _testFamily(),
          initialAncestor: _person('p-hari', 'हरि गुरुङ', 'Hari Gurung'),
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      await tester.enterText(key('new-branch-name-en'), 'Pokhara');
      await press(tester, key('new-branch-confirm'));
      expect(key('new-branch-submit-error'), findsOneWidget);
      expect(find.textContaining('Check the branches list'), findsOneWidget);
      final btn = tester.widget<FilledButton>(key('new-branch-confirm'));
      expect(btn.onPressed, isNull);
    });
  });

  group('Screen 3: BranchDoneScreen and BranchDetailScreen', () {
    testWidgets('done screen undo works and shows BS date in Nepali',
        (tester) async {
      final server = Server();
      var undoCalls = 0;
      server.on = (req) {
        if (req.url.path == '/family-branch-changes/ch-1/undo') {
          undoCalls++;
          return jsonResponse({'success': true});
        }
        return null;
      };
      await pumpSmall(
        tester,
        BranchDoneScreen(
          api: server.api(),
          branch: FamilyBranchDetail.fromJson(_branchJson()),
          createChange: FamilyBranchChange.fromJson(_changeJson()),
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(key('branch-done-undo-card'), findsOneWidget);
      expect(find.textContaining('वि.सं.'), findsOneWidget);
      await press(tester, key('branch-done-undo-button'));
      await press(tester, key('branch-done-undo-yes'));
      expect(undoCalls, 1);
      expect(key('branch-done-undone'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('done screen shows server refusal when something changed since',
        (tester) async {
      final server = Server();
      server.on = (_) => jsonResponse({
            'errorCode': 'BRANCH_CHANGED_SINCE',
            'message': 'raw',
          }, 409);
      await pumpSmall(
        tester,
        BranchDoneScreen(
          api: server.api(),
          branch: FamilyBranchDetail.fromJson(_branchJson()),
          createChange: FamilyBranchChange.fromJson(_changeJson()),
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      await press(tester, key('branch-done-undo-button'));
      await press(tester, key('branch-done-undo-yes'));
      expect(key('branch-done-undo-error'), findsOneWidget);
      expect(find.textContaining('Something changed after this move'),
          findsOneWidget);
      expect(key('branch-done-undone'), findsNothing);
    });

    testWidgets('detail screen handles rename, BRANCH_CHANGED refusal, admins, history, and member rescue offer',
        (tester) async {
      final server = Server();
      var patchCalls = 0;
      server.on = (req) {
        if (req.url.path == '/family-branches/b-pokhara' &&
            req.method == 'GET') {
          return jsonResponse(_branchJson(
            version: 2,
            needsSecondAdmin: true,
            admins: [
              {
                'personId': 'p-mina',
                'nameNepali': 'मीना गुरुङ',
                'nameEnglish': 'Mina Gurung',
                'me': false,
              },
            ],
            members: [
              {
                'personId': 'p-mina',
                'nameNepali': 'मीना गुरुङ',
                'nameEnglish': 'Mina Gurung',
              },
              {
                'personId': 'p-raju',
                'nameNepali': 'राजु गुरुङ',
                'nameEnglish': 'Raju Gurung',
              },
            ],
          ));
        }
        if (req.url.path == '/family-branches/b-pokhara' &&
            req.method == 'PATCH') {
          patchCalls++;
          return jsonResponse({
            'errorCode': 'BRANCH_CHANGED',
            'message': 'raw',
          }, 409);
        }
        if (req.url.path.endsWith('/branch-changes')) {
          return jsonResponse({'changes': [_changeJson()]});
        }
        return null;
      };
      await pumpSmall(
        tester,
        BranchDetailScreen(api: server.api(), branchId: 'b-pokhara'),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('Pokhara branch'), findsNWidgets(2));
      expect(key('branch-needs-second-admin'), findsOneWidget);
      expect(key('branch-person-p-mina'), findsOneWidget);
      expect(key('branch-change-ch-1'), findsOneWidget);
      expect(key('branch-admin-website-note'), findsOneWidget);

      await press(tester, key('branch-rename-row'));
      await tester.enterText(key('branch-rename-en'), 'New Pokhara');
      await press(tester, key('branch-rename-save'));
      expect(patchCalls, 1);
      expect(key('branch-detail-problem'), findsOneWidget);
      expect(find.textContaining('This branch changed in the meantime'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('detail screen shows rescue offer button for member of private branch without admin',
        (tester) async {
      final server = Server();
      var offerCalls = 0;
      server.on = (req) {
        if (req.url.path == '/family-branches/b-dharan' &&
            req.method == 'GET') {
          return jsonResponse(_branchJson(
            id: 'b-dharan',
            isPrivate: true,
            isMember: true,
            canManage: false,
            isAdmin: false,
            canOfferToLookAfter: true,
            admins: const [],
            members: const [],
          ));
        }
        if (req.url.path == '/family-branches/b-dharan/admin-offers' &&
            req.method == 'POST') {
          offerCalls++;
          return jsonResponse(_branchJson(
            id: 'b-dharan',
            isPrivate: true,
            isMember: true,
            canManage: false,
            isAdmin: false,
            canOfferToLookAfter: true,
            admins: const [],
            members: const [],
          ));
        }
        return null;
      };
      await pumpSmall(
        tester,
        BranchDetailScreen(api: server.api(), branchId: 'b-dharan'),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(key('branch-detail-offer-card'), findsOneWidget);
      await press(tester, key('branch-detail-offer-button'));
      await press(tester, key('branch-detail-offer-yes'));
      expect(offerCalls, 1);
      expect(find.text('Your offer has been sent to the family owner.'),
          findsOneWidget);
    });
  });

  group('Screen 4: BranchPrivacySettingScreen', () {
    testWidgets('non-admin sees no switch or save button', (tester) async {
      final server = Server();
      await pumpSmall(
        tester,
        BranchPrivacySettingScreen(
          api: server.api(),
          branch: FamilyBranchDetail.fromJson(_branchJson(isAdmin: false)),
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(key('branch-privacy-non-admin'), findsOneWidget);
      expect(key('branch-privacy-switch'), findsNothing);
      expect(key('branch-privacy-save'), findsNothing);
    });

    testWidgets('admin toggles privacy, confirms, and handles 24h limit refusal',
        (tester) async {
      final server = Server();
      server.on = (req) {
        if (req.url.path.endsWith('/privacy')) {
          return jsonResponse({
            'errorCode': 'BRANCH_PRIVACY_TOO_SOON',
            'message': 'raw',
          }, 429);
        }
        return null;
      };
      await pumpSmall(
        tester,
        BranchPrivacySettingScreen(
          api: server.api(),
          branch: FamilyBranchDetail.fromJson(
              _branchJson(isAdmin: true, isPrivate: false)),
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      // The two lists belong to a private branch: shown once it is chosen.
      expect(find.text('What other branches will see'), findsNothing);
      expect(find.textContaining('24 hours'), findsOneWidget);

      // Disabled until toggled.
      expect(
          tester.widget<FilledButton>(key('branch-privacy-save')).onPressed,
          isNull);
      await press(tester, key('branch-privacy-switch'));
      expect(find.text('What other branches will see'), findsOneWidget);
      expect(find.text('What other branches will not see'), findsOneWidget);
      await press(tester, key('branch-privacy-save'));
      await press(tester, key('branch-privacy-confirm-yes'));
      expect(key('branch-privacy-error'), findsOneWidget);
      expect(find.textContaining('Try again after 24 hours'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Screen 5: BranchOutsideScreen', () {
    testWidgets('outsider sees only name, private badge, and first ancestor — no count or admins',
        (tester) async {
      final server = Server();
      server.on = (_) => jsonResponse(_branchJson(
            id: 'b-dharan',
            ne: 'धरान शाखा',
            en: 'Dharan branch',
            isPrivate: true,
            isMember: false,
            canManage: false,
            peopleCount: null,
            admins: const [],
            members: const [],
          ));
      await pumpSmall(
        tester,
        BranchOutsideScreen(api: server.api(), branchId: 'b-dharan'),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('धरान शाखा'), findsNWidgets(2));
      expect(find.text('हरि गुरुङ'), findsOneWidget);
      expect(key('outside-branch-hidden'), findsOneWidget);
      expect(key('outside-branch-owner-admins'), findsNothing);
      expect(find.textContaining('जना'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('owner sees admin names when present, or rescue offers when none left',
        (tester) async {
      final server = Server();
      var accepted = false;
      server.on = (req) {
        if (req.url.path == '/family-branches/b-dharan' &&
            req.method == 'GET') {
          return jsonResponse(_branchJson(
            id: 'b-dharan',
            en: 'Dharan branch',
            isPrivate: true,
            isMember: false,
            canManage: true,
            peopleCount: null,
            admins: accepted
                ? [
                    {
                      'nameNepali': 'आशा गुरुङ',
                      'nameEnglish': 'Asha Gurung',
                      'me': false,
                    }
                  ]
                : const [],
            members: const [],
          ));
        }
        if (req.url.path == '/family-branches/b-dharan/admin-offers' &&
            req.method == 'GET') {
          return jsonResponse({
            'offers': [
              {
                'offerId': 'of-1',
                'nameNepali': 'आशा गुरुङ',
                'nameEnglish': 'Asha Gurung',
                'offeredAt': '2026-12-26T06:00:00.000Z',
              }
            ],
          });
        }
        if (req.url.path ==
                '/family-branches/b-dharan/admin-offers/of-1/accept' &&
            req.method == 'POST') {
          accepted = true;
          return jsonResponse(_branchJson(
            id: 'b-dharan',
            en: 'Dharan branch',
            isPrivate: true,
            isMember: false,
            canManage: true,
            peopleCount: null,
            admins: [
              {
                'nameNepali': 'आशा गुरुङ',
                'nameEnglish': 'Asha Gurung',
                'me': false,
              }
            ],
            members: const [],
          ));
        }
        return null;
      };
      await pumpSmall(
        tester,
        BranchOutsideScreen(api: server.api(), branchId: 'b-dharan'),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(key('outside-branch-offers-section'), findsOneWidget);
      expect(find.text('Asha Gurung'), findsOneWidget);
      await press(tester, key('outside-accept-of-1'));
      await press(tester, key('outside-accept-yes'));
      expect(accepted, isTrue);
      expect(key('outside-branch-owner-admins'), findsOneWidget);
      expect(key('outside-branch-offers-section'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
