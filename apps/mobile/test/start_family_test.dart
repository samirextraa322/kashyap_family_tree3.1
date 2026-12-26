import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/screens/add_close_family_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/new_family/first_people_screen.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/push_destination.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/screens/start/start_family_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';

import 'join_29_test.dart' show key, link, newcomerHome, waitingItem;
import 'native_session_test.dart' show jsonResponse;
import 'start_right_test.dart' show Server, press, show;
import 'support/pictures.dart';

/// Fictional people only.
Map<String, dynamic> family({
  String role = 'OWNER',
  int members = 1,
  int people = 1,
  String? place,
  String? ne,
  String? en = 'Tamang Family',
  String personId = 'me',
  bool firstFamily = false,
  List<Map<String, dynamic>>? admins,
}) =>
    {
      'familyId': 'family-1',
      'nameNepali': ne,
      'nameEnglish': en,
      'originPlace': place,
      'role': role,
      'isActive': true,
      'personId': personId,
      'memberCount': members,
      'peopleCount': people,
      'createdAt': '2026-12-20T06:00:00.000Z',
      'admins': admins ??
          [
            {'personId': 'me', 'nameEnglish': 'Lakpa Test', 'role': 'OWNER'},
          ],
      'canManageAdmins': !firstFamily && role == 'OWNER',
      'canEdit': !firstFamily && role != 'MEMBER',
      'additionsCountAtOnce': role == 'OWNER' && members == 1,
    };

Map<String, dynamic> meRecord(
        {List<Map<String, dynamic>> parents = const []}) =>
    {
      'id': 'me',
      'primaryNameEnglish': 'Lakpa Test',
      'gender': 'FEMALE',
      'livingStatus': 'LIVING',
      'names': [],
      'parents': parents,
      'spouses': [],
      'children': [],
    };

/// A server for somebody who is not in a family until POST /families works.
class Families {
  Families({this.on = true, this.refused});

  bool on;
  String? refused;
  bool made = false;

  /// How many sends of POST /families get no answer. The family is made all
  /// the same, as when only the answer is lost.
  int lost = 0;

  /// The refusal POST gives although `mine` offered it.
  String? refusedOnPost;
  Map<String, dynamic> current = family();
  final starts = <Map<String, dynamic>>[];
  final writes = <(String, String, Map<String, dynamic>)>[];
  final server = Server();
  http.Response? Function(http.Request)? also;

  late final api = () {
    server.on = _answer;
    return server.api();
  }();

  http.Response? _answer(http.Request request) {
    final special = also?.call(request);
    if (special != null) return special;
    final path = request.url.path;
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method != 'GET' && path.startsWith('/families')) {
      writes.add((request.method, path, body));
    }
    if (path == '/capabilities') {
      return jsonResponse({
        'familyCodes': true,
        'relativeInvites': true,
        'familiesStart': on,
      });
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'families': made ? [current] : [],
        'canStartFamily': !made && refused == null,
        if (made) 'cannotStartReason': 'ALREADY_IN_A_FAMILY',
        if (!made && refused != null) 'cannotStartReason': refused,
      });
    }
    if (path == '/families' && request.method == 'POST') {
      starts.add(body);
      if (refusedOnPost case final code?) {
        return jsonResponse(
            {'errorCode': code, 'message': 'Raw server text'}, 409);
      }
      if (!made) {
        made = true;
        current = family(
            ne: body['nameNepali'] as String?,
            en: body['nameEnglish'] as String?,
            place: body['originPlace'] as String?);
      }
      if (lost > 0) {
        lost--;
        throw http.ClientException('no answer');
      }
      return jsonResponse(current, 201);
    }
    if (path.startsWith('/families/')) return jsonResponse(current);
    if (path == '/change-requests/my-waiting') {
      return jsonResponse({'items': []});
    }
    if (path == '/genealogy/people/me') return jsonResponse(meRecord());
    if (path == '/profile/me') {
      return jsonResponse({
        'personId': made ? 'me' : null,
        'personalProfile': {'fullName': 'Lakpa Test'},
      });
    }
    return null;
  }
}

/// Signs up through the gate, as a brand new account does.
Future<void> signUp(WidgetTester tester, Families s,
    {Widget Function(bool, bool)? content,
    http.Response? Function(http.Request)? also}) async {
  var saved = false;
  s.also = (request) {
    if (also?.call(request) case final special?) return special;
    if (request.url.path == '/profile/onboarding') {
      saved = true;
      return jsonResponse({
        'onboarding': {'completed': true, 'familyStatus': 'UNLINKED'}
      });
    }
    if (request.url.path == '/profile/me' && !saved) {
      return jsonResponse({
        'onboarding': {'required': true, 'completed': false}
      });
    }
    return null;
  };
  await show(
      tester,
      PersonalProfileGate(
          api: s.api,
          onSignOut: () async {},
          content: content ?? (_, __) => const Scaffold(body: Text('home'))));
  await tester.enterText(key('onboarding-name'), 'Lakpa Test');
  await press(tester, key('onboarding-next'));
  await tester.enterText(key('onboarding-birth'), '1998-04-02');
  await press(tester, key('onboarding-save'));
}

void main() {
  setUpAll(loadFonts);

  group('with starting families off, or unreadable, all is as before', () {
    for (final (name, code) in [('off', 200), ('unreadable', 503)]) {
      testWidgets('after signing up ($name)', (tester) async {
        final s = Families(on: false);
        await signUp(tester, s, also: (request) => request.url.path ==
                    '/capabilities' &&
                code != 200
            ? jsonResponse({'message': 'down'}, code)
            : null);
        expect(find.byType(FamilyStep), findsOneWidget);
        expect(find.byType(StartChoiceScreen), findsNothing);
        expect(key('family-code-input'),
            code == 200 ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('a capability lookup that fails offers nothing new',
        (tester) async {
      final s = Families();
      s.also = (request) => request.url.path == '/capabilities'
          ? jsonResponse({'message': 'down'}, 503)
          : null;
      await show(tester, newcomerHome(s.api));
      expect(key('newcomer-start-family'), findsNothing);
    });

    testWidgets('Home for a newcomer has no new row', (tester) async {
      await show(tester, newcomerHome(Families(on: false).api));
      expect(key('newcomer-start-family'), findsNothing);
      expect(key('invited-question'), findsOneWidget);
    });

    testWidgets('the profile page has no new row', (tester) async {
      final s = Families(on: false)..made = true;
      await show(tester, MemberAccountScreen(api: s.api));
      expect(key('profile-family-group'), findsNothing);
    });
  });

  group('the choice', () {
    testWidgets('a newcomer is offered both, and joining is the old question',
        (tester) async {
      final s = Families();
      await signUp(tester, s);
      expect(find.byType(StartChoiceScreen), findsOneWidget);
      await press(tester, key('start-choice-invited'));
      expect(find.byType(FamilyStep), findsOneWidget);
      expect(key('family-code-input'), findsOneWidget);
    });

    testWidgets('Later goes to Home', (tester) async {
      await signUp(tester, Families());
      await press(tester, key('start-choice-later'));
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('an invitation link is never led away from', (tester) async {
      final s = Families();
      s.api.joinInvitation.accept(link);
      await show(tester, newcomerHome(s.api));
      expect(key('newcomer-start-family'), findsNothing);
    });

    testWidgets('an invitation that arrives closes the start pages',
        (tester) async {
      final s = Families();
      await show(tester, newcomerHome(s.api));
      await press(tester, key('newcomer-start-family'));
      expect(find.byType(StartFamilyScreen), findsOneWidget);
      s.api.joinInvitation.accept(link);
      await tester.pumpAndSettle();
      expect(find.byType(StartFamilyScreen), findsNothing);
      expect(s.starts, isEmpty);
    });

    testWidgets('nor somebody waiting for an answer', (tester) async {
      final s = Families();
      s.also = (request) => request.url.path == '/newcomers/waiting'
          ? jsonResponse({
              'items': [waitingItem()]
            })
          : null;
      await show(tester, newcomerHome(s.api));
      expect(key('newcomer-start-family'), findsNothing);
    });
  });

  group('starting', () {
    testWidgets('name, place, then the first people; Home is built again',
        (tester) async {
      final s = Families();
      var homes = 0;
      await signUp(tester, s, content: (_, __) {
        return Builder(builder: (_) {
          homes++;
          return const Scaffold(body: Text('home'));
        });
      });
      await press(tester, key('start-choice-new'));
      await tester.enterText(key('family-name-input'), 'तामाङ परिवार');
      await press(tester, key('family-name-continue'));
      expect(key('photo-place-add-photo'), findsNothing);
      await tester.enterText(key('photo-place-input'), 'Dharan');
      await press(tester, key('photo-place-continue'));
      expect(s.starts.single['nameNepali'], 'तामाङ परिवार');
      expect(s.starts.single['originPlace'], 'Dharan');
      expect(s.starts.single.containsKey('nameEnglish'), isFalse);
      expect(find.byType(FirstPeopleScreen), findsOneWidget);
      expect(find.text('People you add appear right away. You can add more anytime.'),
          findsOneWidget);
      expect(find.text('Lakpa Test'), findsOneWidget);
      // Leaving shows Home, not the choice.
      await press(tester, key('first-people-back'));
      expect(find.text('home'), findsOneWidget);
      expect(homes, greaterThan(0));
    });

    testWidgets('both skipped sends neither a name nor a place',
        (tester) async {
      final s = Families();
      await show(tester, StartFamilyScreen(api: s.api));
      await press(tester, key('family-name-skip-bottom'));
      await press(tester, key('photo-place-skip-bottom'));
      expect(s.starts.single.keys, ['clientRequestId']);
      expect(find.text('Tamang Family'), findsNothing);
      expect(find.byType(FirstPeopleScreen), findsOneWidget);
    });

    testWidgets('a lost answer, sent again, carries the same id',
        (tester) async {
      final s = Families()..lost = 1;
      await show(tester, StartFamilyScreen(api: s.api));
      await tester.enterText(key('family-name-input'), 'Sherpa Family');
      await press(tester, key('family-name-continue'));
      await press(tester, key('photo-place-continue'));
      expect(find.textContaining('only one family is made'), findsOneWidget);
      await press(tester, key('photo-place-continue'));
      expect(s.starts, hasLength(2));
      expect(s.starts[1]['clientRequestId'], s.starts[0]['clientRequestId']);
      expect(find.byType(FirstPeopleScreen), findsOneWidget);
    });

    testWidgets('opened again after a lost answer, it goes on with that family',
        (tester) async {
      final s = Families()..lost = 1;
      await show(tester, StartFamilyScreen(api: s.api));
      await press(tester, key('family-name-skip-bottom'));
      await press(tester, key('photo-place-skip-bottom'));
      await tester.pumpWidget(const SizedBox());
      await show(tester, StartFamilyScreen(api: s.api));
      expect(find.byType(FirstPeopleScreen), findsOneWidget);
      expect(s.starts, hasLength(1));
      expect(await s.api.lastSeen.get(startFamilyKey), isNull);
    });

    testWidgets('a second tap while sending sends nothing more',
        (tester) async {
      final s = Families();
      await show(tester, StartFamilyScreen(api: s.api));
      await press(tester, key('family-name-skip-bottom'));
      await tester.tap(key('photo-place-continue'));
      await tester.tap(key('photo-place-continue'));
      await tester.pumpAndSettle();
      expect(s.starts, hasLength(1));
    });

    testWidgets('a changed session sends and shows nothing', (tester) async {
      final s = Families();
      await show(tester, StartFamilyScreen(api: s.api));
      // Another account signed in on this phone.
      final other = base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-2'})));
      s.api.setAuthToken('x.$other.y');
      await tester.pumpAndSettle();
      expect(find.text('Your sign-in changed.'), findsOneWidget);
    });

    testWidgets('See my family tree opens it', (tester) async {
      final s = Families();
      await show(tester, StartFamilyScreen(api: s.api));
      await press(tester, key('family-name-skip-bottom'));
      await press(tester, key('photo-place-skip-bottom'));
      await tester.ensureVisible(key('first-people-finish'));
      await tester.tap(key('first-people-finish'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ReadOnlyTreeScreen), findsOneWidget);
    });

    const titles = {
      'ACCOUNT_NOT_VERIFIED': 'First confirm your email or phone',
      'PROFILE_REQUIRED': 'First fill in your details',
      'MINOR_NOT_ALLOWED': 'You can start one at 18',
      'ADULT_AGE_NOT_KNOWN': 'Your birth date is needed',
      'ALREADY_IN_A_FAMILY': 'You are already in a family',
      'JOIN_ALREADY_ASKED': 'You have asked to join a family',
      'FAMILY_LIMIT_REACHED': 'You cannot start more families',
      'FAMILY_TOO_SOON': 'Come back tomorrow',
    };
    for (final MapEntry(key: code, value: title) in titles.entries) {
      testWidgets('refusal $code is said kindly, with a way on',
          (tester) async {
        final s = Families(refused: code);
        await show(tester, StartFamilyScreen(api: s.api, onSignOut: () async {}));
        expect(find.text(title), findsOneWidget);
        expect(key('start-family-action'), findsOneWidget);
        expect(key('start-family-back'), findsOneWidget);
        expect(find.textContaining('Raw server'), findsNothing);
      });

      testWidgets('refusal $code from the send is said the same way',
          (tester) async {
        final s = Families()..refusedOnPost = code;
        await show(tester, StartFamilyScreen(api: s.api));
        await press(tester, key('family-name-skip-bottom'));
        await press(tester, key('photo-place-skip-bottom'));
        expect(find.text(title), findsOneWidget);
        expect(find.textContaining('Raw server'), findsNothing);
      });
    }

    testWidgets('a missing birth date leads to filling it in', (tester) async {
      final s = Families(refused: 'ADULT_AGE_NOT_KNOWN');
      await show(tester, StartFamilyScreen(api: s.api));
      await press(tester, key('start-family-action'));
      expect(find.byType(PersonalProfileOnboarding), findsOneWidget);
    });

    testWidgets('a child is offered joining instead', (tester) async {
      final s = Families(refused: 'MINOR_NOT_ALLOWED');
      await show(tester, newcomerHome(s.api));
      await press(tester, key('newcomer-start-family'));
      await press(tester, key('start-family-action'));
      expect(key('family-code-input'), findsOneWidget);
      expect(find.byType(StartFamilyScreen), findsNothing);
    });
  });

  group('the first people of a founder who is alone', () {
    Families founder() => Families()..made = true;

    testWidgets('a place opens the family form at that row', (tester) async {
      final s = founder();
      await s.api.lastSeen.put(startFamilyKey, 'pending');
      await show(tester, StartFamilyScreen(api: s.api));
      await press(tester, key('first-people-slot-child'));
      expect(find.byType(AddCloseFamilyScreen), findsOneWidget);
      expect(key('family-row-c1'), findsOneWidget);
    });

    testWidgets('what is sent is added, and nothing says waiting',
        (tester) async {
      final s = founder();
      s.also = (request) => request.url.path ==
              '/change-requests/family-sending'
          ? jsonResponse({
              'people': [
                {
                  'key': (jsonDecode(request.body)['people'] as List)[0]['key'],
                  'status': 'SENT',
                  'requestId': 'r-1',
                  'added': true,
                }
              ]
            })
          : null;
      await show(tester, AddCloseFamilyScreen(api: s.api, focus: 'f'));
      await tester.enterText(key('family-name-f'), 'Dawa Test');
      await tester.pumpAndSettle();
      await press(tester, key('family-living-f-LIVING'));
      await press(tester, key('family-check'));
      expect(find.text('They are added to your tree as soon as you send.'),
          findsOneWidget);
      await press(tester, key('family-send'));
      expect(find.text('Added'), findsOneWidget);
      expect(find.text('Added to the tree'), findsOneWidget);
      expect(find.textContaining('Waiting'), findsNothing);
      expect(find.text('See my requests'), findsNothing);
    });

    testWidgets('a grandparent held for their parent goes straight on',
        (tester) async {
      final s = founder();
      var parents = <Map<String, dynamic>>[];
      final sent = <List<dynamic>>[];
      s.also = (request) {
        if (request.url.path == '/genealogy/people/me') {
          return jsonResponse(meRecord(parents: parents));
        }
        if (request.url.path != '/change-requests/family-sending') return null;
        final rows = jsonDecode(request.body)['people'] as List;
        sent.add(rows);
        parents = [
          {
            'id': 'l-1',
            'personId': 'father',
            'parentType': 'BIOLOGICAL',
            'person': {
              'id': 'father',
              'primaryNameEnglish': 'Dawa Test',
              'gender': 'MALE',
              'livingStatus': 'LIVING',
            },
          }
        ];
        return jsonResponse({
          'people': [
            for (final (i, row) in rows.indexed)
              sent.length == 1 && i == 1
                  ? {'key': row['key'], 'status': 'NEEDS_PARENT'}
                  : {
                      'key': row['key'],
                      'status': 'SENT',
                      'requestId': 'r-$i',
                      'added': true,
                    }
          ]
        });
      };
      await show(tester, AddCloseFamilyScreen(api: s.api));
      await tester.enterText(key('family-name-f'), 'Dawa Test');
      await tester.pumpAndSettle();
      await press(tester, key('family-living-f-LIVING'));
      await press(tester, key('family-above-f'));
      await tester.enterText(key('family-name-ff'), 'Pemba Test');
      await tester.pumpAndSettle();
      await press(tester, key('family-living-ff-DECEASED'));
      await press(tester, key('family-check'));
      await press(tester, key('family-send'));
      expect(sent, hasLength(2));
      expect(sent[1].single['of'], {'personId': 'father'});
      expect(key('family-send-rest'), findsNothing);
      expect(find.text('Added to the tree'), findsNWidgets(2));
    });

    testWidgets('what does not fit is said kindly', (tester) async {
      final s = founder();
      s.also = (request) => request.url.path ==
              '/change-requests/family-sending'
          ? jsonResponse({
              'errorCode': 'ADDITION_DOES_NOT_FIT',
              'message': 'Raw server text',
              'rowKey': (jsonDecode(request.body)['people'] as List)[0]['key'],
            }, 409)
          : null;
      await show(tester, AddCloseFamilyScreen(api: s.api));
      await tester.enterText(key('family-name-f'), 'Dawa Test');
      await tester.pumpAndSettle();
      await press(tester, key('family-living-f-LIVING'));
      await press(tester, key('family-check'));
      await press(tester, key('family-send'));
      expect(find.textContaining('does not match what is already in the tree'),
          findsOneWidget);
      expect(find.textContaining('Raw server'), findsNothing);
    });
  });

  group('My family', () {
    final three = [
      {'personId': 'me', 'nameEnglish': 'Lakpa Test', 'role': 'OWNER'},
      {'personId': 'b', 'nameEnglish': 'Dawa Test', 'role': 'ADMIN'},
    ];
    Families open(Map<String, dynamic> current) {
      final s = Families()
        ..made = true
        ..current = current;
      s.also = (request) => request.url.path == '/genealogy/search'
          ? jsonResponse({
              'hasMore': false,
              'items': [
                for (final (id, name, joined) in [
                  ('me', 'Lakpa Test', true),
                  ('b', 'Dawa Test', true),
                  ('c', 'Mingma Test', true),
                  ('d', 'Not Joined Test', false),
                ])
                  {
                    'id': id,
                    'primaryNameEnglish': name,
                    'isClaimed': joined,
                    'livingStatus': 'LIVING',
                  }
              ]
            })
          : null;
      return s;
    }

    testWidgets('the owner sees everything and each change asks first',
        (tester) async {
      final s = open(family(
          members: 3, people: 7, place: 'Lamjung', admins: three));
      await show(tester, FamilyGroupScreen(api: s.api));
      expect(find.text('Tamang Family'), findsOneWidget);
      expect(find.text('7 people in the tree · 3 on the app'), findsOneWidget);
      expect(find.text('Owner · You'), findsOneWidget);

      // Only members who are not admins yet can be made one.
      await press(tester, key('family-add-admin'));
      expect(key('family-member-b'), findsNothing);
      expect(key('family-member-d'), findsNothing);
      await press(tester, key('family-member-c'));
      expect(s.writes, isEmpty);
      await press(tester, find.text('Cancel'));
      expect(s.writes, isEmpty);
      await press(tester, key('family-add-admin'));
      await press(tester, key('family-member-c'));
      await press(tester, key('family-group-yes'));
      expect(s.writes.last.$2, '/families/family-1/admins');
      expect(s.writes.last.$3, {'personId': 'c'});

      await press(tester, key('family-remove-b'));
      await press(tester, key('family-group-yes'));
      expect((s.writes.last.$1, s.writes.last.$2),
          ('DELETE', '/families/family-1/admins/b'));

      await press(tester, key('family-hand-over'));
      expect(key('family-member-me'), findsNothing);
      await press(tester, key('family-member-b'));
      expect(find.textContaining('Only they can give ownership back.'),
          findsOneWidget);
      await press(tester, key('family-group-yes'));
      expect(s.writes.last.$2, '/families/family-1/owner');
      expect(s.writes.last.$3, {'personId': 'b'});
    });

    testWidgets('the owner changes the name and the place', (tester) async {
      final s = open(family(place: 'Lamjung'));
      await show(tester, FamilyGroupScreen(api: s.api));
      await press(tester, key('family-group-edit'));
      await tester.enterText(key('family-edit-place'), 'Pokhara');
      await press(tester, key('family-edit-save'));
      // Unchanged names are not written again.
      expect(s.writes.last.$3, {'originPlace': 'Pokhara'});
      await press(tester, key('family-group-edit'));
      await tester.enterText(key('family-edit-name-ne'), 'तामाङ घर');
      await press(tester, key('family-edit-save'));
      expect(s.writes.last.$3, {'nameNepali': 'तामाङ घर'});
    });

    testWidgets('an admin can edit and step down, and no more', (tester) async {
      final s = open(family(
          role: 'ADMIN', members: 2, personId: 'b', admins: three));
      await show(tester, FamilyGroupScreen(api: s.api));
      expect(key('family-group-edit'), findsOneWidget);
      expect(key('family-add-admin'), findsNothing);
      expect(key('family-hand-over'), findsNothing);
      expect(key('family-remove-b'), findsNothing);
      await press(tester, key('family-step-down'));
      await press(tester, key('family-group-yes'));
      expect((s.writes.last.$1, s.writes.last.$2),
          ('DELETE', '/families/family-1/admins/b'));
    });

    for (final (name, current) in [
      ('a member', family(role: 'MEMBER', members: 2, personId: 'c')),
      ('the first family', family(role: 'ADMIN', firstFamily: true)),
    ]) {
      testWidgets('$name only reads', (tester) async {
        final s = open(current);
        await show(tester, FamilyGroupScreen(api: s.api));
        expect(key('family-group-read-only'), findsOneWidget);
        for (final button in [
          'family-group-edit',
          'family-add-admin',
          'family-hand-over',
          'family-step-down',
        ]) {
          expect(key(button), findsNothing);
        }
      });
    }

    testWidgets('a refusal is said in the app’s words', (tester) async {
      final s = open(family(members: 2, admins: three));
      final others = s.also!;
      s.also = (request) => request.method == 'DELETE'
          ? jsonResponse(
              {'errorCode': 'FAMILY_OWNER_REQUIRED', 'message': 'Raw'}, 403)
          : others(request);
      await show(tester, FamilyGroupScreen(api: s.api));
      await press(tester, key('family-remove-b'));
      await press(tester, key('family-group-yes'));
      expect(find.text('Only the family owner can do this.'), findsOneWidget);
    });

    testWidgets('it is reached from the profile page', (tester) async {
      final s = open(family());
      await show(tester, MemberAccountScreen(api: s.api));
      await press(tester, key('profile-family-group'));
      expect(find.byType(FamilyGroupScreen), findsOneWidget);
    });
  });

  group('a change of who looks after the family', () {
    testWidgets('its notice opens My family', (tester) async {
      final s = Families()..made = true;
      s.also = (request) => switch (request.url.path) {
            '/notifications' => jsonResponse({
                'items': [
                  {
                    'id': 'n-1',
                    'destination': '/family',
                    'category': 'WORKFLOW',
                    'message': 'You are now an admin of your family.',
                    'createdAt': '2026-12-20T06:00:00.000Z',
                  }
                ]
              }),
            '/notifications/n-1/read' => jsonResponse({}),
            _ => null,
          };
      await show(tester, NotificationInboxScreen(apiService: s.api));
      await press(tester, find.textContaining('now an admin'));
      expect(find.byType(FamilyGroupScreen), findsOneWidget);
    });

    testWidgets('its push opens My family too', (tester) async {
      final s = Families()..made = true;
      s.also = (request) => request.url.path.endsWith('/target')
          ? jsonResponse({'kind': 'family'})
          : null;
      final open = await pushDestination(s.api, PushKind.other,
          deliveryId: '11111111-1111-4111-8111-111111111111');
      await show(tester, Builder(builder: open!));
      expect(find.byType(FamilyGroupScreen), findsOneWidget);
    });
  });

  group('review 33B fixes', () {
    testWidgets(
        'MUST #1: hand-over dialog keeps warning and buttons in scrolled content at 320px/2x',
        (tester) async {
      final s = Families()
        ..made = true
        ..current = family(
            ne: 'तामाङ परिवार',
            en: null,
            place: 'लमजुङ',
            members: 2,
            people: 2,
            admins: [
              {
                'personId': 'me',
                'nameNepali': 'लाक्पा तामाङ',
                'role': 'OWNER'
              },
            ]);
      s.also = (request) => request.url.path == '/genealogy/search'
          ? jsonResponse({
              'hasMore': false,
              'items': [
                {
                  'id': 'c',
                  'primaryNameNepali': 'मिङ्मा तामाङ',
                  'primaryNameEnglish': 'Mingma Tamang',
                  'isClaimed': true,
                  'livingStatus': 'LIVING',
                }
              ]
            })
          : null;
      await pumpSmall(tester, FamilyGroupScreen(api: s.api),
          language: 'ne', dark: false, width: 320, height: 640, scale: 2);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(key('family-hand-over'), 200,
          scrollable: find.byType(Scrollable).first);
      await press(tester, key('family-hand-over'));
      await press(tester, key('family-member-c'));

      expect(find.byType(AlertDialog), findsOneWidget);
      final warning = find.text(
          'उहाँले व्यवस्थापक छान्नुहुन्छ। तपाईं व्यवस्थापक रहनुहुन्छ। यो आफैँ फिर्ता हुँदैन।');
      expect(warning, findsOneWidget);
      expect(find.text('प्रमुख बनाउनुहोस्'), findsOneWidget);
      expect(find.text('मिङ्मा तामाङलाई प्रमुख बनाउने?'), findsOneWidget);

      // The confirm button scrolls with the body after the full warning text.
      final dialogScroll = find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(Scrollable));
      expect(
          find.descendant(of: dialogScroll, matching: key('family-group-yes')),
          findsOneWidget);
      expect(tester.getTopLeft(key('family-group-yes')).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(warning).dy));
    });

    testWidgets(
        'MUST #2 & #10: step 2 buttons say create family and no top-right Skip exists',
        (tester) async {
      final s = Families();
      await show(tester, StartFamilyScreen(api: s.api));
      expect(key('family-name-skip-top'), findsNothing);
      await press(tester, key('family-name-skip-bottom'));

      expect(key('photo-place-skip-top'), findsNothing);
      expect(find.text('Create my family'), findsOneWidget);
      expect(find.text('Create without a place'), findsOneWidget);
    });

    testWidgets(
        'MUST #3: stacked 2x layout orders Father, Mother, You, Spouse, Child with no stems',
        (tester) async {
      await pumpSmall(
          tester,
          FirstPeopleScreen(
              familyName: 'Tamang Family',
              selfName: 'Lakpa Test',
              onSlot: (_) {},
              onBack: () {},
              onFinish: (_) {}),
          language: 'en',
          dark: false,
          width: 320,
          height: 640,
          scale: 2);
      await tester.pumpAndSettle();

      final fatherY = tester.getTopLeft(key('first-people-slot-father')).dy;
      final motherY = tester.getTopLeft(key('first-people-slot-mother')).dy;
      final selfY = tester.getTopLeft(key('first-people-slot-self')).dy;
      final spouseY = tester.getTopLeft(key('first-people-slot-spouse')).dy;
      final childY = tester.getTopLeft(key('first-people-slot-child')).dy;
      expect(fatherY, lessThan(motherY));
      expect(motherY, lessThan(selfY));
      expect(selfY, lessThan(spouseY));
      expect(spouseY, lessThan(childY));

      // No 2px-wide vertical stem connectors in the stacked column.
      final stems = find.byWidgetPredicate((w) =>
          w is Container &&
          w.constraints?.minWidth == 2 &&
          w.constraints?.maxWidth == 2 &&
          w.constraints?.minHeight == 14);
      expect(stems, findsNothing);
    });

    testWidgets(
        'MUST #4 & #9: back button clears Nepali title at 320px/2x and Step 3 is shown',
        (tester) async {
      await pumpSmall(
          tester,
          FirstPeopleScreen(
              familyName: 'मेरो परिवार',
              selfName: 'लाक्पा तामाङ',
              onSlot: (_) {},
              onBack: () {},
              onFinish: (_) {}),
          language: 'ne',
          dark: false,
          width: 320,
          height: 640,
          scale: 2);
      await tester.pumpAndSettle();

      expect(find.text('चरण ३ / ३'), findsOneWidget);
      expect(find.textContaining('तपाईंको परिवार बनिसकेको छ।'), findsOneWidget);
      final backBottom = tester.getBottomLeft(key('first-people-back')).dy;
      final stepTop = tester.getTopLeft(find.text('चरण ३ / ३')).dy;
      final titleTop = tester.getTopLeft(find.text('मेरो परिवार')).dy;
      expect(stepTop, greaterThanOrEqualTo(backBottom));
      expect(titleTop, greaterThan(stepTop));
    });

    testWidgets(
        'MUST #5: See my family tree button fits inside 390x844 viewport',
        (tester) async {
      for (final lang in ['en', 'ne']) {
        await pumpSmall(
            tester,
            FirstPeopleScreen(
                familyName: lang == 'ne' ? 'मेरो परिवार' : 'My Family',
                selfName: lang == 'ne' ? 'लाक्पा तामाङ' : 'Lakpa Test',
                onSlot: (_) {},
                onBack: () {},
                onFinish: (_) {}),
            language: lang,
            dark: false,
            width: 390,
            height: 844,
            scale: 1);
        await tester.pumpAndSettle();

        final buttonRect = tester.getRect(key('first-people-finish'));
        expect(buttonRect.bottom, lessThanOrEqualTo(844),
            reason: 'finish button sliced off in $lang');
        expect(buttonRect.height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets(
        'MUST #6: edit page keeps both languages and sends only changed fields',
        (tester) async {
      final s = Families()
        ..made = true
        ..current = family(
            ne: 'तामाङ परिवार', en: 'Tamang Family', place: 'Lamjung');
      s.also = (request) {
        if (request.method == 'PATCH' && request.url.path == '/families/family-1') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          s.writes.add((request.method, request.url.path, body));
          s.current = {
            ...s.current,
            if (body.containsKey('nameNepali'))
              'nameNepali': (body['nameNepali'] as String).isEmpty
                  ? null
                  : body['nameNepali'],
            if (body.containsKey('nameEnglish'))
              'nameEnglish': (body['nameEnglish'] as String).isEmpty
                  ? null
                  : body['nameEnglish'],
            if (body.containsKey('originPlace'))
              'originPlace': (body['originPlace'] as String).isEmpty
                  ? null
                  : body['originPlace'],
          };
          return jsonResponse(s.current);
        }
        return null;
      };
      await show(tester, FamilyGroupScreen(api: s.api));
      await press(tester, key('family-group-edit'));

      expect(find.text('Change name or place'), findsOneWidget);
      expect(find.text('Family name in Nepali'), findsOneWidget);
      expect(find.text('Family name in English'), findsOneWidget);
      expect(
          tester
              .widget<TextField>(key('family-edit-name-ne'))
              .controller!
              .text,
          'तामाङ परिवार');
      expect(
          tester
              .widget<TextField>(key('family-edit-name-en'))
              .controller!
              .text,
          'Tamang Family');

      // Fixing a typo in Nepali must not wipe or send English or place.
      await tester.enterText(key('family-edit-name-ne'), 'तामाङ घर');
      await press(tester, key('family-edit-save'));
      expect(s.writes.last.$3, {'nameNepali': 'तामाङ घर'});

      // Emptying English sends only nameEnglish: '' while Nepali stays.
      await press(tester, key('family-group-edit'));
      await tester.enterText(key('family-edit-name-en'), '');
      await press(tester, key('family-edit-save'));
      expect(s.writes.last.$3, {'nameEnglish': ''});

      // Emptying both is refused locally without sending.
      final beforeCount = s.writes.length;
      await press(tester, key('family-group-edit'));
      await tester.enterText(key('family-edit-name-ne'), '   ');
      await press(tester, key('family-edit-save'));
      expect(key('family-edit-problem'), findsOneWidget);
      expect(s.writes.length, beforeCount);
    });

    testWidgets(
        'MUST #7 & #12: Nepali Home row finishes sentence and Later sits below Start my family',
        (tester) async {
      final s = Families();
      await pumpSmall(tester, newcomerHome(s.api),
          language: 'ne', dark: false, width: 390, height: 844, scale: 1);
      await tester.pumpAndSettle();

      expect(
          find.text('अझै कसैले सुरु नगरेको भए आफैँबाट सुरु गर्नुहोस्'),
          findsOneWidget);
      expect(find.text('पछि'), findsOneWidget);
      final startBottom =
          tester.getBottomLeft(key('newcomer-start-family')).dy;
      final laterTop = tester.getTopLeft(key('family-step-skip')).dy;
      expect(laterTop, greaterThanOrEqualTo(startBottom));
    });

    testWidgets(
        'MUST #8: refusal wording mentions email or phone and day, month, and year',
        (tester) async {
      final unverified = Families(refused: 'ACCOUNT_NOT_VERIFIED');
      await show(tester,
          StartFamilyScreen(key: UniqueKey(), api: unverified.api));
      expect(
          find.text(
              'Sign out, then sign in again with the code sent to your email or phone.'),
          findsOneWidget);

      final noAge = Families(refused: 'ADULT_AGE_NOT_KNOWN');
      await show(
          tester, StartFamilyScreen(key: UniqueKey(), api: noAge.api));
      expect(
          find.text(
              'Whoever starts a family must be 18 or over. Add your birth day, month, and year.'),
          findsOneWidget);

      await pumpSmall(tester,
          StartFamilyScreen(key: UniqueKey(), api: unverified.api),
          language: 'ne', dark: false, width: 390, height: 844, scale: 1);
      await tester.pumpAndSettle();
      expect(
          find.text(
              'साइन आउट गर्नुहोस्, अनि इमेल वा फोनमा आउने कोडले फेरि साइन इन गर्नुहोस्।'),
          findsOneWidget);

      await pumpSmall(
          tester, StartFamilyScreen(key: UniqueKey(), api: noAge.api),
          language: 'ne', dark: false, width: 390, height: 844, scale: 1);
      await tester.pumpAndSettle();
      expect(
          find.text(
              'परिवार सुरु गर्नेको उमेर १८ वर्ष पुगेको हुनुपर्छ। जन्म साल, महिना र गते राख्नुहोस्।'),
          findsOneWidget);
    });
  });
}
