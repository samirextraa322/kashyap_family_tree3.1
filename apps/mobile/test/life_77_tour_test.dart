// LIFE-77: Hari Test, 45, a fictional family admin, and Sita Test, a member.
// One year's changes are story context, not inferred birthdays or calendar data.
// Existing BS date fixture below is reused from mobile_integration_corrections_test.
// Mocked picture tour, not proof of server permissions, reminders or concurrency.
// MISSING (English and Nepali lib searches):
// 01 wife's originating family and a preview of what each family can see.
// 02 wedding date entry, year-only marriage date (model has only marriageDateBs).
// 03 unnamed baby entry and choosing both parents together.
// 04 divorce/separation entry and retaining children through that operation.
// 05 reviewed reversal of passing and reminder consequences remain unavailable.
// 06 replace wrong parent / undo (review can display removal, no creation form).
// 07 joining duplicates / undo (comparison and report only).
// 08 admin editing somebody else's current address (read-only on person page).
// 09 turning-18 transition screen (minor protection exists, no birthday action).
// 10 step-parent wording (Adoptive exists in Family connections).
// 12 remove person from tree / restore (account deletion is a different action).
// 13 person edit audit history (request outcomes exist; event/branch histories
//    are not a person's edit history).
// 14 simultaneous-edit resolution (own CONFLICT_DETECTED correction exists).
// 15 offline wrong-parent correction and removal: missing underlying forms.
// Search vocabulary: marriage/wedding/divorce/separation/adoptive/step-parent,
// death/passing/undo/restore/remove person/currentAddress/18/history/conflict;
// विवाह/जीवनसाथी/सम्बन्धविच्छेद/विछोड/दत्तक/सौते/मृत्यु/दिवंगत/फिर्ता/
// हटाउने/ठेगाना/१८/इतिहास/सच्याउने. Labels alone are not working screens.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/same_person_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;
import 'tree_cards_test.dart' show Family;

const _looks = [
  (name: 'ne-light', language: 'ne', dark: false, scale: 2.0),
  (name: 'en-dark', language: 'en', dark: true, scale: 2.0),
  (name: 'ne-light-1.6', language: 'ne', dark: false, scale: 1.6),
];
// An already used synthetic BS fixture, no AD conversion or Tithi invented.
const _recordedBs = '2083-01-01';
const _names = {
  'hari': ('Hari Test', 'हरि परीक्षण'),
  'sita': ('Sita Test', 'सीता परीक्षण'),
  'son': ('Navin Test', 'नवीन परीक्षण'),
  'wife': ('Mina Test', 'मीना परीक्षण'),
  'baby': ('Nisha Test', 'निशा परीक्षण'),
  'copy': ('Navin Test Two', 'नवीन परीक्षण दुई'),
};

class _Story {
  _Story() {
    api = GenealogyApiService(
      client: MockClient(answer),
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
    );
    signIn('hari');
    addTearDown(api.dispose);
    for (final entry in _names.entries) {
      tree.add(entry.key, entry.value.$2, entry.value.$1,
          gender:
              ['sita', 'wife', 'baby'].contains(entry.key) ? 'FEMALE' : 'MALE');
    }
    tree.child('son', ['hari', 'sita']);
    tree.marry('son', 'wife');
    tree.child('baby', ['son', 'wife']);
  }
  late final GenealogyApiService api;
  final tree = Family('hari');
  bool offline = false, deceased = false, protected = false;
  String viewer = 'hari';
  String? marriageDate;
  String currentAddress = 'Fictional village';
  final writes = <Map<String, dynamic>>[];
  final reports = <Map<String, dynamic>>[];
  final requests = <Map<String, dynamic>>[];

  void signIn(String who) {
    viewer = who;
    final claims = base64Url.encode(utf8.encode(jsonEncode({
      'sub': 'u-$who',
      'roles': [who == 'hari' ? 'ADMIN' : 'MEMBER'],
    })));
    api.setAuthToken('fixture.$claims.fixture');
  }

  Map<String, dynamic> summary(String id) => {
        'id': id,
        'primaryNameEnglish': _names[id]!.$1,
        'primaryNameNepali': _names[id]!.$2,
        'gender': ['wife', 'sita', 'baby'].contains(id) ? 'FEMALE' : 'MALE',
        'livingStatus': id == 'hari' && deceased ? 'DECEASED' : 'LIVING',
        'isClaimed': false,
        if (id == 'baby') 'isMinorProtected': protected,
      };
  Map<String, dynamic> person(String id) => {
        ...summary(id),
        'names': <Object>[],
        'parents': [
          for (final (parent, child) in tree.parents)
            if (child == id)
              {
                'personId': parent,
                'parentType': 'BIOLOGICAL',
                'person': summary(parent)
              },
        ],
        'spouses': [
          for (final (a, b) in tree.couples)
            if (id == a || id == b)
              {
                'id': 'marriage-$a-$b',
                'spousePersonId': id == a ? b : a,
                'status': 'CURRENT',
                'person': summary(id == a ? b : a),
                if (marriageDate != null) 'marriageDateBs': marriageDate,
              },
        ],
        'children': [
          for (final (parent, child) in tree.parents)
            if (parent == id) {'personId': child, 'person': summary(child)},
        ],
        'siblings': <Object>[],
        if (id == 'wife') 'currentAddress': currentAddress,
      };

  Map<String, dynamic> row(String id, {String status = 'PENDING'}) => {
        'id': id, 'requesterUserId': 'u-sita',
        'requesterName': {'en': 'Sita Test', 'ne': 'सीता परीक्षण'},
        'personName': {'en': 'Navin Test', 'ne': 'नवीन परीक्षण'},
        'personId': 'son', 'targetPersonId': 'son',
        'type': 'EDIT_PERSON', 'status': status, 'version': 2,
        'reason': 'Sita reports a fictional correction',
        'proposedChanges': {'occupation': 'Fictional gardener'},
        'changes': [
          {
            'field': 'occupation',
            'old': 'Fictional teacher',
            'new': 'Fictional gardener'
          }
        ],
        // No invented calendar time is claimed for this request.
      };

  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method != 'GET' && offline) {
      throw http.ClientException('Offline');
    }
    if (path == '/change-requests' && request.method == 'POST') {
      writes.add(body);
      final id = 'request-${writes.length}';
      requests
          .add({...row(id), ...body, 'id': id, 'requesterUserId': 'u-$viewer'});
      return jsonResponse(
          {'id': id, 'status': 'PENDING', 'confirmation': 'ADMIN'}, 201);
    }
    if (path == '/change-requests/to-decide') {
      return jsonResponse(
          requests.where((r) => r['status'] == 'PENDING').toList());
    }
    if (path == '/claims/to-decide') return jsonResponse([]);
    if (path == '/change-requests') return jsonResponse(requests);
    for (final row in requests) {
      if (path == '/change-requests/${row['id']}/review') {
        row['status'] = body['status'];
        row['reviewNotes'] = body['reviewNotes'];
        row['reviewedByUserId'] = 'u-hari';
        return jsonResponse(row);
      }
      if (path == '/change-requests/${row['id']}/resubmit') {
        row.addAll(body);
        row['status'] = 'PENDING';
        return jsonResponse(row);
      }
      if (path == '/change-requests/${row['id']}') return jsonResponse(row);
    }
    if (path == '/genealogy/duplicates/reports') {
      reports.add(body);
      return jsonResponse({'outcome': 'SENT'});
    }
    if (path == '/capabilities') return jsonResponse({});
    if (path == '/profile/me') return jsonResponse({'personId': viewer});
    if (path == '/genealogy/search') {
      return jsonResponse({
        'items': [summary('wife'), summary('baby')],
        'total': 2
      });
    }
    if (path.endsWith('/tree')) {
      tree.people['hari']!['livingStatus'] = deceased ? 'DECEASED' : 'LIVING';
      return tree.answer(request);
    }
    if (path.startsWith('/genealogy/people/')) {
      final id = request.url.pathSegments.last;
      if (_names.containsKey(id)) return jsonResponse(person(id));
    }
    if (path.startsWith('/chat/reach/')) {
      return jsonResponse({'action': 'NONE'});
    }
    // Unimplemented reads are refusals, never a fictional successful screen.
    return jsonResponse({}, 404);
  }
}

Finder _field(String value) => find.byKey(ValueKey(value));
/// The page's own list: a field of several lines scrolls by itself too.
Finder _page() => find
    .byElementPredicate((e) =>
        e.widget is Scrollable &&
        axisDirectionToAxis((e.widget as Scrollable).axisDirection) ==
            Axis.vertical &&
        e.findAncestorWidgetOfExactType<EditableText>() == null)
    .last;
Future<void> _reveal(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    await tester.drag(
        _page(),
        const Offset(0, -220),
        warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  // Twice: a lazy list measures its rows again after the first move.
  for (var i = 0; i < 2; i++) {
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 300));
  }
}

// Same unfocus, vertical list scrolling and settling as MINE-75.
Future<void> _tap(WidgetTester tester, Finder target) async {
  await _reveal(tester, target);
  await tester.tap(target);
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _key(WidgetTester tester, String key) => _tap(tester, _field(key));
Future<void> _type(WidgetTester tester, String key, String text) async {
  await _reveal(tester, _field(key));
  await tester.enterText(_field(key), text);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  for (final look in _looks) {
    String words(String en, String ne) => look.language == 'ne' ? ne : en;
    Future<void> showPage(WidgetTester tester, Widget page) async {
      await pumpSmall(tester, page,
          language: look.language, dark: look.dark, scale: look.scale);
      await tester.pumpAndSettle();
    }

    Future<void> snap(WidgetTester tester, String step) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(seconds: 1));
      await picture(tester, '$step-${look.name}');
      expect(tester.takeException(), isNull);
    }

    Future<void> closePage(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    }

    Widget form(_Story s, String type, {String id = 'son'}) =>
        ChangeRequestScreen(
            personId: id,
            personName: words(_names[id]!.$1, _names[id]!.$2),
            apiService: s.api,
            initialType: type);
    Widget detail(_Story s, String id) => PersonDetailScreen(
        personId: id, apiService: s.api, viewerPersonId: s.viewer);
    Widget treePage(_Story s) => ReadOnlyTreeScreen(
        rootPersonId: 'hari', myPersonId: 'hari', apiService: s.api);
    Future<void> choose(
            WidgetTester tester, String key, String en, String ne) =>
        _tap(
            tester,
            find.descendant(
                of: _field(key), matching: find.text(words(en, ne))));
    Future<void> spouse(WidgetTester tester) async {
      await _type(tester, 'spouse-nepali-name', 'मीना परीक्षण');
      await _type(tester, 'spouse-english-name', 'Mina Test');
      await choose(tester, 'spouse-gender', 'Female', 'महिला');
      await choose(tester, 'spouse-living-status', 'Living', 'जीवित');
    }

    testWidgets(
        'LIFE-77 01 wedding MISSING: originating family and both audiences ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, form(s, 'ADD_SPOUSE'));
      await spouse(tester);
      await _type(tester, 'new-proposal-reason',
          'Sita told Hari about this fictional wedding.');
      await snap(tester, '01-wedding-wife-identity');
      await _key(tester, 'new-proposal-submit');
      expect(s.writes.single['type'], 'ADD_SPOUSE');
      expect(s.writes.single['targetPersonId'], 'son');
      expect(s.writes.single['proposedChanges'], {
        'primaryNameNepali': 'मीना परीक्षण',
        'primaryNameEnglish': 'Mina Test',
        'gender': 'FEMALE',
        'livingStatus': 'LIVING',
      });
      await snap(tester, '01-wedding-waiting-for-admin');
      await closePage(tester);
      // Separate server read fixture: not an assertion that a pending write applied.
      await showPage(tester, detail(s, 'son'));
      await _reveal(tester, find.text(words('Mina Test', 'मीना परीक्षण')));
      await snap(
          tester, '01-recorded-wife-missing-origin-and-visibility-preview');
      await closePage(tester);
    });

    testWidgets(
        'LIFE-77 02 MISSING: wedding date entry and year-only ${look.name}',
        (tester) async {
      final s = _Story()..marriageDate = _recordedBs;
      await showPage(tester, detail(s, 'son'));
      await _reveal(tester, find.textContaining(words('Married:', 'विवाह:')));
      await snap(tester, '02-recorded-bs-wedding-date');
      await closePage(tester);
      s.marriageDate = null;
      await showPage(tester, detail(s, 'son'));
      await _reveal(tester, find.text(words('Mina Test', 'मीना परीक्षण')));
      expect(find.textContaining(words('Married:', 'विवाह:')), findsNothing);
      await snap(tester, '02-wedding-date-not-recorded-missing-year-only');
      await closePage(tester);
      await showPage(tester, form(s, 'ADD_SPOUSE'));
      await _reveal(tester, _field('new-proposal-submit'));
      await snap(tester, '02-spouse-form-missing-wedding-date-choices');
      await closePage(tester);
    });

    testWidgets(
        'LIFE-77 03 baby then name MISSING: unnamed baby and both parents ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, form(s, 'ADD_CHILD'));
      await choose(tester, 'child-gender', 'Female', 'महिला');
      await choose(tester, 'child-living-status', 'Living', 'जीवित');
      await _key(tester, 'new-proposal-submit');
      expect(s.writes, isEmpty);
      await snap(tester, '03-unnamed-baby-name-required');
      await _type(tester, 'child-nepali-name', 'निशा परीक्षण');
      await snap(tester, '03-name-chosen-later');
      await _key(tester, 'new-proposal-submit');
      expect(s.writes.single['targetPersonId'], 'son');
      expect(s.writes.single['type'], 'ADD_CHILD');
      expect((s.writes.single['proposedChanges'] as Map)['primaryNameNepali'],
          'निशा परीक्षण');
      await snap(tester, '03-named-child-sent-through-one-parent');
      await closePage(tester);
    });

    testWidgets(
        'LIFE-77 04 MISSING: separation divorce children preservation ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, form(s, 'EDIT_PERSON'));
      await _reveal(tester, _field('proposal-request-type'));
      await snap(tester, '04-actions-missing-divorce-separation');
      await closePage(tester);
      await showPage(tester, form(s, 'ADD_SPOUSE'));
      await spouse(tester);
      await _type(tester, 'spouse-nepali-name', 'तारा परीक्षण');
      await _type(tester, 'spouse-english-name', 'Tara Test');
      await _type(tester, 'new-proposal-reason',
          'Fictional second marriage; earlier relationship needs review.');
      await snap(tester, '04-another-spouse-no-separation-control');
      await _key(tester, 'new-proposal-submit');
      expect(s.writes.single['type'], 'ADD_SPOUSE');
      await closePage(tester);
      for (final id in ['son', 'wife']) {
        await showPage(tester, detail(s, id));
        await _reveal(tester, find.text(words('Nisha Test', 'निशा परीक्षण')));
        await snap(tester, '04-existing-child-on-$id-page');
        await closePage(tester);
      }
      // Both existing links are fixtures; no divorce operation was offered.
    });

    testWidgets(
        'LIFE-77 05 passing date year unknown MISSING: reverse reminders ${look.name}',
        (tester) async {
      final s = _Story();
      s.signIn('sita');
      await showPage(tester, detail(s, 'hari'));
      await _key(tester, 'person-menu');
      await snap(tester, '05-living-page-record-passing-action');
      await closePage(tester);
      for (final mode in ['date', 'year', 'unknown']) {
        await showPage(tester, form(s, 'RECORD_DEATH', id: 'hari'));
        if (mode == 'date') await _type(tester, 'death-date-bs', _recordedBs);
        if (mode == 'year') await _type(tester, 'death-year-bs', '2083');
        await _type(tester, 'new-proposal-reason',
            'Sita reports this fictional passing; $mode is all that is known.');
        await snap(tester, '05-passing-$mode');
        await _key(tester, 'new-proposal-submit');
        await snap(tester, '05-passing-$mode-confirmation');
        await _key(tester, 'passing-send-for-review');
        expect(
            s.writes.last['proposedChanges'],
            switch (mode) {
              'date' => {'deathDateBs': _recordedBs},
              'year' => {'deathYearBs': 2083},
              _ => <String, dynamic>{},
            });
        await snap(tester, '05-passing-$mode-awaits-review');
        await closePage(tester);
      }
      // A separately supplied approved state, not automatic approval of the above.
      s.deceased = true;
      await showPage(tester, detail(s, 'hari'));
      expect(_field('person-action-message'), findsNothing);
      await snap(tester, '05-recorded-passing-in-loving-memory');
      await _reveal(tester, _field('person-action-memorial'));
      await snap(tester, '05-memorial-action-missing-reverse-passing');
      await closePage(tester);
      await showPage(tester, treePage(s));
      await snap(tester, '05-recorded-passing-tree');
      await closePage(tester);
    });

    testWidgets(
        'LIFE-77 06 MISSING: wrong-parent replace children undo ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, detail(s, 'baby'));
      await _reveal(tester, find.text(words('Navin Test', 'नवीन परीक्षण')));
      await snap(tester, '06-existing-parents-no-replace-or-undo');
      await closePage(tester);
      await showPage(tester, form(s, 'ADD_PARENT', id: 'baby'));
      await snap(tester, '06-add-parent-is-not-replace-parent');
      expect(s.writes, isEmpty);
      await closePage(tester);
    });

    testWidgets(
        'LIFE-77 07 duplicate compare report MISSING: join undo ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(
          tester,
          SamePersonScreen(
              api: s.api,
              first: PersonDetail.fromJson(s.person('son')),
              secondId: 'copy'));
      expect(_field('same-person-son'), findsOneWidget);
      expect(_field('same-person-copy'), findsOneWidget);
      await snap(tester, '07-compare-two-records');
      await _type(tester, 'same-person-note',
          'Sita says these fictional records describe one person.');
      await snap(tester, '07-duplicate-note');
      await _key(tester, 'same-person-send');
      expect(s.reports.single, {
        'personAId': 'son',
        'personBId': 'copy',
        'note': 'Sita says these fictional records describe one person.'
      });
      await snap(tester, '07-reported-nothing-changed-missing-join-undo');
      await closePage(tester);
    });

    testWidgets(
        'LIFE-77 08 moved MISSING: admin current-address editor ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, detail(s, 'wife'));
      await _reveal(tester, find.text('Fictional village'));
      await snap(tester, '08-current-address-read-only');
      await closePage(tester);
      // Separate recorded state supplied by the server, not a mobile edit.
      s.currentAddress = 'Fictional address abroad';
      await showPage(tester, detail(s, 'wife'));
      await _reveal(tester, find.text('Fictional address abroad'));
      await snap(tester, '08-recorded-address-abroad');
      await closePage(tester);
      await showPage(tester, form(s, 'EDIT_PERSON', id: 'wife'));
      await _reveal(tester, _field('new-proposal-submit'));
      await snap(tester, '08-details-form-missing-current-address');
      expect(s.writes, isEmpty);
      await closePage(tester);
    });

    testWidgets('LIFE-77 09 MISSING: turning-18 transition ${look.name}',
        (tester) async {
      final s = _Story()..protected = true;
      await showPage(tester, detail(s, 'baby'));
      await snap(tester, '09-server-protected-person');
      await closePage(tester);
      // Server-provided protection states, no guessed birth date or age calculation.
      s.protected = false;
      await showPage(tester, detail(s, 'baby'));
      await snap(
          tester, '09-server-unprotected-person-missing-turning-18-action');
      expect(s.writes, isEmpty);
      await closePage(tester);
    });

    testWidgets('LIFE-77 10 adoptive MISSING: step-parent words ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(
          tester,
          LinkRequestCreateScreen(
              api: s.api,
              ownPersonId: 'hari',
              childFirst: true,
              query: 'Nisha'));
      await _key(tester, 'link-person-baby');
      await _key(tester, 'link-more');
      await _key(tester, 'link-role-adoptive');
      await snap(tester, '10-adoptive-child-choice');
      await _reveal(tester, _field('link-send'));
      await snap(tester, '10-adoptive-review-before-send');
      // Stop before consent: this is Hari's own connection, not an admin
      // assigning another couple's adopted child or an invented step-parent.
      expect(s.writes, isEmpty);
      await closePage(tester);
    });

    testWidgets(
        'LIFE-77 11 Sita correction Hari accepts refuses Sita outcomes ${look.name}',
        (tester) async {
      final s = _Story()..signIn('sita');
      await showPage(tester, form(s, 'EDIT_PERSON'));
      await _type(tester, 'edit-english-name', 'Navin Example Test');
      await _type(tester, 'new-proposal-reason',
          'Sita reports a fictional name correction.');
      await snap(tester, '11-sita-correction');
      await _key(tester, 'new-proposal-submit');
      await snap(tester, '11-sita-sent');
      await closePage(tester);
      // Queue changes are a server display shape, distinct from proposedChanges.
      s.requests.single['changes'] = [
        {
          'field': 'primaryNameEnglish',
          'old': 'Navin Test',
          'new': 'Navin Example Test'
        }
      ];
      s.requests.add(s.row('refuse'));
      s.signIn('hari');
      await showPage(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child: ReviewSection(
                      api: s.api, familyId: 'fictional-family'))));
      await _reveal(tester, _field('review-yes-change-request-1'));
      await snap(tester, '11-hari-sees-sita-request');
      await _key(tester, 'review-yes-change-request-1');
      await snap(tester, '11-accept-consequences');
      await _key(tester, 'review-confirm-yes');
      expect(s.requests.first['status'], 'APPROVED');
      await _key(tester, 'review-no-change-refuse');
      await _key(tester, 'review-sentence-0');
      await snap(tester, '11-refuse-with-reason');
      await _key(tester, 'review-send');
      expect(s.requests.last['status'], 'REJECTED');
      await snap(tester, '11-hari-refused');
      await closePage(tester);
      s.signIn('sita');
      for (final id in ['request-1', 'refuse']) {
        await showPage(
            tester, MyChangeRequestsScreen(api: s.api, initialId: id));
        await snap(tester, '11-sita-result-$id');
        expect(_field('proposal-resubmit'), findsNothing);
        await closePage(tester);
      }
    });

    testWidgets(
        'LIFE-77 12 MISSING: remove mistaken person and restore ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, detail(s, 'copy'));
      await _key(tester, 'person-menu');
      await snap(tester, '12-person-menu-missing-remove-and-restore');
      expect(s.writes, isEmpty);
      await closePage(tester);
      await showPage(tester, treePage(s));
      await snap(tester, '12-tree-missing-person-removal-workflow');
      await closePage(tester);
    });

    testWidgets('LIFE-77 13 MISSING: person audit who what when ${look.name}',
        (tester) async {
      final s = _Story()..signIn('sita');
      s.requests.add(s.row('past', status: 'APPROVED')
        ..['reviewNotes'] = 'Hari checked this fictional correction.');
      await showPage(
          tester, MyChangeRequestsScreen(api: s.api, initialId: 'past'));
      await snap(tester, '13-request-outcome-is-not-person-audit-history');
      await closePage(tester);
      await showPage(tester, detail(s, 'son'));
      await _key(tester, 'person-menu');
      await snap(tester, '13-person-menu-missing-edit-history');
      await closePage(tester);
    });

    testWidgets(
        'LIFE-77 14 conflict MISSING: simultaneous-edit resolution ${look.name}',
        (tester) async {
      final s = _Story()..signIn('sita');
      s.requests.add(s.row('conflict', status: 'CONFLICT_DETECTED'));
      await showPage(
          tester, MyChangeRequestsScreen(api: s.api, initialId: 'conflict'));
      await snap(tester, '14-server-reports-conflict');
      await _type(tester, 'proposal-occupation',
          'Fictional gardener confirmed by Sita');
      await _type(tester, 'proposal-reason',
          'Hari and Sita checked the fictional detail together.');
      await snap(tester, '14-correct-own-conflicting-request');
      await _key(tester, 'proposal-resubmit');
      expect(s.requests.single['status'], 'PENDING');
      await snap(tester, '14-resubmitted-for-review-missing-live-collision');
      await closePage(tester);
    });

    testWidgets(
        'LIFE-77 15 offline 01 05 MISSING: 06 12 unavailable forms ${look.name}',
        (tester) async {
      final s = _Story()..offline = true;
      await showPage(tester, form(s, 'ADD_SPOUSE'));
      await spouse(tester);
      await _key(tester, 'new-proposal-submit');
      expect(s.writes, isEmpty);
      await snap(tester, '15-offline-01-not-sent');
      await _reveal(tester, _field('spouse-nepali-name'));
      expect(
          tester
              .widget<TextField>(_field('spouse-nepali-name'))
              .controller
              ?.text,
          'मीना परीक्षण');
      await snap(tester, '15-offline-01-typed-name-kept');
      s.offline = false;
      await _key(tester, 'new-proposal-submit');
      expect(s.writes, hasLength(1));
      await snap(tester, '15-online-01-retry-sent');
      await closePage(tester);
      s.offline = true;
      await showPage(tester, form(s, 'RECORD_DEATH', id: 'hari'));
      await _type(tester, 'death-year-bs', '2083');
      await _type(tester, 'new-proposal-reason',
          'Fictional report from Sita, year only.');
      await _key(tester, 'new-proposal-submit');
      await _key(tester, 'passing-send-for-review');
      await snap(tester, '15-offline-05-not-sent');
      await _reveal(tester, _field('death-year-bs'));
      expect(tester.widget<TextField>(_field('death-year-bs')).controller?.text,
          '2083');
      await snap(tester, '15-offline-05-year-kept');
      await _type(tester, 'new-proposal-reason',
          'Fictional report from Sita, clarified after failure.');
      s.offline = false;
      await _key(tester, 'new-proposal-submit');
      await _key(tester, 'passing-send-for-review');
      expect(s.writes.last['reason'],
          'Fictional report from Sita, clarified after failure.');
      await snap(tester, '15-online-05-updated-note-sent');
      await closePage(tester);
      await showPage(tester, form(s, 'ADD_PARENT', id: 'baby'));
      await snap(tester, '15-missing-06-offline-replace-parent');
      await closePage(tester);
      await showPage(tester, detail(s, 'copy'));
      await _key(tester, 'person-menu');
      await snap(tester, '15-missing-12-offline-remove-restore');
      await closePage(tester);
    });
  }
}
