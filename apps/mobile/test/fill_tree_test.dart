import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'family_add_test.dart' show tapVisible;
import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';

// Adding relatives: what waits, and saying yes to several. Fictional people only.
const hari = {'personId': 'p-hari', 'name': {'ne': 'हरि परीक्षण', 'en': 'Hari Test'}};

Map<String, Object?> waiting(String id, String ne, String en,
        {String type = 'ADD_PARENT',
        String? on,
        String? onWaiting,
        String waitingFor = 'RELATIVE',
        List<Object> canConfirm = const [hari]}) =>
    {
      'id': id,
      'type': type,
      'personId': on,
      'waitsForRequestId': onWaiting,
      'name': {'ne': ne, 'en': en},
      'gender': 'MALE',
      'livingStatus': 'DECEASED',
      'waitingFor': onWaiting == null ? waitingFor : 'FIRST',
      'canConfirm': onWaiting == null ? canConfirm : [],
    };

Map<String, Object?> person(String id, String ne, String en) => {
      'id': id,
      'nameNepali': ne,
      'nameEnglish': en,
      'primaryNameNepali': ne,
      'primaryNameEnglish': en,
      'gender': 'FEMALE',
      'livingStatus': 'LIVING',
      'generation': 3,
    };

/// A small server that keeps what is waiting, as the real one does.
class Server {
  List<Map<String, Object?>> mine = [];
  List<Map<String, Object?>> toConfirm = [];
  List<Map<String, Object?>> requests = [];
  Map<String, String> answers = {};
  bool invites = true;
  bool chat = true;
  List<String> parents = [];
  String? personId = 'me';
  final posts = <(String, Object?)>[];

  late final api = GenealogyApiService(client: MockClient(_handle))
    ..setAuthToken(
        'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.y');

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path;
    if (request.method == 'POST') {
      final body = request.body.isEmpty ? null : jsonDecode(request.body);
      posts.add((path, body));
      if (path == '/change-requests') {
        final names = body['proposedChanges'] as Map;
        final id = 'w${mine.length + 1}';
        mine.add(waiting(id, names['primaryNameNepali'] as String,
            (names['primaryNameEnglish'] ?? names['primaryNameNepali']) as String,
            type: body['type'] as String,
            on: body['targetPersonId'] as String?,
            onWaiting: body['waitsForRequestId'] as String?));
        return jsonResponse({
          'id': id,
          'confirmation': body['waitsForRequestId'] == null ? 'RELATIVE' : 'FIRST'
        }, 201);
      }
      if (path.endsWith('/withdraw')) {
        final gone = {path.split('/')[2]};
        mine.removeWhere((item) {
          if (!gone.contains(item['id']) &&
              !gone.contains(item['waitsForRequestId'])) {
            return false;
          }
          gone.add(item['id'] as String);
          return true;
        });
        return jsonResponse({'status': 'WITHDRAWN'}, 201);
      }
      if (path == '/change-requests/confirm-many') {
        final ids = body['ids'] as List;
        toConfirm = [
          for (final item in toConfirm)
            if (!ids.contains(item['id'])) item
        ];
        return jsonResponse({
          'results': [
            for (final id in ids)
              {'id': id, 'status': answers[id] ?? 'CONFIRMED'}
          ]
        }, 201);
      }
      if (path.startsWith('/chat') && chat) {
        return jsonResponse({'id': 'c1', 'type': 'DIRECT', 'isParticipant': true}, 201);
      }
      return jsonResponse({'message': 'Not here'}, chat ? 404 : 500);
    }
    if (path == '/genealogy/people/me') {
      return jsonResponse({
        ...person('me', 'सीता परीक्षण', 'Sita Test'),
        'parents': [
          for (final id in parents)
            {
              'targetPersonId': id,
              'relationshipType': 'PARENT',
              'person': person(id, 'गीता परीक्षण', 'Gita Test')
            }
        ],
      });
    }
    if (path.endsWith('/tree')) {
      return jsonResponse({
        ...person('me', 'सीता परीक्षण', 'Sita Test'),
        'ancestors': [person('mum', 'गीता परीक्षण', 'Gita Test')],
        'children': [],
        'spouses': [],
      });
    }
    return switch (path) {
      '/change-requests/my-waiting' => jsonResponse(mine),
      '/change-requests/to-confirm' => jsonResponse(toConfirm),
      '/change-requests' => jsonResponse(requests),
      '/genealogy/link-requests' =>
        jsonResponse({'incoming': [], 'outgoing': []}),
      '/capabilities' => jsonResponse({'relativeInvites': invites}),
      '/profile/me' => jsonResponse({'id': 'me', 'personId': personId}),
      _ => jsonResponse({'message': 'Not here'}, 404),
    };
  }
}

Server server(WidgetTester tester) {
  final made = Server();
  addTearDown(made.api.dispose);
  return made;
}

Widget tree(Server server) => ReadOnlyTreeScreen(
    rootPersonId: 'me', myPersonId: 'me', apiService: server.api);

Map<String, Object?> asked(String id, String ne, String en, String type,
        {int group = 1, int? year}) =>
    {
      'id': id,
      'group': group,
      'type': type,
      'requesterName': {'ne': 'सीता परीक्षण', 'en': 'Sita Test'},
      'personName': {'ne': ne, 'en': en},
      'targetName': {'ne': 'हरि परीक्षण', 'en': 'Hari Test'},
      'birthYearBs': year,
      'livingStatus': 'LIVING',
    };

void main() {
  setUpAll(loadFonts);

  /// A usual phone, so one screen holds the whole small tree.
  Future<void> show(WidgetTester tester, Widget home) async {
    await pumpSmall(tester, home,
        language: 'en', dark: false, width: 420, height: 900, scale: 1);
    await tester.pumpAndSettle();
  }

  Finder key(String value) => find.byKey(ValueKey(value));

  /// The tree waits a moment to see whether a second tap follows.
  Future<void> tapInTree(WidgetTester tester, String value) async {
    await tester.tap(key(value));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  testWidgets('my waiting people show in the tree where they belong, and say for whom they wait',
      (tester) async {
    final s = server(tester)
      ..mine = [
        waiting('dad', 'राम', 'Ram Test', on: 'me'),
        waiting('grandpa', 'श्याम', 'Shyam Test', onWaiting: 'dad'),
        waiting('kid', 'नानी', 'Nani Test', type: 'ADD_CHILD', on: 'me', waitingFor: 'ADMIN', canConfirm: []),
      ];
    await show(tester, tree(s));
    expect(find.text('Waiting for Hari Test'), findsOneWidget);
    expect(find.text('After Ram Test is added'), findsOneWidget);
    expect(find.text('Waiting for a family admin'), findsOneWidget);
    double top(String id) => tester.getTopLeft(key('tree-waiting-$id')).dy;
    final me = tester.getTopLeft(key('tree-node-me')).dy;
    expect(top('grandpa'), lessThan(top('dad')));
    expect(top('dad'), lessThan(me));
    expect(top('kid'), greaterThan(me));
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping one says who must confirm; taking it back takes those hung on it too',
      (tester) async {
    final s = server(tester)
      ..mine = [
        waiting('dad', 'राम', 'Ram Test', on: 'me'),
        waiting('grandpa', 'श्याम', 'Shyam Test', onWaiting: 'dad'),
      ];
    await show(tester, tree(s));
    await tapInTree(tester, 'tree-waiting-grandpa');
    expect(find.textContaining('Hari Test must say yes to Ram Test. Only then are they asked about Shyam Test.'),
        findsOneWidget);
    expect(find.text('Remind Hari Test'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tapInTree(tester, 'tree-waiting-dad');
    await tester.tap(find.byKey(const Key('waiting-take-back')));
    await tester.pumpAndSettle();
    expect(find.textContaining('The person you added to them is taken back too.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('waiting-take-back-yes')));
    await tester.pumpAndSettle();
    expect(s.posts.single.$1, '/change-requests/dad/withdraw');
    expect(key('tree-waiting-dad'), findsNothing);
    expect(key('tree-waiting-grandpa'), findsNothing);
  });

  testWidgets('Remind opens a chat with that relative', (tester) async {
    final s = server(tester)..mine = [waiting('dad', 'राम', 'Ram Test', on: 'me')];
    await show(tester, tree(s));
    await tapInTree(tester, 'tree-waiting-dad');
    await tester.tap(key('waiting-remind-p-hari'));
    await tester.pumpAndSettle();
    final (path, body) = s.posts.first;
    expect(path, startsWith('/chat'));
    expect('$body', contains('p-hari'));
    // Nothing is sent: the line only stands ready.
    expect(tester.widget<ChatConversationScreen>(find.byType(ChatConversationScreen)).initialDraft,
        contains('I added Ram Test to our family tree'));
    expect(s.posts.where((post) => post.$1.contains('message')), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a refused chat is said where it can be read', (tester) async {
    final s = server(tester)
      ..chat = false
      ..mine = [waiting('dad', 'राम', 'Ram Test', on: 'me')];
    await show(tester, tree(s));
    await tapInTree(tester, 'tree-waiting-dad');
    await tester.tap(key('waiting-remind-p-hari'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('waiting-explain')), findsNothing);
    expect(find.text('Could not open the chat. Please try again.'), findsOneWidget);
  });

  testWidgets('from the tree, a relative is hung on a waiting person without asking about the app',
      (tester) async {
    final s = server(tester)..mine = [waiting('dad', 'राम', 'Ram Test', on: 'me')];
    await show(tester, tree(s));
    await tapInTree(tester, 'tree-waiting-dad');
    await tester.tap(find.byKey(const Key('waiting-add-relative')));
    await tester.pumpAndSettle();
    await tester.tap(key('add-parent'));
    await tester.pumpAndSettle();
    final form = tester.widget<ChangeRequestScreen>(find.byType(ChangeRequestScreen));
    expect((form.waitsForId, form.initialType, form.personName), ('dad', 'ADD_PARENT', 'Ram Test'));
  });

  testWidgets('a picture for others leaves out who is only waiting', (tester) async {
    final s = server(tester)..mine = [waiting('dad', 'राम', 'Ram Test', on: 'me')];
    await show(tester, tree(s));
    await tester.tap(key('tree-menu'));
    await tester.pumpAndSettle();
    await tester.tap(key('tree-share'));
    var left = false;
    for (var i = 0; i < 40 && !left; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      left = tester.any(key('tree-node-me')) && !tester.any(key('tree-waiting-dad'));
    }
    expect(left, isTrue);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(find.text('Family of Sita Test'), findsOneWidget);
    expect(key('tree-waiting-dad'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a person who does not fit beside somebody is counted there and opens from there',
      (tester) async {
    final s = server(tester)
      ..mine = [waiting('uncle', 'काजी', 'Kaji Test', type: 'ADD_CHILD', on: 'mum')];
    await show(tester, tree(s));
    expect(key('tree-waiting-uncle'), findsNothing);
    await tapInTree(tester, 'tree-waiting-more-mum');
    await tester.tap(key('tree-waiting-row-uncle'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('waiting-explain')), findsOneWidget);
  });

  testWidgets('the list shows them too, and an older server changes nothing', (tester) async {
    final s = server(tester)
      ..mine = [
        waiting('dad', 'राम', 'Ram Test', on: 'me'),
        waiting('grandpa', 'श्याम', 'Shyam Test', onWaiting: 'dad'),
      ];
    await show(tester, tree(s));
    await tester.tap(key('tree-menu'));
    await tester.pumpAndSettle();
    await tester.tap(key('tree-list'));
    await tester.pumpAndSettle();
    expect(find.text('Your parent'), findsWidgets);
    expect(find.text('Parent of Ram Test'), findsOneWidget);
  });

  testWidgets('several in one sitting: the next is hung on the one just added', (tester) async {
    final s = server(tester);
    await show(
        tester,
        ChangeRequestScreen(
            personId: 'me',
            personName: '',
            initialType: 'ADD_PARENT',
            apiService: s.api));
    Future<void> fill(String name, String gender) async {
      await tester.ensureVisible(key('parent-nepali-name'));
      await tester.enterText(key('parent-nepali-name'), name);
      await tapVisible(tester, find.text(gender));
      await tapVisible(tester, find.text('Passed away'));
      await tapVisible(tester, key('new-proposal-submit'));
    }

    await fill('Ram Test', 'Male');
    expect(find.text('Ram Test is added'), findsOneWidget);
    expect(find.text('Waiting for Hari Test'), findsOneWidget);
    expect(find.text('Add another?'), findsOneWidget);
    expect(find.text('My other parent'), findsOneWidget);

    await tapVisible(tester, key('next-parent'));
    expect(find.text('For Ram Test'), findsOneWidget);
    // Only somebody new can be added to a waiting person.
    expect(key('parent-person-mode'), findsNothing);
    expect(find.text('Fix details'), findsNothing);
    await fill('Shyam Test', 'Male');
    expect(s.posts.last.$2, containsPair('waitsForRequestId', 'w1'));
    expect(s.posts.last.$2, isNot(contains('targetPersonId')));
    expect(find.text('After Ram Test is added'), findsOneWidget);

    await tapVisible(tester, key('next-other-parent'));
    await fill('Maya Test', 'Female');
    expect(s.posts.last.$2, containsPair('waitsForRequestId', 'w1'));
    // Two parents are there now.
    expect(key('next-other-parent'), findsNothing);
    expect(s.posts, hasLength(3));
  });

  testWidgets('no third parent is offered when the tree already shows one', (tester) async {
    final s = server(tester)..parents = ['mum'];
    await show(
        tester,
        ChangeRequestScreen(
            personId: 'me',
            personName: 'Sita Test',
            initialType: 'ADD_PARENT',
            apiService: s.api));
    await tester.enterText(key('parent-nepali-name'), 'Ram Test');
    await tapVisible(tester, find.text('Male'));
    await tapVisible(tester, find.text('Living'));
    await tapVisible(tester, key('new-proposal-submit'));
    expect(key('next-parent'), findsOneWidget);
    expect(key('next-other-parent'), findsNothing);
  });

  testWidgets('one yes for some of one person’s additions, and each answer is told', (tester) async {
    final s = server(tester)
      ..toConfirm = [
        asked('a', 'राम', 'Ram Test', 'ADD_PARENT', year: 2010),
        asked('b', 'नानी', 'Nani Test', 'ADD_CHILD'),
        asked('c', 'माया', 'Maya Test', 'ADD_SPOUSE'),
        asked('d', 'काजी', 'Kaji Test', 'ADD_CHILD', group: 2),
      ]
      ..answers = {'b': 'NEEDS_ADMIN'};
    await show(tester, LinkRequestsScreen(api: s.api));
    expect(find.text('Sita Test wants to add 3 people'), findsOneWidget);
    expect(find.textContaining('Parent of Hari Test'), findsOneWidget);
    expect(find.text('All 3 are right'), findsOneWidget);
    // Somebody else's single one keeps its own card.
    expect(find.byKey(const Key('add-confirm-d')), findsOneWidget);

    await tapVisible(tester, find.byKey(const Key('add-tick-c')));
    await tapVisible(tester, find.text('2 right'));
    expect(find.textContaining('Maya Test · '), findsNothing);
    await tapVisible(tester, find.byKey(const Key('add-many-yes')));
    expect(s.posts.single.$2, {'ids': ['a', 'b']});
    final outcomes = find.byKey(const Key('add-outcomes'));
    expect(find.descendant(of: outcomes, matching: find.text('Added to the family tree.')), findsOneWidget);
    expect(
        find.descendant(
            of: outcomes,
            matching: find.text('Not added yet. A family admin has to check this one first.')),
        findsOneWidget);
    // The one left out still waits.
    expect(find.byKey(const Key('add-confirm-c')), findsOneWidget);
  });

  testWidgets('after sign-up a spouse can be named, with one line of comfort', (tester) async {
    final s = server(tester)..personId = null;
    await show(tester, FamilyStep(api: s.api, canAddChild: false, onDone: () {}));
    expect(find.text('Your own family stays yours.'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('family-step-spouse')));
    expect(find.byType(LinkRequestCreateScreen), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.byKey(const Key('link-relation-spouse'))).selected, isTrue);
  });

  testWidgets('no spouse button while the server would refuse it', (tester) async {
    final s = server(tester)
      ..personId = null
      ..invites = false;
    await show(tester, FamilyStep(api: s.api, canAddChild: false, onDone: () {}));
    expect(find.byKey(const Key('family-step-spouse')), findsNothing);
  });

  testWidgets('a button that promises a choice asks who they are, then opens that form', (tester) async {
    final s = server(tester);
    await show(tester, LinkRequestCreateScreen(api: s.api, ownPersonId: 'me'));
    await tapVisible(tester, find.byKey(const Key('link-add-other')));
    expect(find.text('Who are they?'), findsOneWidget);
    await tapVisible(tester, key('add-spouse'));
    expect(tester.widget<ChangeRequestScreen>(find.byType(ChangeRequestScreen)).initialType, 'ADD_SPOUSE');
  });

  testWidgets('one closed with its first is said plainly and stays in sight', (tester) async {
    Map<String, Object?> row(String id, String because) => {
          'id': id,
          'requesterUserId': 'me',
          'type': 'ADD_PARENT',
          'status': 'WITHDRAWN',
          'closedBecause': because,
          'proposedChanges': {'primaryNameEnglish': 'Shyam Test'},
          'reason': 'No note was given.',
        };
    final s = server(tester)
      ..requests = [row('r1', 'FIRST_REFUSED'), row('r2', 'FIRST_TAKEN_BACK')];
    await show(tester, MyChangeRequestsScreen(api: s.api));
    expect(find.text('Closed, because the person you added them to was not added.'), findsOneWidget);
    expect(find.text('Closed, because you took back the person you added them to.'), findsNothing);
  });

  for (final look in looks) {
    Future<void> small(WidgetTester tester, Widget home, String name) async {
      await pumpSmall(tester, home, language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      await picture(tester, '$name-${look.name}');
      expect(tester.takeException(), isNull);
    }

    testWidgets('320 px at twice the text (${look.name})', (tester) async {
      final s = server(tester)
        ..mine = [
          waiting('dad', 'राम परीक्षण', 'Ram Test', on: 'me'),
          waiting('grandpa', 'श्याम परीक्षण', 'Shyam Test', onWaiting: 'dad'),
          waiting('wife', 'माया परीक्षण', 'Maya Test', type: 'ADD_SPOUSE', on: 'me', waitingFor: 'ADMIN'),
        ]
        ..toConfirm = [
          asked('a', 'राम परीक्षण', 'Ram Test', 'ADD_PARENT', year: 2010),
          asked('b', 'नानी परीक्षण', 'Nani Test', 'ADD_CHILD'),
        ]
        ..answers = {'b': 'NEEDS_ADMIN'};
      await pumpSmall(tester, tree(s),
          language: look.language, dark: look.dark, width: 400, height: 860, scale: 1);
      await tester.pumpAndSettle();
      await picture(tester, 'tree-usual-${look.name}');

      await tester.pumpWidget(const SizedBox());
      await small(tester, tree(s), 'tree');
      tester.widget<InkWell>(key('tree-waiting-dad')).onTap!();
      await tester.pumpAndSettle();
      await picture(tester, 'waiting-sheet-${look.name}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());

      await small(tester, LinkRequestsScreen(api: s.api), 'confirm-many');
      await tester.ensureVisible(find.byKey(const Key('add-many-a')));
      await tester.pumpAndSettle();
      await picture(tester, 'confirm-many-end-${look.name}');
      await tapVisible(tester, find.byKey(const Key('add-many-a')));
      await picture(tester, 'confirm-many-ask-${look.name}');
      await tapVisible(tester, find.byKey(const Key('add-many-yes')));
      await picture(tester, 'confirm-many-done-${look.name}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());

      await small(tester, FamilyStep(api: s.api, canAddChild: true, onDone: () {}), 'family-step');
      await tester.ensureVisible(find.byKey(const Key('family-step-skip')));
      await tester.pumpAndSettle();
      await picture(tester, 'family-step-end-${look.name}');
      await tester.pumpWidget(const SizedBox());

      s.mine = [];
      await small(
          tester,
          ChangeRequestScreen(
              personId: 'me',
              personName: '',
              initialType: 'ADD_CHILD',
              apiService: s.api),
          'add-form');
      await tester.enterText(key('child-nepali-name'), 'नानी परीक्षण');
      await tapVisible(tester, find.text(look.language == 'ne' ? 'महिला' : 'Female'));
      await tapVisible(tester, key('new-proposal-submit'));
      await picture(tester, 'added-${look.name}');
      await tester.scrollUntilVisible(key('proposal-done'), 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await picture(tester, 'added-end-${look.name}');
      expect(tester.takeException(), isNull);
    });
  }
}
