import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/calendar_event_card.dart';
import 'package:kashyap_mobile/screens/community/community_audience.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/screens/home_cards.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/join_invitation.dart';
import 'package:kashyap_mobile/services/post_audience.dart';
import 'package:kashyap_mobile/widgets/newcomer_question.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

/// Made-up people only.
final token = 'Ab_-${'x' * 39}';
final link = 'https://join.example.test/join#$token';
final session =
    'h.${base64Url.encode(utf8.encode(json.encode({'sub': 'u-1'})))}.s';

Map<String, Object?> person(String id, String ne, String en) => {
      'id': id,
      'primaryNameNepali': ne,
      'primaryNameEnglish': en,
      'gender': 'OTHER',
      'livingStatus': 'LIVING',
      'isClaimed': false,
      'parents': [],
      'spouses': [],
      'children': [],
    };

class Server {
  Server({this.signedIn = true});

  final bool signedIn;
  final requests = <http.Request>[];
  String? personId;
  bool relativeInvites = true;

  /// What a stranger gets from the invitations route: 401 while on.
  int stranger = 401;
  bool qr = false;
  bool solo = false;
  String? avatar;
  List<Map<String, Object?>> codes = [];
  Completer<void>? slowCapabilities;

  int to(String path) =>
      requests.where((r) => r.url.path == path).length;

  late final GenealogyApiService api = () {
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        joinInvitationStore: MemoryJoinInvitationStore(),
        client: MockClient(_answer));
    if (signedIn) api.setAuthToken(session);
    addTearDown(api.dispose);
    return api;
  }();

  Future<http.Response> _answer(http.Request request) async {
    requests.add(request);
    final path = request.url.path;
    if (path == '/relative-invitations' &&
        !request.headers.containsKey('Authorization')) {
      return jsonResponse({}, stranger);
    }
    switch (path) {
      case '/auth/email/request':
        return jsonResponse({'otpSessionId': 'fictional-otp'});
      case '/qr-join':
        return jsonResponse({'on': qr});
      case '/capabilities':
        await slowCapabilities?.future;
        return jsonResponse({
          'relativeInvites': relativeInvites,
          'familyCodes': true,
        });
      case '/profile/me':
        return jsonResponse({
          'id': 'u-1',
          'personId': personId,
          if (personId != null)
            'person': person('me', 'आशा काल्पनिक', 'Asha Fictional'),
          'avatarAssetId': avatar,
          'personalProfile': {'fullName': 'Asha Fictional'},
        });
      case '/families/mine':
        return jsonResponse({
          'canStartFamily': false,
          'families': [
            {
              'familyId': 'f-1',
              'role': 'OWNER',
              'isActive': true,
              'personId': 'me',
              'memberCount': solo ? 1 : 4,
              'additionsCountAtOnce': solo,
            }
          ],
        });
      case '/genealogy/people/me':
        return jsonResponse({
          ...person('me', 'आशा काल्पनिक', 'Asha Fictional'),
          'children': [
            {
              'targetPersonId': 'sita',
              'relationshipType': 'CHILD',
              'person': person('sita', 'सीता काल्पनिक', 'Sita Fictional'),
            }
          ],
        });
      case '/relative-invitations':
        return jsonResponse({
          'relatives': [
            {
              'personId': 'sita',
              'relation': 'CHILD',
              'nameNe': 'सीता काल्पनिक',
              'nameEn': 'Sita Fictional',
            }
          ],
          'replies': [],
        });
      case '/genealogy/link-requests':
        return jsonResponse({'incoming': [], 'outgoing': []});
      case '/claims/mine':
        return jsonResponse({
          'items': [
            {'status': 'PENDING_TIER1'}
          ]
        });
      case '/genealogy/family-codes/mine':
        return jsonResponse({'items': codes});
      case '/genealogy/family-codes':
        final made = {
          'id': 'new',
          'createdAt': '2026-12-27T00:00:00.000Z',
          'expiresAt': '2099-01-01T00:00:00.000Z',
          'useCount': 0,
          'maxUses': 20,
        };
        codes = [made, ...codes];
        return jsonResponse({...made, 'code': 'ABCD-EFGH'}, 201);
      case '/notifications/push-registration':
        return jsonResponse({'registration': null});
    }
    return jsonResponse({'message': 'Not here'}, 404);
  }
}

Future<void> show(WidgetTester tester, Widget home,
    {String language = 'en', double height = 1800}) async {
  tester.view.physicalSize = Size(400, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await pumpSmall(tester, home,
      language: language, dark: false, width: 400, height: height, scale: 1);
  await tester.pumpAndSettle();
}

Finder key(String value) => find.byKey(Key(value));

Future<void> press(WidgetTester tester, String value) async {
  await tester.ensureVisible(key(value));
  await tester.pumpAndSettle();
  await tester.tap(key(value));
  await tester.pumpAndSettle();
}

Widget signIn(Server server) => SignInScreen(
    apiService: server.api, passwordSignIn: true, onSignedIn: () {});

Widget dashboard(Server server,
        {Future<bool> Function()? onEnableAlerts, bool sliver = true}) =>
    Scaffold(body: Builder(builder: (context) {
      final home = HomeDashboard(
            api: server.api,
            directory: const [],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {},
            onFindFamily: () {},
            useSliverList: sliver,
            treeGapStore: MemoryTreeGapDismissalStore(),
            onEnableAlerts: onEnableAlerts);
      return sliver ? home : SingleChildScrollView(child: home);
    }));

Widget hero(String title) => Scaffold(
        body: HomeHeroCard(
      label: 'Tomorrow',
      title: title,
      date: const Text('12'),
      lines: const ['Fictional hall'],
      button: const SizedBox.shrink(),
    ));

void main() {
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('1: who sees it', () {
    testWidgets('a post reaches the family, not the whole app', (tester) async {
      final server = Server();
      await show(
          tester,
          Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => chooseAudience(context,
                          api: server.api, current: PostAudience.relatives),
                      child: const Text('go')))));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('Everyone in my family'), findsOneWidget);
      expect(find.text('All members of your family'), findsOneWidget);
      expect(find.textContaining('the app'), findsNothing);
    });

    testWidgets('an event says the same', (tester) async {
      await show(
          tester,
          Scaffold(
              body: Builder(
                  builder: (context) => Column(children: [
                        Text(calendarAudienceText(context, 'COMMUNITY')),
                        Text(calendarAudienceText(context, 'PUBLIC')),
                      ]))));
      expect(find.text('Everyone in the family'), findsNWidgets(2));
    });
  });

  group('3: details while an invitation waits', () {
    testWidgets('says the invitation comes next, and nothing that says otherwise',
        (tester) async {
      final server = Server();
      server.api.joinInvitation.accept(link);
      await show(
          tester,
          PersonalProfileOnboarding(
              api: server.api,
              profile: const {},
              onCompleted: (_) {},
              onSignOut: () async {}));
      expect(key('onboarding-invited'), findsOneWidget);
      await tester.enterText(
          find.descendant(
              of: key('onboarding-name'), matching: find.byType(TextField)),
          'Asha Fictional');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(key('onboarding-invited'), findsOneWidget);
      expect(find.textContaining('Someone in the family confirms'),
          findsNothing);
    });
  });

  group('4: a new phone with an invitation', () {
    testWidgets('opens at making an account, which asks for the code',
        (tester) async {
      final server = Server(signedIn: false);
      server.api.joinInvitation.accept(link);
      await show(tester, signIn(server));
      expect(find.text('Create an account'), findsOneWidget);
      expect(find.text('I already have an account'), findsOneWidget);
      expect(key('sign-in-password'), findsNothing);
      await tester.enterText(key('sign-in-email'), 'new@example.test');
      await press(tester, 'sign-in-submit');
      expect(server.to('/auth/email/request'), 1);
      expect(key('sign-in-code'), findsOneWidget);
    });

    testWidgets('"I already have an account" goes to the password and stays',
        (tester) async {
      final server = Server(signedIn: false);
      server.api.joinInvitation.accept(link);
      await show(tester, signIn(server));
      await press(tester, 'sign-in-back-to-password');
      expect(key('sign-in-password'), findsOneWidget);
      // The same link opened again does not move them.
      server.api.joinInvitation.accept(link);
      await tester.pumpAndSettle();
      expect(key('sign-in-password'), findsOneWidget);
    });

    testWidgets('a phone somebody has used opens as before', (tester) async {
      await SharedPreferencesAsync().setBool('has_signed_in_before', true);
      final server = Server(signedIn: false);
      server.api.joinInvitation.accept(link);
      await show(tester, signIn(server));
      expect(key('sign-in-password'), findsOneWidget);
    });

    testWidgets('without an invitation nothing changes', (tester) async {
      await show(tester, signIn(Server(signedIn: false)));
      expect(key('sign-in-password'), findsOneWidget);
    });

    testWidgets('being signed in is remembered', (tester) async {
      final server = Server(signedIn: false);
      await tester.pumpWidget(
          KashyapApp(apiService: server.api, initialToken: session));
      await tester.pump();
      expect(await SharedPreferencesAsync().getBool('has_signed_in_before'),
          isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 90));
    });
  });

  group('5: pasting the link before signing in', () {
    testWidgets('the row follows the invitations switch, not the QR one',
        (tester) async {
      await show(tester, signIn(Server(signedIn: false)));
      expect(key('sign-in-have-link'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await show(
          tester,
          signIn(Server(signedIn: false)
            ..stranger = 404
            ..qr = true));
      expect(key('sign-in-scan-qr'), findsOneWidget);
      expect(key('sign-in-have-link'), findsNothing);
    });

    testWidgets('reads the clipboard only when asked, and takes a whole message',
        (tester) async {
      var reads = 0;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          reads++;
          return {'text': 'Namaste!\n$link\nHari'};
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await SharedPreferencesAsync().setBool('has_signed_in_before', true);
      final server = Server(signedIn: false);
      await show(tester, signIn(server));
      await press(tester, 'sign-in-have-link');
      expect(reads, 0);
      await tester.enterText(key('sign-in-link-input'), 'ABCD-2345');
      await press(tester, 'sign-in-link-open');
      expect(key('sign-in-link-error'), findsOneWidget);
      expect(server.api.joinInvitation.token, isNull);
      expect(reads, 0);
      await press(tester, 'sign-in-link-paste');
      expect(reads, 1);
      await press(tester, 'sign-in-link-open');
      expect(server.api.joinInvitation.token, token);
      expect(key('sign-in-invited'), findsOneWidget);
      expect(key('sign-in-have-link'), findsNothing);
    });
  });

  group('6: the next step for somebody alone', () {
    Future<void> home(WidgetTester tester, {required bool solo}) async {
      final server = Server()
        ..personId = 'me'
        ..solo = solo;
      await show(tester, dashboard(server));
    }

    testWidgets('solo family always shows Grow your tree with invite above photo',
        (tester) async {
      await home(tester, solo: true);
      expect(find.byKey(const ValueKey('home-card-of-day-grow')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-grow-invite')), findsOneWidget);
      expect(find.text('Add your photo'), findsOneWidget);
      expect(
          tester.getTopLeft(find.byKey(const ValueKey('home-grow-invite'))).dy,
          lessThan(tester.getTopLeft(find.text('Add your photo')).dy));
    });

    testWidgets('bigger family keeps combined Grow your tree card below Family news',
        (tester) async {
      await home(tester, solo: false);
      expect(find.byKey(const ValueKey('home-card-of-day-grow')), findsOneWidget);
      expect(find.text('Add your photo'), findsOneWidget);
      expect(
          tester.getTopLeft(find.byKey(const ValueKey('home-card-of-day-grow'))).dy,
          greaterThan(tester.getTopLeft(find.byKey(const ValueKey('home-feed-top'))).dy));
    });
  });

  group('7: turning alerts on while waiting', () {
    testWidgets('is offered without a photo, and says when it worked',
        (tester) async {
      var works = false;
      await show(tester,
          dashboard(Server(), onEnableAlerts: () async => works));
      expect(key('waiting-turn-on-alerts'), findsOneWidget);
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(find.textContaining('could not be turned on'), findsOneWidget);
      expect(key('waiting-turn-on-alerts'), findsOneWidget);
      ScaffoldMessenger.of(tester.element(key('waiting-turn-on-alerts')))
          .removeCurrentSnackBar();
      works = true;
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Alerts are on'), findsOneWidget);
      expect(key('waiting-turn-on-alerts'), findsNothing);
    });
  });

  group('8: how full a family code is', () {
    Map<String, Object?> code(String id, int used, [int? max = 20]) => {
          'id': id,
          'expiresAt': '2099-01-01T00:00:00.000Z',
          'useCount': used,
          if (max != null) 'maxUses': max,
        };

    Future<Server> open(WidgetTester tester, List<Map<String, Object?>> codes,
        {String language = 'en'}) async {
      final server = Server()
        ..personId = 'me'
        ..codes = codes;
      await show(tester, AccessInviteScreen(api: server.api),
          language: language);
      return server;
    }

    testWidgets('counts against the limit', (tester) async {
      await open(tester, [code('a', 12)]);
      expect(find.text('Used 12 of 20 times'), findsOneWidget);
    });

    testWidgets('in Nepali', (tester) async {
      await open(tester, [code('a', 12)], language: 'ne');
      expect(find.text('२० मध्ये १२ पटक प्रयोग भयो'), findsOneWidget);
    });

    testWidgets('a full code says so and a new one can be made',
        (tester) async {
      final server = await open(tester, [code('a', 20)]);
      expect(find.text('This code is full. Make a new one.'), findsOneWidget);
      await press(tester, 'family-code-new-a');
      expect(
          server.requests.where((r) =>
              r.method == 'POST' && r.url.path == '/genealogy/family-codes'),
          hasLength(1));
      expect(find.text('ABCD-EFGH'), findsOneWidget);
    });

    testWidgets('an older server without the limit is shown as before',
        (tester) async {
      await open(tester, [code('a', 12, null)]);
      expect(find.text('Used 12 times'), findsOneWidget);
      expect(find.textContaining('full'), findsNothing);
    });
  });

  group('9: the question and its box', () {
    testWidgets('appear together after one question to the server',
        (tester) async {
      final server = Server()..slowCapabilities = Completer<void>();
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: InvitedQuestion(
                  api: server.api,
                  onAddMe: () {},
                  onCodeAccepted: () {},
                  onLater: () {}))));
      await tester.pump();
      expect(find.textContaining('invite you'), findsNothing);
      server.slowCapabilities!.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('invite you'), findsOneWidget);
      expect(key('family-code-input'), findsOneWidget);
      expect(server.to('/capabilities'), 1);
    });
  });

  group('10: a temple only for a puja', () {
    const temple = ValueKey('event-temple');

    testWidgets('not for any other day', (tester) async {
      await show(tester, hero('Fictional family picnic'));
      expect(find.byKey(temple), findsNothing);
    });

    testWidgets('for an event that calls itself a puja', (tester) async {
      for (final title in ['Puja', 'कुल पूजा']) {
        await show(tester, hero(title));
        expect(find.byKey(temple), findsOneWidget, reason: title);
      }
    });

    testWidgets('the signed-out Culture card shows the village',
        (tester) async {
      await show(tester, dashboard(Server(signedIn: false), sliver: false));
      final pictures = tester
          .widgetList<Image>(find.byType(Image))
          .map((image) => image.image)
          .whereType<AssetImage>()
          .map((image) => image.assetName);
      expect(pictures, contains('assets/heritage/village.webp'));
      expect(pictures, isNot(contains('assets/heritage/temple.jpg')));
    });
  });

  test('11: the big unused picture is not shipped', () {
    expect(File('pubspec.yaml').readAsStringSync(), isNot(contains('tree.png')));
  });

  group('12: plain Nepali', () {
    test('the spam folder is named in Nepali, with the mail word beside it',
        () {
      final source =
          File('lib/screens/sign_in_screen.dart').readAsStringSync();
      expect(source, contains('अनावश्यक इमेलको बाकस (Spam)'));
      expect(source, isNot(contains('स्प्याम')));
    });
  });
}
