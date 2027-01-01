// BRANCH-74: Hari Test, 58, looks after a fictional family of 40 people.
// His brother Raju Test's household wants to look after its own part.
// Age is story context only; no birth date or calendar value is inferred.
// MISSING: 03 membership is a descendant preview, not a manual member picker.
// MISSING: 04 no separate final-review page; review is in the creation form.
// MISSING: 05 no invited branch admin's accept/decline screen; admins are added directly.
// MISSING: 09 no branch ownership handover or only-owner leave flow. Admin
// addition and stepping down are the available, different operations.
// MISSING: 10 no separation/closure request or objection period on mobile;
// joining, archiving and splitting are directed to the admin website.
// MISSING: 11 no branch event creation/audience screen in the branch flow;
// privacy explains posts/events, but does not demonstrate actual delivery.
// MISSING: 12 offline handover cannot be toured because 09 is absent;
// exercise offline admin addition instead. Drafts are checked in-place only.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/screens/branches/branch_detail_screen.dart';
import 'package:kashyap_mobile/screens/branches/branch_outside_screen.dart';
import 'package:kashyap_mobile/screens/branches/branch_privacy_setting_screen.dart';
import 'package:kashyap_mobile/screens/branches/branches_list_screen.dart';
import 'package:kashyap_mobile/screens/branches/new_branch_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/family_branches.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'start_right_test.dart' show Server;
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

const _looks = [
  (name: 'ne-light', language: 'ne', dark: false, scale: 2.0),
  (name: 'en-dark', language: 'en', dark: true, scale: 2.0),
  (name: 'ne-light-1.6', language: 'ne', dark: false, scale: 1.6),
];
Map<String, dynamic> _person(String id, String en, String ne) => {
  'personId': id, 'nameEnglish': en, 'nameNepali': ne,
};
final _raju = _person('p-raju', 'Raju Test', 'राजु परीक्षण');
final _hari = _person('p-hari', 'Hari Test', 'हरि परीक्षण');
final _mina = _person('p-mina', 'Mina Test', 'मीना परीक्षण');
Map<String, dynamic> _household({bool member = false}) => family(
  role: member ? 'MEMBER' : 'OWNER', members: 12, people: 40,
  en: 'Test family', ne: 'परीक्षण परिवार', personId: 'p-hari',
  admins: [{..._hari, 'role': 'OWNER'}],
);
Map<String, dynamic> _branch({String id = 'b-raju', bool closed = false,
    bool outside = false, bool manage = true, bool admin = true,
    bool second = false}) => {
  'branchId': id, 'familyId': 'family-1',
  'nameEnglish': 'Raju household', 'nameNepali': 'राजुको घरपरिवार',
  'isPrivate': closed, 'firstAncestor': _raju,
  'peopleCount': outside && closed ? null : 12,
  'isMember': !outside, 'isAdmin': admin, 'canManage': manage,
  'canOfferToLookAfter': false, 'needsSecondAdmin': !second, 'version': 1,
  'admins': outside && closed ? <Map<String, dynamic>>[] : [
    {..._hari, 'me': admin && !outside}, if (second) {..._mina, 'me': false},
  ],
  'members': outside && closed ? <Map<String, dynamic>>[] : [_raju, _mina, _hari],
};

class _Story {
  _Story() { server.on = answer; }
  final server = Server(people: [{
    'id': 'p-mina', 'primaryNameEnglish': 'Mina Test',
    'primaryNameNepali': 'मीना परीक्षण', 'gender': 'FEMALE',
    'livingStatus': 'LIVING', 'isClaimed': true, 'isMinorProtected': false,
  }]);
  bool empty = false, member = false, closed = false, outside = false;
  bool second = false, offlineWrites = false;
  final writes = <(String, String, Map<String, dynamic>)>[];
  late final GenealogyApiService api = server.api();
  Map<String, dynamic> get detail => _branch(closed: closed, outside: outside,
    manage: !member && !outside, admin: !member && !outside, second: second);
  http.Response? answer(http.Request request) {
    final path = request.url.path;
    final data = request.body.isEmpty ? <String, dynamic>{}
      : jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method != 'GET') {
      writes.add((request.method, path, data));
      if (offlineWrites) throw http.ClientException('Offline');
    }
    if (path == '/capabilities') return jsonResponse({'familiesStart': true, 'familyBranches': true});
    if (path == '/families/mine') return jsonResponse({'families': [_household(member: member)], 'canStartFamily': false});
    if (path == '/families/family-1') return jsonResponse(_household(member: member));
    if (path == '/families/family-1/branch-ancestors') return jsonResponse({'ancestors': [_raju, _hari]});
    if (path == '/families/family-1/branches/preview') {
      return jsonResponse({
      'peopleCount': 12, 'byChild': [{..._mina, 'peopleCount': 11}],
    });
    }
    if (path == '/families/family-1/branch-changes') return jsonResponse({'changes': []});
    if (path == '/families/family-1/branches') {
      if (request.method == 'POST') return jsonResponse(detail, 201);
      return jsonResponse({'familyId': 'family-1', 'canCreate': !member,
        'branches': empty ? [] : [detail,
          {..._branch(id: 'b-east', admin: false), 'nameEnglish': 'East Test household', 'nameNepali': 'पूर्व परीक्षण घरपरिवार'},
          {..._branch(id: 'b-west', closed: true, outside: true, manage: false, admin: false), 'nameEnglish': 'West Test household', 'nameNepali': 'पश्चिम परीक्षण घरपरिवार'},
        ],
      });
    }
    if (path == '/family-branches/b-raju/privacy') {
      closed = data['private'] == true;
      return jsonResponse(detail);
    }
    if (path == '/family-branches/b-raju/admins' && request.method == 'POST') {
      second = true;
      return jsonResponse(detail);
    }
    if (path == '/family-branches/b-raju/admins/p-hari' && request.method == 'DELETE') {
      // Actual admin step-down, not a fictional branch owner refusal.
      return jsonResponse({...detail, 'admins': [], 'isAdmin': false});
    }
    if (path == '/family-branches/b-raju') return jsonResponse(detail);
    return null;
  }
}

// Same vertical-list scrolling and focus handling as JOIN-72.
Future<void> _tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    await tester.drag(find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical).last,
      const Offset(0, -220), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target);
  for (var i = 0; i < 20; i++) { await tester.pump(const Duration(milliseconds: 100)); }
}
Finder _field(String value) => find.byKey(ValueKey(value));
Future<void> _key(WidgetTester tester, String value) => _tap(tester, _field(value));
Future<void> _reveal(WidgetTester tester, String value) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && _field(value).evaluate().isEmpty; i++) {
    await tester.drag(find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical).last,
      const Offset(0, -220), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(_field(value)), alignment: 0);
  await tester.pumpAndSettle();
}
Future<void> _searchMina(WidgetTester tester, String container) async {
  final input = find.descendant(of: _field(container), matching: _field('person-finder'));
  await tester.ensureVisible(input);
  await tester.enterText(input, 'Mina');
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());
  for (final look in _looks) {
    _Story story() => _Story(); // Server.api registers its own disposal.
    Future<void> showPage(WidgetTester tester, Widget page) async {
      await pumpSmall(tester, page, language: look.language, dark: look.dark, scale: look.scale);
      await tester.pumpAndSettle();
    }
    Future<void> snap(WidgetTester tester, String step) async {
      await tester.pump(const Duration(seconds: 1));
      await picture(tester, '$step-${look.name}');
      expect(tester.takeException(), isNull);
    }
    Future<void> closePage(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    }
    Widget listPage(_Story s) => FamilyBranchesListScreen(api: s.api, family: Family.fromJson(_household(member: s.member)));
    Widget newPage(_Story s) => NewBranchScreen(api: s.api, family: Family.fromJson(_household()));
    Widget insidePage(_Story s) => BranchDetailScreen(api: s.api, branchId: 'b-raju');
    Widget privacyPage(_Story s) => BranchPrivacySettingScreen(api: s.api, branch: FamilyBranchDetail.fromJson(s.detail));
    Future<void> prepare(WidgetTester tester, _Story s) async {
      await showPage(tester, newPage(s));
      await _key(tester, 'ancestor-suggestion-p-raju');
      await tester.enterText(_field('new-branch-name-en'), 'Raju household');
    }

    testWidgets('BRANCH-74 01 My family entry ${look.name}', (tester) async {
      final s = story();
      await showPage(tester, FamilyGroupScreen(api: s.api));
      await _reveal(tester, 'family-branches-row');
      await snap(tester, '01-my-family-branches');
      await _key(tester, 'family-branches-row');
      expect(find.byType(FamilyBranchesListScreen), findsOneWidget);
      await snap(tester, '01-branches-open');
      await closePage(tester);
    });
    testWidgets('BRANCH-74 02 empty and three ${look.name}', (tester) async {
      final s = story()..empty = true;
      await showPage(tester, listPage(s));
      expect(_field('branches-empty'), findsOneWidget);
      await snap(tester, '02-list-empty');
      await closePage(tester);
      s.empty = false;
      await showPage(tester, listPage(s));
      await snap(tester, '02-list-three');
      await _reveal(tester, 'branches-item-b-west');
      await snap(tester, '02-list-third-closed');
      await closePage(tester);
    });
    testWidgets('BRANCH-74 03 make branch MISSING manual member selection ${look.name}', (tester) async {
      final s = story();
      await showPage(tester, newPage(s));
      await snap(tester, '03-empty-choose-start');
      // Names appear only after choosing the ancestor in the real screen.
      await _key(tester, 'ancestor-suggestion-p-raju');
      await snap(tester, '03-chosen-start-descendants');
      await _key(tester, 'new-branch-confirm');
      expect(_field('new-branch-name-error'), findsOneWidget);
      await _reveal(tester, 'new-branch-name-en');
      await snap(tester, '03-name-empty');
      await tester.enterText(_field('new-branch-name-en'), 'Raju household');
      await snap(tester, '03-name-typed');
      await _reveal(tester, 'new-branch-preview-summary');
      await snap(tester, '03-who-belongs-descendant-preview');
      await _key(tester, 'new-branch-add-admin');
      await _searchMina(tester, 'new-branch-admin-finder');
      await snap(tester, '03-admin-search');
      await _key(tester, 'person-finder-p-mina');
      await _reveal(tester, 'new-branch-admin-p-mina');
      await snap(tester, '03-admin-chosen');
      await closePage(tester);
    });
    testWidgets('BRANCH-74 04 last review and made MISSING separate review page ${look.name}', (tester) async {
      final s = story();
      await showPage(tester, listPage(s));
      await _key(tester, 'branches-create');
      await _key(tester, 'ancestor-suggestion-p-raju');
      await tester.enterText(_field('new-branch-name-en'), 'Raju household');
      await _reveal(tester, 'new-branch-preview-summary');
      await snap(tester, '04-last-look-in-form');
      await _key(tester, 'new-branch-confirm');
      expect(s.writes.last.$3, containsPair('personId', 'p-raju'));
      expect(s.writes.last.$3, containsPair('nameEnglish', 'Raju household'));
      expect(_field('branch-done-view-branch'), findsOneWidget);
      await snap(tester, '04-made');
      await _key(tester, 'branch-done-view-branch');
      expect(find.byType(BranchDetailScreen), findsOneWidget);
      await snap(tester, '04-made-open-branch');
      await closePage(tester);
    });
    testWidgets('BRANCH-74 05 MISSING invited admin yes and no ${look.name}', (tester) async {
      final s = story();
      await showPage(tester, insidePage(s));
      await _key(tester, 'branch-add-admin');
      await _searchMina(tester, 'branch-admin-finder');
      await _key(tester, 'person-finder-p-mina');
      expect(_field('branch-add-admin-yes'), findsOneWidget);
      await snap(tester, '05-missing-invite-direct-admin-confirmation');
      // This is Hari's confirmation, not Mina accepting an invitation.
      expect(s.writes, isEmpty);
      await closePage(tester);
    });
    testWidgets('BRANCH-74 06 inside people admins actions ${look.name}', (tester) async {
      final s = story();
      await showPage(tester, insidePage(s));
      await snap(tester, '06-inside');
      await _reveal(tester, 'branch-person-p-raju');
      await snap(tester, '06-people');
      await _reveal(tester, 'branch-admin-p-hari');
      await snap(tester, '06-who-looks-after');
      await _reveal(tester, 'branch-rename-row');
      await snap(tester, '06-actions');
      await closePage(tester);
    });
    testWidgets('BRANCH-74 07 open closed setting explanation ${look.name}', (tester) async {
      final s = story();
      s.outside = true;
      await showPage(tester, insidePage(s));
      await snap(tester, '07-open-seen-by-another-member');
      await _reveal(tester, 'branch-person-p-mina');
      await snap(tester, '07-open-people-visible');
      await closePage(tester);
      s.outside = false;
      await showPage(tester, privacyPage(s));
      await snap(tester, '07-open-setting');
      await _key(tester, 'branch-privacy-switch');
      await _reveal(tester, 'branch-privacy-save');
      await snap(tester, '07-closed-explanation');
      await _key(tester, 'branch-privacy-save');
      await snap(tester, '07-close-confirmation');
      await _key(tester, 'branch-privacy-confirm-yes');
      expect(s.closed, isTrue);
      expect(_field('branch-privacy-saved'), findsOneWidget);
      await snap(tester, '07-closed-saved');
      await _key(tester, 'branch-privacy-switch');
      await _key(tester, 'branch-privacy-save');
      await snap(tester, '07-open-again-confirmation');
      // Do not save immediately: the real setting explains the 24-hour limit.
      await closePage(tester);
    });
    testWidgets('BRANCH-74 08 outsider closed ${look.name}', (tester) async {
      final s = story()..closed = true..outside = true;
      await showPage(tester, BranchOutsideScreen(api: s.api, branchId: 'b-raju'));
      await snap(tester, '08-closed-outside');
      await _reveal(tester, 'outside-branch-hidden');
      expect(_field('outside-branch-owner-admins'), findsNothing);
      await snap(tester, '08-hidden-people-posts-events');
      await closePage(tester);
    });
    testWidgets('BRANCH-74 09 MISSING ownership handover only-owner leave ${look.name}', (tester) async {
      final s = story();
      await showPage(tester, insidePage(s));
      await _key(tester, 'branch-add-admin');
      await _searchMina(tester, 'branch-admin-finder');
      await _key(tester, 'person-finder-p-mina');
      await snap(tester, '09-missing-handover-add-admin-instead');
      await _key(tester, 'branch-add-admin-yes');
      expect(s.second, isTrue);
      await _reveal(tester, 'branch-admin-p-mina');
      await snap(tester, '09-second-admin-added');
      await closePage(tester);
      final alone = story();
      await showPage(tester, insidePage(alone));
      await _key(tester, 'branch-remove-admin-p-hari');
      await snap(tester, '09-only-admin-step-down-missing-owner-leave');
      // Do not pretend this admin dialog is an ownership safeguard.
      expect(alone.writes, isEmpty);
      await closePage(tester);
    });
    testWidgets('BRANCH-74 10 MISSING separate close objection days ${look.name}', (tester) async {
      final s = story();
      await showPage(tester, insidePage(s));
      await _reveal(tester, 'branch-admin-website-note');
      await snap(tester, '10-missing-requests-admin-website-note');
      await closePage(tester);
    });
    testWidgets('BRANCH-74 11 MISSING shared event audience flow ${look.name}', (tester) async {
      final s = story()..closed = true;
      await showPage(tester, privacyPage(s));
      final eventCopy = find.textContaining(look.language == 'ne' ? 'लाई पठाइएका पोस्ट र कार्यक्रम' : 'Posts and events sent to ');
      // Photograph the actual privacy explanation, not a fabricated event.
      expect(eventCopy, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(eventCopy), alignment: 0);
      await tester.pumpAndSettle();
      await snap(tester, '11-missing-event-flow-privacy-explanation');
      await closePage(tester);
    });
    testWidgets('BRANCH-74 12 offline 03 07 09 MISSING handover ${look.name}', (tester) async {
      final s = story();
      await prepare(tester, s);
      s.offlineWrites = true;
      await _key(tester, 'new-branch-confirm');
      expect(_field('new-branch-submit-error'), findsOneWidget);
      await snap(tester, '12-offline-create');
      await _reveal(tester, 'new-branch-name-en');
      expect(tester.widget<TextField>(_field('new-branch-name-en')).controller?.text, 'Raju household');
      await snap(tester, '12-create-name-kept');
      await closePage(tester);
      await showPage(tester, privacyPage(s));
      await _key(tester, 'branch-privacy-switch');
      await _key(tester, 'branch-privacy-save');
      await _key(tester, 'branch-privacy-confirm-yes');
      expect(s.closed, isFalse);
      expect(_field('branch-privacy-error'), findsOneWidget);
      await _reveal(tester, 'branch-privacy-error');
      await snap(tester, '12-offline-privacy');
      await _reveal(tester, 'branch-privacy-switch');
      expect(tester.widget<Switch>(_field('branch-privacy-switch')).value, isTrue);
      await snap(tester, '12-privacy-choice-kept');
      await closePage(tester);
      await showPage(tester, insidePage(s));
      await _key(tester, 'branch-add-admin');
      await _searchMina(tester, 'branch-admin-finder');
      await _key(tester, 'person-finder-p-mina');
      await _key(tester, 'branch-add-admin-yes');
      expect(_field('branch-detail-problem'), findsOneWidget);
      await _reveal(tester, 'branch-detail-problem');
      await snap(tester, '12-offline-add-admin-missing-handover');
      expect(s.second, isFalse);
      // The finder closes on submit: reopening shows that its query was lost.
      await _key(tester, 'branch-add-admin');
      final input = find.descendant(of: _field('branch-admin-finder'), matching: _field('person-finder'));
      expect(tester.widget<TextField>(input).controller?.text, isEmpty);
      await _reveal(tester, 'branch-admin-finder');
      await snap(tester, '12-admin-search-not-kept');
      await closePage(tester);
    });
    testWidgets('BRANCH-74 13 member without role ${look.name}', (tester) async {
      final s = story()..member = true;
      await showPage(tester, FamilyGroupScreen(api: s.api));
      await _key(tester, 'family-branches-row');
      expect(find.byType(FamilyBranchesListScreen), findsOneWidget);
      expect(_field('branches-create'), findsNothing);
      await snap(tester, '13-member-list');
      await _reveal(tester, 'branches-owner-only-note');
      await snap(tester, '13-member-owner-only-explanation');
      await closePage(tester);
    });
  }
}
