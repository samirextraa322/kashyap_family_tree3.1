import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/events/event_summary.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/person_invitation_screen.dart';
import 'package:kashyap_mobile/widgets/invite_relative.dart';
import 'package:kashyap_mobile/widgets/when_code_waits.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/home/elder_question_source.dart';
import 'package:kashyap_mobile/screens/kinship_path_sheet.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/start/ask_to_be_added_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/services/relation_to_me.dart';
import 'package:kashyap_mobile/widgets/my_gender.dart';
import 'package:kashyap_mobile/widgets/relation_line.dart';

import 'native_session_test.dart' show jsonResponse;
import 'start_right_test.dart' show Server, found, press, show;
import 'support/pictures.dart';

String typed(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

void main() {
  setUpAll(loadFonts);

  group('1: nobody found is not a dead end', () {
    Future<void> search(WidgetTester tester) async {
      await tester.enterText(
          find.byKey(const Key('link-search')), 'Hari Test');
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }

    testWidgets('a newcomer can ask to be added, with the name carried over',
        (tester) async {
      final server = Server();
      await show(tester,
          LinkRequestCreateScreen(api: server.api(), ownPersonId: null));
      await search(tester);
      await press(tester, find.byKey(const Key('link-not-listed')));
      expect(find.byType(AskToBeAddedScreen), findsOneWidget);
      expect(typed(tester, 'ask-search'), 'Hari Test');
      // Nothing is guessed: the reader says whether it is father or mother.
      expect(typed(tester, 'ask-father'), isEmpty);
      await press(tester, find.byKey(const Key('ask-carried-father')));
      expect(typed(tester, 'ask-father'), 'Hari Test');
      expect(server.posts, isEmpty);
      await press(tester, find.byKey(const Key('ask-send')));
      expect(server.posts.single.$2, {'fatherName': 'Hari Test'});
    });

    testWidgets('someone already in the tree keeps their own way',
        (tester) async {
      await show(tester,
          LinkRequestCreateScreen(api: Server().api(), ownPersonId: 'me'));
      await search(tester);
      expect(find.byKey(const Key('link-not-listed')), findsNothing);
      expect(find.byKey(const Key('link-add-other')), findsOneWidget);
    });

    testWidgets('the family step offers it too', (tester) async {
      await show(tester,
          FamilyStep(api: Server().api(), canAddChild: false, onDone: () {}));
      await press(tester, find.byKey(const Key('family-step-not-listed')));
      expect(find.byType(AskToBeAddedScreen), findsOneWidget);
    });
  });

  group('2: am I already there?', () {
    testWidgets('it is the first choice of the family step', (tester) async {
      var found_ = 0;
      await show(
          tester,
          FamilyStep(
              api: Server().api(),
              canAddChild: false,
              onFind: () => found_++,
              onDone: () {}));
      final find_ = find.byKey(const Key('family-step-find'));
      expect(
          tester.getTopLeft(find_).dy,
          lessThan(tester
              .getTopLeft(find.byKey(const Key('family-step-not-listed')))
              .dy));
      await press(tester, find_);
      expect(found_, 1);
    });

    testWidgets('someone already in the tree is not asked', (tester) async {
      await show(
          tester,
          FamilyStep(
              api: Server().api(),
              canAddChild: true,
              onFind: () {},
              onDone: () {}));
      expect(find.byKey(const Key('family-step-find')), findsNothing);
    });

    testWidgets('after sign-up it opens the search that has "This is me"',
        (tester) async {
      final server = Server(people: [found('p-1', 'Sarita Test')]);
      var saved = false;
      server.on = (request) {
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
      final api = server.api();
      await show(
          tester,
          PersonalProfileGate(
              api: api,
              onSignOut: () async {},
              content: (findFamily, canFind) => PersonSearchScreen(
                  apiService: api,
                  findFamilyOnOpen: findFamily,
                  canFindFamily: canFind)));
      await tester.enterText(
          find.byKey(const Key('onboarding-name')), 'Sarita Test');
      await press(tester, find.byKey(const Key('onboarding-next')));
      await tester.enterText(
          find.byKey(const Key('onboarding-birth')), '1998-04-02');
      await press(tester, find.byKey(const Key('onboarding-save')));
      await press(tester, find.byKey(const Key('family-step-find')));
      await tester.enterText(
          find.byKey(const Key('family-search-query')), 'Sarita');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('This is my record'), findsOneWidget);
    });
  });

  group('3: man or woman, only as said', () {
    Future<Server> signUp(WidgetTester tester, {String? choose}) async {
      final server = Server();
      final sent = <Map<String, dynamic>>[];
      server.on = (request) {
        if (request.url.path == '/profile/onboarding') {
          sent.add(jsonDecode(request.body) as Map<String, dynamic>);
          server.posts.add((request.url.path, sent.last));
          return jsonResponse({
            'onboarding': {'completed': true, 'familyStatus': 'UNLINKED'}
          });
        }
        return null;
      };
      await show(
          tester,
          PersonalProfileOnboarding(
              api: server.api(),
              profile: const {},
              onCompleted: (_) {},
              onSignOut: () async {}));
      await tester.enterText(
          find.byKey(const Key('onboarding-name')), 'Sita Test');
      if (choose != null) {
        await press(tester, find.byKey(Key('gender-$choose')));
      }
      await press(tester, find.byKey(const Key('onboarding-next')));
      await tester.enterText(
          find.byKey(const Key('onboarding-birth')), '1998-04-02');
      await press(tester, find.byKey(const Key('onboarding-save')));
      return server;
    }

    testWidgets('sign-up sends it when chosen', (tester) async {
      final server = await signUp(tester, choose: 'FEMALE');
      expect(server.posts.single.$2['gender'], 'FEMALE');
    });

    testWidgets('and nothing when left alone', (tester) async {
      final server = await signUp(tester);
      expect(server.posts.single.$2, isNot(contains('gender')));
    });

    testWidgets('asking to be added saves it first', (tester) async {
      final server = Server();
      server.on = (request) => request.url.path == '/profile/onboarding'
          ? () {
              server.posts.add((
                request.url.path,
                jsonDecode(request.body) as Map<String, dynamic>
              ));
              return jsonResponse({
                'onboarding': {'completed': true}
              });
            }()
          : null;
      await show(tester, AskToBeAddedScreen(api: server.api()));
      await tester.enterText(
          find.byKey(const Key('ask-father')), 'Hari Test');
      await press(tester, find.byKey(const Key('gender-MALE')));
      await press(tester, find.byKey(const Key('ask-send')));
      expect(server.posts.first.$2['gender'], 'MALE');
      expect(server.posts.last.$1, '/newcomers/ask');
    });

    testWidgets('a member whose record says nothing saves it once',
        (tester) async {
      final server = Server();
      final api = server.api();
      await show(
          tester,
          Scaffold(
              body: MyGenderCard(api: api, profile: const {
            'personId': 'me',
            'person': {'gender': 'UNKNOWN'},
          })));
      expect(find.byKey(const Key('gender-UNKNOWN')), findsNothing);
      await press(tester, find.byKey(const Key('gender-FEMALE')));
      expect(server.posts, isEmpty);
      await press(tester, find.byKey(const Key('my-gender-save')));
      expect(server.posts.single.$1, '/change-requests/my-gender');
      expect(server.posts.single.$2, {'gender': 'FEMALE'});
      expect(find.byKey(const Key('my-gender-change')), findsOneWidget);
    });
  });

  group('4: the family words, wherever the relation is said', () {
    test('father, mother, grandfather, grandmother as recorded', () {
      String say(RelationToMe relation, Gender? gender, [bool ne = true]) =>
          relationToMeLabel(relation, nepali: ne, gender: gender);
      expect(say(RelationToMe.parentsParent, Gender.female), 'तपाईंको हजुरआमा');
      expect(say(RelationToMe.parentsParent, Gender.male, false),
          'Your grandfather');
      expect(say(RelationToMe.parent, Gender.female, false), 'Your mother');
      expect(say(RelationToMe.parentsParent, Gender.other),
          'तपाईंको आमाबुबाका आमाबुबा मध्ये एक');
      // No new words.
      expect(say(RelationToMe.child, Gender.female), 'तपाईंको सन्तान');
      expect(
          closeRoleLabel(RelationToMe.parent,
              nepali: false, gender: Gender.male),
          'Father');
      const grand = RelationSummary.steps(['parent', 'parent']);
      expect(formatRelationLabel(grand, nepali: true, gender: Gender.female),
          'तपाईंको हजुरआमा');
      expect(formatRelationLabel(grand, nepali: false),
          'Your parent’s parent');
      expect(
          formatRelationLabel(const RelationSummary.steps(['spouse', 'parent']),
              nepali: true, gender: Gender.male),
          'तपाईंको जीवनसाथीको बुबा');
    });

    test('a gender nobody recorded is not read as male', () {
      expect(parseGender(null), Gender.other);
      expect(PersonSummary.parseGender(null), Gender.other);
    });

    Future<void> sheet(WidgetTester tester, List<String> steps,
        String gender) async {
      final server = Server();
      server.on = (request) {
        final path = request.url.path;
        if (path == '/genealogy/people/gran/path') {
          return jsonResponse({
            'path': {
              'nodes': [
                {'personId': 'me'},
                if (steps.length == 2) {'personId': 'dad'},
                {'personId': 'gran'},
              ],
              'steps': steps,
            }
          });
        }
        if (path.startsWith('/genealogy/people/')) {
          final id = path.split('/').last;
          return jsonResponse({
            'id': id,
            'primaryNameNepali': id,
            'primaryNameEnglish': id == 'gran' ? 'Devi Test' : 'Hari Test',
            'gender': id == 'gran' ? gender : 'MALE',
            'livingStatus': 'LIVING',
          });
        }
        return null;
      };
      await show(
          tester,
          Scaffold(
              body: KinshipPathSheet(
                  api: server.api(),
                  targetPersonId: 'gran',
                  targetDisplayName: 'Devi Test',
                  onOpenFamilyConnections: () {})));
    }

    testWidgets('How are we related? answers in one line', (tester) async {
      await sheet(tester, ['parent', 'parent'], 'FEMALE');
      expect(
          tester.widget<Text>(find.byKey(const Key('kinship-answer'))).data,
          'Devi Test is your grandmother');
    });

    testWidgets('and leaves the chain alone when the word is not known',
        (tester) async {
      await sheet(tester, ['parent', 'parent'], 'UNKNOWN');
      expect(find.byKey(const Key('kinship-answer')), findsNothing);
    });
  });

  test('6: an answered week gives the next question not yet answered', () async {
    final server = Server();
    final asked = <String>[];
    server.on = (request) {
      final path = request.url.path;
      if (path == '/cultural/content/questions/this-week') {
        final skip = request.url.queryParameters['skip'];
        asked.add(skip ?? '');
        return jsonResponse({
          'question': skip == 'q-1,q-2'
              ? null
              : {'id': skip == null ? 'q-1' : 'q-2', 'textNepali': 'प्रश्न'}
        });
      }
      if (path == '/elder-answers/elders') {
        return jsonResponse({
          'eldest': false,
          'elders': [],
          'others': [],
          'answeredQuestionIds': asked.length > 1 ? ['q-1', 'q-2'] : ['q-1'],
        });
      }
      return null;
    };
    final source = ServerElderQuestionSource(server.api());
    expect((await source.fetchWeeklyQuestion())?.id, 'q-2');
    expect(asked, ['', 'q-1']);
    expect(await source.fetchWeeklyQuestion(), isNull);
  });

  group('7: invite family', () {
    Server family(
        {bool links = true, bool waiting = false, bool relatives = true}) {
      final server = Server();
      server.on = (request) => switch (request.url.path) {
            '/capabilities' => jsonResponse(
                {'relativeInvites': links, 'familyCodes': true}),
            '/relative-invitations' => jsonResponse({
                'relatives': relatives
                    ? [
                        {'personId': 'p-1', 'nameEn': 'Test Sister'}
                      ]
                    : [],
                'replies': [],
              }),
            '/person-invitations/mine' => jsonResponse({'waiting': waiting}),
            _ => null,
          };
      return server;
    }

    testWidgets('lists close relatives with an Invite each', (tester) async {
      await show(tester, AccessInviteScreen(api: family().api()));
      expect(find.text('Test Sister'), findsOneWidget);
      expect(find.byKey(const Key('invite-list-p-1')), findsOneWidget);
      expect(find.byKey(const Key('invite-links-off')), findsNothing);
    });

    testWidgets('says what still works when links are off', (tester) async {
      await show(tester, AccessInviteScreen(api: family(links: false).api()));
      expect(find.byKey(const Key('invite-links-off')), findsOneWidget);
      expect(find.byKey(const Key('invite-list-p-1')), findsNothing);
    });

    test('the message speaks to a spouse, a brother or a sister', () {
      final full = buildInviteShareText(
          inviterName: 'Test Person', nepali: false, moreRelations: true);
      expect(full, contains('My spouse'));
      expect(full, contains('My brother or sister'));
      final less =
          buildInviteShareText(inviterName: 'Test Person', nepali: false);
      expect(less, isNot(contains('"My spouse"')));
      expect(less, contains('"My child"'));
      expect(less, contains('wife, brother or sister'));
    });

    testWidgets("the admin's code page shows only when a code waits",
        (tester) async {
      await show(tester, PersonInvitationScreen(api: family().api()));
      expect(find.byKey(const Key('person-invitation-none')), findsOneWidget);
      expect(find.byKey(const Key('person-invitation-token')), findsNothing);
      await show(
          tester, PersonInvitationScreen(key: UniqueKey(), api: family(waiting: true).api()));
      expect(find.byKey(const Key('person-invitation-token')), findsOneWidget);
      expect(find.textContaining('reviewer'), findsNothing);
    });

    testWidgets('a stranger and a newcomer are offered no name and no code',
        (tester) async {
      // The server lists nobody for somebody who is not in the family.
      final api = family(relatives: false).api();
      await show(
          tester,
          Scaffold(
              body: WhenCodeWaits(api: api, child: const Text('code-entry'))));
      expect(find.text('code-entry'), findsNothing);
      await show(tester, Scaffold(body: InviteList(api: api)));
      expect(find.byType(OutlinedButton), findsNothing);
    });
  });

  testWidgets('8: the venue opens a map search', (tester) async {
    final asked = <Map>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, (call) async {
      asked.add(call.arguments as Map);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, null));
    await show(
        tester,
        Scaffold(
            body: ListView(children: const [
      EventSummary(event: {
        'title': 'Test gathering',
        'location': 'Test Hall, Ward 4 & more',
        'startsAt': '2027-01-10T04:00:00Z',
      })
    ])));
    await tester.tap(find.byKey(const Key('event-venue')));
    await tester.pumpAndSettle();
    final url = Uri.parse(asked.single['url'] as String);
    expect(url.scheme, 'https');
    expect(url.queryParameters['query'], 'Test Hall, Ward 4 & more');
  });
}
