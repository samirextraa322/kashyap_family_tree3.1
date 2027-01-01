// LIFE-77 regression cases; authored for manager execution, not run here.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, pumpSmall, looks;
import 'tree_cards_test.dart' show Family;

import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/widgets/pull_to_refresh.dart';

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
  bool failResubmit = false,
      failCheck = false,
      acceptedDespiteLostReply = false;
  int resubmitPosts = 0;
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
        resubmitPosts++;
        if (failResubmit) {
          if (acceptedDespiteLostReply) row['status'] = 'PENDING';
          throw http.ClientException('Lost reply');
        }
        row.addAll(body);
        row['status'] = 'PENDING';
        return jsonResponse(row);
      }
      if (path == '/change-requests/${row['id']}') {
        if (failCheck) throw http.ClientException('Offline');
        return jsonResponse(row);
      }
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
  if (target.evaluate().isEmpty) {
    await tester.drag(_page(), const Offset(0, 5000), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  if (target.evaluate().isEmpty) {
    // It may be above: start from the top.
    tester.state<ScrollableState>(_page()).position.jumpTo(0);
    await tester.pumpAndSettle();
  }
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    // Moved directly: a drag that starts on a text field scrolls the field.
    final page = tester.state<ScrollableState>(_page()).position;
    page.jumpTo((page.pixels + 220).clamp(0, page.maxScrollExtent));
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

/// What a box holds, scrolled to first: the list builds only what is near.
Future<String> _written(WidgetTester tester, String key) async {
  await _reveal(tester, _field(key));
  return tester.widget<TextField>(_field(key)).controller!.text;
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
  for (final look in looks) {
    for (final scale in [1.6, 2.0]) {
      final suffix = '${look.name} $scale';
      String words(String en, String ne) => look.language == 'ne' ? ne : en;
      Future<void> show(WidgetTester tester, Widget page) async {
        await pumpSmall(tester, page,
            language: look.language, dark: look.dark, scale: scale);
        await tester.pumpAndSettle();
      }

      Future<void> close(WidgetTester tester) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Widget form(_Story s, String type) => ChangeRequestScreen(
          apiService: s.api,
          personId: 'son',
          personName: words('Navin Test', 'नवीन परीक्षण'),
          initialType: type);
      Widget detail(_Story s, {String id = 'son'}) => PersonDetailScreen(
          apiService: s.api, personId: id, viewerPersonId: 'hari');
      Future<void> submit(WidgetTester tester) =>
          _key(tester, 'new-proposal-submit');
      void conflict(_Story s, {bool name = false}) {
        s.signIn('sita');
        s.requests.add(s.row('conflict', status: 'CONFLICT_DETECTED'));
        if (name) {
          s.requests.single['proposedChanges'] = {
            'primaryNameEnglish': 'Navin Example Test',
            'occupation': 'Fictional gardener',
          };
        }
      }

      testWidgets(
          'LIFE-77-01 person opens passing review for exact person $suffix',
          (tester) async {
        final s = _Story();
        await show(tester, detail(s));
        await _key(tester, 'person-menu');
        await _reveal(tester, _field('person-record-passing'));
        expect(tester.getSize(_field('person-record-passing')).height,
            greaterThanOrEqualTo(48));
        await _key(tester, 'person-record-passing');
        expect(find.byType(ChangeRequestScreen), findsOneWidget);
        final screen = tester
            .widget<ChangeRequestScreen>(find.byType(ChangeRequestScreen));
        expect(screen.personId, 'son');
        expect(screen.initialType, 'RECORD_DEATH');
        expect(s.writes, isEmpty);
        await close(tester);
        s.deceased = true;
        await show(tester, detail(s, id: 'hari'));
        await _key(tester, 'person-menu');
        expect(_field('person-record-passing'), findsNothing);
        await close(tester);
      });

      testWidgets(
          'LIFE-77-02 passing names person precision approval and withdrawal before send $suffix',
          (tester) async {
        final s = _Story();
        for (final precision in ['date', 'year', 'unknown']) {
          await show(tester, form(s, 'RECORD_DEATH'));
          if (precision == 'date') {
            await _type(tester, 'death-date-bs', _recordedBs);
          }
          if (precision == 'year') await _type(tester, 'death-year-bs', '2083');
          await _type(tester, 'new-proposal-reason',
              'Sita checked this fictional report.');
          final before = s.writes.length;
          await submit(tester);
          expect(s.writes.length, before);
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(
              find.textContaining(words(
                  'The family tree changes only after an admin approves.',
                  'व्यवस्थापकले स्वीकृत गरेपछि मात्र वंशवृक्षमा राखिन्छ।')),
              findsOneWidget);
          expect(
              find.textContaining(words(
                  'Until then you can withdraw this in My requests.',
                  'त्यसअघि ‘मेरा अनुरोधहरू’ बाट फिर्ता लिन सक्नुहुन्छ।')),
              findsOneWidget);
          if (precision == 'unknown') {
            expect(
                find.textContaining(words('Date not known.', 'मिति थाहा छैन।')),
                findsOneWidget);
          }
          await tester.tap(find.widgetWithText(
              TextButton, words('Cancel', 'रद्द गर्नुहोस्')));
          await tester.pumpAndSettle();
          expect(s.writes.length, before);
          expect(await _written(tester, 'new-proposal-reason'),
              'Sita checked this fictional report.');
          await submit(tester);
          await _key(tester, 'passing-send-for-review');
          expect(s.writes.length, before + 1);
          expect(s.writes.last['targetPersonId'], 'son');
          expect(s.writes.last['type'], 'RECORD_DEATH');
          expect(
              s.writes.last['proposedChanges'],
              switch (precision) {
                'date' => {'deathDateBs': _recordedBs},
                'year' => {'deathYearBs': 2083},
                _ => <String, dynamic>{},
              });
          await close(tester);
        }
      });

      testWidgets(
          'LIFE-77-03 current address alone uses existing correction approval $suffix',
          (tester) async {
        final s = _Story()..signIn('sita');
        await show(tester, form(s, 'EDIT_PERSON'));
        await _type(tester, 'edit-current-address', 'Fictional address abroad');
        expect(
            tester.widget<TextField>(_field('edit-current-address')).maxLength,
            255);
        await submit(tester);
        expect(s.writes.single['type'], 'EDIT_PERSON');
        expect(s.writes.single['targetPersonId'], 'son');
        expect(s.writes.single['proposedChanges'],
            {'currentAddress': 'Fictional address abroad'});
        expect(
            find.textContaining(words('Waiting for an admin to check.',
                'व्यवस्थापकले जाँच्न बाँकी छ।')),
            findsOneWidget);
        await close(tester);
      });

      testWidgets(
          'LIFE-77-04 recorded wedding date pairs BS with table AD $suffix',
          (tester) async {
        final s = _Story()..marriageDate = _recordedBs;
        await show(tester, detail(s));
        final ad = friendlyDate(BsDay.parse(_recordedBs)!.ad!,
            nepali: look.language == 'ne');
        final paired = find.textContaining('$ad ${words('AD', 'ई.सं.')}');
        await _reveal(tester, paired);
        expect(paired, findsOneWidget);
        expect(
            tester.widget<Text>(paired).data, contains(words('BS', 'वि.सं.')));
        await close(tester);
      });

      testWidgets(
          'LIFE-77-05 approve change names target and action cancellation sends nothing $suffix',
          (tester) async {
        final s = _Story();
        s.requests.add(s.row('review'));
        await show(
            tester,
            Scaffold(
                body: SingleChildScrollView(
                    child: ReviewSection(
                        api: s.api, familyId: 'fictional-family'))));
        await _key(tester, 'review-yes-change-review');
        expect(
            find.textContaining(
                words('This change to Navin Test', 'नवीन परीक्षणको यो बदलाव')),
            findsOneWidget);
        expect(
            find.widgetWithText(FilledButton,
                words('Approve change', 'बदलाव स्वीकृत गर्नुहोस्')),
            findsOneWidget);
        await _tap(tester,
            find.widgetWithText(TextButton, words('Cancel', 'रद्द गर्नुहोस्')));
        expect(s.requests.single['status'], 'PENDING');
        await _key(tester, 'review-yes-change-review');
        await _key(tester, 'review-confirm-yes');
        expect(s.requests.single['status'], 'APPROVED');
        await close(tester);
      });

      testWidgets(
          'LIFE-77-06 conflict retains person and wrapping correction labels $suffix',
          (tester) async {
        final s = _Story();
        conflict(s);
        await show(
            tester, MyChangeRequestsScreen(api: s.api, initialId: 'conflict'));
        expect(find.text(words('Navin Test', 'नवीन परीक्षण')), findsOneWidget);
        expect(_field('proposal-edit-person'), findsOneWidget);
        await _type(tester, 'proposal-occupation',
            'Fictional gardener confirmed by Sita');
        final field = tester.widget<TextField>(_field('proposal-occupation'));
        expect(field.maxLines, greaterThan(1));
        expect(field.decoration?.labelText, isNull);
        await _reveal(tester, find.text(words('Occupation', 'पेशा')));
        expect(find.text(words('Occupation', 'पेशा')), findsOneWidget);
        await close(tester);
      });

      testWidgets(
          'LIFE-77-07 returned name correction edits original proposal without losing other fields $suffix',
          (tester) async {
        final s = _Story();
        conflict(s, name: true);
        await show(
            tester, MyChangeRequestsScreen(api: s.api, initialId: 'conflict'));
        await _type(tester, 'proposal-edit-english', 'Navin Correct Test');
        await _key(tester, 'proposal-resubmit');
        expect(
            (s.requests.single['proposedChanges'] as Map)['primaryNameEnglish'],
            'Navin Correct Test');
        expect((s.requests.single['proposedChanges'] as Map)['occupation'],
            'Fictional gardener');
        expect(s.requests.single['status'], 'PENDING');
        await close(tester);
      });

      testWidgets('LIFE-77-09 pulling down keeps words not sent yet $suffix',
          (tester) async {
        final s = _Story();
        conflict(s);
        await show(
            tester, MyChangeRequestsScreen(api: s.api, initialId: 'conflict'));
        await _type(tester, 'proposal-occupation', 'Fictional baker');
        for (final offline in [false, true]) {
          s.failCheck = offline;
          await tester
              .widget<PullToRefresh>(find.byType(PullToRefresh))
              .onRefresh();
          await tester.pumpAndSettle();
          expect(
              await _written(tester, 'proposal-occupation'), 'Fictional baker');
        }
        // Back at the top, where the pull began.
        tester.state<ScrollableState>(_page()).position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(
            find.text(words('Could not refresh. What you wrote is still here.',
                'ताजा गर्न सकिएन। तपाईंले लेखेको यहीँ छ।')),
            findsOneWidget);
        expect(s.resubmitPosts, 0);
        await close(tester);
      });

      testWidgets(
          'LIFE-77-08 lost resubmission reply keeps words checks before another write $suffix',
          (tester) async {
        final s = _Story();
        conflict(s);
        s.failResubmit = true;
        await show(
            tester, MyChangeRequestsScreen(api: s.api, initialId: 'conflict'));
        await _type(
            tester, 'proposal-occupation', 'Fictional gardener corrected');
        await _type(
            tester, 'proposal-reason', 'Sita checked the fictional change.');
        await _key(tester, 'proposal-resubmit');
        expect(s.resubmitPosts, 1);
        expect(await _written(tester, 'proposal-occupation'),
            'Fictional gardener corrected');
        expect(await _written(tester, 'proposal-reason'),
            'Sita checked the fictional change.');
        await _reveal(tester, _field('proposal-resubmit'));
        expect(
            tester.widget<FilledButton>(_field('proposal-resubmit')).onPressed,
            isNull);
        s.failCheck = true;
        await _key(tester, 'proposal-check-resubmit');
        expect(s.resubmitPosts, 1);
        await _reveal(tester, _field('proposal-resubmit'));
        expect(
            tester.widget<FilledButton>(_field('proposal-resubmit')).onPressed,
            isNull);
        s.failCheck = false;
        await _key(tester, 'proposal-check-resubmit');
        expect(await _written(tester, 'proposal-occupation'),
            'Fictional gardener corrected');
        s.failResubmit = false;
        await _key(tester, 'proposal-resubmit');
        expect(s.resubmitPosts, 2);
        expect((s.requests.single['proposedChanges'] as Map)['occupation'],
            'Fictional gardener corrected');
        await close(tester);
        final arrived = _Story();
        conflict(arrived);
        arrived.failResubmit = true;
        arrived.acceptedDespiteLostReply = true;
        await show(tester,
            MyChangeRequestsScreen(api: arrived.api, initialId: 'conflict'));
        await _type(
            tester, 'proposal-occupation', 'Fictional gardener accepted');
        await _key(tester, 'proposal-resubmit');
        await _key(tester, 'proposal-check-resubmit');
        expect(arrived.resubmitPosts, 1);
        expect(_field('proposal-resubmit'), findsNothing);
        expect(_field('proposal-check-resubmit'), findsNothing);
        await close(tester);
      });
    }
  }
}
