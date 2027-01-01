import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/community/community_post_card.dart';
import 'package:kashyap_mobile/screens/family_code_join/add_yourself_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/admin_join_review_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/find_yourself_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/start/start_family_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/screens/tree_layout.dart';
import 'package:kashyap_mobile/screens/tree_look_helpers.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';
import 'package:kashyap_mobile/services/review_features.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_logo.dart';
import 'package:kashyap_mobile/widgets/newcomer_question.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

String _jwt(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

GenealogyApiService _makeApi(
  Future<http.Response> Function(http.Request) handler, {
  String userId = 'u-kiran',
}) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    client: MockClient(handler),
  );
  api.setAuthToken(_jwt(userId));
  return api;
}

Widget _wrap(
  Widget child, {
  String locale = 'en',
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) =>
    MaterialApp(
      theme: AppTheme.forLanguage(brightness, nepali: locale == 'ne'),
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: child,
      ),
    );

FamilyCodeNamesTree _sampleTree({bool includeWaiting = false}) =>
    FamilyCodeNamesTree(
      familyId: 'fam-1',
      familyNameNepali: 'गुरुङ परिवार',
      familyNameEnglish: 'Gurung family',
      peopleCount: includeWaiting ? 10 : 9,
      nodes: [
        const FamilyCodeTreeNode(
          id: 'dhan',
          name: 'Dhan Gurung',
          state: FamilyCodeTreeNodeState.joined,
          generation: 1,
          spouseIds: ['maiti'],
        ),
        const FamilyCodeTreeNode(
          id: 'maiti',
          name: 'Maiti Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 1,
          spouseIds: ['dhan'],
        ),
        const FamilyCodeTreeNode(
          id: 'hari',
          name: 'Hari Gurung',
          state: FamilyCodeTreeNodeState.joined,
          generation: 2,
          parentIds: ['dhan', 'maiti'],
          spouseIds: ['kamala'],
        ),
        const FamilyCodeTreeNode(
          id: 'kamala',
          name: 'Kamala Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 2,
          spouseIds: ['hari'],
        ),
        const FamilyCodeTreeNode(
          id: 'suman',
          name: 'Suman Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 2,
          parentIds: ['dhan', 'maiti'],
        ),
        const FamilyCodeTreeNode(
          id: 'bina',
          name: 'Bina Gurung',
          state: FamilyCodeTreeNodeState.joined,
          generation: 3,
          parentIds: ['hari', 'kamala'],
        ),
        const FamilyCodeTreeNode(
          id: 'prakash',
          name: 'Prakash Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 3,
          parentIds: ['hari', 'kamala'],
        ),
        const FamilyCodeTreeNode(
          id: 'rina',
          name: 'Rina Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 3,
          parentIds: ['hari', 'kamala'],
        ),
        const FamilyCodeTreeNode(
          id: 'branch:dharan',
          name: 'Dharan branch',
          state: FamilyCodeTreeNodeState.closedBranch,
          generation: 2,
          parentIds: ['dhan'],
          branchId: 'dharan',
          branchNameEnglish: 'Dharan branch',
        ),
        if (includeWaiting)
          const FamilyCodeTreeNode(
            id: 'waiting:req-1',
            requestId: 'req-1',
            name: 'Kiran Gurung',
            state: FamilyCodeTreeNodeState.waiting,
            generation: 3,
            parentIds: ['hari', 'kamala'],
            relationToRelative: FamilyCodeJoinRelation.child,
          ),
      ],
    );

FamilyCodeJoinRequest _waitingRequest({
  String id = 'req-1',
  String kind = 'ADD_SELF',
  FamilyCodeJoinStatus status = FamilyCodeJoinStatus.waiting,
}) =>
    FamilyCodeJoinRequest(
      id: id,
      familyId: 'fam-1',
      familyNameNepali: 'गुरुङ परिवार',
      familyNameEnglish: 'Gurung family',
      codeId: 'code-1',
      accountId: 'u-kiran',
      kind: kind,
      status: status,
      targetPersonId: kind == 'CLAIM_EXISTING' ? 'prakash' : null,
      targetPersonName: kind == 'CLAIM_EXISTING' ? 'Prakash Gurung' : null,
      relativePersonId: kind == 'ADD_SELF' ? 'hari' : null,
      relativePersonName: kind == 'ADD_SELF' ? 'Hari Gurung' : null,
      relationToRelative:
          kind == 'ADD_SELF' ? FamilyCodeJoinRelation.child : null,
      proposedName: 'Kiran Gurung',
      proposedNameLanguage: 'en',
      issuerFirstName: 'Hari',
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );

void main() {
  test('Capabilities parses familyCodeJoin and defaults to false', () {
    expect(Capabilities.fromServer({}).familyCodeJoin, isFalse);
    expect(
        Capabilities.fromServer({'familyCodeJoin': true}).familyCodeJoin, isTrue);
    expect(
        Capabilities.fromServer({'familyCodeJoin': 'yes'}).familyCodeJoin,
        isFalse);
  });

  test('normalizeFamilyCodeInput & extractFamilyCode handle paste/lowercase/spaces/dashes', () {
    expect(normalizeFamilyCodeInput('bns4 - k7qx'), 'BNS4K7QX');
    expect(formatFamilyCode('bns4 k7qx'), 'BNS4-K7QX');
    expect(extractFamilyCode('Please use code bns4-k7qx to join!'), 'BNS4-K7QX');
    expect(extractFamilyCode('Code: BNS4 K7QX'), 'BNS4-K7QX');
  });

  test('pushKindOf recognizes all 6 FAMILY_CODE_JOIN messages', () {
    expect(
      pushKindOf('Someone asked to join with a family code.'),
      PushKind.familyCodeJoin,
    );
    expect(
      pushKindOf('Your request to join has been approved.'),
      PushKind.familyCodeJoinApproved,
    );
    expect(
      pushKindOf('There is news about your request.'),
      PushKind.familyCodeJoinEnded,
    );
    expect(
      pushKindOf('Your request to join has ended.'),
      PushKind.familyCodeJoinEnded,
    );
    expect(
      pushKindOf('You have a new message.'),
      PushKind.familyCodeJoinChat,
    );
    expect(
      pushKindOf('Your approval was undone. Your request is waiting again.'),
      PushKind.familyCodeJoinUndone,
    );
    expect(
      pushKindOf(
          'तपाईंको अनुरोध फेरि पर्खाइमा छ। / Your approval was undone. Your request is waiting again.'),
      PushKind.familyCodeJoinUndone,
    );
  });

  testWidgets('Page 1 accepts lowercase/spaces/dashes and renders preview card',
      (tester) async {
    String? sentCode;
    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/family-code-join/preview')) {
        final body = jsonDecode(req.body) as Map;
        sentCode = body['code'] as String?;
        return jsonResponse({
          'familyId': 'fam-1',
          'familyNameEnglish': 'Gurung family',
          'familyNameNepali': 'गुरुङ परिवार',
          'inviterFirstName': 'Hari',
          'peopleCount': 9,
          'stage': 'STAGE_0',
        });
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(EnterFamilyCodeScreen(api: api)));
    await tester.enterText(
      find.byKey(const Key('fcjoin-code-input')),
      'bns4 - k7qx',
    );
    await tester.pumpAndSettle();

    expect(sentCode, 'BNS4-K7QX');
    expect(find.byKey(const Key('fcjoin-preview-card')), findsOneWidget);
    expect(find.text('Gurung family'), findsOneWidget);
    expect(find.text('9 people in the tree · invited by Hari'), findsOneWidget);
    expect(find.byKey(const Key('fcjoin-see-tree')), findsOneWidget);
  });

  testWidgets('Page 1 shows kind error for invalid code and retry time for 429',
      (tester) async {
    var mode = 'invalid';
    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/family-code-join/preview')) {
        if (mode == 'invalid') {
          return jsonResponse({'errorCode': 'FAMILY_CODE_INVALID'}, 404);
        }
        return http.Response(
          jsonEncode({'errorCode': 'RATE_LIMITED'}),
          429,
          headers: {'retry-after': '180'},
        );
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(EnterFamilyCodeScreen(api: api)));
    await tester.enterText(
        find.byKey(const Key('fcjoin-code-input')), 'ABCD2345');
    await tester.pumpAndSettle();
    expect(
      find.text(
          'This family code did not work. Check the letters, or ask your relative for a new one.'),
      findsOneWidget,
    );

    // A wrong code is not sent again; changing a letter checks by itself.
    expect(find.byKey(const Key('fcjoin-retry')), findsNothing);
    mode = 'rate';
    await tester.enterText(
        find.byKey(const Key('fcjoin-code-input')), 'ABCD2346');
    await tester.pumpAndSettle();
    expect(
      find.text('Too many tries. Please try again in about 3 minutes.'),
      findsOneWidget,
    );
  });

  testWidgets('Page 1 paste button extracts code from clipboard text',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return {'text': 'Hi! Join our tree with bns4-k7qx today.'};
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/family-code-join/preview')) {
        return jsonResponse({
          'familyId': 'fam-1',
          'familyNameEnglish': 'Gurung family',
          'inviterFirstName': 'Hari',
          'peopleCount': 9,
          'stage': 'STAGE_0',
        });
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(EnterFamilyCodeScreen(api: api)));
    await tester.tap(find.byKey(const Key('fcjoin-paste')));
    await tester.pumpAndSettle();
    expect(find.text('Gurung family'), findsOneWidget);
  });

  testWidgets('Pages 2 & 3: Joined shows kind notice, Free opens This is me sheet and submits',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    Map<String, dynamic>? submitted;
    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/family-code-join/requests') &&
          req.method == 'POST') {
        submitted = jsonDecode(req.body) as Map<String, dynamic>;
        return jsonResponse({
          'id': 'req-2',
          'familyId': 'fam-1',
          'familyNameEnglish': 'Gurung family',
          'codeId': 'code-1',
          'accountId': 'u-kiran',
          'kind': 'CLAIM_EXISTING',
          'status': 'WAITING',
          'targetPersonId': 'prakash',
          'targetPersonName': 'Prakash Gurung',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        }, 201);
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    FamilyCodeJoinRequest? popped;
    await tester.pumpWidget(_wrap(
      Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () async {
              popped = await Navigator.push<FamilyCodeJoinRequest>(
                context,
                MaterialPageRoute(
                  builder: (_) => FindYourselfScreen(
                    api: api,
                    familyId: 'fam-1',
                    initialTree: _sampleTree(),
                  ),
                ),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // Tapping Joined shows a kind message.
    await tester.tap(find.byKey(const Key('fcjoin-node-hari')));
    await tester.pumpAndSettle();
    expect(find.text('Hari has already joined this family.'), findsOneWidget);
    expect(find.byKey(const Key('fcjoin-me-sheet')), findsNothing);

    // Tapping private branch explains it is private.
    await tester.tap(find.byKey(const Key('fcjoin-node-branch:dharan')));
    await tester.pumpAndSettle();
    expect(
      find.text('This branch is private. Only its members can see inside.'),
      findsOneWidget,
    );

    // Tapping Free opens "This is me" sheet.
    await tester.ensureVisible(find.byKey(const Key('fcjoin-node-prakash')));
    await tester.tap(find.byKey(const Key('fcjoin-node-prakash')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fcjoin-me-sheet')), findsOneWidget);
    expect(find.text('Prakash Gurung'), findsOneWidget);
    expect(find.text('Child of Hari and Kamala'), findsOneWidget);

    await tester.tap(find.byKey(const Key('fcjoin-confirm-me')));
    await tester.pumpAndSettle();
    expect(submitted?['kind'], 'CLAIM_EXISTING');
    expect(submitted?['targetPersonId'], 'prakash');
    expect(popped?.id, 'req-2');
  });

  testWidgets('Page 2 shows search bar when tree has more than 20 people',
      (tester) async {
    final many = [
      for (var i = 0; i < 24; i++)
        FamilyCodeTreeNode(
          id: 'p-$i',
          name: 'Person $i',
          state: i == 0
              ? FamilyCodeTreeNodeState.joined
              : FamilyCodeTreeNodeState.free,
          generation: 1,
          parentIds: i == 0 ? const [] : const ['p-0'],
        ),
    ];
    final api = _makeApi((_) async => jsonResponse({}, 404));
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(FindYourselfScreen(
      api: api,
      familyId: 'fam-1',
      initialTree: FamilyCodeNamesTree(
        familyId: 'fam-1',
        familyNameEnglish: 'Large family',
        peopleCount: 24,
        nodes: many,
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fcjoin-tree-search')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('fcjoin-tree-search')),
      'Person 19',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fcjoin-search-node-p-19')), findsOneWidget);
  });

  testWidgets('Page 4 submits ADD_SELF with neutral words and omits distant path',
      (tester) async {
    Map<String, dynamic>? submitted;
    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/family-code-join/requests') &&
          req.method == 'POST') {
        submitted = jsonDecode(req.body) as Map<String, dynamic>;
        return jsonResponse({
          'id': 'req-3',
          'familyId': 'fam-1',
          'codeId': 'code-1',
          'accountId': 'u-kiran',
          'kind': 'ADD_SELF',
          'status': 'WAITING',
          'relativePersonId': 'hari',
          'relationToRelative': 'SIBLING',
          'proposedName': 'Kiran Gurung',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        }, 201);
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(AddYourselfScreen(
      api: api,
      relatives: _sampleTree().nodes,
      initialRelativeId: 'hari',
      initialName: 'Kiran Gurung',
    )));
    await tester.pumpAndSettle();

    // Distant step-by-step path is intentionally omitted for Stage 0/1.
    expect(find.text('Another relation, step by step'), findsNothing);
    await tester.tap(find.byKey(const Key('fcjoin-relation-SIBLING')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('fcjoin-submit-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fcjoin-submit-add')));
    await tester.pumpAndSettle();

    expect(submitted?['kind'], 'ADD_SELF');
    expect(submitted?['relativePersonId'], 'hari');
    expect(submitted?['relationToRelative'], 'SIBLING');
    expect(submitted?['proposedName'], 'Kiran Gurung');
  });

  testWidgets('Page 5 half-approved shell shows banner, zero forbidden buttons, and clears local copies on decline',
      (tester) async {
    var currentStatus = 'WAITING';
    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/family-code-join/me')) {
        return jsonResponse({
          'items': [
            {
              'id': 'req-1',
              'familyId': 'fam-1',
              'familyNameEnglish': 'Gurung family',
              'familyNameNepali': 'गुरुङ परिवार',
              'codeId': 'code-1',
              'accountId': 'u-kiran',
              'kind': 'ADD_SELF',
              'status': currentStatus,
              'relativePersonId': 'hari',
              'relativePersonName': 'Hari Gurung',
              'relationToRelative': 'CHILD',
              'proposedName': 'Kiran Gurung',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
            }
          ],
        });
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    // Seed local caches to prove they are cleared when access ends.
    api.lastSeen.put('/family/secret', {'name': 'Cached Secret'});
    var localClearedCount = 0;
    api.localDataCleared.addListener(() => localClearedCount++);

    var endedCalled = false;
    await tester.pumpWidget(_wrap(HalfApprovedShell(
      api: api,
      initialRequest: _waitingRequest(),
      initialTab: AppTab.community,
      initialTree: _sampleTree(includeWaiting: true),
      initialPosts: const [
        FamilyCodeJoinFeedPost(
          id: 'post-1',
          title: 'Welcome post',
          content: 'Glad to see family news.',
          category: 'DISCUSSION',
          createdAt: '2026-12-27T10:00:00Z',
          updatedAt: '2026-12-27T10:00:00Z',
        ),
      ],
      initialEvents: const [
        FamilyCodeJoinEvent(
          id: 'evt-1',
          title: 'Family gathering',
          dateBs: '15 Poush 2083',
          location: 'Pokhara',
          lifecycleState: 'ACTIVE',
        ),
      ],
      enablePolling: false,
      onApproved: () {},
      onEnded: (_) => endedCalled = true,
      onSignOut: () async {},
    )));
    await tester.pumpAndSettle();

    expect(
      find.text('Waiting for an admin. You can look around for now.'),
      findsOneWidget,
    );
    expect(find.text('Welcome post'), findsOneWidget);
    // Forbidden actions must NOT exist anywhere in Community.
    expect(find.text('Write a post'), findsNothing);
    expect(find.text('Comment'), findsNothing);
    expect(find.text('Like'), findsNothing);
    expect(find.text('Report'), findsNothing);

    // Check Events tab has no RSVP / create buttons.
    await tester.tap(find.text('Events'));
    await tester.pumpAndSettle();
    expect(find.text('Family gathering'), findsOneWidget);
    expect(find.text('Going'), findsNothing);
    expect(find.text('Maybe'), findsNothing);
    expect(find.text('Create event'), findsNothing);

    // Simulate server declining the request via push pulse.
    currentStatus = 'DECLINED';
    familyCodeJoinStatusPulse.value++;
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fcjoin-ended-page')), findsOneWidget);
    expect(localClearedCount, greaterThanOrEqualTo(1));
    expect(await api.lastSeen.get('/family/secret'), isNull);

    await tester.tap(find.byKey(const Key('fcjoin-ended-continue')));
    await tester.pumpAndSettle();
    expect(endedCalled, isTrue);
  });

  testWidgets('Page 5 shows warm approval page and opens full app without re-sign-in',
      (tester) async {
    var currentStatus = 'WAITING';
    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/family-code-join/me')) {
        return jsonResponse({
          'items': [
            {
              'id': 'req-1',
              'familyId': 'fam-1',
              'familyNameEnglish': 'Gurung family',
              'codeId': 'code-1',
              'accountId': 'u-kiran',
              'kind': 'ADD_SELF',
              'status': currentStatus,
              'proposedName': 'Kiran Gurung',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
            }
          ],
        });
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    var approvedCalled = false;
    await tester.pumpWidget(_wrap(HalfApprovedShell(
      api: api,
      initialRequest: _waitingRequest(),
      initialTree: _sampleTree(includeWaiting: true),
      initialPosts: const [],
      initialEvents: const [],
      enablePolling: false,
      onApproved: () => approvedCalled = true,
      onEnded: (_) {},
      onSignOut: () async {},
    )));
    await tester.pumpAndSettle();

    currentStatus = 'APPROVED';
    familyCodeJoinStatusPulse.value++;
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fcjoin-approved-page')), findsOneWidget);
    expect(find.text('Welcome, Kiran!'), findsOneWidget);
    await tester.tap(find.byKey(const Key('fcjoin-open-full-app')));
    await tester.pumpAndSettle();
    expect(approvedCalled, isTrue);
  });

  testWidgets('Page 6 admin screen handles concurrent answer kindly',
      (tester) async {
    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/decide')) {
        return jsonResponse(
          {'errorCode': 'REQUEST_ALREADY_ANSWERED'},
          409,
        );
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(AdminJoinReviewScreen(
      api: api,
      requestId: 'req-1',
      initialRequest: _waitingRequest(),
      initialTree: _sampleTree(includeWaiting: true),
    )));
    await tester.pumpAndSettle();

    expect(find.text('Kiran wants to join'), findsOneWidget);
    await tester.tap(find.byKey(const Key('fcjoin-admin-approve')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fcjoin-admin-already-answered')), findsOneWidget);
    expect(
      find.text('This request has already been answered.'),
      findsOneWidget,
    );
  });

  testWidgets('Page 6 decline asks confirmation first', (tester) async {
    String? decided;
    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/decide')) {
        decided = (jsonDecode(req.body) as Map)['decision'] as String?;
        return jsonResponse({
          'id': 'req-1',
          'familyId': 'fam-1',
          'codeId': 'code-1',
          'accountId': 'u-kiran',
          'kind': 'ADD_SELF',
          'status': 'DECLINED',
          'proposedName': 'Kiran Gurung',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        });
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(AdminJoinReviewScreen(
      api: api,
      requestId: 'req-1',
      initialRequest: _waitingRequest(),
      initialTree: _sampleTree(includeWaiting: true),
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('fcjoin-admin-decline')));
    await tester.pumpAndSettle();
    expect(decided, isNull);
    expect(find.byKey(const Key('fcjoin-admin-decline-confirm')), findsOneWidget);

    await tester.tap(find.byKey(const Key('fcjoin-admin-decline-confirm')));
    await tester.pumpAndSettle();
    expect(decided, 'DECLINE');
  });

  testWidgets('Capability off keeps old InvitedQuestion and hides Only full members switch',
      (tester) async {
    final apiOff = _makeApi((req) async {
      if (req.url.path.endsWith('/capabilities')) {
        return jsonResponse({'familyCodes': true, 'familyCodeJoin': false});
      }
      return jsonResponse({}, 404);
    });
    addTearDown(apiOff.dispose);

    await tester.pumpWidget(_wrap(Scaffold(
      body: InvitedQuestion(
        api: apiOff,
        onAddMe: () {},
        onCodeAccepted: () {},
        onLater: () {},
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('family-step-have-code')), findsNothing);
    expect(find.byKey(const Key('family-code-box')), findsOneWidget);

    await tester.pumpWidget(_wrap(CommunityPostEditor(api: apiOff)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-post-more')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('new-post-full-members-only')),
      findsNothing,
    );
  });

  testWidgets('Capability on shows I have a family code, Only full members switch, badge, and review card',
      (tester) async {
    final apiOn = _makeApi((req) async {
      if (req.url.path.endsWith('/capabilities')) {
        return jsonResponse({'familyCodes': true, 'familyCodeJoin': true});
      }
      if (req.url.path.endsWith('/admin/families/fam-1/requests')) {
        return jsonResponse({
          'items': [
            {
              'id': 'req-1',
              'familyId': 'fam-1',
              'codeId': 'code-1',
              'accountId': 'u-kiran',
              'kind': 'ADD_SELF',
              'status': 'WAITING',
              'proposedName': 'Kiran Gurung',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
            }
          ],
        });
      }
      if (req.url.path.contains('/to-decide') ||
          req.url.path.contains('/alone-decisions')) {
        return jsonResponse([]);
      }
      return jsonResponse({}, 404);
    });
    addTearDown(apiOn.dispose);

    // 1. InvitedQuestion button
    await tester.pumpWidget(_wrap(Scaffold(
      body: InvitedQuestion(
        api: apiOn,
        onAddMe: () {},
        onCodeAccepted: () {},
        onLater: () {},
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('family-step-have-code')), findsOneWidget);

    // 2. CommunityPostCard badge
    await tester.pumpWidget(_wrap(Scaffold(
      body: CommunityPostCard(
        api: apiOn,
        post: const {
          'id': 'p1',
          'title': 'Private note',
          'content': 'For full members only',
          'category': 'DISCUSSION',
          'moderationStatus': 'PUBLISHED',
          'fullMembersOnly': true,
        },
        busy: false,
        showReels: false,
        onLike: () {},
        onComments: () {},
        onPlayReel: () {},
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('post-full-members-p1')), findsOneWidget);
    expect(find.text('Full members only'), findsOneWidget);

    // 3. ReviewSection card
    await tester.pumpWidget(_wrap(Scaffold(
      body: SingleChildScrollView(
        child: ReviewSection(api: apiOn, familyId: 'fam-1'),
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('review-fcjoin-req-1')), findsOneWidget);
    expect(find.text('Kiran wants to join'), findsOneWidget);
  });

  testWidgets('320px with 2x text has zero overflow on Enter code and Add yourself (EN & NE)',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.reset);

    final api = _makeApi((_) async => jsonResponse({}, 404));
    addTearDown(api.dispose);

    for (final lang in ['en', 'ne']) {
      await tester.pumpWidget(_wrap(
        EnterFamilyCodeScreen(
          api: api,
          initialCode: 'BNS4K7QX',
          initialPreview: const FamilyCodePreview(
            familyId: 'fam-1',
            familyNameNepali: 'गुरुङ परिवार',
            familyNameEnglish: 'Gurung family',
            inviterFirstName: 'Hari',
            peopleCount: 9,
            stage: 'STAGE_0',
          ),
        ),
        locale: lang,
        textScale: 2.0,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: 'EnterFamilyCodeScreen overflowed at 320px 2x ($lang)');

      await tester.pumpWidget(_wrap(
        AddYourselfScreen(
          api: api,
          relatives: _sampleTree().nodes,
          initialRelativeId: 'hari',
          initialName: 'Kiran Gurung',
        ),
        locale: lang,
        textScale: 2.0,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: 'AddYourselfScreen overflowed at 320px 2x ($lang)');
    }
  });

  test('neutralGenerationBandLabel counts from Generation 1 in EN and NE', () {
    expect(neutralGenerationBandLabel(1, nepali: false), 'Generation 1');
    expect(neutralGenerationBandLabel(2, nepali: false), 'Generation 2');
    expect(neutralGenerationBandLabel(3, nepali: false), 'Generation 3');
    expect(neutralGenerationBandLabel(1, nepali: true), 'पुस्ता १');
    expect(neutralGenerationBandLabel(2, nepali: true), 'पुस्ता २');
    expect(neutralGenerationBandLabel(3, nepali: true), 'पुस्ता ३');
  });

  test('TreeBandsPainter places label away from vertical line crossings in both trees', () {
    // Line drops straight down on the right side (x = 260) through band 1 top.
    const plan = TreePlan(
      Size(340, 260),
      {
        'a': Rect.fromLTWH(40, 10, 96, 90),
        'b': Rect.fromLTWH(210, 140, 96, 90),
      },
      [
        TreeLine(
          TreeLineKind.descent,
          ['a'],
          'b',
          [Offset(260, 100), Offset(260, 150)],
        ),
      ],
      bands: [
        TreeBand(0, 0, 110),
        TreeBand(1, 120, 250),
      ],
    );

    for (final numbered in [true, false]) {
      final painter = TreeBandsPainter(
        plan: plan,
        view: Matrix4.identity(),
        viewport: const Size(340, 260),
        sideways: false,
        dark: false,
        nepali: false,
        isSelf: false,
        focusName: 'Hari',
        numberedBands: numbered,
        forPicture: true,
      );
      final rects = painter.labelRects(const Size(340, 260));
      expect(rects.length, 2);
      // Gen 2 / Children label must not intersect the line segment at x=260.
      final band2Label = rects[1];
      const lineSeg = Rect.fromLTRB(259, 100, 261, 150);
      expect(band2Label.overlaps(lineSeg), isFalse,
          reason:
              'Label $band2Label overlapped line $lineSeg (numbered=$numbered)');
    }
  });

  testWidgets('Page 2 uses cream ground, neutral labels, and Page 5 shows AppLogo, write/withdraw, and collapses', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final api = _makeApi((_) async => jsonResponse({}, 404));
    addTearDown(api.dispose);

    // Page 2 uses cream background matching AppTheme.tabLook.
    await tester.pumpWidget(_wrap(FindYourselfScreen(
      api: api,
      familyId: 'fam-1',
      initialTree: _sampleTree(),
    )));
    await tester.pumpAndSettle();
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    final expectedCream =
        AppTheme.tabLook(AppTheme.forLanguage(Brightness.light, nepali: false))
            .extension<AppColors>()!
            .background;
    expect(scaffold.backgroundColor, expectedCream);

    // Page 5 waiting sheet: logo on all 5 tabs, write + withdraw, collapse toggle.
    await tester.pumpWidget(_wrap(HalfApprovedShell(
      api: api,
      initialRequest: _waitingRequest(),
      initialTab: AppTab.tree,
      initialTree: _sampleTree(includeWaiting: true),
      initialPosts: const [],
      initialEvents: const [],
      enablePolling: false,
      onApproved: () {},
      onEnded: (_) {},
      onSignOut: () async {},
    )));
    await tester.pumpAndSettle();

    expect(find.byType(AppLogo), findsOneWidget);
    expect(find.byKey(const Key('fcjoin-sheet-write-admin')), findsOneWidget);
    expect(find.byKey(const Key('fcjoin-sheet-withdraw')), findsOneWidget);

    final expandedHeight =
        tester.getSize(find.byKey(const Key('fcjoin-waiting-sheet'))).height;
    await tester.tap(find.byKey(const Key('fcjoin-waiting-sheet-toggle')));
    await tester.pumpAndSettle();
    final collapsedHeight =
        tester.getSize(find.byKey(const Key('fcjoin-waiting-sheet'))).height;
    expect(collapsedHeight, lessThan(expandedHeight));
    expect(find.byKey(const Key('fcjoin-sheet-withdraw')), findsNothing);

    // Verify AppLogo appears on Events, Community, Profile, and Home too.
    for (final tabLabel in ['Home', 'Events', 'Community', 'Profile']) {
      await tester.tap(find.text(tabLabel));
      await tester.pumpAndSettle();
      expect(find.byType(AppLogo), findsOneWidget,
          reason: 'AppLogo missing on $tabLabel tab');
    }
  });

  testWidgets('Child under 18: first admin sees saved message, second admin sees notice and matches placement, newcomer sees status', (tester) async {
    Map<String, dynamic>? sentBody;
    final api = _makeApi((req) async {
      if (req.url.path.endsWith('/decide')) {
        sentBody = jsonDecode(req.body) as Map<String, dynamic>;
        return jsonResponse({
          'id': 'req-1',
          'familyId': 'fam-1',
          'codeId': 'code-1',
          'accountId': 'u-kiran',
          'kind': 'ADD_SELF',
          'status': 'WAITING',
          'reviewState': 'ONE_MORE_ADMIN_NEEDED',
          'firstApprovalAt': DateTime.now().toUtc().toIso8601String(),
          'relativePersonId': 'hari',
          'relativePersonName': 'Hari Gurung',
          'relationToRelative': 'CHILD',
          'proposedName': 'Kiran Gurung',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        });
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    // First admin says yes -> saved state.
    await tester.pumpWidget(_wrap(AdminJoinReviewScreen(
      api: api,
      requestId: 'req-1',
      initialRequest: _waitingRequest(),
      initialTree: _sampleTree(includeWaiting: true),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fcjoin-admin-approve')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fcjoin-admin-first-approval-saved')),
        findsOneWidget);
    expect(
      find.text(
          'Saved. One more admin must also say yes, because this person is under 18.'),
      findsWidgets,
    );

    // Second admin sees notice + saved OTHER_PLACE is echoed on approve.
    final secondReq = FamilyCodeJoinRequest(
      id: 'req-2',
      familyId: 'fam-1',
      codeId: 'code-1',
      accountId: 'u-child',
      kind: 'ADD_SELF',
      status: FamilyCodeJoinStatus.waiting,
      reviewState: FamilyCodeJoinReviewState.oneMoreAdminNeeded,
      firstApprovalAt: DateTime.now().toUtc().toIso8601String(),
      firstApprovalPlacement: const FamilyCodeJoinFirstPlacement(
        decision: 'OTHER_PLACE',
        existingPersonId: 'prakash',
      ),
      relativePersonId: 'hari',
      relativePersonName: 'Hari Gurung',
      relationToRelative: FamilyCodeJoinRelation.child,
      proposedName: 'Sita Gurung',
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
    await tester.pumpWidget(_wrap(AdminJoinReviewScreen(
      key: const Key('admin-review-2'),
      api: api,
      requestId: 'req-2',
      initialRequest: secondReq,
      initialTree: _sampleTree(includeWaiting: true),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fcjoin-admin-one-more-needed')), findsOneWidget);
    await tester.tap(find.byKey(const Key('fcjoin-admin-approve')));
    await tester.pumpAndSettle();
    expect(sentBody?['decision'], 'OTHER_PLACE');
    expect(sentBody?['existingPersonId'], 'prakash');

    // Newcomer sees "One admin has said yes. One more is needed."
    await tester.pumpWidget(_wrap(HalfApprovedShell(
      api: api,
      initialRequest: secondReq,
      initialTab: AppTab.tree,
      initialTree: _sampleTree(includeWaiting: true),
      initialPosts: const [],
      initialEvents: const [],
      enablePolling: false,
      onApproved: () {},
      onEnded: (_) {},
      onSignOut: () async {},
    )));
    await tester.pumpAndSettle();
    expect(
      find.text('One admin has said yes. One more is needed.'),
      findsWidgets,
    );
  });

  test('Child review & withdraw error messages are kind and plain in EN and NE', () {
    for (final (code, reason, enMustContain, neMustContain) in [
      (
        'CHILD_REVIEW_REQUIRED',
        'NO_OTHER_CONFIRMING_ACCOUNT',
        'No one else can confirm',
        'अरू कोही हुनुहुन्न',
      ),
      (
        'CHILD_REVIEW_REQUIRED',
        'REVIEWER_NOT_ELIGIBLE',
        'recorded parent must confirm',
        'आमाबुबाले पुष्टि गर्नुपर्छ',
      ),
      (
        'SECOND_REVIEWER_MUST_DIFFER',
        null,
        'already gave the first yes',
        'पहिलो पटक ‘हो’ भनिसक्नुभयो',
      ),
      (
        'CHILD_PLACEMENT_CHANGED',
        null,
        'same place in the tree',
        'एउटै ठाउँ छान्नुपर्छ',
      ),
      (
        'WITHDRAW_FAMILY_CODE_REQUEST_FIRST',
        null,
        'Withdraw that request first',
        'अनुरोध फिर्ता लिनुहोस्',
      ),
    ]) {
      final err = ApiRequestException(409, 'err', errorCode: code, reason: reason);
      expect(familyCodeJoinErrorText(err, nepali: false),
          contains(enMustContain));
      expect(familyCodeJoinErrorText(err, nepali: true),
          contains(neMustContain));
    }
  });

  testWidgets('Ended page offers another code, invitation, and start own family', (tester) async {
    final api = _makeApi((_) async => jsonResponse({}, 404));
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(HalfApprovedShell(
      api: api,
      initialRequest: _waitingRequest(status: FamilyCodeJoinStatus.declined),
      enablePolling: false,
      onApproved: () {},
      onEnded: (_) {},
      onSignOut: () async {},
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fcjoin-ended-page')), findsOneWidget);
    expect(find.byKey(const Key('fcjoin-ended-use-code')), findsOneWidget);
    expect(find.byKey(const Key('fcjoin-ended-use-invite')), findsOneWidget);
    expect(find.byKey(const Key('fcjoin-ended-start-family')), findsOneWidget);
    expect(find.byKey(const Key('fcjoin-ended-continue')), findsOneWidget);
  });

  testWidgets('StartFamilyScreen handles WITHDRAW_FAMILY_CODE_REQUEST_FIRST and withdraws on confirm', (tester) async {
    var withdrew = false;
    final api = _makeApi((req) async {
      if (req.url.path == '/families/mine') {
        return jsonResponse({
          'families': [],
          'canStartFamily': withdrew,
          'cannotStartReason':
              withdrew ? null : 'WITHDRAW_FAMILY_CODE_REQUEST_FIRST',
        });
      }
      if (req.url.path == '/family-code-join/me') {
        return jsonResponse({
          'items': [
            {
              'id': 'req-w1',
              'familyId': 'fam-1',
              'codeId': 'code-1',
              'accountId': 'u-kiran',
              'kind': 'ADD_SELF',
              'status': withdrew ? 'WITHDRAWN' : 'WAITING',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
            }
          ],
        });
      }
      if (req.url.path == '/family-code-join/requests/req-w1/withdraw' &&
          req.method == 'POST') {
        withdrew = true;
        return jsonResponse({
          'id': 'req-w1',
          'familyId': 'fam-1',
          'codeId': 'code-1',
          'accountId': 'u-kiran',
          'kind': 'ADD_SELF',
          'status': 'WITHDRAWN',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        });
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(StartFamilyScreen(api: api)));
    await tester.pumpAndSettle();

    expect(find.text('Withdraw your family code request first'), findsOneWidget);
    await tester.tap(find.byKey(const Key('start-family-action')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('start-family-withdraw-confirm')));
    await tester.pumpAndSettle();

    expect(withdrew, isTrue);
  });

  testWidgets('Undone approval falls back cleanly to HalfApprovedShell', (tester) async {
    var undone = false;
    final api = _makeApi((req) async {
      if (req.url.path == '/capabilities') {
        return jsonResponse({'familyCodeJoin': true});
      }
      if (req.url.path == '/profile/me') {
        return jsonResponse({
          'onboarding': {
            'required': true,
            'completed': true,
            'familyStatus': undone ? 'UNLINKED' : 'LINKED',
          },
          'personalProfile': {'fullName': 'Kiran Gurung'},
        });
      }
      if (req.url.path == '/family-code-join/me') {
        return jsonResponse({
          'items': undone
              ? [
                  {
                    'id': 'req-undone',
                    'familyId': 'fam-1',
                    'familyNameEnglish': 'Gurung family',
                    'codeId': 'code-1',
                    'accountId': 'u-kiran',
                    'kind': 'ADD_SELF',
                    'status': 'WAITING',
                    'reviewState': 'WAITING_FIRST_APPROVAL',
                    'proposedName': 'Kiran Gurung',
                    'createdAt': DateTime.now().toUtc().toIso8601String(),
                  }
                ]
              : [],
        });
      }
      return jsonResponse({}, 404);
    });
    addTearDown(api.dispose);

    await tester.pumpWidget(_wrap(PersonalProfileGate(
      api: api,
      onSignOut: () async {},
      content: (_, __) => const Scaffold(body: Text('FULL_APP')),
    )));
    await tester.pumpAndSettle();
    expect(find.text('FULL_APP'), findsOneWidget);

    // Admin undoes approval -> pulse fires -> falls back cleanly with no error.
    undone = true;
    familyCodeJoinStatusPulse.value++;
    await tester.pumpAndSettle();
    expect(find.byType(HalfApprovedShell), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
