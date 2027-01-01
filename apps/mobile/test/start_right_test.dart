import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/claim_profile_screen.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/my_requests_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/start/ask_to_be_added_screen.dart';
import 'package:kashyap_mobile/screens/start/waiting_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:kashyap_mobile/widgets/newcomer_home.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';

Map<String, dynamic> item(String kind, String state,
        {String who = 'ADMIN',
        bool adminToo = false,
        Map<String, String>? name,
        Map<String, dynamic>? asked}) =>
    {
      'id': 'request-1',
      'kind': kind,
      'state': state,
      'since': '2026-12-20T06:00:00.000Z',
      'who': who,
      'adminToo': adminToo,
      if (name != null) 'name': name,
      if (asked != null) 'asked': asked,
    };

Map<String, dynamic> found(String id, String name, {bool claimed = false}) => {
      'id': id,
      'primaryNameNepali': name,
      'primaryNameEnglish': name,
      'gender': 'MALE',
      'livingStatus': 'LIVING',
      'isClaimed': claimed,
    };

/// Answers the reads; every write is kept in [posts].
class Server {
  Server({this.items = const [], this.people = const []});
  List<Map<String, dynamic>> items;
  List<Map<String, dynamic>> people;
  final posts = <(String, Map<String, dynamic>)>[];
  http.Response? Function(http.Request)? on;
  LastSeenStore lastSeen = MemoryLastSeenStore();
  MemorySignInDraftStore draft = MemorySignInDraftStore();

  GenealogyApiService api({bool signedIn = true}) {
    final api = GenealogyApiService(
        lastSeenStore: lastSeen,
        signInDraftStore: draft,
        client: MockClient((request) async {
          final special = on?.call(request);
          if (special != null) return special;
          if (request.method != 'GET') {
            posts.add((
              request.url.path,
              request.body.isEmpty
                  ? {}
                  : jsonDecode(request.body) as Map<String, dynamic>
            ));
            return jsonResponse({'id': 'request-1'});
          }
          return switch (request.url.path) {
            '/newcomers/waiting' => jsonResponse({'items': items}),
            '/profile/me' => jsonResponse({
                'personId': null,
                'personalProfile': {
                  'fullName': 'Sarita Test',
                  'nameLanguage': 'en',
                  'birthDate': {'calendar': 'AD', 'value': '1998-04-02'},
                },
              }),
            '/genealogy/search' => jsonResponse({'items': people}),
            _ => jsonResponse({'message': 'Raw server text'}, 403),
          };
        }));
    if (signedIn) {
      // The saved drafts belong to the account named in the token.
      final claims = base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1'})));
      api.setAuthToken('x.$claims.y');
    }
    addTearDown(api.dispose);
    return api;
  }
}

Future<void> show(WidgetTester tester, Widget page) async {
  // Tall enough that whole forms are built.
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(600, 2000);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: page));
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);

  group('ask to be added', () {
    testWidgets('Find yourself with no match offers it', (tester) async {
      final api = Server().api();
      await show(tester,
          PersonSearchScreen(apiService: api, findFamilyOnOpen: true, canFindFamily: true));
      await tester.enterText(
          find.byKey(const Key('family-search-query')), 'Nobody');
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('family-search-ask')));
      expect(find.byType(AskToBeAddedScreen), findsOneWidget);
    });

    testWidgets('it needs somebody named, then sends the parents', (tester) async {
      final server = Server();
      await show(tester, AskToBeAddedScreen(api: server.api()));
      await press(tester, find.byKey(const Key('ask-send')));
      expect(find.textContaining('Choose one relative'), findsOneWidget);
      expect(server.posts, isEmpty);
      await tester.enterText(find.byKey(const Key('ask-father')), 'Hari Test');
      await press(tester, find.byKey(const Key('ask-send')));
      expect(server.posts.single.$1, '/newcomers/ask');
      expect(server.posts.single.$2, {'fatherName': 'Hari Test'});
    });

    testWidgets('a relative with the app can be asked; what was typed is kept',
        (tester) async {
      final server =
          Server(people: [found('relative-1', 'Ram Test', claimed: true)]);
      final api = server.api();
      await show(tester, AskToBeAddedScreen(api: api));
      await tester.enterText(find.byKey(const Key('ask-search')), 'Ram');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await press(tester, find.byKey(const Key('ask-person-relative-1')));
      expect(find.byKey(const Key('ask-them')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('ask-mother')), 'Gita Test');
      await tester.pumpAndSettle();
      // The app was closed.
      await tester.pumpWidget(const SizedBox());
      await show(tester, AskToBeAddedScreen(api: api));
      expect(find.text('Ram Test'), findsOneWidget);
      expect(find.text('Gita Test'), findsOneWidget);
    });
  });

  group('waiting', () {
    testWidgets('says who can answer and since when, and lets it be taken back',
        (tester) async {
      final server = Server(items: [
        item('LINK', 'WAITING',
            who: 'RELATIVE', adminToo: true, name: {'en': 'Hari Test'})
      ]);
      await show(tester, WaitingScreen(api: server.api()));
      expect(find.text('You asked Hari Test'), findsOneWidget);
      expect(find.textContaining('Who can say yes: Hari Test'),
          findsOneWidget);
      expect(find.textContaining('The family admins have been told'),
          findsOneWidget);
      String? shared;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          shared = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      await press(tester, find.byKey(const Key('waiting-tell')));
      expect(shared, isNot(contains('Hari')));
      await press(tester, find.byKey(const Key('waiting-take-back')));
      await press(tester, find.byKey(const Key('waiting-take-back-yes')));
      expect(server.posts.single.$1,
          '/genealogy/link-requests/request-1/withdraw');
    });

    testWidgets('a refusal says what to do next and names nobody',
        (tester) async {
      final server = Server(items: [item('LINK', 'REFUSED', who: 'RELATIVE')]);
      await show(tester, WaitingScreen(api: server.api()));
      expect(find.textContaining('was not accepted'), findsOneWidget);
      expect(find.byKey(const Key('waiting-take-back')), findsNothing);
      expect(find.byKey(const Key('waiting-again')), findsOneWidget);
    });

    testWidgets('Home while waiting has the date, calendar, profile and no names',
        (tester) async {
      var calendar = 0;
      final server = Server(items: [
        item('LINK', 'WAITING', who: 'RELATIVE', name: {'en': 'Hari Test'})
      ]);
      await show(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child: NewcomerHome(
                      api: server.api(),
                      onCalendar: () => calendar++,
                      onProfile: () {}))));
      expect(find.byKey(const Key('newcomer-today')), findsOneWidget);
      expect(find.byKey(const Key('newcomer-profile')), findsOneWidget);
      expect(find.byKey(const Key('newcomer-what')), findsOneWidget);
      expect(find.textContaining('Hari'), findsNothing);
      await press(tester, find.byKey(const Key('newcomer-calendar')));
      expect(calendar, 1);
      await press(tester, find.byKey(const Key('newcomer-asked')));
      expect(find.byType(WaitingScreen), findsOneWidget);
    });

    testWidgets('after joining, a wrong person can be reported', (tester) async {
      await show(tester, MyRequestsScreen(api: Server().api()));
      expect(find.text('I am joined to the wrong person'), findsOneWidget);
    });
  });

  group('closing the app in the middle', () {
    testWidgets('onboarding opens on the same step', (tester) async {
      final api = Server().api();
      Widget page() => PersonalProfileOnboarding(
          api: api,
          profile: const {},
          onCompleted: (_) {},
          onSignOut: () async {});
      await show(tester, page());
      await tester.enterText(
          find.byKey(const Key('onboarding-name')), 'Sarita Test');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('onboarding-name')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await show(tester, page());
      expect(find.byKey(const Key('onboarding-name')), findsNothing);
    });

    testWidgets('“this is me” keeps what was written', (tester) async {
      final api = Server().api();
      Widget page() => ClaimProfileScreen(
          personId: 'person-1', personName: 'Sarita Test', apiService: api);
      await show(tester, page());
      await tester.enterText(find.byType(TextField).first, 'I am the daughter');
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await show(tester, page());
      expect(find.text('I am the daughter'), findsOneWidget);
    });

    testWidgets('asking a relative keeps the name typed', (tester) async {
      final api = Server().api();
      Widget page() => LinkRequestCreateScreen(api: api, ownPersonId: null);
      await show(tester, page());
      await tester.enterText(find.byKey(const Key('link-search')), 'Hari');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
      await show(tester, page());
      expect(find.text('Hari'), findsOneWidget);
    });
  });

  group('signing in', () {
    Server server({int verify = 401, String? code}) => Server()
      ..on = (request) {
        if (request.url.path == '/auth/email/request') {
          return jsonResponse({'otpSessionId': 'session-1'});
        }
        if (request.url.path == '/auth/email/native/verify') {
          return jsonResponse({'errorCode': code}, verify);
        }
        return null;
      };

    Widget page(GenealogyApiService api) => SignInScreen(
        apiService: api, passwordSignIn: true, onSignedIn: () {});

    Future<void> toCode(WidgetTester tester, GenealogyApiService api) async {
      await show(tester, page(api));
      await press(tester, find.text('Forgot password?'));
      await tester.enterText(
          find.byKey(const Key('sign-in-email')), 'sarita@example.test');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
    }

    Future<void> tryCode(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('sign-in-code')), '123456');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    testWidgets('a wrong code, then a closed one after five', (tester) async {
      final api = server().api(signedIn: false);
      await toCode(tester, api);
      await tryCode(tester);
      expect(find.textContaining('That code is not right'), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        await tryCode(tester);
      }
      expect(find.textContaining('Five wrong tries'), findsOneWidget);
      // The way on is named: a new code, not a relative who cannot help.
      expect(find.textContaining('Press “Resend code”'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('too old and too many say so', (tester) async {
      final old = server(verify: 400, code: 'OTP_EXPIRED').api(signedIn: false);
      await toCode(tester, old);
      await tryCode(tester);
      expect(find.textContaining('too old'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      final many =
          server(verify: 400, code: 'RATE_LIMIT_EXCEEDED').api(signedIn: false);
      await toCode(tester, many);
      await tryCode(tester);
      expect(find.textContaining('Wait an hour'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('reopening goes back to the code, with the wait still running',
        (tester) async {
      final s = server();
      final api = s.api(signedIn: false);
      await toCode(tester, api);
      expect(s.draft.value, isNot(contains('123456')));
      await tester.pumpWidget(const SizedBox());
      await show(tester, page(api));
      expect(find.byKey(const Key('sign-in-code')), findsOneWidget);
      expect(find.textContaining('Resend in'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  for (final look in looks) {
    testWidgets('pictures, 320 px with 2x text, ${look.name}', (tester) async {
      Future<void> shoot(Widget page, String name, {double height = 1500}) async {
        await pumpSmall(tester, page,
            language: look.language, dark: look.dark, height: height);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: name);
        await picture(tester, '$name-${look.name}');
        await tester.pumpWidget(const SizedBox());
      }

      final server = Server(items: [
        item('LINK', 'WAITING',
            who: 'RELATIVE',
            adminToo: true,
            name: {'en': 'Hari Test', 'ne': 'हरि परीक्षण'}),
        item('ADD_ME', 'WAITING', asked: {'fatherName': 'Hari Test'}),
        item('CLAIM', 'REFUSED'),
      ], people: [found('relative-1', 'Ram Test', claimed: true)]);
      final api = server.api();
      await shoot(WaitingScreen(api: api), 'waiting', height: 2400);
      await shoot(AskToBeAddedScreen(api: api), 'ask', height: 2200);
      await shoot(
          Scaffold(
              body: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: NewcomerHome(
                      api: api, onCalendar: () {}, onProfile: () {}))),
          'home-waiting',
          height: 1600);
      await shoot(
          PersonSearchScreen(
              apiService: Server().api(),
              findFamilyOnOpen: true,
              canFindFamily: true),
          'find',
          height: 1400);
    });
  }
}
