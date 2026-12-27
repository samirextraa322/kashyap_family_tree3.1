import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'start_right_test.dart' show Server;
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
  String ne = 'पोखरा शाखा',
  String en = 'Pokhara branch',
  bool isPrivate = false,
  int? peopleCount = 43,
  bool isMember = true,
  bool isAdmin = false,
  bool canManage = true,
  bool needsSecondAdmin = false,
  List<Map<String, dynamic>>? admins,
  List<Map<String, dynamic>>? members,
}) =>
    {
      'branchId': id,
      'familyId': 'family-1',
      'nameNepali': ne,
      'nameEnglish': en,
      'isPrivate': isPrivate,
      'firstAncestor': {
        'personId': 'p-hari',
        'nameNepali': 'हरि गुरुङ',
        'nameEnglish': 'Hari Gurung',
      },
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
      'canOfferToLookAfter': false,
      'canManage': canManage,
      'version': 1,
      if (members != null) 'members': members,
    };

Server _makeServer() {
  final server = Server();
  server.on = (req) {
    final path = req.url.path;
    if (path == '/capabilities') {
      return jsonResponse({'familiesStart': true, 'familyBranches': true});
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'families': [
          family(
            ne: 'गुरुङ परिवार',
            en: 'Gurung Family',
            place: 'Pokhara',
            members: 5,
            people: 140,
          ),
        ],
        'canStartFamily': false,
      });
    }
    if (path == '/families/family-1/branches') {
      return jsonResponse({
        'familyId': 'family-1',
        'canCreate': true,
        'branches': [
          _branchJson(
            id: 'b-pokhara',
            ne: 'पोखरा शाखा',
            en: 'Pokhara branch',
            peopleCount: 43,
            isMember: true,
          ),
          _branchJson(
            id: 'b-ktm',
            ne: 'काठमाडौँ शाखा',
            en: 'Kathmandu branch',
            peopleCount: 68,
            isMember: false,
            admins: [
              {
                'personId': 'p-suman',
                'nameNepali': 'सुमन गुरुङ',
                'nameEnglish': 'Suman Gurung',
                'me': false,
              },
              {
                'personId': 'p-kamala',
                'nameNepali': 'कमला गुरुङ',
                'nameEnglish': 'Kamala Gurung',
                'me': false,
              },
            ],
          ),
          _branchJson(
            id: 'b-dharan',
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
    if (path == '/families/family-1/branches/preview') {
      return jsonResponse({
        'peopleCount': 43,
        'byChild': [
          {
            'personId': 'c-1',
            'nameNepali': 'विष्णु',
            'nameEnglish': 'Bishnu',
            'peopleCount': 14,
          },
          {
            'personId': 'c-2',
            'nameNepali': 'लक्ष्मी',
            'nameEnglish': 'Laxmi',
            'peopleCount': 17,
          },
          {
            'personId': 'c-3',
            'nameNepali': 'रमेश',
            'nameEnglish': 'Ramesh',
            'peopleCount': 12,
          },
        ],
      });
    }
    if (path == '/families/family-1/branch-changes') {
      return jsonResponse({
        'changes': [
          {
            'changeId': 'ch-1',
            'kind': 'CREATE',
            'branchNameNepali': 'पोखरा शाखा',
            'branchNameEnglish': 'Pokhara branch',
            'otherBranchNameNepali': null,
            'otherBranchNameEnglish': null,
            'peopleCount': 43,
            'byNameNepali': 'सुमन गुरुङ',
            'byNameEnglish': 'Suman Gurung',
            'madeAt': '2026-12-20T06:00:00.000Z',
            'undoUntil': '2026-12-27T06:00:00.000Z',
            'undoneAt': null,
            'canUndo': true,
          },
        ],
      });
    }
    if (path == '/family-branches/b-pokhara') {
      return jsonResponse(_branchJson(
        needsSecondAdmin: true,
        isAdmin: true,
        admins: [
          {
            'personId': 'p-mina',
            'nameNepali': 'मीना गुरुङ',
            'nameEnglish': 'Mina Gurung',
            'me': true,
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
          {
            'personId': 'p-hari',
            'nameNepali': 'हरि गुरुङ',
            'nameEnglish': 'Hari Gurung',
          },
        ],
      ));
    }
    if (path == '/family-branches/b-dharan') {
      return jsonResponse(_branchJson(
        id: 'b-dharan',
        ne: 'धरान शाखा',
        en: 'Dharan branch',
        isPrivate: true,
        isMember: false,
        canManage: false,
        peopleCount: null,
        admins: const [],
      ));
    }
    if (path == '/family-branches/b-dharan-owner') {
      return jsonResponse(_branchJson(
        id: 'b-dharan-owner',
        ne: 'धरान शाखा',
        en: 'Dharan branch',
        isPrivate: true,
        isMember: false,
        canManage: true,
        peopleCount: null,
        admins: const [],
      ));
    }
    if (path == '/family-branches/b-dharan-owner/admin-offers') {
      return jsonResponse({
        'offers': [
          {
            'offerId': 'of-1',
            'nameNepali': 'आशा गुरुङ',
            'nameEnglish': 'Asha Gurung',
            'offeredAt': '2026-12-26T06:00:00.000Z',
          },
          {
            'offerId': 'of-2',
            'nameNepali': 'दीपक गुरुङ',
            'nameEnglish': 'Deepak Gurung',
            'offeredAt': '2026-12-26T09:00:00.000Z',
          },
        ],
      });
    }
    if (path.startsWith('/families/')) {
      return jsonResponse(family(
        ne: 'गुरुङ परिवार',
        en: 'Gurung Family',
        place: 'Pokhara',
        members: 5,
        people: 140,
      ));
    }
    return null;
  };
  return server;
}

void main() {
  setUpAll(loadFonts);

  final targets = [
    (name: 'ne-light-1.0', language: 'ne', dark: false, width: 390.0, height: 844.0, scale: 1.0),
    (name: 'ne-light-1.6', language: 'ne', dark: false, width: 320.0, height: 740.0, scale: 1.6),
    (name: 'en-dark-1.0', language: 'en', dark: true, width: 390.0, height: 844.0, scale: 1.0),
  ];

  final screens = <String, Widget Function()>{
    'my-family-row': () => FamilyGroupScreen(api: _makeServer().api()),
    'list': () => FamilyBranchesListScreen(
          api: _makeServer().api(),
          family: _testFamily(),
        ),
    'list-empty-owner': () {
      final server = _makeServer();
      final base = server.on;
      server.on = (req) {
        if (req.url.path == '/families/family-1/branches') {
          return jsonResponse({
            'familyId': 'family-1',
            'branches': [],
            'canCreate': true,
          });
        }
        return base?.call(req);
      };
      return FamilyBranchesListScreen(api: server.api(), family: _testFamily());
    },
    'new-branch': () => NewBranchScreen(
          api: _makeServer().api(),
          family: _testFamily(),
          initialAncestor: PersonSummary(
            id: 'p-hari',
            primaryNameNepali: 'हरि गुरुङ',
            primaryNameEnglish: 'Hari Gurung',
            gender: Gender.other,
            livingStatus: LivingStatus.living,
            isClaimed: false,
            isArchived: false,
          ),
        ),
    'done-undo': () => BranchDoneScreen(
          api: _makeServer().api(),
          branch: FamilyBranchDetail.fromJson(_branchJson()),
          createChange: FamilyBranchChange.fromJson({
            'changeId': 'ch-1',
            'kind': 'CREATE',
            'branchNameNepali': 'पोखरा शाखा',
            'branchNameEnglish': 'Pokhara branch',
            'otherBranchNameNepali': null,
            'otherBranchNameEnglish': null,
            'peopleCount': 43,
            'byNameNepali': 'सुमन गुरुङ',
            'byNameEnglish': 'Suman Gurung',
            'madeAt': '2026-12-20T06:00:00.000Z',
            'undoUntil': '2026-12-27T06:00:00.000Z',
            'undoneAt': null,
            'canUndo': true,
          }),
        ),
    'detail-owner': () => BranchDetailScreen(
          api: _makeServer().api(),
          branchId: 'b-pokhara',
        ),
    'privacy-admin': () => BranchPrivacySettingScreen(
          api: _makeServer().api(),
          branch: FamilyBranchDetail.fromJson(
            _branchJson(id: 'b-dharan', ne: 'धरान शाखा', en: 'Dharan branch', isAdmin: true, isPrivate: true),
          ),
        ),
    'outside-member': () => BranchOutsideScreen(
          api: _makeServer().api(),
          branchId: 'b-dharan',
        ),
    'outside-owner-offers': () => BranchOutsideScreen(
          api: _makeServer().api(),
          branchId: 'b-dharan-owner',
        ),
  };

  for (final target in targets) {
    for (final MapEntry(key: name, value: builder) in screens.entries) {
      testWidgets('$name ${target.name}', (tester) async {
        await pumpSmall(
          tester,
          builder(),
          language: target.language,
          dark: target.dark,
          width: target.width,
          height: target.height,
          scale: target.scale,
        );
        await tester.pumpAndSettle();
        await picture(tester, '$name-${target.name}');
        expect(tester.takeException(), isNull);
      });
    }
  }
}
