import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/start/ask_to_be_added_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/screens/start/join_invitation_screen.dart';
import 'package:kashyap_mobile/screens/start/waiting_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/newcomer_home.dart';

import 'native_session_test.dart' show jsonResponse;
import 'start_right_test.dart' show Server, press, show;
import 'support/pictures.dart';

/// Fictional people only.
const token = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ';
const link = 'https://join.example.test/join/#$token';

/// A newcomer's server. [sees] is null for a server that does not say.
Server server({
  bool codes = true,
  bool links = true,
  bool? sees = false,
  List<Map<String, dynamic>> items = const [],
  bool newServer = true,
}) {
  final made = Server();
  made.on = (request) => switch (request.url.path) {
        '/capabilities' =>
          jsonResponse({'familyCodes': codes, 'relativeInvites': links}),
        '/newcomers/waiting' => jsonResponse({
            'items': items,
            if (newServer && sees != null) 'seesFamily': sees,
            if (newServer) 'adminAfterDays': 2,
          }),
        _ => null,
      };
  return made;
}

Map<String, dynamic> waitingItem(
        {String kind = 'LINK',
        String who = 'RELATIVE',
        Map<String, dynamic>? remind,
        Map<String, String>? name,
        Map<String, dynamic>? asked}) =>
    {
      'id': 'request-1',
      'kind': kind,
      'state': 'WAITING',
      'since': '2026-12-20T06:00:00.000Z',
      'who': who,
      if (remind != null) 'remind': remind,
      if (name != null) 'name': name,
      if (asked != null) 'asked': asked,
    };

Widget search(GenealogyApiService api) => PersonSearchScreen(
    apiService: api, findFamilyOnOpen: true, canFindFamily: true);

Widget newcomerHome(GenealogyApiService api, {VoidCallback? onFind}) =>
    Scaffold(
        body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: NewcomerHome(
                api: api,
                onFind: onFind ?? () {},
                onCalendar: () {},
                onProfile: () {})));

Finder key(String value) => find.byKey(Key(value));

void main() {
  setUpAll(loadFonts);

  group('1: did someone in your family invite you?', () {
    testWidgets('the question, one box, and the two other ways', (tester) async {
      var found = 0, later = 0;
      final s = server();
      await show(
          tester,
          FamilyStep(
              api: s.api(),
              canAddChild: false,
              onFind: () => found++,
              onDone: () => later++));
      expect(find.text('Did someone in your family invite you?'),
          findsOneWidget);
      expect(key('family-code-input'), findsOneWidget);
      expect(find.text('Add me'), findsOneWidget);
      await press(tester, key('family-step-find'));
      expect(found, 1);
      await press(tester, key('family-step-skip'));
      expect(later, 1);
    });

    testWidgets('a code goes straight on to asking', (tester) async {
      await show(tester,
          FamilyStep(api: server().api(), canAddChild: false, onDone: () {}));
      await tester.enterText(key('family-code-input'), 'ABCD-EFGH');
      await press(tester, key('family-code-use'));
      expect(find.byType(LinkRequestCreateScreen), findsOneWidget);
    });

    testWidgets('Add me that is sent leaves for Home', (tester) async {
      var done = 0;
      final s = server();
      await show(tester,
          FamilyStep(api: s.api(), canAddChild: false, onDone: () => done++));
      await press(tester, key('family-step-not-listed'));
      await tester.enterText(key('ask-father'), 'Hari Test');
      await press(tester, key('ask-send'));
      expect(done, 1);
    });

    testWidgets('a server with no codes or links is not asked about them',
        (tester) async {
      await show(
          tester,
          FamilyStep(
              api: server(codes: false, links: false).api(),
              canAddChild: false,
              onDone: () {}));
      expect(find.text('Did someone in your family invite you?'), findsNothing);
      expect(key('family-step-not-listed'), findsOneWidget);
    });

    for (final links in [true, false]) {
      testWidgets('arriving by a join link (server takes links: $links)',
          (tester) async {
        var saved = false;
        final s = server(links: links);
        final answers = s.on!;
        s.on = (request) {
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
          if (request.url.path == '/relative-invitations/open') {
            return jsonResponse({}, 404);
          }
          return answers(request);
        };
        final api = s.api();
        api.joinInvitation.accept(link);
        await show(
            tester,
            PersonalProfileGate(
                api: api,
                onSignOut: () async {},
                content: (_, __) => const Scaffold(body: Text('home'))));
        await tester.enterText(key('onboarding-name'), 'Sarita Test');
        await press(tester, key('onboarding-next'));
        await tester.enterText(key('onboarding-birth'), '1998-04-02');
        await press(tester, key('onboarding-save'));
        expect(find.byType(FamilyStep), links ? findsNothing : findsOneWidget);
        expect(find.byType(JoinInvitationScreen),
            links ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('Home asks too, and Later leaves two quiet rows',
        (tester) async {
      final s = server();
      final api = s.api();
      await show(tester, newcomerHome(api));
      expect(key('invited-question'), findsOneWidget);
      await press(tester, key('family-step-skip'));
      expect(key('invited-question'), findsNothing);
      expect(key('newcomer-invited'), findsOneWidget);
      expect(key('newcomer-ask'), findsOneWidget);
      // Remembered for the next time Home is opened.
      await tester.pumpWidget(const SizedBox());
      await show(tester, newcomerHome(api));
      expect(key('invited-question'), findsNothing);
      // And the question is one tap away.
      await press(tester, key('newcomer-invited'));
      expect(key('family-code-input'), findsOneWidget);
    });

    testWidgets('somebody who came by a link is not asked on Home',
        (tester) async {
      final api = server().api();
      api.joinInvitation.accept(link);
      await show(tester, newcomerHome(api));
      expect(key('invited-question'), findsNothing);
    });

    testWidgets('looking for my name starts with the name signed up with',
        (tester) async {
      await show(tester, search(server().api()));
      expect(
          tester.widget<TextField>(key('family-search-query')).controller!.text,
          'Sarita Test');
    });
  });

  group('2: nothing found before a family code', () {
    testWidgets('says why, and offers the three ways', (tester) async {
      await show(tester, search(server().api()));
      expect(find.textContaining('Relatives show only after a family code.'),
          findsOneWidget);
      expect(key('family-code-input'), findsOneWidget);
      expect(find.text('Ask a relative for it'), findsOneWidget);
      expect(find.text('I am not listed, add me'), findsOneWidget);
      expect(find.textContaining('Try another spelling'), findsNothing);
      await press(tester, key('family-search-ask'));
      expect(find.byType(AskToBeAddedScreen), findsOneWidget);
    });

    testWidgets('the message can be changed and carries only the first name',
        (tester) async {
      final shared = <Map>[];
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, (call) async {
        shared.add(call.arguments as Map);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, null));
      await show(tester, search(server().api()));
      await press(tester, key('ask-for-code'));
      final written =
          tester.widget<TextField>(key('ask-code-text')).controller!.text;
      expect(written, contains('This is Sarita.'));
      expect(written, isNot(contains('Sarita Test')));
      expect(written, isNot(contains('1998')));
      await tester.enterText(key('ask-code-text'), '$written Thank you.');
      await press(tester, key('ask-code-share'));
      expect(shared.single['text'], '$written Thank you.');
    });

    for (final (what, sees) in [
      ('who has used a code', true),
      ('on a server that does not say', null),
    ]) {
      testWidgets('keeps the old words for somebody $what', (tester) async {
        await show(tester, search(server(sees: sees).api()));
        expect(key('no-family-yet'), findsNothing);
        expect(find.textContaining('Try another spelling'), findsOneWidget);
      });
    }

    testWidgets('asking a relative: the same when nobody is found there',
        (tester) async {
      await show(
          tester,
          LinkRequestCreateScreen(
              api: server().api(), ownPersonId: null, query: 'Hari'));
      expect(key('no-family-yet'), findsOneWidget);
      expect(key('link-not-listed'), findsNothing);
    });
  });

  group('3: while waiting', () {
    testWidgets('says what was sent, who can say yes and what comes next',
        (tester) async {
      final s = server(items: [
        waitingItem(
            kind: 'ADD_ME',
            who: 'ADMIN',
            asked: {'fatherName': 'Hari Test', 'motherName': 'Gita Test'})
      ]);
      await show(
          tester,
          WaitingScreen(
              api: s.api(), now: () => DateTime.utc(2026, 12, 21)));
      expect(find.textContaining('Father: Hari Test'), findsOneWidget);
      expect(find.textContaining('Who can say yes: A family admin'),
          findsOneWidget);
      expect(find.textContaining('nobody answers in 2 days'), findsOneWidget);
      expect(find.text('Meanwhile'), findsOneWidget);
      expect(key('waiting-remind'), findsNothing);
    });

    testWidgets('a relative can be reminded', (tester) async {
      final s = server(items: [waitingItem(remind: {'left': 3})]);
      await show(tester, WaitingScreen(api: s.api()));
      expect(find.textContaining('Who can say yes: A relative'),
          findsOneWidget);
      await press(tester, key('waiting-remind'));
      expect(s.posts.single.$1, '/newcomers/remind');
      expect(s.posts.single.$2, {'kind': 'LINK', 'id': 'request-1'});
      expect(find.textContaining('Done.'), findsOneWidget);
    });

    for (final (remind, words) in [
      (
        {'left': 2, 'after': '2099-01-01T00:00:00.000Z'},
        'You can remind them tomorrow.'
      ),
      ({'left': 0}, 'You have reminded them three times.'),
    ]) {
      testWidgets('no button: $words', (tester) async {
        final s = server(items: [waitingItem(remind: remind)]);
        await show(tester, WaitingScreen(api: s.api()));
        expect(key('waiting-remind'), findsNothing);
        expect(find.text(words), findsOneWidget);
      });
    }

    testWidgets('an older server: no reminder and no promise of an admin',
        (tester) async {
      final s = server(newServer: false, items: [waitingItem()]);
      await show(tester, WaitingScreen(api: s.api()));
      expect(key('waiting-remind'), findsNothing);
      expect(find.textContaining('nobody answers'), findsNothing);
    });
  });

  for (final look in looks) {
    testWidgets('pictures, 320 px with 1.3x text, ${look.name}',
        (tester) async {
      Future<void> shoot(Widget page, String name,
          {double height = 800, Future<void> Function()? then}) async {
        await pumpSmall(tester, page,
            language: look.language,
            dark: look.dark,
            height: height,
            scale: 1.3);
        await tester.pumpAndSettle();
        await then?.call();
        expect(tester.takeException(), isNull, reason: name);
        await picture(tester, '$name-${look.name}');
        await tester.pumpWidget(const SizedBox());
      }

      await shoot(
          FamilyStep(
              api: server().api(),
              canAddChild: false,
              onFind: () {},
              onDone: () {}),
          'question');
      await shoot(newcomerHome(server().api()), 'home-question', height: 1100);
      final putOff = server().api();
      putOff.joinInvitation.accept(link);
      await shoot(newcomerHome(putOff), 'home-later', height: 800);
      await shoot(search(server().api()), 'search-no-code', height: 1000);
      await shoot(search(server().api()), 'ask-sheet', height: 800,
          then: () async {
        await tester.ensureVisible(key('ask-for-code'));
        await tester.pumpAndSettle();
        await tester.tap(key('ask-for-code'));
        await tester.pumpAndSettle();
      });
      await shoot(
          LinkRequestCreateScreen(
              api: server().api(), ownPersonId: null, query: 'Hari'),
          'link-no-code',
          height: 1200);
      await shoot(
          WaitingScreen(
              api: server(items: [
            waitingItem(
                name: {'en': 'Hari Test', 'ne': 'हरि परीक्षण'},
                remind: {'left': 3}),
            waitingItem(
                kind: 'ADD_ME',
                who: 'ADMIN',
                asked: {'fatherName': 'Hari Test', 'motherName': 'Gita Test'}),
          ]).api()),
          'waiting',
          height: 1800);
      await shoot(
          WaitingScreen(
              api: server(items: [
            waitingItem(remind: {'left': 0})
          ]).api()),
          'waiting-reminded-out',
          height: 1000);
    });
  }
}
