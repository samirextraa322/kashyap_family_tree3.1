import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/our_roots_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/our_roots.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/stale_notice.dart';

import 'support/gallery_api.dart';
import 'support/our_roots_api.dart';

Widget _app(Widget home, {String locale = 'en', bool dark = false, double scale = 1}) =>
    MaterialApp(
      theme: dark ? AppTheme.dark : AppTheme.theme,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: home,
    );

OurRootsApi _api(WidgetTester tester, RootsScene scene, {bool nepali = false}) {
  final api = OurRootsApi(
      fixture: GalleryFixture(
          nepali: nepali, homeScenario: GalleryHomeScenario.birthdayTomorrow),
      scene: scene);
  addTearDown(api.dispose);
  return api;
}

void _tall(WidgetTester tester, {double width = 390}) {
  tester.view.physicalSize = Size(width, 5000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Finder _in(RootsTopic topic, Finder what) => find.descendant(
    of: find.byKey(ValueKey('roots-topic-${topic.code}')), matching: what);

void main() {
  testWidgets('A family that recorded nothing sees the page, with nothing made up',
      (tester) async {
    _tall(tester);
    await tester.pumpWidget(
        _app(OurRootsScreen(api: _api(tester, RootsScene.empty))));
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.byKey(const Key('roots-gotra'))).data,
        'Not added');
    expect(find.byKey(const Key('roots-ask-gotra')), findsOneWidget);
    expect(find.byKey(const Key('roots-generation')), findsNothing);
    // The five empty topics are one short block, under Learn.
    expect(find.byKey(const ValueKey('roots-unwritten')), findsOneWidget);
    expect(find.text('Nobody has written these yet'), findsOneWidget);
    expect(find.text('I know this'), findsNWidgets(5));
    expect(tester.getTopLeft(find.text('Learn')).dy,
        lessThan(tester.getTopLeft(find.text('Nobody has written these yet')).dy));
    expect(find.textContaining('are being prepared'), findsOneWidget);
    // Nothing guesses from the surname.
    expect(find.textContaining('Kashyap'), findsNothing);
  });

  testWidgets('The line, the texts, the elder and the articles are in their places',
      (tester) async {
    _tall(tester);
    await tester
        .pumpWidget(_app(OurRootsScreen(api: _api(tester, RootsScene.full))));
    await tester.pumpAndSettle();

    expect(find.text('Example gotra'), findsOneWidget);
    expect(find.byKey(const Key('roots-ask-gotra')), findsNothing);
    expect(
        find.text('Our oldest known ancestor is Hari Adhikari. '
            'Counting Hari Adhikari as the first, you are generation 4.'),
        findsOneWidget);
    expect(find.text('In the tree you can see 46 people from 5 generations.'),
        findsOneWidget);
    expect(_in(RootsTopic.village, find.textContaining('Told by Hari Adhikari')),
        findsOneWidget);
    expect(_in(RootsTopic.customs, find.textContaining('For our gotra')),
        findsOneWidget);
    // Only the writer can take a text back.
    expect(find.text('Take back'), findsOneWidget);
    expect(
        _in(RootsTopic.kuldevta,
            find.text('We all walked there together before sunrise.')),
        findsOneWidget);
    // The heritage basics first, then everything else, newest first.
    double top(String title) => tester.getTopLeft(find.text(title)).dy;
    expect(top('What is a gotra?'), lessThan(top('An old poem')));
    expect(top('An old poem'), lessThan(top('Dashain')));

    await tester.tap(find.text('What is a gotra?'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeCultureArticleSheet), findsOneWidget);
  });

  testWidgets('Learn stands above what nobody has written, below what is known',
      (tester) async {
    _tall(tester);
    await tester
        .pumpWidget(_app(OurRootsScreen(api: _api(tester, RootsScene.full))));
    await tester.pumpAndSettle();
    double top(Finder what) => tester.getTopLeft(what).dy;
    final learn = top(find.text('Learn'));
    final block = top(find.byKey(const ValueKey('roots-unwritten')));
    expect(top(find.text('What our family knows')), lessThan(learn));
    expect(learn, lessThan(block));
  });

  testWidgets('No reading time when every article is a minute long',
      (tester) async {
    _tall(tester);
    await tester
        .pumpWidget(_app(OurRootsScreen(api: _api(tester, RootsScene.full))));
    await tester.pumpAndSettle();
    expect(find.text('What is a gotra?'), findsOneWidget);
    expect(find.textContaining('min read'), findsNothing);
  });

  testWidgets('"I know this" sends the words for the branch, and says who reads them',
      (tester) async {
    _tall(tester);
    final api = _api(tester, RootsScene.full);
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('roots-write-PRAVAR')));
    await tester.pumpAndSettle();

    expect(find.textContaining('only members of your branch'), findsOneWidget);
    await tester.tap(find.byKey(const Key('roots-send')));
    await tester.pumpAndSettle();
    expect(api.sent, isEmpty);
    expect(find.text('Write something first.'), findsOneWidget);

    await tester.enterText(
        find.byKey(const Key('roots-text')), '  A made-up answer.  ');
    await tester.enterText(
        find.byKey(const Key('roots-told-by')), 'Sita Adhikari');
    api.refuse = 409;
    await tester.tap(find.byKey(const Key('roots-send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('still being checked'), findsOneWidget);
    expect(find.text('  A made-up answer.  '), findsOneWidget);

    api.refuse = null;
    await tester.tap(find.byKey(const Key('roots-for-gotra')));
    await tester.pumpAndSettle();
    expect(find.textContaining('only members of your gotra'), findsOneWidget);
    await tester.tap(find.byKey(const Key('roots-send')));
    await tester.pumpAndSettle();
    expect(api.sent, hasLength(1));
    expect(api.sent.single.$1, '/our-roots/texts');
    expect(api.sent.single.$2, {
      'topic': 'PRAVAR',
      'text': 'A made-up answer.',
      'toldBy': 'Sita Adhikari',
      'scope': 'GOTRA',
    });
    expect(find.textContaining('once it is checked'), findsOneWidget);
  });

  testWidgets('A gotra nobody confirmed cannot be written for', (tester) async {
    _tall(tester);
    await tester.pumpWidget(
        _app(OurRootsScreen(api: _api(tester, RootsScene.empty))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('roots-write-SURNAME')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('roots-for-gotra')), findsNothing);
    expect(find.textContaining('only members of your branch'), findsOneWidget);
  });

  testWidgets('Going back with unsent words asks first', (tester) async {
    _tall(tester);
    await tester.pumpWidget(
        _app(OurRootsScreen(api: _api(tester, RootsScene.empty))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('roots-write-CUSTOMS')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('roots-text')), 'Half a story');
    await tester.pump();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep writing'));
    await tester.pumpAndSettle();
    expect(find.text('Half a story'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Throw away'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('roots-gotra')), findsOneWidget);
  });

  testWidgets('Waiting and returned words are the writer’s to see and mend',
      (tester) async {
    _tall(tester);
    final api = _api(tester, RootsScene.waiting);
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(_in(RootsTopic.kuldevta, find.text('Being checked')), findsOneWidget);
    // One at a time: no second text on a topic that is being checked.
    expect(find.byKey(const ValueKey('roots-write-KULDEVTA')), findsNothing);
    expect(find.byKey(const ValueKey('roots-write-VILLAGE')), findsNothing);
    expect(
        _in(RootsTopic.village, find.textContaining('Which village?')),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('roots-again-back-1')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('roots-text')), 'We came from a made-up village.');
    await tester.tap(find.byKey(const Key('roots-send')));
    await tester.pumpAndSettle();
    expect(api.sent.last.$1, '/our-roots/texts/back-1');

    await tester.tap(find.byKey(const ValueKey('roots-take-back-wait-1')));
    await tester.pumpAndSettle();
    // Nobody else had read it, so nothing is said about the family.
    expect(find.text('Only you and the checkers have seen this. It will be removed.'),
        findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Take back'));
    await tester.pumpAndSettle();
    expect(api.sent.last.$1, '/our-roots/texts/wait-1/withdraw');
  });

  testWidgets('A missing gotra is asked for as a change to one’s own record',
      (tester) async {
    _tall(tester);
    final api = _api(tester, RootsScene.empty);
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Add gotra (if used)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('roots-ask-gotra')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('gotra-name')), 'Example gotra');
    await tester.tap(find.byKey(const Key('gotra-send')));
    await tester.pumpAndSettle();
    expect(api.sent.single.$2, {
      'person': GalleryFixture.mePersonId,
      'type': 'EDIT_PERSON',
      'gotra': 'Example gotra',
    });
  });

  for (final (locale, question, branch) in [
    ('en', 'Is this right?', 'Branch: Upper house'),
    ('ne', 'के यो ठीक छ?', 'शाखा: माथिल्लो घर'),
  ]) {
    testWidgets('A recorded, unconfirmed gotra is asked about ($locale)',
        (tester) async {
      _tall(tester);
      final api = _api(tester, RootsScene.empty, nepali: locale == 'ne')
        ..recordedGotra = 'नमुना';
      await tester.pumpWidget(_app(OurRootsScreen(api: api), locale: locale));
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
      expect(find.text(branch), findsOneWidget);
    });
  }

  testWidgets('A branch named "… Branch" is not called Branch twice', (tester) async {
    _tall(tester);
    final api = _api(tester, RootsScene.empty)..branchEnglish = 'Kaski Branch';
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Kaski Branch'), findsOneWidget);
    expect(find.textContaining('Branch: '), findsNothing);
  });

  testWidgets('Someone not in the tree still gets the page and the articles',
      (tester) async {
    _tall(tester);
    await tester.pumpWidget(
        _app(OurRootsScreen(api: _api(tester, RootsScene.unlinked))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Once you are in the family tree'), findsOneWidget);
    expect(find.text('What is a gotra?'), findsOneWidget);
    expect(find.byKey(const Key('roots-gotra')), findsNothing);
    expect(find.text('I know this'), findsNothing);
  });

  testWidgets('A failure says so and offers another try', (tester) async {
    _tall(tester);
    final api = _api(tester, RootsScene.failing);
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('roots-gotra')), findsNothing);
    api.scene = RootsScene.full;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Example gotra'), findsOneWidget);
  });

  testWidgets('Without internet the last copy stays, with a word about it',
      (tester) async {
    _tall(tester);
    final api = _api(tester, RootsScene.full);
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_app(const SizedBox()));
    api.fixture.offline = true;
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Example gotra'), findsOneWidget);
    expect(find.byType(StaleNotice), findsOneWidget);
    await tester.pumpWidget(_app(const SizedBox()));
  });

  for (final locale in ['en', 'ne']) {
    for (final scene in RootsScene.values) {
      testWidgets('Fits a small phone with big text: ${scene.name}, $locale',
          (tester) async {
        _tall(tester, width: 320);
        await tester.pumpWidget(_app(
            OurRootsScreen(
                api: _api(tester, scene, nepali: locale == 'ne')),
            locale: locale,
            dark: true,
            scale: 2));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Always in the menu and in My family, also when nothing is written',
      (tester) async {
    _tall(tester);
    final api = _api(tester, RootsScene.empty);
    for (final page in [
      MemberAccountScreen(api: api),
      MyFamilyScreen(api: api),
    ]) {
      await tester.pumpWidget(_app(page));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Our roots'));
      await tester.pumpAndSettle();
      expect(find.byType(OurRootsScreen), findsOneWidget);
      await tester.pumpWidget(_app(const SizedBox()));
    }
  });

  testWidgets('The gotra on a person’s page opens Our roots', (tester) async {
    _tall(tester);
    await tester.pumpWidget(_app(PersonDetailScreen(
        personId: GalleryFixture.mePersonId,
        apiService: _api(tester, RootsScene.full))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('person-gotra')));
    await tester.pumpAndSettle();
    expect(find.byType(OurRootsScreen), findsOneWidget);
  });

  testWidgets('Home has a quiet way in for a member, also with nothing written',
      (tester) async {
    _tall(tester);
    final api = _api(tester, RootsScene.empty);
    await tester.pumpWidget(_app(PersonSearchScreen(
        apiService: api, onLanguageSelected: (_) {})));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home-our-roots')));
    await tester.pumpAndSettle();
    expect(find.byType(OurRootsScreen), findsOneWidget);
    await tester.pumpWidget(_app(const SizedBox()));
  });

  testWidgets('Unlinked Our roots offers a button to find one’s place in the tree',
      (tester) async {
    _tall(tester);
    await tester.pumpWidget(
        _app(OurRootsScreen(api: _api(tester, RootsScene.unlinked))));
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('roots-find-place'));
    expect(button, findsOneWidget);
    expect(find.text('Find my place in the tree'), findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    final search =
        tester.widget<PersonSearchScreen>(find.byType(PersonSearchScreen));
    expect(search.findFamilyOnOpen, isTrue);
    expect(search.canFindFamily, isTrue);
  });
}
