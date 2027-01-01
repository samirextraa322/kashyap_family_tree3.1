import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/branches/branch_detail_screen.dart';
import 'package:kashyap_mobile/screens/branches/branch_done_screen.dart';
import 'package:kashyap_mobile/screens/branches/branch_privacy_setting_screen.dart';
import 'package:kashyap_mobile/screens/branches/branches_shared.dart';
import 'package:kashyap_mobile/screens/branches/new_branch_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/family_branches.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/look/quiet_loading.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'start_right_test.dart' show Server;
import 'support/pictures.dart' show loadFonts, pumpSmall, looks;

Map<String, dynamic> _person(String id, String en, String ne) => {
      'personId': id,
      'nameEnglish': en,
      'nameNepali': ne,
    };
final _raju = _person('p-raju', 'Raju Test', 'राजु परीक्षण');
final _hari = _person('p-hari', 'Hari Test', 'हरि परीक्षण');
final _mina = _person('p-mina', 'Mina Test', 'मीना परीक्षण');
Map<String, dynamic> _household({bool member = false}) => family(
      role: member ? 'MEMBER' : 'OWNER',
      members: 12,
      people: 40,
      en: 'Test family',
      ne: 'परीक्षण परिवार',
      personId: 'p-hari',
      admins: [
        {..._hari, 'role': 'OWNER'}
      ],
    );
Map<String, dynamic> _branch(
        {String id = 'b-raju',
        bool closed = false,
        bool outside = false,
        bool manage = true,
        bool admin = true,
        bool second = false}) =>
    {
      'branchId': id,
      'familyId': 'family-1',
      'nameEnglish': 'Raju household',
      'nameNepali': 'राजुको घरपरिवार',
      'isPrivate': closed,
      'firstAncestor': _raju,
      'peopleCount': outside && closed ? null : 12,
      'isMember': !outside,
      'isAdmin': admin,
      'canManage': manage,
      'canOfferToLookAfter': false,
      'needsSecondAdmin': !second,
      'version': 1,
      'admins': outside && closed
          ? <Map<String, dynamic>>[]
          : [
              {..._hari, 'me': admin && !outside},
              if (second) {..._mina, 'me': false},
            ],
      'members':
          outside && closed ? <Map<String, dynamic>>[] : [_raju, _mina, _hari],
    };

class _Story {
  _Story() {
    server.on = answer;
  }
  final server = Server(people: [
    {
      'id': 'p-mina',
      'primaryNameEnglish': 'Mina Test',
      'primaryNameNepali': 'मीना परीक्षण',
      'gender': 'FEMALE',
      'livingStatus': 'LIVING',
      'isClaimed': true,
      'isMinorProtected': false,
    }
  ]);
  bool empty = false, member = false, closed = false, outside = false;
  bool second = false, offlineWrites = false;
  bool losePrivacyReply = false, failPrivacyRead = false;
  int detailReads = 0, historyReads = 0;
  List<Map<String, dynamic>> changes = [];
  final writes = <(String, String, Map<String, dynamic>)>[];
  late final GenealogyApiService api = server.api();
  Map<String, dynamic> get detail => _branch(
      closed: closed,
      outside: outside,
      manage: !member && !outside,
      admin: !member && !outside,
      second: second);
  http.Response? answer(http.Request request) {
    final path = request.url.path;
    final data = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method != 'GET') {
      writes.add((request.method, path, data));
      if (offlineWrites) throw http.ClientException('Offline');
    }
    if (path == '/capabilities') {
      return jsonResponse({'familiesStart': true, 'familyBranches': true});
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'families': [_household(member: member)],
        'canStartFamily': false
      });
    }
    if (path == '/families/family-1') {
      return jsonResponse(_household(member: member));
    }
    if (path == '/families/family-1/branch-ancestors') {
      return jsonResponse({
        'ancestors': [_raju, _hari]
      });
    }
    if (path == '/families/family-1/branches/preview') {
      return jsonResponse({
        'peopleCount': 12,
        'byChild': [
          {..._mina, 'peopleCount': 11}
        ],
      });
    }
    if (path == '/families/family-1/branch-changes') {
      historyReads++;
      return jsonResponse({'changes': changes});
    }
    if (path == '/families/family-1/branches') {
      if (request.method == 'POST') return jsonResponse(detail, 201);
      return jsonResponse({
        'familyId': 'family-1',
        'canCreate': !member,
        'branches': empty
            ? []
            : [
                detail,
                {
                  ..._branch(id: 'b-east', admin: false),
                  'nameEnglish': 'East Test household',
                  'nameNepali': 'पूर्व परीक्षण घरपरिवार'
                },
                {
                  ..._branch(
                      id: 'b-west',
                      closed: true,
                      outside: true,
                      manage: false,
                      admin: false),
                  'nameEnglish': 'West Test household',
                  'nameNepali': 'पश्चिम परीक्षण घरपरिवार'
                },
              ],
      });
    }
    if (path == '/family-branches/b-raju/privacy') {
      closed = data['private'] == true;
      if (losePrivacyReply) throw http.ClientException('Lost reply');
      return jsonResponse(detail);
    }
    if (path == '/family-branches/b-raju/admins' && request.method == 'POST') {
      second = true;
      return jsonResponse(detail);
    }
    if (path == '/family-branches/b-raju/admins/p-hari' &&
        request.method == 'DELETE') {
      // Actual admin step-down, not a fictional branch owner refusal.
      return jsonResponse({...detail, 'admins': [], 'isAdmin': false});
    }
    if (path == '/family-branches/b-raju') {
      detailReads++;
      if (failPrivacyRead) throw http.ClientException('Offline');
      return jsonResponse(detail);
    }
    return null;
  }
}

// Same vertical-list scrolling and focus handling as JOIN-72.
Future<void> _tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    await tester.drag(
        find
            .byWidgetPredicate((w) =>
                w is Scrollable &&
                axisDirectionToAxis(w.axisDirection) == Axis.vertical)
            .last,
        const Offset(0, -220),
        warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target);
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _field(String value) => find.byKey(ValueKey(value));
Future<void> _key(WidgetTester tester, String value) =>
    _tap(tester, _field(value));
Future<void> _reveal(WidgetTester tester, String value) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && _field(value).evaluate().isEmpty; i++) {
    await tester.drag(
        find
            .byWidgetPredicate((w) =>
                w is Scrollable &&
                axisDirectionToAxis(w.axisDirection) == Axis.vertical)
            .last,
        const Offset(0, -220),
        warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(_field(value)), alignment: 0);
  await tester.pumpAndSettle();
}

Future<void> _searchMina(WidgetTester tester, String container) async {
  final input =
      find.descendant(of: _field(container), matching: _field('person-finder'));
  await tester.ensureVisible(input);
  await tester.enterText(input, 'Mina');
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  for (final look in looks) {
    for (final scale in [1.6, 2.0]) {
      final variant = '${look.name} $scale';
      final ne = look.language == 'ne';
      Future<void> showPage(WidgetTester tester, Widget page) async {
        await pumpSmall(tester, page,
            language: look.language, dark: look.dark, scale: scale);
        await tester.pumpAndSettle();
      }

      Future<void> closePage(WidgetTester tester) async {
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
      }

      Widget newPage(_Story s,
              {Future<void> Function(NewBranchResult)? onCreated}) =>
          NewBranchScreen(
              api: s.api,
              family: Family.fromJson(_household()),
              onCreated: onCreated);
      Widget privacyPage(_Story s) => BranchPrivacySettingScreen(
          api: s.api, branch: FamilyBranchDetail.fromJson(s.detail));
      Widget insidePage(_Story s) =>
          BranchDetailScreen(api: s.api, branchId: 'b-raju');
      Future<void> chooseAdmin(WidgetTester tester) async {
        await _key(tester, 'branch-add-admin');
        await _searchMina(tester, 'branch-admin-finder');
        await _key(tester, 'person-finder-p-mina');
      }

      testWidgets(
          'BRANCH-74-01 explains family grouping and open audience before creation $variant',
          (tester) async {
        final s = _Story();
        await showPage(tester, newPage(s));
        expect(
            find.text(ne
                ? 'शाखा यही परिवारभित्रको समूह हो। सुरुमा परिवारका अरू सदस्यले पनि हेर्न सक्नुहुन्छ।'
                : 'A branch is a group within this family. It starts open to other family members.'),
            findsOneWidget);
        expect(s.writes, isEmpty);
        await closePage(tester);
      });

      testWidgets(
          'BRANCH-74-02 long confirmation keeps wide actions visible $variant',
          (tester) async {
        await showPage(
            tester,
            Builder(
                builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () {
                          showBranchConfirmDialog(context,
                              title: ne
                                  ? 'शाखा निजी बनाउने?'
                                  : 'Make this branch private?',
                              body: List.filled(
                                      12,
                                      ne
                                          ? '२४ घण्टासम्म फिर्ता बदल्न मिल्दैन।'
                                          : 'You must wait 24 hours to change back.')
                                  .join(' '),
                              yesLabel:
                                  ne ? 'निजी बनाउनुहोस्' : 'Make private');
                        },
                        child: const Text('Open'),
                      ),
                    )));
        await _tap(tester, find.text('Open'));
        final yes = _field('branch-dialog-yes');
        final rect = tester.getRect(yes);
        expect(rect.height, greaterThanOrEqualTo(48));
        expect(rect.width, greaterThan(200));
        expect(rect.bottom, lessThanOrEqualTo(640));
        final title = tester.widget<Text>(
            find.text(ne ? 'शाखा निजी बनाउने?' : 'Make this branch private?'));
        expect(title.textScaler!.scale(10), lessThanOrEqualTo(13));
        await tester.tap(yes);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        await closePage(tester);
      });

      testWidgets(
          'BRANCH-74-02 saving waits without a moving indicator $variant',
          (tester) async {
        final reply = Completer<http.Response>();
        final api = GenealogyApiService(client: MockClient((request) async {
          if (request.url.path.endsWith('/privacy')) return reply.future;
          return jsonResponse(_branch());
        }));
        final claims = base64Url
            .encode(utf8.encode(jsonEncode({'sub': 'fictional-account'})));
        api.setAuthToken('test.$claims.test');
        addTearDown(api.dispose);
        addTearDown(() {
          if (!reply.isCompleted) {
            reply.complete(jsonResponse(_branch(closed: true)));
          }
        });
        await showPage(
            tester,
            BranchPrivacySettingScreen(
                api: api, branch: FamilyBranchDetail.fromJson(_branch())));
        await _key(tester, 'branch-privacy-switch');
        await _key(tester, 'branch-privacy-save');
        await _key(tester, 'branch-privacy-confirm-yes');
        expect(find.byType(BusyLine), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        reply.complete(jsonResponse(_branch(closed: true)));
        await tester.pumpAndSettle();
        expect(_field('branch-privacy-saved'), findsOneWidget);
        await closePage(tester);
      });

      testWidgets(
          'BRANCH-74-03 admin is appointed immediately with no acceptance $variant',
          (tester) async {
        final s = _Story();
        await showPage(tester, newPage(s));
        await _key(tester, 'ancestor-suggestion-p-raju');
        expect(
            find.text(ne
                ? 'शाखा बनाएपछि छानिएका वयस्क सदस्य व्यवस्थापक बन्नुहुन्छ। उहाँको स्वीकृति पर्खिँदैन। आफ्नै खाता चाहिन्छ।'
                : 'Making the branch appoints the chosen adults as admins. No acceptance is asked. They need their own account.'),
            findsOneWidget);
        s.writes.clear(); // Preview is not an appointment.
        await showPage(tester, insidePage(s));
        await chooseAdmin(tester);
        expect(
            find.text(ne
                ? 'मीना परीक्षण तुरुन्तै व्यवस्थापक बन्नुहुन्छ र शाखाको गोपनीयता बदल्न सक्नुहुन्छ। उहाँको स्वीकृति पर्खिँदैन। परिवार प्रमुख बदलिँदैन।'
                : 'Mina Test becomes an admin now and can change branch privacy. No acceptance is asked. The family owner stays the same.'),
            findsOneWidget);
        expect(s.writes, isEmpty);
        await _key(tester, 'branch-add-admin-yes');
        expect(s.second, isTrue);
        expect(s.writes.single.$3, containsPair('personId', 'p-mina'));
        await closePage(tester);
      });

      testWidgets(
          'BRANCH-74-04 failed admin choice retries same person after confirmation $variant',
          (tester) async {
        final s = _Story()..offlineWrites = true;
        await showPage(tester, insidePage(s));
        await chooseAdmin(tester);
        await _key(tester, 'branch-add-admin-yes');
        expect(s.second, isFalse);
        expect(_field('branch-admin-retry'), findsOneWidget);
        s.offlineWrites = false;
        await _key(tester, 'branch-admin-retry');
        expect(s.writes.length, 1); // Retry still asks before writing.
        await _key(tester, 'branch-add-admin-yes');
        expect(s.writes.length, 2);
        expect(s.writes.last.$3, containsPair('personId', 'p-mina'));
        expect(s.second, isTrue);
        expect(_field('branch-admin-retry'), findsNothing);
        await closePage(tester);
      });

      testWidgets(
          'BRANCH-74-05 privacy names saved state and pending action without colour $variant',
          (tester) async {
        final s = _Story();
        await showPage(tester, privacyPage(s));
        expect(find.text(ne ? 'निजी शाखा' : 'Private branch'), findsOneWidget);
        expect(
            find.text(ne
                ? 'राजुको घरपरिवार अहिले खुला छ।'
                : 'Raju household is open now.'),
            findsOneWidget);
        expect(
            find.text(ne
                ? 'अरू शाखाले के देख्नेछैनन्'
                : 'What other branches will not see'),
            findsNothing);
        await _key(tester, 'branch-privacy-switch');
        expect(
            find.text(ne ? 'निजी शाखा' : 'Private branch'), findsOneWidget);
        expect(
            find.text(ne
                ? 'सुरक्षित गरेपछि राजुको घरपरिवार निजी हुन्छ।'
                : 'Raju household will be private after saving.'),
            findsOneWidget);
        await _reveal(tester, 'branch-privacy-save');
        expect(
            find.descendant(
                of: _field('branch-privacy-save'),
                matching: find.text(ne ? 'निजी बनाउनुहोस्' : 'Make private')),
            findsOneWidget);
        expect(s.closed, isFalse);
        expect(s.writes, isEmpty);
        await closePage(tester);
      });

      testWidgets(
          'BRANCH-74-06 lost privacy reply checks server without repeating write $variant',
          (tester) async {
        final s = _Story()..losePrivacyReply = true;
        await showPage(tester, privacyPage(s));
        await _key(tester, 'branch-privacy-switch');
        await _key(tester, 'branch-privacy-save');
        await _key(tester, 'branch-privacy-confirm-yes');
        expect(s.closed, isTrue); // Server committed; only its reply was lost.
        expect(
            find.text(ne
                ? 'जवाफ आएन। सुरक्षित भयो कि भएन फेरि जाँच गर्नुहोस्।'
                : 'No reply. Check whether the setting was saved.'),
            findsOneWidget);
        expect(tester.widget<Switch>(_field('branch-privacy-switch')).onChanged,
            isNull);
        s.failPrivacyRead = true;
        await _key(tester, 'branch-privacy-retry');
        expect(s.detailReads, 1);
        expect(s.writes.length, 1);
        expect(_field('branch-privacy-error'), findsOneWidget);
        s.failPrivacyRead = false;
        await _key(tester, 'branch-privacy-retry');
        expect(s.detailReads, 2);
        expect(s.writes.length, 1);
        expect(_field('branch-privacy-saved'), findsOneWidget);
        expect(_field('branch-privacy-error'), findsNothing);
        await closePage(tester);
      });

      testWidgets(
          'BRANCH-74-07 creation never guesses undo by a repeated branch name $variant',
          (tester) async {
        final s = _Story();
        s.changes = [
          {
            'changeId': 'older-unrelated-change',
            'kind': 'CREATE',
            'branchNameNepali': 'राजुको घरपरिवार',
            'branchNameEnglish': 'Raju household',
            'madeAt': '2026-12-20T06:00:00.000Z',
            'undoUntil': '2026-12-27T06:00:00.000Z',
            'canUndo': true,
          }
        ];
        NewBranchResult? result;
        await showPage(
            tester,
            newPage(s, onCreated: (value) async {
              result = value;
            }));
        await _key(tester, 'ancestor-suggestion-p-raju');
        await tester.enterText(_field('new-branch-name-en'), 'Raju household');
        await tester.enterText(_field('new-branch-name-ne'), 'राजुको घरपरिवार');
        expect(
            find.text(ne
                ? 'सबै जना परिवारमै रहनुहुन्छ। पछि थपिने सन्तान आफैँ यही शाखामा जोडिन्छन्।'
                : 'Everyone stays in the family. Children added later join this branch by themselves.'),
            findsOneWidget);
        await _key(tester, 'new-branch-confirm');
        expect(result, isNotNull);
        expect(result!.createChange, isNull);
        expect(s.historyReads, 0);
        await showPage(
            tester, BranchDoneScreen(api: s.api, branch: result!.branch));
        expect(
            find.text(ne
                ? 'गल्ती भए ७ दिनभित्र शाखाको इतिहासबाट फिर्ता लिन सक्नुहुन्छ, त्यसबीच शाखा नफेरिएको भए।'
                : 'If something is wrong, undo it in branch history within 7 days, unless the branch has changed since.'),
            findsOneWidget);
        expect(_field('branch-done-undo-button'), findsNothing);
        await closePage(tester);
      });

      testWidgets(
          'BRANCH-74-08 history and deadlines pair BS and AD without guesses $variant',
          (tester) async {
        String? date, unavailable;
        await showPage(tester, Builder(builder: (context) {
          date = branchDateText(context, '2026-12-20T06:00:00.000Z',
              withTime: true);
          unavailable = branchDateText(context, '1800-01-01T06:00:00.000Z');
          expect(branchDateText(context, 'not-a-date'), isNull);
          return Scaffold(body: SingleChildScrollView(child: Text(date!)));
        }));
        expect(date, contains(ne ? 'वि.सं.' : 'BS'));
        expect(date, contains(ne ? 'ई.सं.' : 'AD'));
        expect(date, contains('\n'));
        expect(date, contains(ne ? 'नेपाल समय' : 'Nepal time'));
        expect(
            unavailable, contains(ne ? 'वि.सं. उपलब्ध छैन' : 'BS unavailable'));
        await closePage(tester);
      });
    }
  }
}
