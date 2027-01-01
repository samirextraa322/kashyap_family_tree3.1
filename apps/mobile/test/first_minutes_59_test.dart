import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/widgets/server_wait_notice.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/find_yourself_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

/// Fictional family only.
final _token =
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-kiran'})))}.s';

GenealogyApiService _api(Future<http.Response> Function(http.Request) handler,
    {LastSeenStore? lastSeen}) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    lastSeenStore: lastSeen,
    client: MockClient(handler),
  );
  api.setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

const _tree = FamilyCodeNamesTree(
  familyId: 'fam-1',
  familyNameEnglish: 'Gurung family',
  familyNameNepali: 'गुरुङ परिवार',
  peopleCount: 3,
  nodes: [
    FamilyCodeTreeNode(
        id: 'dhan',
        name: 'Dhan Bahadur Gurung',
        state: FamilyCodeTreeNodeState.joined,
        generation: 1),
    FamilyCodeTreeNode(
        id: 'suman',
        name: 'Suman Kumari Gurung',
        state: FamilyCodeTreeNodeState.free,
        generation: 2,
        parentIds: ['dhan']),
    FamilyCodeTreeNode(
        id: 'closed',
        name: '',
        state: FamilyCodeTreeNodeState.closedBranch,
        generation: 2,
        parentIds: ['dhan']),
  ],
);

Map<String, dynamic> _waiting() => {
      'id': 'req-1',
      'familyId': 'fam-1',
      'familyNameNepali': 'गुरुङ परिवार',
      'familyNameEnglish': 'Gurung family',
      'codeId': 'code-1',
      'accountId': 'u-kiran',
      'kind': 'ADD_SELF',
      'status': 'WAITING',
      'reviewState': 'ONE_MORE_ADMIN_NEEDED',
      'proposedName': 'Kiran Gurung',
      'createdAt': '2027-01-01T00:00:00Z',
    };

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 2));
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  for (final look in looks) {
    final ne = look.language == 'ne';

    testWidgets('find yourself: the sheet hides no names (${look.name})',
        (tester) async {
      final api = _api((_) async => jsonResponse({}, 404));
      await pumpSmall(tester,
          FindYourselfScreen(api: api, familyId: 'fam-1', initialTree: _tree),
          language: look.language, dark: look.dark);
      await _settle(tester);
      await picture(tester, '1-find-yourself-${look.name}');
      final viewer =
          tester.getRect(find.byKey(const Key('fcjoin-tree-viewer')));
      final sheet = tester.getRect(find.byKey(const Key('fcjoin-add-sheet')));
      expect(viewer.bottom, lessThanOrEqualTo(sheet.top + 0.5));
      expect(viewer.height, greaterThan(120));
      expect(
          tester.getRect(find.byKey(const Key('fcjoin-add-me-open'))).bottom,
          lessThanOrEqualTo(640));
      expect(tester.takeException(), isNull);
      await _end(tester);
    });

    testWidgets('this is me stays on a short screen (${look.name})',
        (tester) async {
      final api = _api((_) async => jsonResponse({}, 404));
      await pumpSmall(
          tester,
          FindYourselfScreen(
              api: api,
              familyId: 'fam-1',
              initialTree: _tree,
              initialSelectedId: 'suman'),
          language: look.language,
          dark: look.dark,
          height: 480);
      await _settle(tester);
      await picture(tester, '1-this-is-me-${look.name}');
      expect(tester.getRect(find.byKey(const Key('fcjoin-me-sheet'))).top,
          greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
      await _end(tester);
    });

    testWidgets('FIRST-59-11 typing hint (${look.name})', (tester) async {
      final api = _api((_) async => jsonResponse({}, 404));
      await pumpSmall(tester, EnterFamilyCodeScreen(api: api), language: look.language, dark: look.dark);
      expect(find.text(ne ? 'कोड लेख्न बाकसहरू थिच्नुहोस्' : 'Tap the boxes to type'), findsOneWidget);
      await picture(tester, '11-typing-${look.name}');
      await _end(tester);
    });

    testWidgets('FIRST-59-12 slow check (${look.name})', (tester) async {
      final reply = Completer<http.Response>();
      final api = _api((_) => reply.future);
      await pumpSmall(tester, ServerWaitNotice(wait: api.serverWait, child: EnterFamilyCodeScreen(api: api)),
          language: look.language, dark: look.dark);
      await tester.enterText(find.byKey(const Key('fcjoin-code-input')), 'ABCD2345');
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(seconds: 9));
      final slow = find.textContaining(ne ? 'एक मिनेटसम्म' : 'up to a minute');
      expect(slow, findsOneWidget);
      await tester.ensureVisible(slow);
      await tester.pump();
      await picture(tester, '12-slow-${look.name}');
      reply.complete(jsonResponse({'errorCode': 'FAMILY_CODE_INVALID'}, 404));
      await _settle(tester);
      expect(slow, findsNothing);
      await _end(tester);
    });

    testWidgets('FIRST-59-10 resume restores invitation choices (${look.name})', (tester) async {
      var online = false;
      var calls = 0;
      final api = GenealogyApiService(client: MockClient((request) async {
        calls++;
        if (!online) throw http.ClientException('offline');
        return request.url.path.endsWith('/qr-join') ? jsonResponse({'on': true}, 200) : jsonResponse({}, 401);
      }), sessionStore: MemorySessionStore(), chatOutboxStore: MemoryChatOutboxStore());
      addTearDown(api.dispose);
      await pumpSmall(tester, SignInScreen(apiService: api, onSignedIn: () {}, passwordSignIn: true), language: look.language, dark: look.dark);
      await _settle(tester);
      expect(calls, 2);
      online = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _settle(tester);
      expect(find.byKey(const Key('sign-in-have-link')), findsOneWidget);
      expect(calls, 4);
      await _end(tester);
    });

    testWidgets('waiting page says it could not load (${look.name})',
        (tester) async {
      var online = false;
      final api = _api((request) async {
        if (!online) throw http.ClientException('offline');
        if (request.url.path.endsWith('/tree')) {
          return jsonResponse({
            'familyId': 'fam-1',
            'familyNameEnglish': 'Gurung family',
            'peopleCount': 1,
            'nodes': [
              {'id': 'dhan', 'name': 'Dhan Gurung', 'state': 'JOINED'}
            ],
          }, 200);
        }
        return jsonResponse({'items': []}, 200);
      });
      await pumpSmall(
          tester,
          HalfApprovedShell(
              api: api,
              enablePolling: false,
              initialRequest: FamilyCodeJoinRequest.fromJson(_waiting()),
              onApproved: () {},
              onEnded: (_) {},
              onSignOut: () async {}),
          language: look.language,
          dark: look.dark);
      await _settle(tester);
      await picture(tester, '3-waiting-offline-${look.name}');
      expect(
          find.text(ne
              ? 'यो वृक्षमा अहिले कोही पनि देखाइएको छैन।'
              : 'No one is shown in this tree yet.'),
          findsNothing);
      expect(find.byKey(const Key('fcjoin-load-failed')), findsOneWidget);
      expect(find.byKey(const Key('fcjoin-waiting-sheet')), findsNothing);
      online = true;
      await tester.ensureVisible(find.byKey(const Key('fcjoin-load-retry')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('fcjoin-load-retry')));
      await _settle(tester);
      expect(find.byKey(const Key('fcjoin-load-failed')), findsNothing);
      expect(find.byKey(const Key('fcjoin-tree-viewer')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _end(tester);
    });

    testWidgets('a family code in the link box is named (${look.name})',
        (tester) async {
      // The link box is offered when the invitations route asks for sign-in.
      final offered = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async => jsonResponse(
            {}, request.url.path.endsWith('/relative-invitations') ? 401 : 404)),
      );
      addTearDown(offered.dispose);
      await pumpSmall(
          tester,
          SignInScreen(
              apiService: offered,
              onSignedIn: () {},
              passwordSignIn: true,
              hasSignedInBefore: () async => true),
          language: look.language,
          dark: look.dark);
      await _settle(tester);
      final create = find.byKey(const Key('sign-in-create'));
      await tester.ensureVisible(create);
      await tester.pump();
      await tester.tap(create);
      await _settle(tester);
      final line = find.byKey(const Key('sign-in-code-later'));
      await tester.ensureVisible(line);
      await tester.pump();
      await picture(tester, '6-create-with-code-${look.name}');
      expect(line, findsOneWidget);
      final open = find.byKey(const Key('sign-in-have-link'));
      expect(open, findsOneWidget);
      await tester.ensureVisible(open);
      await tester.pump();
      await tester.tap(open);
      await _settle(tester);
      await tester.enterText(
          find.byKey(const Key('sign-in-link-input')), 'ABCD-2345');
      final go = find.byKey(const Key('sign-in-link-open'));
      await tester.ensureVisible(go);
      await tester.pump();
      await tester.tap(go);
      await _settle(tester);
      await picture(tester, '6-code-in-link-box-${look.name}');
      expect(
          find.textContaining(
              ne ? 'पारिवारिक कोड हो' : 'This is a family code'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await _end(tester);
    });

    testWidgets('a wrong family code offers no useless retry (${look.name})',
        (tester) async {
      final api = _api((_) async =>
          jsonResponse({'errorCode': 'FAMILY_CODE_INVALID'}, 404));
      await pumpSmall(tester, EnterFamilyCodeScreen(api: api),
          language: look.language, dark: look.dark);
      await tester.enterText(
          find.byKey(const Key('fcjoin-code-input')), 'ABCD2345');
      await _settle(tester);
      await tester.ensureVisible(find.byKey(const Key('fcjoin-error')));
      await tester.pump();
      await picture(tester, '5-wrong-code-${look.name}');
      expect(find.byKey(const Key('fcjoin-error')), findsOneWidget);
      expect(find.byKey(const Key('fcjoin-retry')), findsNothing);
      expect(tester.takeException(), isNull);
      await _end(tester);
    });
  }

  testWidgets('FIRST-59 changed code cannot show the previous family', (tester) async {
    final old = Completer<http.Response>();
    final next = Completer<http.Response>();
    var checks = 0;
    final api = _api((_) => ++checks == 1 ? old.future : next.future);
    await pumpSmall(tester, EnterFamilyCodeScreen(api: api), language: 'en', dark: false);
    final input = find.byKey(const Key('fcjoin-code-input'));
    await tester.enterText(input, 'ABCD2345');
    await tester.enterText(input, 'EFGH6789');
    old.complete(jsonResponse({'familyId': 'old', 'familyNameEnglish': 'Old family', 'peopleCount': 1}, 200));
    await _settle(tester);
    expect(find.text('Old family'), findsNothing);
    expect(checks, 2);
    next.complete(jsonResponse({'errorCode': 'FAMILY_CODE_INVALID'}, 404));
    await _settle(tester);
    await _end(tester);
  });

  testWidgets('FIRST-59 waiting lookup never flashes Home', (tester) async {
    final requests = Completer<http.Response>();
    final api = _api((request) async {
      if (request.url.path.endsWith('/profile/me')) {
        return jsonResponse({'onboarding': {'required': true, 'completed': true, 'familyStatus': 'UNLINKED'}}, 200);
      }
      if (request.url.path.endsWith('/capabilities')) return jsonResponse({'familyCodeJoin': true}, 200);
      if (request.url.path.endsWith('/family-code-join/me')) return requests.future;
      return jsonResponse({}, 404);
    });
    await pumpSmall(tester, PersonalProfileGate(api: api, onSignOut: () async {},
      content: (_, __) => const Scaffold(body: Text('HOME'))), language: 'en', dark: false);
    await _settle(tester);
    expect(find.text('HOME'), findsNothing);
    requests.complete(jsonResponse({'items': [_waiting()]}, 200));
    await _settle(tester);
    expect(find.byType(HalfApprovedShell), findsOneWidget);
    await _end(tester);
  });

  for (final page in ['waiting', 'tree', 'code']) {
    testWidgets('FIRST-59 account change hides $page family', (tester) async {
      final api = _api((_) async => jsonResponse({'items': []}, 200));
      final Widget screen = switch (page) {
        'waiting' => HalfApprovedShell(api: api, initialRequest: FamilyCodeJoinRequest.fromJson(_waiting()),
          initialTree: _tree, initialPosts: const [], initialEvents: const [], enablePolling: false,
          onApproved: () {}, onEnded: (_) {}, onSignOut: () async {}),
        'tree' => FindYourselfScreen(api: api, familyId: 'fam-1', initialTree: _tree),
        _ => EnterFamilyCodeScreen(api: api, initialPreview: FamilyCodePreview.fromJson({
          'familyId': 'fam-1', 'familyNameEnglish': 'Gurung family', 'peopleCount': 3})),
      };
      await pumpSmall(tester, screen, language: 'en', dark: false);
      await _settle(tester);
      expect(find.textContaining('Gurung'), findsWidgets);
      api.setAuthToken('h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-other'})))}.s');
      await _settle(tester);
      expect(find.textContaining('Gurung'), findsNothing);
      expect(find.text('Your sign-in changed'), findsOneWidget);
      await _end(tester);
    });
  }

  testWidgets('FIRST-59 ordinary members add no waiting startup requests', (tester) async {
    var optionalRequests = 0;
    final api = _api((request) async {
      if (request.url.path.endsWith('/profile/me')) {
        return jsonResponse({'onboarding': {'required': true, 'completed': true, 'familyStatus': 'LINKED'}}, 200);
      }
      optionalRequests++;
      return jsonResponse({}, 404);
    });
    await pumpSmall(tester, PersonalProfileGate(api: api, onSignOut: () async {},
      content: (_, __) => const Scaffold(body: Text('HOME'))), language: 'en', dark: false);
    await _settle(tester);
    expect(find.text('HOME'), findsOneWidget);
    expect(optionalRequests, 0);
    await _end(tester);
  });

  testWidgets('a screen reader finds the family code box', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = _api((_) async => jsonResponse({}, 404));
    await pumpSmall(tester, EnterFamilyCodeScreen(api: api),
        language: 'en', dark: false);
    await _settle(tester);
    expect(find.bySemanticsLabel('Family code'), findsOneWidget);
    semantics.dispose();
    await _end(tester);
  });

  testWidgets('a private branch says the same in Nepali', (tester) async {
    final api = _api((_) async => jsonResponse({}, 404));
    await pumpSmall(tester,
        FindYourselfScreen(api: api, familyId: 'fam-1', initialTree: _tree),
        language: 'ne', dark: false, height: 900, scale: 1);
    await _settle(tester);
    await tester.tap(find.text('निजी शाखा').first);
    await tester.pump();
    expect(find.text('यो निजी शाखा हो। यसका सदस्यले मात्र भित्र हेर्न सक्छन्।'),
        findsOneWidget);
    await _end(tester);
  });

  testWidgets('a waiting person is still waiting when the server is silent',
      (tester) async {
    final phone = MemoryLastSeenStore();
    var online = true;
    var answered = false;
    Future<http.Response> server(http.Request request) async {
      if (!online) throw http.ClientException('offline');
      final path = request.url.path;
      if (path.endsWith('/profile/me')) {
        return jsonResponse({
          'onboarding': {
            'required': true,
            'completed': true,
            'familyStatus': 'UNLINKED'
          }
        }, 200);
      }
      if (path.endsWith('/capabilities')) {
        return jsonResponse({'familyCodeJoin': true}, 200);
      }
      if (path.endsWith('/family-code-join/me')) {
        return jsonResponse({
          'items': answered ? [] : [_waiting()]
        }, 200);
      }
      return jsonResponse({}, 404);
    }

    Future<void> open() async {
      await pumpSmall(
          tester,
          PersonalProfileGate(
              api: _api(server, lastSeen: phone),
              onSignOut: () async {},
              content: (_, __) => const Scaffold(body: Text('HOME'))),
          language: 'en',
          dark: false);
      await _settle(tester);
    }

    await open();
    expect(find.byType(HalfApprovedShell), findsOneWidget);
    await _end(tester);

    // The next day, with no internet.
    online = false;
    await open();
    expect(find.byType(HalfApprovedShell), findsOneWidget);
    final shell =
        tester.widget<HalfApprovedShell>(find.byType(HalfApprovedShell));
    expect(shell.initialRequest.needsOneMoreAdmin, isTrue);
    expect(shell.initialRequest.requesterFirstName(nepali: false), 'Kiran');
    expect(shell.initialTab, AppTab.tree);
    await _end(tester);

    // The server says nothing waits any more: the copy goes with it.
    online = true;
    answered = true;
    await open();
    expect(find.byType(HalfApprovedShell), findsNothing);
    await _end(tester);
    online = false;
    await open();
    expect(find.byType(HalfApprovedShell), findsNothing);
    await _end(tester);
  });
}
