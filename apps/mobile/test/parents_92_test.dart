import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/add_close_family_screen.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/services/family_sending.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/pull_to_refresh.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

// PARENTS-92. Made-up people only.
Map<String, dynamic> _summary(String id, String name, String gender) => {
      'id': id,
      'primaryNameEnglish': name,
      'primaryNameNepali': null,
      'gender': gender,
      'livingStatus': 'LIVING',
    };

Map<String, dynamic> _spouse(String id, String name) => {
      'id': 'link-$id',
      'spousePersonId': id,
      'status': 'CURRENT',
      'person': _summary(id, name, 'FEMALE'),
    };

class _Server {
  _Server({List<String> spouses = const ['Gita Test']})
      : spouses = [
          for (var i = 0; i < spouses.length; i++) _spouse('wife-$i', spouses[i])
        ];

  final List<Map<String, dynamic>> spouses;
  final sent = <Map<String, dynamic>>[];
  final drafts = MemoryFamilyDraftStore();
  Map<String, dynamic>? returned;
  List<Map<String, dynamic>> toDecide = [];

  /// What the record of the person says; by default it answers at once.
  Future<void>? personAnswers;
  bool personFails = false;

  GenealogyApiService api() {
    final api = GenealogyApiService(
        familyDraftStore: drafts,
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            sent.add(body);
            if (path.endsWith('/family-sending')) {
              return jsonResponse({
                'sendingId': body['sendingId'],
                'people': [
                  for (final row in body['people'] as List)
                    {'key': row['key'], 'status': 'SENT', 'requestId': 'r1'}
                ],
              });
            }
            return jsonResponse({'id': 'r1', 'status': 'PENDING'}, 201);
          }
          if (path.endsWith('/profile/me')) {
            return jsonResponse({'personId': 'me'});
          }
          if (path.endsWith('/genealogy/people/me')) {
            await personAnswers;
            if (personFails) return jsonResponse({}, 503);
            return jsonResponse({
              ..._summary('me', 'Hari Test', 'MALE'),
              'parents': [],
              'spouses': spouses,
              'children': [],
            });
          }
          if (path.endsWith('/my-waiting')) return jsonResponse([]);
          if (path.endsWith('/change-requests/to-decide')) {
            return jsonResponse(toDecide);
          }
          if (path.endsWith('/to-decide') || path.endsWith('alone-decisions')) {
            return jsonResponse([]);
          }
          if (path.endsWith('/change-requests/r1') && returned != null) {
            return jsonResponse(returned!);
          }
          if (path.endsWith('/change-requests') && returned != null) {
            return jsonResponse([returned]);
          }
          return jsonResponse({}, 404);
        }));
    final claims = base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1'})));
    api.setAuthToken('x.$claims.y');
    addTearDown(api.dispose);
    return api;
  }
}

Finder _key(String value) => find.byKey(ValueKey(value));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Scrolled to first: a lazy page builds only what is near.
Future<void> _reveal(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await _settle(tester);
  final page = find.byElementPredicate((e) =>
      e.widget is Scrollable &&
      axisDirectionToAxis((e.widget as Scrollable).axisDirection) ==
          Axis.vertical &&
      e.findAncestorWidgetOfExactType<EditableText>() == null);
  if (target.evaluate().isEmpty) {
    tester.state<ScrollableState>(page.last).position.jumpTo(0);
    await _settle(tester);
  }
  for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
    final position = tester.state<ScrollableState>(page.last).position;
    position.jumpTo((position.pixels + 200).clamp(0, position.maxScrollExtent));
    await _settle(tester);
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await _settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await _reveal(tester, target);
  await tester.tap(target);
  await _settle(tester);
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await _reveal(tester, _key(key));
  await tester.enterText(_key(key), text);
  await _settle(tester);
}

/// A child of the member on the single form, up to the button.
Future<void> _writeChild(WidgetTester tester, _Server server,
    {String language = 'en', bool dark = false, double scale = 1}) async {
  await pumpSmall(
      tester,
      ChangeRequestScreen(
          apiService: server.api(),
          personId: 'me',
          personName: 'Hari Test',
          initialType: 'ADD_CHILD'),
      language: language,
      dark: dark,
      scale: scale,
      width: 360,
      height: 800);
  await _settle(tester);
  await _type(tester, 'child-nepali-name', 'सानु');
  await _tap(tester,
      find.widgetWithText(ChoiceChip, language == 'ne' ? 'महिला' : 'Female'));
  await _tap(tester,
      find.widgetWithText(ChoiceChip, language == 'ne' ? 'जीवित' : 'Living'));
}

Map _changes(_Server server) => server.sent.single['proposedChanges'] as Map;

Finder _choice(String label) => find.widgetWithText(ChoiceChip, label);

Map<String, dynamic> _returned(Map<String, dynamic> birth) => {
      'id': 'r1',
      'requesterUserId': 'u-1',
      'type': 'EDIT_PERSON',
      'status': 'CORRECTION_REQUESTED',
      'targetPersonId': 'me',
      'reason': 'Family record',
      'proposedChanges': {...birth, 'occupation': 'Farmer'},
    };

Future<_Server> _openReturned(WidgetTester tester, Map<String, dynamic> birth,
    {String language = 'en', bool dark = false, double scale = 1}) async {
  final server = _Server()..returned = _returned(birth);
  await pumpSmall(
      tester, MyChangeRequestsScreen(api: server.api(), initialId: 'r1'),
      language: language, dark: dark, scale: scale);
  await _settle(tester);
  return server;
}

Map _resent(_Server server) => server.sent.single['proposedChanges'] as Map;

void main() {
  setUpAll(loadFonts);

  testWidgets('one husband or wife is offered, not chosen; unanswered sends',
      (tester) async {
    final server = _Server();
    await _writeChild(tester, server);
    await _reveal(tester, find.text('Other parent'));
    expect(tester.widget<ChoiceChip>(_choice('Gita Test')).selected, isFalse);
    expect(find.text('The other parent can be added later.'), findsOneWidget);
    await _tap(tester, _key('new-proposal-submit'));
    expect(_changes(server).containsKey('secondParentPersonId'), isFalse);
  });

  testWidgets('the chosen one is sent, in Nepali too', (tester) async {
    final server = _Server(spouses: ['Gita Test', 'Rita Test']);
    await _writeChild(tester, server, language: 'ne');
    await _reveal(tester, find.text('अर्को अभिभावक'));
    expect(find.text('अर्कै वा थाहा छैन'), findsOneWidget);
    for (final name in ['Gita Test', 'Rita Test']) {
      expect(tester.widget<ChoiceChip>(_choice(name)).selected, isFalse);
    }
    await _tap(tester, _choice('Rita Test'));
    expect(find.text('अर्को अभिभावक पछि थप्न सकिन्छ।'), findsNothing);
    await _tap(tester, _key('new-proposal-submit'));
    expect(_changes(server)['secondParentPersonId'], 'wife-1');
  });

  testWidgets('"not recorded / somebody else" sends no second parent',
      (tester) async {
    final server = _Server();
    await _writeChild(tester, server);
    await _tap(tester, _choice('Gita Test'));
    await _tap(tester, _choice('Not recorded / somebody else'));
    await _tap(tester, _key('new-proposal-submit'));
    expect(_changes(server).containsKey('secondParentPersonId'), isFalse);
  });

  testWidgets('no recorded husband or wife: no question', (tester) async {
    final server = _Server(spouses: []);
    await _writeChild(tester, server);
    expect(find.text('Other parent'), findsNothing);
    await _tap(tester, _key('new-proposal-submit'));
    expect(_changes(server).containsKey('secondParentPersonId'), isFalse);
  });

  testWidgets('a list that fails or never comes does not hold up the form',
      (tester) async {
    for (final server in [
      _Server()..personFails = true,
      _Server()..personAnswers = Completer<void>().future,
    ]) {
      await _writeChild(tester, server);
      expect(find.text('Other parent'), findsNothing);
      await _tap(tester, _key('new-proposal-submit'));
      expect(server.sent, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      // The app gives up on a request by itself.
      await tester.pump(const Duration(seconds: 90));
    }
  });

  Future<_Server> closeFamily(WidgetTester tester, {String? kept}) async {
    final server = _Server();
    final api = server.api();
    if (kept != null) {
      await api.familyDraft.write({
        'sendingId': '00000000-0000-4000-8000-000000000001',
        'entries': {
          'c1': {
            'id': 'abcd1234',
            'name': 'Sanu Test',
            'living': 'LIVING',
            'secondParent': kept,
          }
        }
      });
    }
    await pumpSmall(tester, AddCloseFamilyScreen(api: api, focus: 'c'),
        language: 'en', dark: false, scale: 1, width: 600, height: 2600);
    await _settle(tester);
    return server;
  }

  Future<Map> sendCloseFamily(WidgetTester tester, _Server server) async {
    await _tap(tester, _key('family-check'));
    await _tap(tester, _key('family-send'));
    return (server.sent.single['people'] as List).single as Map;
  }

  testWidgets('"add my close family" asks under the child and sends the answer',
      (tester) async {
    final server = await closeFamily(tester);
    await _type(tester, 'family-name-c1', 'Sanu Test');
    await _tap(tester, _key('family-living-c1-LIVING'));
    await _tap(tester, _choice('Gita Test'));
    expect((await sendCloseFamily(tester, server))['secondParentPersonId'],
        'wife-0');
  });

  testWidgets('a kept answer naming somebody no longer listed is not sent',
      (tester) async {
    final server = await closeFamily(tester, kept: 'wife-gone');
    expect(find.text('The other parent can be added later.'), findsOneWidget);
    final row = await sendCloseFamily(tester, server);
    expect(row['primaryNameEnglish'], 'Sanu Test');
    expect(row.containsKey('secondParentPersonId'), isFalse);
  });

  testWidgets('a kept answer still listed comes back chosen', (tester) async {
    final server = await closeFamily(tester, kept: 'wife-0');
    expect(tester.widget<ChoiceChip>(_choice('Gita Test')).selected, isTrue);
    expect((await sendCloseFamily(tester, server))['secondParentPersonId'],
        'wife-0');
  });

  for (final language in ['en', 'ne']) {
    testWidgets('the admin reads both parents before saying yes, $language',
        (tester) async {
      Map<String, dynamic> card(String id, Map second) => {
            'id': id,
            'type': 'ADD_CHILD',
            'requesterName': {'en': 'Hari Test'},
            'personName': {'en': 'Hari Test'},
            'addedName': {'en': 'Sanu $id'},
            'secondParentName': second,
            'changes': [],
            'warnings': [],
          };
      final server = _Server()
        ..toDecide = [
          card('one', {'en': 'Gita Test'}),
          card('two', {}),
        ];
      await pumpSmall(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child:
                      ReviewSection(api: server.api(), familyId: 'family-1'))),
          language: language,
          dark: false,
          scale: 1,
          height: 2400);
      await _settle(tester);
      expect(
          find.text(language == 'en'
              ? 'Hari Test asks to add Sanu one as a child of Hari Test and Gita Test.'
              : 'Hari Test Sanu oneलाई Hari Test र Gita Testको सन्तानका रूपमा थप्न चाहनुहुन्छ।'),
          findsOneWidget);
      expect(
          find.textContaining(language == 'en'
              ? 'another parent you cannot see'
              : 'तपाईंले हेर्न नमिल्ने अर्का अभिभावक'),
          findsOneWidget);
    });
  }

  testWidgets('a returned birth year becomes a whole Nepali date',
      (tester) async {
    final server = await _openReturned(tester, {'birthYearBs': 2040});
    await _reveal(tester, _key('proposal-birth-date'));
    expect(
        tester.widget<TextField>(_key('proposal-birth-date')).controller!.text,
        '2040');
    await _type(tester, 'proposal-birth-date', '2041 05 14');
    await _tap(tester, _key('proposal-resubmit'));
    expect(_resent(server)['birthDateBs'], '2041-05-14');
    expect(_resent(server).containsKey('birthYearBs'), isFalse);
    expect(_resent(server)['occupation'], 'Farmer');
  });

  testWidgets('a returned birth date can be the year only, or English',
      (tester) async {
    var server = await _openReturned(tester, {'birthDateBs': '2040-01-05'});
    await _type(tester, 'proposal-birth-date', '2042');
    await _tap(tester, _key('proposal-resubmit'));
    expect(_resent(server)['birthYearBs'], 2042);
    expect(_resent(server).containsKey('birthDateBs'), isFalse);

    await tester.pumpWidget(const SizedBox());
    server = await _openReturned(tester, {'birthDateAd': '1990-05-10'});
    await _type(tester, 'proposal-birth-date', '1991 06 11');
    await _tap(tester, _key('proposal-resubmit'));
    expect(_resent(server)['birthDateAd'], '1991-06-11');
  });

  testWidgets('a wrong date is said by the button and nothing is sent',
      (tester) async {
    final server = await _openReturned(tester, {'birthDateAd': '1990-05-10'},
        language: 'ne');
    await _type(tester, 'proposal-birth-date', '1991 02 31');
    await _tap(tester, _key('proposal-resubmit'));
    expect(server.sent, isEmpty);
    final said = find.text('सही जन्म मिति लेख्नुहोस्।');
    expect(said, findsOneWidget);
    expect(
        (tester.getTopLeft(_key('proposal-resubmit')).dy -
                tester.getTopLeft(said).dy)
            .abs(),
        lessThan(200));
  });

  testWidgets('pulling down keeps the typed date and leaving asks first',
      (tester) async {
    await _openReturned(tester, {'birthDateBs': '2040-01-05'});
    await _type(tester, 'proposal-birth-date', '2041 01 05');
    await tester.widget<PullToRefresh>(find.byType(PullToRefresh)).onRefresh();
    await _settle(tester);
    await _reveal(tester, _key('proposal-birth-date'));
    expect(
        tester.widget<TextField>(_key('proposal-birth-date')).controller!.text,
        contains('2041'));
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('Throw this away?'), findsOneWidget);
  });

  for (final look in looks) {
    testWidgets('fits 320 wide at twice the size, ${look.name}', (tester) async {
      final server = _Server(spouses: ['Gita Kumari Testadhikari']);
      await pumpSmall(
          tester,
          ChangeRequestScreen(
              apiService: server.api(),
              personId: 'me',
              personName: 'Hari Test',
              initialType: 'ADD_CHILD'),
          language: look.language,
          dark: look.dark);
      await _settle(tester);
      await _reveal(tester,
          find.text(look.language == 'ne' ? 'अर्को अभिभावक' : 'Other parent'));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -150));
      await _settle(tester);
      await picture(tester, 'question-${look.name}');
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await _openReturned(tester, {'birthDateBs': '2040-01-05'},
          language: look.language, dark: look.dark, scale: 2);
      await _reveal(tester, _key('proposal-birth-date'));
      await picture(tester, 'returned-${look.name}');
      expect(tester.takeException(), isNull);
    });
  }
}
