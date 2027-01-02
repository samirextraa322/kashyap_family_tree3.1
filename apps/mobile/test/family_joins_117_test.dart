import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/joins/big_family_screen.dart';
import 'package:kashyap_mobile/screens/joins/join_answer_screen.dart';
import 'package:kashyap_mobile/screens/joins/join_compare_screen.dart';
import 'package:kashyap_mobile/screens/joins/join_detail_screen.dart';
import 'package:kashyap_mobile/screens/joins/join_preview_screen.dart';
import 'package:kashyap_mobile/screens/joins/join_separate_screen.dart';
import 'package:kashyap_mobile/screens/joins/join_start_screen.dart';
import 'package:kashyap_mobile/screens/joins/join_visibility_screen.dart';
import 'package:kashyap_mobile/screens/joins/joins_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/push_destination.dart';
import 'package:kashyap_mobile/services/family_joins.dart';
import 'package:kashyap_mobile/services/family_places.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';

import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'start_right_test.dart' show Server, press, show;
import 'support/pictures.dart';

// Every name here is made up.
const _code = 'K7RK4M8P2Q';
const _token = 'made_up_token_0123456789abcdefghij';

const _ancestor = {
  'id': 'p-1',
  'primaryNameNepali': 'देवी तामाङ',
  'primaryNameEnglish': 'Devi Tamang',
  'gender': 'FEMALE',
  'livingStatus': 'DECEASED',
  'names': [],
  'parents': [],
  'spouses': [],
  'children': [],
};

Map<String, dynamic> _join(String status,
        {String id = 'j-1',
        String side = 'A',
        bool compared = true,
        Map<String, dynamic> more = const {}}) =>
    {
      'joinId': id,
      'status': status,
      'side': side,
      'otherAnswered': false,
      'otherFamilies': compared
          ? [
              {'familyId': 'family-2', 'nameNepali': 'लामा परिवार', 'nameEnglish': 'Lama Family'}
            ]
          : [],
      'upward': false,
      'missingGenerations': 0,
      'hasWarnings': false,
      'approvedByMySide': false,
      'approvedByOtherSide': false,
      'askedAt': '2027-01-02T06:00:00.000Z',
      'expiresAt': '2027-01-09T06:00:00.000Z',
      'objectionDeadline': null,
      'activatedAt': null,
      'separatesAt': null,
      'separatedAt': null,
      'canConsentToCompare': false,
      'canApprove': false,
      'canObject': false,
      'canCancel': false,
      'canSeparate': false,
      'canCancelSeparation': false,
      ...more,
    };

Map<String, dynamic> _record(int year) => {
      'nameNepali': 'देवी तामाङ',
      'nameEnglish': 'Devi Tamang',
      'gender': 'FEMALE',
      'deceased': true,
      'birthYearBs': year,
      'birthYearAd': year - 57,
      'deathYearBs': null,
      'deathYearAd': null,
    };

class _World {
  _World({this.on = true, this.role = 'OWNER'});
  bool on;
  String role;
  List<Map<String, dynamic>> joins = [];
  Map<String, dynamic>? group;

  /// Refusal for a path that ends with the key.
  final refuse = <String, String>{};
  bool offline = false;
  bool missingPictures = false;

  /// The account belongs to a second family too.
  bool several = false;

  /// The family each search of the tree was made in.
  final searched = <String?>[];
  final asked = <String>[];
  final posts = <(String, Map<String, dynamic>)>[];
  final server = Server();

  http.Response answer(http.Request request) {
    final path = request.url.path;
    asked.add('${request.method} $path');
    if (request.method != 'GET' && path.startsWith('/family-')) {
      posts.add((path, request.body.isEmpty ? {} : jsonDecode(request.body) as Map<String, dynamic>));
    }
    if (offline && path.startsWith('/family-')) {
      throw http.ClientException('no internet');
    }
    for (final entry in refuse.entries) {
      if (path.endsWith(entry.key)) {
        return jsonResponse({'errorCode': entry.value, 'message': 'Raw server text'}, 409);
      }
    }
    final mine = family(ne: 'तामाङ परिवार', role: role, members: 3, people: 12);
    if (path == '/capabilities') {
      return jsonResponse({
        'familiesStart': true,
        if (several) 'severalFamilies': true,
        if (on) 'familyCommonAncestor': true
      });
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'families': [
          mine,
          if (several) {...mine, 'familyId': 'family-2', 'isActive': false}
        ],
        'canStartFamily': false
      });
    }
    if (path == '/genealogy/search') searched.add(request.headers['x-family-id']);
    if (path == '/families/family-1') return jsonResponse(mine);
    if (path == '/genealogy/search') return jsonResponse({'items': [_ancestor]});
    if (path == '/genealogy/people/p-1') return jsonResponse(_ancestor);
    if (missingPictures && path.endsWith('/picture')) {
      return jsonResponse({'statusCode': 404, 'message': 'Cannot POST'}, 404);
    }
    if (path == '/notifications') {
      return jsonResponse({
        'items': [
          {
            'id': 'n-1',
            'action': 'FAMILY_GROUP_PROPOSAL_MADE',
            'category': 'WORKFLOW',
            'destination': '/family',
            'message': 'A new name or picture was proposed for the big family.',
            'createdAt': '2027-01-02T06:00:00.000Z',
            'readAt': null,
          }
        ],
        'unreadCount': 1,
        'nextCursor': null,
      });
    }
    if (path == '/family-joins' && request.method == 'GET') {
      return jsonResponse({'joins': joins});
    }
    if (path == '/family-joins') {
      return jsonResponse({
        'joinId': 'j-1',
        'token': _token,
        'code': _code,
        'expiresAt': '2027-01-09T06:00:00.000Z'
      }, 201);
    }
    if (path == '/family-joins/look') {
      return jsonResponse({'expiresAt': '2027-01-09T06:00:00.000Z'});
    }
    if (path == '/family-joins/accept') return jsonResponse({'joinId': 'j-1'});
    if (path.endsWith('/compare')) {
      return jsonResponse({
        'joinId': 'j-1',
        'mine': _record(1999),
        'theirs': _record(2002),
        'differences': {
          'name': false,
          'gender': false,
          'birthYear': true,
          'deathYear': false,
          'deceased': false,
          'spouses': true
        },
        'hasWarnings': true,
      });
    }
    if (path.endsWith('/preview')) {
      return jsonResponse({
        'joinId': 'j-1',
        'myPeopleCount': 12,
        'myFamilies': [
          {'familyId': 'family-1', 'nameNepali': 'तामाङ परिवार', 'nameEnglish': 'Tamang Family'}
        ],
        'otherFamilies': [
          {'familyId': 'family-2', 'nameNepali': 'लामा परिवार', 'nameEnglish': 'Lama Family'}
        ],
        'upward': true,
        'missingGenerations': 2,
        'staysPrivate': ['POSTS', 'CHATS', 'PHONES', 'PRIVATE_BRANCHES'],
      });
    }
    if (path == '/family-groups') {
      return jsonResponse({'groups': [if (group != null) group]});
    }
    if (path.endsWith('/picture') && request.method == 'POST') {
      return jsonResponse({'pictureAssetId': 'asset-1'});
    }
    if (path.startsWith('/family-groups/')) return jsonResponse({});
    final one = RegExp(r'^/family-joins/([^/]+)$').firstMatch(path);
    if (one != null) {
      final found = joins.where((j) => j['joinId'] == one[1]);
      return found.isEmpty
          ? jsonResponse({'errorCode': 'JOIN_NOT_FOUND'}, 404)
          : jsonResponse(found.first);
    }
    if (path.startsWith('/family-joins/')) return jsonResponse({});
    return jsonResponse({'message': 'Raw server text'}, 404);
  }

  late final api = (server..on = answer).api();

  Iterable<String> get joinRequests =>
      asked.where((a) => a.contains('/family-joins') || a.contains('/family-groups'));
}

Map<String, dynamic> _group() => {
      'groupId': 'g-1',
      'nameNepali': 'देवीका सन्तान',
      'nameEnglish': 'Devi’s descendants',
      'pictureAssetId': null,
      'version': 1,
      'families': [
        {'familyId': 'family-1', 'nameNepali': 'तामाङ परिवार', 'nameEnglish': 'Tamang Family', 'closeness': 'OWN'},
        {'familyId': 'family-2', 'nameNepali': 'लामा परिवार', 'nameEnglish': 'Lama Family', 'closeness': 'CLOSE'},
        {'familyId': 'family-3', 'nameNepali': 'गुरुङ परिवार', 'nameEnglish': 'Gurung Family', 'closeness': 'FAR'},
      ],
      'proposals': [
        {
          'proposalId': 'pr-1',
          'kind': 'NAME',
          'nameNepali': 'पुर्ख्यौली घर',
          'nameEnglish': 'Old house family',
          'pictureAssetId': null,
          'proposedByFamilyId': 'family-2',
          'createdAt': '2027-01-02T06:00:00.000Z',
          'canApprove': true,
          'canReject': true,
        }
      ],
      'canPropose': true,
    };

const _contractCodes = [
  'FAMILY_NOT_FOUND', 'JOIN_ADMIN_REQUIRED', 'JOIN_OWNER_REQUIRED', 'MINOR_NOT_ALLOWED',
  'ADULT_AGE_NOT_KNOWN', 'ACCOUNT_CLOSING', 'JOIN_ANCESTOR_NOT_AVAILABLE', 'JOIN_CODE_UNAVAILABLE',
  'JOIN_NOT_FOUND', 'JOIN_SAME_FAMILY', 'JOIN_ALREADY', 'JOIN_NOT_COMPARED', 'JOIN_NOT_YOUR_TURN',
  'JOIN_NEEDS_SECOND_PERSON', 'JOIN_NOT_WAITING', 'JOIN_CHANGED', 'JOIN_ANCESTRY_CYCLE',
  'GROUP_CYCLE_DETECTED', 'JOIN_OBJECTION_OVER', 'JOIN_NOT_ACTIVE', 'JOIN_SEPARATION_OVER',
  'JOIN_TOO_MANY', 'GROUP_NOT_FOUND', 'GROUP_NAME_INVALID', 'GROUP_PICTURE_NOT_AVAILABLE',
  'GROUP_PROPOSAL_NOT_FOUND', 'GROUP_PROPOSAL_NEEDS_OTHER_BRANCH', 'GROUP_PROPOSAL_OUTDATED',
  'EVENT_NOT_FOUND', 'EVENT_BRANCH_NOT_IN_GROUP', 'EVENT_BRANCH_NOT_INVITED',
  'EVENT_ALREADY_ANSWERED_ELSEWHERE',
];

Finder _key(String key) => find.byKey(Key(key));

/// Pulled down to be read again.
Future<void> _pull(WidgetTester tester) async {
  await tester.fling(find.byType(ListView).last, const Offset(0, 500), 1200);
  await tester.pumpAndSettle();
}

/// The result of [work], with the test's own time moved on until it is there.
Future<T> _driven<T>(WidgetTester tester, Future<T> work) async {
  await tester.pumpAndSettle();
  return work;
}

Future<void> _resume(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('person-finder')), 'Devi');
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
  await press(tester, find.text('Devi Tamang').last);
}

void main() {
  setUpAll(loadFonts);

  test('every refusal of the contract has its own sentence in both languages', () {
    expect(joinRefusals.keys.toSet(), _contractCodes.toSet());
    expect(joinRefusals.values.map((v) => v.$1).toSet(), hasLength(_contractCodes.length));
    expect(joinRefusals.values.map((v) => v.$2).toSet(), hasLength(_contractCodes.length));
    for (final (ne, en) in joinRefusals.values) {
      expect(RegExp('[A-Za-z]').hasMatch(ne), isFalse, reason: ne);
      for (final words in [ne, en]) {
        expect(words, isNot(matches('grandfather|हजुरबुबा|बाजे|सौतेनी')));
      }
    }
  });

  test('a code is read however it is typed or forwarded', () {
    expect(joinSecretIn('k7rk4 m8p2q'), {'code': _code});
    expect(joinSecretIn('Our code:\n${joinCodeShown(_code)}'), {'code': _code});
    // The server's letters may hold no digit at all.
    expect(joinSecretIn('Type this code:\nKMRKH MQPTQ'), {'code': 'KMRKHMQPTQ'});
    expect(joinSecretIn(joinQrData(_token)), {'token': _token});
    expect(joinSecretIn('hello dear relative'), isNull);
    expect(joinSecretIn('K7RK4'), isNull);
  });

  testWidgets('switch off: the person and family pages are as before', (tester) async {
    final world = _World(on: false);
    await show(tester, PersonDetailScreen(apiService: world.api, personId: 'p-1'));
    expect(_key('person-action-ancestor'), findsNothing);
    expect(world.asked, isNot(contains('GET /families/mine')));
    expect(world.joinRequests, isEmpty);
    await show(tester, FamilyGroupScreen(key: UniqueKey(), api: world.api));
    expect(_key('family-ancestor-row'), findsNothing);
    expect(world.joinRequests, isEmpty);
  });

  testWidgets('an ordinary member gets no start, only the big family', (tester) async {
    final world = _World(role: 'MEMBER');
    await show(tester, PersonDetailScreen(apiService: world.api, personId: 'p-1'));
    expect(_key('person-action-ancestor'), findsNothing);
    await show(tester, FamilyGroupScreen(key: UniqueKey(), api: world.api));
    await press(tester, _key('family-ancestor-row'));
    expect(find.byType(BigFamilyScreen), findsOneWidget);
    expect(find.textContaining('not part of a big family'), findsOneWidget);
    expect(_key('join-big-start'), findsNothing);
  });

  testWidgets('from a person’s page the owner makes an invitation', (tester) async {
    final world = _World();
    await show(tester, PersonDetailScreen(apiService: world.api, personId: 'p-1'));
    await press(tester, _key('person-action-ancestor'));
    await press(tester, _key('join-missing-more'));
    await press(tester, _key('join-make-invite'));
    expect(world.posts.single.$1, '/family-joins');
    expect(world.posts.single.$2,
        {'familyId': 'family-1', 'ancestorPersonId': 'p-1', 'missingGenerations': 1});
    expect(find.text(joinCodeShown(_code)), findsOneWidget);
    expect(_key('join-qr'), findsOneWidget);
    // Leaving without sending the code asks first.
    await press(tester, _key('join-code-done'));
    expect(find.textContaining('not shown again'), findsWidgets);
    await press(tester, _key('join-ask-no'));
    expect(_key('join-code'), findsOneWidget);
  });

  testWidgets('a refused invitation says why and shows no code', (tester) async {
    final world = _World()..refuse['/family-joins'] = 'JOIN_ANCESTOR_NOT_AVAILABLE';
    world.refuse.clear();
    await show(tester, JoinStartScreen(api: world.api));
    await _choose(tester);
    world.refuse['/family-joins'] = 'JOIN_ANCESTOR_NOT_AVAILABLE';
    await press(tester, _key('join-make-invite'));
    expect(find.textContaining('cannot be chosen. Choose another'), findsOneWidget);
    expect(find.textContaining('Raw server'), findsNothing);
    expect(_key('join-code'), findsNothing);
  });

  testWidgets('the other side picks the ancestor and agrees to compare', (tester) async {
    final world = _World()..joins = [_join('ASKED', side: 'B', compared: false)];
    await show(tester, JoinsScreen(api: world.api));
    await press(tester, _key('join-have'));
    await tester.enterText(_key('join-code-input'), 'abc');
    await press(tester, _key('join-look'));
    expect(_key('join-hint'), findsOneWidget);
    expect(world.posts, isEmpty);
    await tester.enterText(_key('join-code-input'), _code);
    await press(tester, _key('join-look'));
    expect(world.posts.single.$2, {'familyId': 'family-1', 'code': _code});
    expect(find.textContaining('Nothing of the other family'), findsNothing);
    await _choose(tester);
    expect(find.textContaining('Nothing of the other family'), findsOneWidget);
    expect(find.textContaining('Lama'), findsNothing);
    await press(tester, _key('join-accept'));
    expect(world.posts.last.$1, '/family-joins/accept');
    expect(world.posts.last.$2, {
      'familyId': 'family-1',
      'code': _code,
      'ancestorPersonId': 'p-1',
      'agreeToCompare': true
    });
    expect(find.byType(JoinDetailScreen), findsOneWidget);
    expect(find.textContaining('Lama'), findsNothing);
  });

  testWidgets('a used, expired or withdrawn invitation goes no further', (tester) async {
    final world = _World()..refuse['/look'] = 'JOIN_CODE_UNAVAILABLE';
    await show(tester, JoinAnswerScreen(api: world.api));
    await tester.enterText(_key('join-code-input'), _code);
    await press(tester, _key('join-look'));
    expect(find.textContaining('This invitation does not work'), findsOneWidget);
    expect(_key('join-ancestor-finder'), findsNothing);
  });

  testWidgets('the asking side agrees to compare, or takes it back', (tester) async {
    final world = _World()
      ..joins = [
        _join('ASKED', compared: false, more: {'canConsentToCompare': true, 'otherAnswered': true})
      ];
    await show(tester, JoinDetailScreen(api: world.api, joinId: 'j-1'));
    await press(tester, _key('join-consent-yes'));
    expect(world.posts.single.$1, '/family-joins/j-1/compare-consent');
    expect(world.posts.single.$2, {'familyId': 'family-1', 'agree': true});
    await press(tester, _key('join-consent-no'));
    await press(tester, _key('join-ask-yes'));
    expect(world.posts.last.$2, {'familyId': 'family-1', 'agree': false});
  });

  testWidgets('differences are kept separate', (tester) async {
    final world = _World();
    await show(tester, JoinCompareScreen(api: world.api, joinId: 'j-1'));
    expect(find.text('Kept separate'), findsNWidgets(2));
    expect(find.text('Same'), findsWidgets);
    expect(find.text('1999 BS'), findsNothing);
    expect(find.text('1942 AD'), findsOneWidget);
  });

  testWidgets('preview, then yes; a failed yes is not success', (tester) async {
    final world = _World()
      ..joins = [
        _join('COMPARED', more: {'canApprove': true, 'canCancel': true})
      ];
    await show(tester, JoinDetailScreen(api: world.api, joinId: 'j-1'));
    await press(tester, _key('join-see-preview'));
    for (final kept in ['POSTS', 'CHATS', 'PHONES', 'PRIVATE_BRANCHES']) {
      expect(_key('join-private-$kept'), findsOneWidget);
    }
    expect(find.textContaining('7 days to object'), findsOneWidget);
    world.refuse['/approve'] = 'JOIN_NEEDS_SECOND_PERSON';
    await press(tester, _key('join-approve'));
    expect(find.byType(JoinPreviewScreen), findsOneWidget);
    expect(find.textContaining('One person cannot say yes for both'), findsOneWidget);
    world.refuse.clear();
    await press(tester, _key('join-approve'));
    expect(find.byType(JoinPreviewScreen), findsNothing);
    expect(world.posts.last.$1, '/family-joins/j-1/approve');
  });

  testWidgets('seven days to object, with the date', (tester) async {
    final world = _World()
      ..joins = [
        _join('OBJECTING', more: {'canObject': true, 'objectionDeadline': '2027-01-12T06:00:00.000Z'})
      ];
    await show(tester, JoinDetailScreen(api: world.api, joinId: 'j-1'));
    expect(find.textContaining('12'), findsWidgets);
    await press(tester, _key('join-object'));
    expect(world.posts, isEmpty);
    await press(tester, _key('join-ask-yes'));
    expect(world.posts.single.$1, '/family-joins/j-1/object');
  });

  testWidgets('separate with notice, and cancel it', (tester) async {
    final world = _World()..joins = [_join('ACTIVE', more: {'canSeparate': true})];
    await show(tester, JoinDetailScreen(api: world.api, joinId: 'j-1'));
    await press(tester, _key('join-separate'));
    await press(tester, _key('join-separate-yes'));
    expect(world.posts.single.$1, '/family-joins/j-1/separate');
    world.joins = [
      _join('SEPARATING', more: {'canCancelSeparation': true, 'separatesAt': '2027-01-09T06:00:00.000Z'})
    ];
    await show(tester, JoinDetailScreen(key: UniqueKey(), api: world.api, joinId: 'j-1'));
    await press(tester, _key('join-cancel-separation'));
    expect(world.posts.last.$1, '/family-joins/j-1/cancel-separation');
  });

  testWidgets('no internet says so and offers another try', (tester) async {
    final world = _World()..offline = true;
    await show(tester, JoinsScreen(api: world.api));
    expect(find.textContaining('No connection'), findsOneWidget);
    expect(_key('join-start'), findsNothing);
    world.offline = false;
    await press(tester, _key('join-retry'));
    expect(_key('join-start'), findsOneWidget);
  });

  testWidgets('the big family: suggestions and a new picture', (tester) async {
    final world = _World()..group = _group();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('kashyap/chat_attachments'),
        (call) async => {'mimeType': 'image/png', 'dataBase64': base64Encode([1, 2, 3])});
    await show(tester, BigFamilyScreen(api: world.api));
    expect(find.text('Close branch'), findsOneWidget);
    expect(find.text('Far branch'), findsOneWidget);
    await press(tester, _key('join-agree-pr-1'));
    expect(world.posts.last.$1, '/family-groups/g-1/proposals/pr-1/approve');
    await press(tester, _key('join-propose-name'));
    await press(tester, _key('join-name-send'));
    expect(find.text('Write a name.'), findsOneWidget);
    await tester.enterText(_key('join-name-en'), 'Hill family');
    await press(tester, _key('join-name-send'));
    expect(world.posts.last.$2, {'familyId': 'family-1', 'kind': 'NAME', 'nameEnglish': 'Hill family'});
    await press(tester, _key('join-propose-picture'));
    expect(world.posts.last.$2,
        {'familyId': 'family-1', 'kind': 'PICTURE', 'pictureAssetId': 'asset-1'});
  });

  testWidgets('a notice opens its page again after the app was closed', (tester) async {
    final world = _World()..joins = [_join('ACTIVE')];
    expect(pushKindOf(null, code: 'family_join'), PushKind.familyJoin);
    final all = (await _driven(tester, pushDestination(world.api, PushKind.familyJoin)))!;
    await show(tester, Builder(builder: all));
    expect(find.byType(JoinsScreen), findsOneWidget);
    final one = (await _driven(tester, joinNoticePage(world.api, joinId: '11111111-1111-4111-8111-111111111111')));
    world.joins = [_join('ACTIVE', id: '11111111-1111-4111-8111-111111111111')];
    await show(tester, Builder(key: UniqueKey(), builder: one));
    expect(find.textContaining('branches of one big family'), findsOneWidget);
    final big = (await _driven(tester, joinNoticePage(world.api, group: true)));
    await show(tester, Builder(key: UniqueKey(), builder: big));
    expect(find.byType(BigFamilyScreen), findsOneWidget);
  });

  testWidgets('a server without pictures yet says so, not "done"', (tester) async {
    final world = _World()..group = _group();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('kashyap/chat_attachments'),
        (call) async => {'mimeType': 'image/png', 'dataBase64': base64Encode([1, 2, 3])});
    world.missingPictures = true;
    await show(tester, BigFamilyScreen(api: world.api));
    await press(tester, _key('join-propose-picture'));
    expect(find.textContaining('cannot be sent yet'), findsOneWidget);
    expect(world.posts.where((p) => p.$1.endsWith('/proposals')), isEmpty);
  });

  testWidgets('a join notice in the list opens its own page', (tester) async {
    final world = _World()..group = _group();
    await show(tester, NotificationInboxScreen(apiService: world.api));
    await press(tester, find.textContaining('new name or picture'));
    expect(find.byType(BigFamilyScreen), findsOneWidget);
  });

  testWidgets('a refusal takes the other family off the page', (tester) async {
    for (final code in ['JOIN_NOT_FOUND', 'JOIN_NOT_WAITING']) {
      final world = _World();
      await show(tester, JoinCompareScreen(key: UniqueKey(), api: world.api, joinId: 'j-1'));
      expect(find.text('1942 AD'), findsOneWidget);
      world.refuse['/compare'] = code;
      await _pull(tester);
      expect(find.text('1942 AD'), findsNothing);
      expect(_key('join-stale'), findsNothing);
      expect(_key('join-problem'), findsOneWidget);
    }
  });

  testWidgets('a refused step takes the buttons away, even when the next read fails', (tester) async {
    final world = _World()..joins = [_join('ACTIVE', more: {'canSeparate': true})];
    await show(tester, JoinDetailScreen(api: world.api, joinId: 'j-1'));
    expect(find.textContaining('Lama'), findsWidgets);
    world.refuse['/family-joins/j-1'] = 'JOIN_NOT_FOUND';
    await _pull(tester);
    expect(find.textContaining('Lama'), findsNothing);
    expect(_key('join-separate'), findsNothing);
  });

  testWidgets('a lost connection keeps the page and says it may be old', (tester) async {
    final world = _World();
    await show(tester, JoinCompareScreen(api: world.api, joinId: 'j-1'));
    expect(_key('join-stale'), findsNothing);
    world.offline = true;
    await _pull(tester);
    expect(find.text('1942 AD'), findsOneWidget);
    expect(_key('join-stale'), findsOneWidget);
    world.offline = false;
    await _pull(tester);
    expect(_key('join-stale'), findsNothing);
  });

  for (final answering in [false, true]) {
    testWidgets('the ancestor is searched in the family the ${answering ? 'answering' : 'starting'} page names', (tester) async {
      final world = _World()..several = true;
      // Family places are kept in memory here, not in the phone's store.
      final api = GenealogyApiService(
          client: MockClient((request) async => world.answer(request)),
          lastSeenStore: MemoryLastSeenStore(),
          familyPlacesStore: MemoryFamilyPlacesStore())
        ..setAuthToken('x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1'})))}.y');
      addTearDown(api.dispose);
      await _driven(tester, () async {
        await api.familyPlaces.capability(true);
        await api.familyPlaces.acceptDirectory({
          'families': [
            {'familyId': 'family-1', 'isActive': true},
            {'familyId': 'family-2'},
          ]
        });
      }());
      await show(tester, answering ? JoinAnswerScreen(key: UniqueKey(), api: api) : JoinStartScreen(key: UniqueKey(), api: api));
      if (answering) {
        await tester.enterText(_key('join-code-input'), _code);
        await press(tester, _key('join-look'));
      }
      await _driven(tester, api.familyPlaces.choose('family-2'));
      await tester.pumpAndSettle();
      await _choose(tester);
      expect(world.searched, ['family-1']);
    });
  }

  testWidgets('a name that did not go through is still there', (tester) async {
    final world = _World()..group = _group();
    await show(tester, BigFamilyScreen(api: world.api));
    await press(tester, _key('join-propose-name'));
    await tester.enterText(_key('join-name-en'), 'Hill family');
    world.refuse['/proposals'] = 'GROUP_NAME_INVALID';
    await press(tester, _key('join-name-send'));
    expect(find.text('Hill family'), findsOneWidget);
    world.refuse.clear();
    world.offline = true;
    await press(tester, _key('join-name-send'));
    expect(find.textContaining('No connection'), findsOneWidget);
    expect(find.text('Hill family'), findsOneWidget);
    world.offline = false;
    await press(tester, _key('join-name-send'));
    expect(_key('join-name-en'), findsNothing);
    expect(world.posts.last.$2, {'familyId': 'family-1', 'kind': 'NAME', 'nameEnglish': 'Hill family'});
  });

  testWidgets('an old notice with the switch off opens My family', (tester) async {
    final world = _World(on: false);
    for (final group in [false, true]) {
      final page = (await _driven(tester, joinNoticePage(world.api, joinId: '11111111-1111-4111-8111-111111111111', group: group)));
      await show(tester, Builder(key: UniqueKey(), builder: page));
      expect(find.byType(FamilyGroupScreen), findsOneWidget);
    }
    final push = (await _driven(tester, pushDestination(world.api, PushKind.familyJoin)))!;
    await show(tester, Builder(key: UniqueKey(), builder: push));
    expect(find.byType(FamilyGroupScreen), findsOneWidget);
    await show(tester, NotificationInboxScreen(key: UniqueKey(), apiService: world.api));
    await press(tester, find.textContaining('new name or picture'));
    expect(find.byType(FamilyGroupScreen), findsOneWidget);
    expect(find.byType(BigFamilyScreen), findsNothing);
    expect(world.joinRequests, isEmpty);
  });

  testWidgets('back in front, only the page on top reads again, once', (tester) async {
    final world = _World()..joins = [_join('ACTIVE')];
    int reads(String path) => world.asked.where((a) => a == 'GET $path').length;
    await show(tester, JoinsScreen(api: world.api));
    expect(reads('/family-joins'), 1);
    await _resume(tester);
    expect(reads('/family-joins'), 2);
    Navigator.of(tester.element(find.byType(JoinsScreen))).push<void>(MaterialPageRoute<void>(
        builder: (_) => JoinDetailScreen(api: world.api, joinId: 'j-1'))).ignore();
    await tester.pumpAndSettle();
    await _resume(tester);
    expect(reads('/family-joins/j-1'), 2);
    expect(reads('/family-joins'), 2);
  });

  // Pictures for the eye: `--dart-define=UI_SNAPSHOT_DIR=…`.
  final pages = <String, (Widget Function(_World), Future<void> Function(WidgetTester)?)>{
    '01-person': ((w) => PersonDetailScreen(apiService: w.api, personId: 'p-1'), (t) async {
      await t.ensureVisible(_key('person-action-ancestor'));
    }),
    '02-family': ((w) => FamilyGroupScreen(api: w.api), null),
    '03-joins': ((w) => JoinsScreen(api: w.api), null),
    '04-start': ((w) => JoinStartScreen(api: w.api), (t) => _choose(t)),
    '05-code': ((w) => JoinStartScreen(api: w.api), (t) async {
      await _choose(t);
      await press(t, _key('join-make-invite'));
    }),
    '06-answer': ((w) => JoinAnswerScreen(api: w.api), null),
    '07-pick': ((w) => JoinAnswerScreen(api: w.api), (t) async {
      await t.enterText(_key('join-code-input'), _code);
      await press(t, _key('join-look'));
      await _choose(t);
    }),
    '08-compare': ((w) => JoinCompareScreen(api: w.api, joinId: 'j-1'), null),
    '09-preview': ((w) => JoinPreviewScreen(api: w.api, joinId: 'j-1'), null),
    '10-waiting': ((w) => JoinDetailScreen(api: w.api, joinId: 'j-2'), null),
    '11-object': ((w) => JoinDetailScreen(api: w.api, joinId: 'j-3'), null),
    '12-big': ((w) => BigFamilyScreen(api: w.api), null),
    '13-sees': ((w) => JoinVisibilityScreen(api: w.api), null),
    '14-separate': ((w) => JoinSeparateScreen(api: w.api, joinId: 'j-4'), null),
    '15-ask': ((w) => JoinDetailScreen(api: w.api, joinId: 'j-1'), null),
    '16-consent': ((w) {
      w.joins = [
        _join('ASKED', compared: false, more: {'canConsentToCompare': true, 'otherAnswered': true})
      ];
      return JoinDetailScreen(api: w.api, joinId: 'j-1');
    }, null),
    '17-name': ((w) => BigFamilyScreen(api: w.api), (t) => press(t, _key('join-propose-name'))),
  };
  for (final look in looks) {
    for (final (size, width, scale) in [('360', 360.0, 1.0), ('412', 412.0, 1.0), ('x2', 320.0, 2.0), ('x2w', 412.0, 2.0)]) {
      testWidgets('pictures ${look.name} $size', (tester) async {
        for (final MapEntry(key: name, value: (page, act)) in pages.entries) {
          final world = _World()
            ..group = _group()
            ..joins = [
              _join('COMPARED', more: {'canApprove': true, 'canCancel': true, 'hasWarnings': true, 'approvedByOtherSide': true}),
              _join('WAITING_B', id: 'j-2', more: {'approvedByMySide': true, 'canCancel': true, 'missingGenerations': 2}),
              _join('OBJECTING', id: 'j-3', more: {'canObject': true, 'upward': true, 'objectionDeadline': '2027-01-12T06:00:00.000Z'}),
              _join('ACTIVE', id: 'j-4', more: {'canSeparate': true}),
              _join('EXPIRED', id: 'j-5', compared: false),
            ];
          await pumpSmall(tester, KeyedSubtree(key: UniqueKey(), child: page(world)),
              language: look.language, dark: look.dark, width: width, scale: scale,
              height: scale > 1 ? 2600 : 1300);
          await tester.pumpAndSettle();
          if (act != null) {
            if (look.language == 'ne') {
              // The finder lists the name in the reader's language.
              await _actNepali(tester, name);
            } else {
              await act(tester);
            }
          }
          expect(tester.takeException(), isNull, reason: '$name ${look.name} $size');
          await picture(tester, '$name-${look.name}-$size');
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  }
}

Future<void> _actNepali(WidgetTester tester, String name) async {
  Future<void> choose() async {
    await tester.enterText(find.byKey(const Key('person-finder')), 'देवी');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await press(tester, find.text('देवी तामाङ').last);
  }

  switch (name) {
    case '17-name':
      await press(tester, _key('join-propose-name'));
    case '01-person':
      await tester.ensureVisible(_key('person-action-ancestor'));
    case '04-start':
      await choose();
    case '05-code':
      await choose();
      await press(tester, _key('join-make-invite'));
    case '07-pick':
      await tester.enterText(_key('join-code-input'), _code);
      await press(tester, _key('join-look'));
      await choose();
  }
}
