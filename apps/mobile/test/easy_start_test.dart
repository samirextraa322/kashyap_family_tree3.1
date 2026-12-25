import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/start/ask_to_be_added_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';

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
              .getTopLeft(find.byKey(const Key('family-step-parent')))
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
}
