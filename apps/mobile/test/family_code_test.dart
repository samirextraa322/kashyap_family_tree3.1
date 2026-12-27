import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/family_code.dart';

import 'native_session_test.dart' show jsonResponse;

const code = 'ABCD-2345';

class Server {
  Server({this.supported = true, this.personId});

  final bool supported;
  final String? personId;
  final List<http.Request> requests = [];
  final Map<String, Completer<http.Response>> slowSearches = {};
  List<String> found = [];
  http.Response Function()? createCode;
  http.Response Function()? redeem;
  List<Map<String, dynamic>> codes = [];

  List<http.Request> to(String path) =>
      requests.where((r) => r.url.path == path).toList();

  static Map<String, dynamic> person(String id, String name) => {
        'id': id,
        'primaryNameNepali': name,
        'primaryNameEnglish': name,
        'gender': 'MALE',
        'livingStatus': 'LIVING',
      };

  http.Response results(List<String> names) => jsonResponse({
        'items': [for (final name in names) person(name, name)]
      });

  late final GenealogyApiService api = () {
    final api = GenealogyApiService(client: MockClient((request) async {
      requests.add(request);
      switch (request.url.path) {
        case '/capabilities':
          return jsonResponse({'familyCodes': supported});
        case '/profile/me':
          return jsonResponse({'personId': personId, 'person': null});
        case '/genealogy/link-requests':
          return jsonResponse({'incoming': [], 'outgoing': []});
        case '/genealogy/search':
          final query = request.url.queryParameters['query']!;
          final slow = slowSearches[query];
          return slow == null ? results(found) : await slow.future;
        case '/genealogy/family-codes/redeem':
          return redeem?.call() ?? jsonResponse({'redeemed': true});
        case '/genealogy/family-codes':
          if (createCode != null) return createCode!();
          const made = {
            'id': 'code-1',
            'expiresAt': '2099-01-07T06:00:00.000Z',
            'useCount': 0,
          };
          codes = [made];
          return jsonResponse({...made, 'code': code}, 201);
        case '/genealogy/family-codes/mine':
          return jsonResponse({'items': codes});
        case '/auth/access-invites/mine':
          return jsonResponse({'items': [], 'nextCursor': null});
      }
      if (request.url.path.endsWith('/revoke')) {
        codes = [];
        return jsonResponse({'revoked': true});
      }
      return jsonResponse({'message': 'Raw server text'}, 404);
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    return api;
  }();
}

Future<void> show(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(MaterialApp(home: home));
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, String key) async {
  final button = find.byKey(Key(key));
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

const input = Key('family-code-input');
const search = Key('link-search');

void main() {
  test('finds the code inside a pasted message', () {
    expect(familyCodeIn('Type this code: abcd-2345 then search'), code);
    expect(familyCodeIn('no code here'), isNull);
    expect(familyCodeIn('XABCD-2345'), isNull);
  });

  group('new member step', () {
    Widget step(Server server, {bool linked = false}) =>
        FamilyStep(api: server.api, canAddChild: linked, onDone: () {});

    testWidgets('a code opens the parent form with a clear success',
        (tester) async {
      final server = Server();
      await show(tester, step(server));
      await tester.enterText(find.byKey(input), 'abcd 2345');
      await press(tester, 'family-code-use');
      final sent = server.to('/genealogy/family-codes/redeem').single;
      expect(jsonDecode(sent.body), {'code': 'abcd 2345'});
      expect(find.byType(LinkRequestCreateScreen), findsOneWidget);
      expect(find.textContaining('Family code accepted'), findsOneWidget);
    });

    testWidgets('paste takes the code out of the whole message',
        (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => call.method == 'Clipboard.getData'
              ? {'text': 'Our family code: abcd-2345. Come in.'}
              : null);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await show(tester, step(Server()));
      await press(tester, 'family-code-paste');
      expect(tester.widget<TextField>(find.byKey(input)).controller!.text, code);
    });

    testWidgets('a bad code says so in plain words and stays', (tester) async {
      final server = Server()
        ..redeem = () => jsonResponse(
            {'errorCode': 'FAMILY_CODE_INVALID', 'message': 'Raw'}, 404);
      await show(tester, step(server));
      await tester.enterText(find.byKey(input), 'ABC');
      await press(tester, 'family-code-use');
      expect(server.to('/genealogy/family-codes/redeem'), isEmpty);
      await tester.enterText(find.byKey(input), code);
      await press(tester, 'family-code-use');
      expect(find.textContaining('This family code did not work'), findsOneWidget);
      expect(find.textContaining('Raw'), findsNothing);
      expect(find.byType(LinkRequestCreateScreen), findsNothing);
    });

    testWidgets('no code box for a server without codes or a linked member',
        (tester) async {
      await show(tester, step(Server(supported: false)));
      expect(find.byKey(input), findsNothing);
      await show(tester, const SizedBox());
      await show(tester, step(Server(personId: 'me'), linked: true));
      expect(find.byKey(input), findsNothing);
    });
  });

  testWidgets('Family connections offers the box only to an unlinked member',
      (tester) async {
    await show(tester, LinkRequestsScreen(api: Server().api));
    expect(find.byKey(input), findsOneWidget);
    await show(tester, const SizedBox());
    await show(tester, LinkRequestsScreen(api: Server(personId: 'me').api));
    expect(find.byKey(input), findsNothing);
    expect(find.text('Connect with a family code'), findsOneWidget);
  });

  group('search', () {
    Widget page(Server server) =>
        LinkRequestCreateScreen(api: server.api, ownPersonId: server.personId);
    List<String> asked(Server server) => [
          for (final r in server.to('/genealogy/search'))
            r.url.queryParameters['query']!
        ];
    const pause = Duration(milliseconds: 450);

    testWidgets('runs by itself from two letters, once typing pauses',
        (tester) async {
      final server = Server()..found = ['Ram Test'];
      await show(tester, page(server));
      await tester.enterText(find.byKey(search), 'R');
      await tester.pump(pause);
      expect(asked(server), isEmpty);
      await tester.enterText(find.byKey(search), 'Ra');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(find.byKey(search), 'Ram');
      await tester.pump(pause);
      await tester.pumpAndSettle();
      expect(asked(server), ['Ram']);
      expect(find.byKey(const Key('link-person-Ram Test')), findsOneWidget);
    });

    testWidgets('ignores a late answer to earlier letters', (tester) async {
      final server = Server()..found = ['Sita New'];
      final late = Completer<http.Response>();
      server.slowSearches['Ra'] = late;
      await show(tester, page(server));
      await tester.enterText(find.byKey(search), 'Ra');
      await tester.pump(pause);
      await tester.enterText(find.byKey(search), 'Sita');
      late.complete(server.results(['Ram Late']));
      await tester.pump();
      expect(find.byKey(const Key('link-person-Ram Late')), findsNothing);
      await tester.pump(pause);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('link-person-Sita New')), findsOneWidget);
    });

    testWidgets('an unlinked member who finds nobody can enter a code',
        (tester) async {
      final server = Server();
      server.redeem = () {
        server.found = ['Hari Test'];
        return jsonResponse({'redeemed': true});
      };
      await show(tester, page(server));
      await tester.enterText(find.byKey(search), 'Hari');
      await tester.pump(pause);
      await tester.pumpAndSettle();
      expect(find.textContaining('Ask a relative'), findsOneWidget);
      expect(find.textContaining('Refine'), findsNothing);
      await press(tester, 'link-enter-code');
      await tester.enterText(find.byKey(input), code);
      await press(tester, 'family-code-use');
      expect(find.byKey(const Key('link-person-Hari Test')), findsOneWidget);
      expect(find.textContaining('Family code accepted'), findsOneWidget);
    });

    testWidgets('a member of another tree can connect with a code',
        (tester) async {
      final server = Server(personId: 'me');
      server.redeem = () {
        server.found = ['Hari Test'];
        return jsonResponse({'redeemed': true});
      };
      await show(tester, page(server));
      expect(find.text('Connect with a family code'), findsOneWidget);
      await tester.enterText(find.byKey(search), 'Hari');
      await tester.pump(pause);
      await tester.pumpAndSettle();
      expect(find.textContaining('Ask a relative'), findsOneWidget);
      await press(tester, 'link-enter-code');
      await tester.enterText(find.byKey(input), code);
      await press(tester, 'family-code-use');
      expect(find.byKey(const Key('link-person-Hari Test')), findsOneWidget);
      expect(find.byKey(const Key('link-enter-code')), findsNothing);
    });

    testWidgets('nothing about codes on a server without them',
        (tester) async {
      final server = Server(personId: 'me', supported: false);
      await show(tester, page(server));
      await tester.enterText(find.byKey(search), 'Hari');
      await tester.pump(pause);
      await tester.pumpAndSettle();
      expect(find.textContaining('Refine the name'), findsOneWidget);
      expect(find.byKey(const Key('link-enter-code')), findsNothing);
    });

    testWidgets('the family search offers a code when nobody is found, and '
        'someone found by code opens the link request', (tester) async {
      final server = Server(personId: 'me');
      server.redeem = () {
        server.found = ['Hari Test'];
        return jsonResponse({'redeemed': true});
      };
      await show(tester, PersonSearchScreen(apiService: server.api));
      await tester.tap(find.byKey(const ValueKey('home-search-button')));
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('family-search-query'));
      await tester.enterText(field, 'Hari');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await press(tester, 'link-enter-code');
      await tester.enterText(find.byKey(input), code);
      await press(tester, 'family-code-use');
      expect(find.byType(LinkRequestCreateScreen), findsOneWidget);
      expect(find.byKey(const Key('link-person-Hari Test')), findsOneWidget);
    });
  });

  group('invite page', () {
    late List<String> shared;

    setUp(() {
      shared = [];
      TestWidgetsFlutterBinding.ensureInitialized()
          .defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, (call) async {
        shared.add((call.arguments as Map)['text'] as String);
        return true;
      });
    });

    Widget page(Server server) =>
        AccessInviteScreen(api: server.api, inviterName: 'Hari Test');

    testWidgets('sharing makes one code and sends it with the message',
        (tester) async {
      final server = Server(personId: 'me');
      await show(tester, page(server));
      await press(tester, 'access-invite-share');
      await press(tester, 'access-invite-share');
      expect(shared, hasLength(2));
      expect(shared.first, contains(code));
      expect(shared.first, contains('Family code'));
      expect(server.to('/genealogy/family-codes'), hasLength(1));
      expect(find.byKey(const Key('family-code-made')), findsOneWidget);
    });

    testWidgets('nothing is shared when the code cannot be made; retry works',
        (tester) async {
      var fail = true;
      final server = Server(personId: 'me');
      server.createCode = () => fail
          ? jsonResponse({'message': 'Raw server text'}, 500)
          : jsonResponse({
              'id': 'code-1',
              'code': code,
              'expiresAt': '2099-01-07T06:00:00.000Z',
              'useCount': 0
            }, 201);
      await show(tester, page(server));
      await press(tester, 'access-invite-share');
      expect(shared, isEmpty);
      expect(find.textContaining('nothing was shared'), findsOneWidget);
      expect(find.textContaining('Raw server text'), findsNothing);
      fail = false;
      await press(tester, 'access-invite-share');
      expect(shared.single, contains(code));
    });

    testWidgets('someone who may not make a code shares without one',
        (tester) async {
      final server = Server(personId: 'me')
        ..createCode =
            () => jsonResponse({'code': 'MINOR_NOT_ALLOWED'}, 403);
      await show(tester, page(server));
      await press(tester, 'access-invite-share');
      expect(shared.single, isNot(contains('code')));
      expect(find.text('My family codes'), findsNothing);
      for (final other in [Server(), Server(supported: false, personId: 'me')]) {
        await show(tester, const SizedBox());
        await show(tester, page(other));
        await press(tester, 'access-invite-share');
        expect(other.to('/genealogy/family-codes'), isEmpty);
        expect(find.text('My family codes'), findsNothing);
      }
    });

    testWidgets('lists codes with expiry and cancels one after asking',
        (tester) async {
      final server = Server(personId: 'me')
        ..codes = [
          {
            'id': 'code-9',
            'expiresAt': '2027-01-07T06:00:00.000Z',
            'useCount': 2
          }
        ];
      await show(tester, page(server));
      await tester.scrollUntilVisible(
          find.byKey(const Key('family-code-cancel-code-9')), 200,
          scrollable: find.byType(Scrollable).first);
      // The last day as the rest of the app writes dates, BS first.
      expect(find.text('Works until 23 Poush 2083 BS · 7 Jan 2027'),
          findsOneWidget);
      expect(find.text('Used 2 times'), findsOneWidget);
      await press(tester, 'family-code-cancel-code-9');
      expect(server.to('/genealogy/family-codes/code-9/revoke'), isEmpty);
      await press(tester, 'family-code-cancel-confirm');
      expect(server.to('/genealogy/family-codes/code-9/revoke'), hasLength(1));
      expect(find.byKey(const Key('family-code-cancel-code-9')), findsNothing);
    });
  });
}
