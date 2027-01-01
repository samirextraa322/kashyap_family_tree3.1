import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/add_close_family_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/family_sending.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/add_relative.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'start_right_test.dart' show press;
import 'support/pictures.dart';

Map<String, dynamic> person(String id, String name,
        {String gender = 'MALE', List<Map<String, dynamic>> parents = const []}) =>
    {
      'id': id,
      'names': [
        {'language': 'en', 'fullName': name, 'isPrimary': true}
      ],
      'primaryNameEnglish': name,
      'gender': gender,
      'livingStatus': 'LIVING',
      'parents': parents,
      'spouses': [],
      'children': [],
    };

Map<String, dynamic> parentOf(Map<String, dynamic> parent) => {
      'id': 'link-${parent['id']}',
      'personId': parent['id'],
      'parentType': 'BIOLOGICAL',
      'confidence': 'VERIFIED',
      'person': parent,
    };

/// A made-up server for one member.
class Family {
  Family({this.parents = const [], this.personId = 'me'});

  final String? personId;
  List<Map<String, dynamic>> parents;
  List<Map<String, dynamic>> waiting = [];
  List<Map<String, dynamic>> requests = [];
  final sent = <Map<String, dynamic>>[];
  final drafts = MemoryFamilyDraftStore();

  /// What the next sending is answered; by default everybody is sent.
  http.Response Function(Map<String, dynamic>)? answer;

  static http.Response all(Map<String, dynamic> body,
          [Map<String, Map<String, dynamic>> other = const {}]) =>
      jsonResponse({
        'sendingId': body['sendingId'],
        'people': [
          for (final row in body['people'] as List)
            {
              'key': row['key'],
              'status': 'SENT',
              'requestId': 'r-${row['key']}',
              'confirmation': row['of'] == null ? 'RELATIVE' : 'FIRST',
              ...?other[(row['key'] as String).split('-').first],
            }
        ],
      });

  GenealogyApiService api({String account = 'u-1'}) {
    final api = GenealogyApiService(
        familyDraftStore: drafts,
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/change-requests/family-sending')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            sent.add(body);
            return answer?.call(body) ?? all(body);
          }
          if (path.endsWith('/auth/logout')) return jsonResponse({});
          if (path.endsWith('/change-requests/my-waiting')) {
            return jsonResponse(waiting);
          }
          if (path.endsWith('/change-requests')) return jsonResponse(requests);
          if (path.endsWith('/profile/me')) {
            return jsonResponse({'personId': personId});
          }
          if (path.endsWith('/genealogy/people/me')) {
            return jsonResponse(person('me', 'Sarita Test',
                gender: 'FEMALE', parents: [for (final p in parents) parentOf(p)]));
          }
          for (final p in parents) {
            if (path.endsWith('/genealogy/people/${p['id']}')) {
              return jsonResponse(p);
            }
          }
          return jsonResponse({'message': 'Raw server text'}, 404);
        }));
    final claims = base64Url.encode(utf8.encode(jsonEncode({'sub': account})));
    api.setAuthToken('x.$claims.y');
    addTearDown(api.dispose);
    return api;
  }
}

Future<void> open(WidgetTester tester, GenealogyApiService api,
    {double height = 2400}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(600, height);
  addTearDown(tester.view.reset);
  // A new page each time, as after leaving and coming back.
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(MaterialApp(home: AddCloseFamilyScreen(api: api)));
  await tester.pumpAndSettle();
}

Future<void> write(WidgetTester tester, String slot, String name,
    {String? living = 'LIVING'}) async {
  await tester.ensureVisible(find.byKey(Key('family-name-$slot')));
  await tester.enterText(find.byKey(Key('family-name-$slot')), name);
  await tester.pumpAndSettle();
  if (living != null) {
    await press(tester, find.byKey(Key('family-living-$slot-$living')));
  }
}

Future<void> sendIt(WidgetTester tester) async {
  await press(tester, find.byKey(const Key('family-check')));
  await press(tester, find.byKey(const Key('family-send')));
}

List<Map> rows(Family family, [int sending = 0]) =>
    (family.sent[sending]['people'] as List).cast<Map>();

void main() {
  setUpAll(loadFonts);

  testWidgets('parents and a grandparent go in one sending, parents first',
      (tester) async {
    final family = Family();
    await open(tester, family.api());
    await write(tester, 'f', 'Hari Test');
    await write(tester, 'm', 'माया परीक्षण');
    await press(tester, find.byKey(const Key('family-above-f')));
    await write(tester, 'ff', 'Gopal Test', living: 'DECEASED');
    await press(tester, find.byKey(const Key('family-add-child')));
    await write(tester, 'c1', 'Babu Test');
    await press(tester, find.byKey(const Key('family-check')));
    expect(family.sent, isEmpty);
    expect(find.text('Father’s father'), findsOneWidget);
    await press(tester, find.byKey(const Key('family-send')));

    final people = rows(family);
    expect([for (final row in people) (row['key'] as String).split('-').first],
        ['f', 'm', 'ff', 'c1']);
    expect(people[0], containsPair('gender', 'MALE'));
    expect(people[1],
        allOf(containsPair('gender', 'FEMALE'), containsPair('primaryNameNepali', 'माया परीक्षण')));
    expect(people[2], containsPair('of', {'key': people[0]['key']}));
    expect(people[2], containsPair('livingStatus', 'DECEASED'));
    // A child's gender is asked, never guessed.
    expect(people[3], containsPair('gender', 'UNKNOWN'));
    expect(find.text('Sent'), findsOneWidget);
    expect(find.text('Checked after Father is added'), findsOneWidget);
    // Only the living are offered an invitation.
    expect(find.byKey(const Key('family-invite-f')), findsOneWidget);
    expect(find.byKey(const Key('family-invite-ff')), findsNothing);
    expect(family.drafts.value, isNull);
    await press(tester, find.byKey(const Key('family-invite-f')));
    expect(find.byType(AccessInviteScreen), findsOneWidget);
  });

  testWidgets('a whole birth date can be chosen, or typed with dashes',
      (tester) async {
    final family = Family();
    await open(tester, family.api());
    await write(tester, 'f', 'Hari Test');
    await press(tester, find.byKey(const Key('family-more-f')));
    // The year typed so far is where the picker opens.
    await tester.enterText(find.byKey(const Key('family-born-f')), '2025');
    await press(tester, find.byKey(const Key('family-born-pick-f')));
    await press(tester, find.byKey(const ValueKey('family-date-year-2025')));
    await press(tester, find.byKey(const ValueKey('family-date-month-5')));
    final day = const BsDay(2025, 5, 14).ad!;
    await press(
        tester,
        find.byKey(ValueKey(
            'family-date-day-${day.toIso8601String().substring(0, 10)}')));
    await press(tester, find.byKey(const ValueKey('family-date-choose')));
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('family-born-f')))
            .controller!
            .text,
        '2025-05-14');

    // A year with a dash and nothing after it is still that year.
    await write(tester, 'm', 'Maya Test');
    await press(tester, find.byKey(const Key('family-more-m')));
    await tester.enterText(find.byKey(const Key('family-born-m')), '2030');
    await tester.enterText(find.byKey(const Key('family-born-m')), '2030-');
    await press(tester, find.byKey(const Key('family-check')));
    await press(tester, find.byKey(const Key('family-send')));
    final people = rows(family);
    expect(people[0], containsPair('birthDateBs', '2025-05-14'));
    expect(people[1], containsPair('birthYearBs', 2030));
  });

  testWidgets('choosing a birth date drops focus and hides the keyboard',
      (tester) async {
    final family = Family();
    await open(tester, family.api());
    await write(tester, 'f', 'Hari Test');
    await press(tester, find.byKey(const Key('family-more-f')));
    await tester.tap(find.byKey(const Key('family-born-f')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('family-born-f')), '2025');
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);

    await press(tester, find.byKey(const Key('family-born-pick-f')));
    await press(tester, find.byKey(const ValueKey('family-date-year-2025')));
    await press(tester, find.byKey(const ValueKey('family-date-month-5')));
    final day = const BsDay(2025, 5, 14).ad!;
    await press(
        tester,
        find.byKey(ValueKey(
            'family-date-day-${day.toIso8601String().substring(0, 10)}')));
    await press(tester, find.byKey(const ValueKey('family-date-choose')));
    await tester.pumpAndSettle();

    expect(
      tester.widgetList<EditableText>(find.byType(EditableText)).any(
            (field) => field.focusNode.hasFocus,
          ),
      isFalse,
    );
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('choosing in the English calendar sends an English date',
      (tester) async {
    final family = Family();
    await open(tester, family.api());
    await write(tester, 'f', 'Hari Test');
    await press(tester, find.byKey(const Key('family-more-f')));
    await press(tester, find.byKey(const Key('family-calendar-f-AD')));
    await tester.enterText(
        find.byKey(const Key('family-born-f')), '1983-08-30');
    await press(tester, find.byKey(const Key('family-born-pick-f')));
    await press(tester, find.byKey(const ValueKey('family-date-year-1983')));
    await press(tester, find.byKey(const ValueKey('family-date-month-8')));
    await press(
        tester, find.byKey(const ValueKey('family-date-day-1983-08-12')));
    await press(tester, find.byKey(const ValueKey('family-date-choose')));
    await press(tester, find.byKey(const Key('family-check')));
    await press(tester, find.byKey(const Key('family-send')));
    expect(rows(family)[0], containsPair('birthDateAd', '1983-08-12'));
  });

  testWidgets('people already there are filled in and cannot be typed over',
      (tester) async {
    final grandfather = person('gf', 'Ram Test');
    final father = person('fa', 'Hari Test', parents: [parentOf(grandfather)]);
    final family = Family(parents: [father]);
    family.waiting = [
      {
        'id': 'w-1',
        'type': 'ADD_PARENT',
        'personId': 'me',
        'name': {'en': 'Maya Test'},
        'gender': 'FEMALE',
        'livingStatus': 'LIVING',
        'waitingFor': 'ADMIN',
      }
    ];
    await open(tester, family.api());
    expect(find.byKey(const Key('family-known-f')), findsOneWidget);
    expect(find.byKey(const Key('family-known-ff')), findsOneWidget);
    expect(find.byKey(const Key('family-name-f')), findsNothing);
    expect(find.byKey(const Key('family-name-m')), findsNothing);
    expect(find.text('Waiting to be added'), findsOneWidget);
    // Under the waiting mother her parents wait on her request.
    await press(tester, find.byKey(const Key('family-above-m')));
    await write(tester, 'mm', 'Gita Test');
    await write(tester, 'fm', 'Sita Test');
    await sendIt(tester);
    expect([for (final row in rows(family)) row['of']], [
      {'personId': 'fa'},
      {'requestId': 'w-1'},
    ]);
  });

  testWidgets('what was typed is there again, for this account only, until sign-out',
      (tester) async {
    final family = Family();
    final api = family.api();
    await open(tester, api);
    await write(tester, 'f', 'Hari Test');
    await tester.pump(const Duration(seconds: 1));
    await open(tester, family.api());
    expect(find.text('Hari Test'), findsOneWidget);
    expect(family.drafts.value, contains('u-1'));

    await open(tester, family.api(account: 'u-2'));
    expect(find.text('Hari Test'), findsNothing);
    expect(family.drafts.value, isNull);

    final again = family.api();
    await open(tester, again);
    await write(tester, 'f', 'Hari Test');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(family.drafts.value, contains('Hari Test'));
    await again.logout();
    await tester.pumpAndSettle();
    expect(family.drafts.value, isNull);
  });

  testWidgets('a missing name or answer is shown at its row and nothing is sent',
      (tester) async {
    final family = Family();
    await open(tester, family.api());
    await press(tester, find.byKey(const Key('family-check')));
    expect(find.text('Write at least one name.'), findsOneWidget);
    await write(tester, 'f', 'Hari Test', living: null);
    await press(tester, find.byKey(const Key('family-above-m')));
    await write(tester, 'mm', 'Gita Test');
    await press(tester, find.byKey(const Key('family-check')));
    expect(find.byKey(const Key('family-error-f')), findsOneWidget);
    expect(find.text('Write your mother’s name first.'), findsOneWidget);
    expect(family.sent, isEmpty);
  });

  testWidgets('a refusal from the server is shown at its row', (tester) async {
    final family = Family();
    await open(tester, family.api());
    await write(tester, 'f', 'Hari Test');
    family.answer = (body) => jsonResponse({
          'message': 'Raw server text',
          'errorCode': 'TOO_MANY_OPEN_ADDITIONS',
          'rowKey': (body['people'] as List).first['key'],
        }, 409);
    await sendIt(tester);
    expect(find.byKey(const Key('family-error-f')), findsOneWidget);
    expect(find.textContaining('Nothing was sent'), findsOneWidget);
    expect(find.textContaining('Raw server text'), findsNothing);
    expect(find.text('Hari Test'), findsOneWidget);
  });

  testWidgets('no answer keeps everything and sends the same sending again',
      (tester) async {
    final family = Family();
    await open(tester, family.api());
    await write(tester, 'f', 'Hari Test');
    family.answer = (_) => throw http.ClientException('offline');
    await sendIt(tester);
    expect(find.textContaining('nobody is added twice'), findsOneWidget);
    family.answer = null;
    await press(tester, find.byKey(const Key('family-send')));
    expect(family.sent[1], family.sent[0]);
  });

  testWidgets('a possible duplicate offers the person, then sends the rest',
      (tester) async {
    final family = Family();
    await open(tester, family.api());
    await write(tester, 'f', 'Hari Test');
    await write(tester, 'm', 'Maya Test');
    await press(tester, find.byKey(const Key('family-above-f')));
    await write(tester, 'ff', 'Gopal Test');
    family.answer = (body) => Family.all(body, {
          'f': {
            'status': 'DUPLICATE',
            'requestId': null,
            'candidates': [
              {'personId': 'p-9', 'name': {'en': 'Hari Test'}, 'birthYearBs': 2020}
            ]
          },
          'ff': {'status': 'NEEDS_PARENT', 'requestId': null},
        });
    await sendIt(tester);
    expect(find.text('Some are sent'), findsOneWidget);
    expect(find.byKey(const Key('family-sent-m')), findsOneWidget);
    expect(
        tester.widget<FilledButton>(find.byKey(const Key('family-send-rest'))).onPressed,
        isNull);
    await press(tester, find.byKey(const Key('family-same-f-p-9')));
    family.answer = null;
    await press(tester, find.byKey(const Key('family-send-rest')));
    final second = rows(family, 1);
    expect(second.first, {
      'key': rows(family)[0]['key'],
      'relation': 'PARENT',
      'existingPersonId': 'p-9',
    });
    expect(second[1]['of'], {'key': second.first['key']});
    expect(second, hasLength(2));
    // One group for the admin: the same number.
    expect(family.sent[1]['sendingId'], family.sent[0]['sendingId']);
    expect(find.text('Sent'), findsOneWidget);
    expect(family.drafts.value, isNull);
  });

  testWidgets('"somebody else" sends that row as such; a child can be left out',
      (tester) async {
    final family = Family();
    await open(tester, family.api());
    await write(tester, 'f', 'Hari Test');
    await press(tester, find.byKey(const Key('family-add-child')));
    await write(tester, 'c1', 'Babu Test');
    Map<String, dynamic> duplicate(String id) => {
          'status': 'DUPLICATE',
          'candidates': [
            {'personId': id, 'name': {'en': 'Somebody Test'}, 'birthYearBs': null}
          ]
        };
    family.answer =
        (body) => Family.all(body, {'f': duplicate('p-1'), 'c1': duplicate('p-2')});
    await sendIt(tester);
    await press(tester, find.byKey(const Key('family-other-f')));
    await press(tester, find.byKey(const Key('family-same-c1-p-2')));
    family.answer = null;
    await press(tester, find.byKey(const Key('family-send-rest')));
    expect(rows(family, 1).single, containsPair('notTheSame', true));
  });

  testWidgets('somebody outside the tree is only told so', (tester) async {
    await open(tester, Family(personId: null).api());
    expect(find.textContaining('once you are in the tree'), findsOneWidget);
    expect(find.byKey(const Key('family-check')), findsNothing);
  });

  testWidgets('Add relative offers the one page first', (tester) async {
    final api = Family().api();
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () => showAddRelative(context,
                    api: api, personId: 'me', personName: 'Sarita', isMe: true),
                child: const Text('add')))));
    await press(tester, find.text('add'));
    await press(tester, find.byKey(const ValueKey('add-close-family')));
    expect(find.byType(AddCloseFamilyScreen), findsOneWidget);
  });

  testWidgets('My requests shows one card for one sending', (tester) async {
    final family = Family();
    Map<String, dynamic> request(String id, String name, {String? sending}) => {
          'id': id,
          'type': 'ADD_PARENT',
          'status': 'PENDING',
          'requesterUserId': 'u-1',
          'proposedChanges': {'primaryNameEnglish': name},
          'createdAt': '2026-12-20T10:00:00.000Z',
          if (sending != null) 'familySendingId': sending,
        };
    family.requests = [
      request('1', 'Hari Test', sending: 's-1'),
      request('2', 'Maya Test', sending: 's-1'),
      request('3', 'Other Test'),
    ];
    await tester.pumpWidget(
        MaterialApp(home: MyChangeRequestsScreen(api: family.api())));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('request-family-s-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('request-family-person-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('request-family-person-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('request-family-person-3')), findsNothing);
  });

  testWidgets('My family and the step after joining lead to the page',
      (tester) async {
    for (final (page, key) in [
      (
        (GenealogyApiService api) => MyFamilyScreen(api: api) as Widget,
        const Key('my-family-add-close')
      ),
      (
        (GenealogyApiService api) =>
            FamilyStep(api: api, canAddChild: true, onDone: () {}) as Widget,
        const Key('family-step-close')
      ),
    ]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(600, 2000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(home: page(Family().api())));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(key));
      expect(find.byType(AddCloseFamilyScreen), findsOneWidget);
    }
  });

  for (final look in looks) {
    testWidgets('doors and the request card fit, ${look.name}', (tester) async {
      Future<void> shoot(Widget home, String name, [Finder? show]) async {
        await tester.pumpWidget(const SizedBox());
        await pumpSmall(tester, home, language: look.language, dark: look.dark);
        await tester.pumpAndSettle();
        if (show != null) {
          await tester.ensureVisible(show);
          await tester.pumpAndSettle();
        }
        await picture(tester, '$name-${look.name}');
        expect(tester.takeException(), isNull);
      }

      await shoot(MyFamilyScreen(api: Family().api()), 'door-family',
          find.byKey(const Key('my-family-add-close')));
      await shoot(
          FamilyStep(api: Family().api(), canAddChild: true, onDone: () {}),
          'door-step',
          find.byKey(const Key('family-step-close')));
      final family = Family()
        ..requests = [
          for (final (id, name) in [('1', 'Hari Test'), ('2', 'Maya Test')])
            {
              'id': id,
              'type': 'ADD_PARENT',
              'status': 'PENDING',
              'requesterUserId': 'u-1',
              'proposedChanges': {'primaryNameEnglish': name},
              'createdAt': '2026-12-20T10:00:00.000Z',
              'familySendingId': 's-1',
            }
        ];
      await shoot(MyChangeRequestsScreen(api: family.api()), 'requests');
      final api = Family().api();
      await tester.pumpWidget(const SizedBox());
      await pumpSmall(
          tester,
          Builder(
              builder: (context) => TextButton(
                  onPressed: () => showAddRelative(context,
                      api: api, personId: 'me', personName: 'Sarita'),
                  child: const Text('add'))),
          language: look.language,
          dark: look.dark);
      await press(tester, find.text('add'));
      await picture(tester, 'door-sheet-${look.name}');
      expect(tester.takeException(), isNull);
    });
  }

  // The pictures, and no overflow at 320 px with 2x text.
  for (final look in looks) {
    testWidgets('pages fit, ${look.name}', (tester) async {
      final grandfather = person('gf', 'Ram Bahadur Adhikari');
      final family = Family(parents: [
        person('fa', 'Hari Prasad Adhikari', parents: [parentOf(grandfather)])
      ]);
      Future<void> walk(String name) async {
        for (var page = 1; page <= 9; page++) {
          await picture(tester, '$name-$page-${look.name}');
          final list = find.byType(Scrollable).first;
          final position = tester.state<ScrollableState>(list).position;
          if (position.pixels >= position.maxScrollExtent) break;
          position.jumpTo((position.pixels + 520)
              .clamp(0, position.maxScrollExtent)
              .toDouble());
          await tester.pumpAndSettle();
        }
      }

      await pumpSmall(tester, AddCloseFamilyScreen(api: family.api()),
          language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      await write(tester, 'm', 'माया अधिकारी');
      await press(tester, find.byKey(const Key('family-more-m')));
      await tester.enterText(find.byKey(const Key('family-born-m')), '2025');
      await press(tester, find.byKey(const Key('family-above-m')));
      await write(tester, 'mf', 'Gopal Sharma', living: 'DECEASED');
      await press(tester, find.byKey(const Key('family-add-child')));
      await write(tester, 'c1', 'Babu Adhikari');
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
      await tester.pumpAndSettle();
      await walk('form');
      await press(tester, find.byKey(const Key('family-check')));
      await walk('check');
      family.answer = (body) => Family.all(body, {
            'm': {
              'status': 'DUPLICATE',
              'candidates': [
                {'personId': 'p-9', 'name': {'en': 'Maya Adhikari', 'ne': 'माया अधिकारी'}, 'birthYearBs': 2025}
              ]
            },
            'mf': {'status': 'NEEDS_PARENT'},
          });
      await press(tester, find.byKey(const Key('family-send')));
      await walk('done');
      expect(tester.takeException(), isNull);
    });
  }
}
