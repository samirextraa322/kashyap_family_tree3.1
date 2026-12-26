import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/new_family/connect_answer_screen.dart';
import 'package:kashyap_mobile/screens/new_family/connect_families_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_pages_models.dart';
import 'package:kashyap_mobile/screens/new_family/family_switcher_sheet.dart';
import 'package:kashyap_mobile/screens/new_family/find_their_place_screen.dart';
import 'package:kashyap_mobile/screens/new_family/how_related_path_screen.dart';
import 'package:kashyap_mobile/screens/new_family/place_not_known_screen.dart';
import 'package:kashyap_mobile/screens/new_family/possible_duplicate_screen.dart';
import 'package:kashyap_mobile/screens/new_family/second_yes_screen.dart';
import 'package:kashyap_mobile/widgets/look/quiet_loading.dart';

import 'support/pictures.dart';

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapTwiceWhilePending(
  WidgetTester tester,
  Finder finder,
  Completer<void> completer,
) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pump();
  await tester.tap(finder, warnIfMissed: false);
  await tester.pump();
  completer.complete();
  await tester.pumpAndSettle();
}

ConnectionRequestInfo _connectInfo({bool ne = false, bool pending = false}) =>
    ConnectionRequestInfo(
      firstFamilyName: ne ? 'लिम्बू परिवार' : 'Limbu Family',
      secondFamilyName: ne ? 'शाक्य परिवार' : 'Shakya Family',
      firstPersonName: ne ? 'प्रकाश लिम्बू' : 'Prakash Limbu',
      secondPersonName: ne ? 'अनिशा शाक्य' : 'Anisha Shakya',
      isPending: pending,
    );

ConnectionAnswerInfo _answerInfo({
  bool ne = false,
  bool isOpen = true,
  bool otherHasAccount = true,
}) =>
    ConnectionAnswerInfo(
      firstFamilyName: ne ? 'चौधरी परिवार' : 'Chaudhary Family',
      secondFamilyName: ne ? 'राई परिवार' : 'Rai Family',
      firstPartner: ConnectionPartnerStatus(
        name: ne ? 'रमेश चौधरी' : 'Ramesh Chaudhary',
        hasAgreed: true,
        hasAccount: otherHasAccount,
      ),
      secondPartner: ConnectionPartnerStatus(
        name: ne ? 'कविता राई' : 'Kavita Rai',
        hasAgreed: false,
        isViewer: true,
      ),
      isOpen: isOpen,
    );

List<FamilyChoice> _families({bool ne = false}) => [
      FamilyChoice(
        id: 'f1',
        name: ne ? 'थकाली परिवार' : 'Thakali Family',
        memberCount: 38,
      ),
      FamilyChoice(
        id: 'f2',
        name: ne ? 'महर्जन परिवार' : 'Maharjan Family',
        memberCount: 24,
      ),
    ];

PossibleDuplicateInfo _duplicateInfo({
  bool ne = false,
  bool hideSecondName = false,
  bool missingDetails = false,
}) =>
    PossibleDuplicateInfo(
      first: DuplicateCandidateSide(
        name: ne ? 'मनोज यादव' : 'Manoj Yadav',
        familyName: ne ? 'यादव परिवार' : 'Yadav Family',
        birthYear: '2048',
        fatherName: ne ? 'रामनारायण' : 'Ramnarayan',
        place: ne ? 'जनकपुर' : 'Janakpur',
      ),
      second: DuplicateCandidateSide(
        name: hideSecondName ? null : (ne ? 'मनोज कु. यादव' : 'Manoj K. Yadav'),
        familyName: hideSecondName
            ? null
            : (ne ? 'मण्डल परिवार' : 'Mandal Family'),
        birthYear: missingDetails ? null : '2048',
        fatherName: missingDetails ? null : (ne ? 'रामनारायण' : 'Ramnarayan'),
        place: missingDetails ? null : (ne ? 'धनुषा' : 'Dhanusha'),
      ),
      reasons: ne
          ? const [
              'नाम र थर करिब उस्तै लेखिएको छ',
              'दुवै विवरणमा जन्म वर्ष २०४८ छ',
              'बुबाको नाम दुवैतिर रामनारायण छ',
            ]
          : const [
              'Name and surname are written almost the same',
              'Both records list the birth year 2048',
              "Both list father's name as Ramnarayan",
            ],
    );

List<RelationPathStep> _pathSteps({bool ne = false}) => [
      RelationPathStep(
        name: ne ? 'सुनिता चौधरी' : 'Sunita Chaudhary',
        relationLabel: ne ? 'तपाईं' : 'You',
        isViewer: true,
        isInTree: true,
      ),
      RelationPathStep(
        name: ne ? 'रमेश चौधरी' : 'Ramesh Chaudhary',
        relationLabel: ne ? 'सुनिता चौधरीका बुबा' : "Sunita's father",
        isInTree: true,
      ),
      RelationPathStep(
        name: null,
        relationLabel: ne ? 'रमेश चौधरीका बुबा' : "Ramesh's father",
        fillInLater: true,
      ),
      RelationPathStep(
        name: ne ? 'गोपाल चौधरी' : 'Gopal Chaudhary',
        relationLabel: ne ? 'आफन्त' : 'Relative',
      ),
      RelationPathStep(
        name: ne ? 'मोहन चौधरी' : 'Mohan Chaudhary',
        relationLabel: ne ? 'गोपाल चौधरीका छोरा' : "Gopal's son",
        isTarget: true,
      ),
    ];

HowRelatedPathInfo _howRelatedInfo({bool ne = false, String? warning}) =>
    HowRelatedPathInfo(
      targetName: ne ? 'मोहन चौधरी' : 'Mohan Chaudhary',
      currentStep: 5,
      totalSteps: 5,
      warningMessage: warning,
      steps: _pathSteps(ne: ne),
    );

SecondYesInfo _secondYesInfo({
  bool ne = false,
  bool isExpired = false,
  bool alreadyAnswered = false,
}) =>
    SecondYesInfo(
      personName: ne ? 'मोहन चौधरी' : 'Mohan Chaudhary',
      fatherName: ne ? 'गोपाल चौधरी' : 'Gopal Chaudhary',
      place: ne ? 'धनगढी' : 'Dhangadhi',
      familyName: ne ? 'चौधरी परिवार' : 'Chaudhary Family',
      inviterName: ne ? 'सुनिता चौधरी' : 'Sunita Chaudhary',
      isExpired: isExpired,
      alreadyAnswered: alreadyAnswered,
      pathSteps: [
        RelationPathStep(name: ne ? 'सुनिता' : 'Sunita', isInTree: true),
        RelationPathStep(name: ne ? 'रमेश' : 'Ramesh', isInTree: true),
        const RelationPathStep(name: null),
        RelationPathStep(name: ne ? 'गोपाल' : 'Gopal'),
        RelationPathStep(name: ne ? 'मोहन' : 'Mohan', isTarget: true),
      ],
    );

PlaceNotKnownInfo _placeNotKnownInfo({
  bool ne = false,
  bool inviterAvailable = true,
  int inviteCount = 2,
}) =>
    PlaceNotKnownInfo(
      viewerName: ne ? 'सलमा अन्सारी' : 'Salma Ansari',
      familyName: ne ? 'अन्सारी परिवार' : 'Ansari Family',
      inviterName: ne ? 'इमरान अन्सारी' : 'Imran Ansari',
      inviterAvailable: inviterAvailable,
      inviteCount: inviteCount,
    );

List<WaitingMemberInfo> _waitingMembers({bool ne = false}) => [
      WaitingMemberInfo(
        id: 'm1',
        name: ne ? 'रेशम मगर' : 'Resham Magar',
        invitedByName: ne ? 'कमला मगर' : 'Kamala Magar',
        daysAgo: 3,
      ),
      WaitingMemberInfo(
        id: 'm2',
        name: ne ? 'तुलसा थापा' : 'Tulsa Thapa',
        invitedByName: ne ? 'राजेन्द्र मगर' : 'Rajendra Magar',
        daysAgo: 7,
      ),
      WaitingMemberInfo(
        id: 'm3',
        name: ne ? 'बिनिता तामाङ' : 'Binita Tamang',
        invitedByName: ne ? 'सुशील मगर' : 'Sushil Magar',
        status: WaitingMemberStatus.mitOrFriend,
      ),
    ];

Widget _wrapSheet(Widget sheet) => Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: sheet,
      ),
    );

void main() {
  setUpAll(loadFonts);

  Future<void> noop() async {}
  Future<void> noopSelection(FamilySwitcherSelection _) async {}
  Future<void> noopMember(WaitingMemberInfo _) async {}

  group('320px at 2.0 text scale without overflow', () {
    final pages = <(String, Widget Function(bool ne))>[
      (
        '7-connect-families',
        (ne) => ConnectFamiliesScreen(
              info: _connectInfo(ne: ne),
              onAskToConnect: noop,
              onCancel: () {},
            ),
      ),
      (
        '8-connect-answer',
        (ne) => ConnectAnswerScreen(
              info: _answerInfo(ne: ne),
              onYes: noop,
              onNotNow: noop,
              onAskFamilyFirst: noop,
              onBack: () {},
            ),
      ),
      (
        '9-family-switcher',
        (ne) => _wrapSheet(
              FamilySwitcherSheet(
                families: _families(ne: ne),
                onConfirm: noopSelection,
              ),
            ),
      ),
      (
        '10-possible-duplicate',
        (ne) => PossibleDuplicateScreen(
              info: _duplicateInfo(ne: ne),
              onSamePerson: noop,
              onDifferentPeople: noop,
              onNotSure: noop,
              onBack: () {},
            ),
      ),
      (
        '16-how-related-path',
        (ne) => HowRelatedPathScreen(
              info: _howRelatedInfo(ne: ne),
              onAddMissingPeople: noop,
              onNotSure: noop,
              onSaveForLater: noop,
              onBack: () {},
            ),
      ),
      (
        '17-second-yes',
        (ne) => SecondYesScreen(
              info: _secondYesInfo(ne: ne),
              onConfirmYes: noop,
              onSomeoneElse: noop,
              onNotSure: noop,
              onBack: () {},
            ),
      ),
      (
        '18-place-not-known',
        (ne) => PlaceNotKnownScreen(
              info: _placeNotKnownInfo(ne: ne),
              onChat: noop,
              onViewInvites: noop,
            ),
      ),
      (
        '19-find-their-place',
        (ne) => FindTheirPlaceScreen(
              familyName: ne ? 'मगर परिवार' : 'Magar Family',
              members: _waitingMembers(ne: ne),
              onPlaceInTree: noopMember,
              onChat: noopMember,
              onViewDetails: noopMember,
              onAskElder: noop,
              onBack: () {},
            ),
      ),
    ];

    for (final (name, build) in pages) {
      for (final lang in ['en', 'ne']) {
        testWidgets('$name ($lang 320px @2.0x) has no overflow',
            (tester) async {
          await pumpSmall(
            tester,
            build(lang == 'ne'),
            language: lang,
            dark: lang == 'ne',
            width: 320,
            height: 640,
            scale: 2.0,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('7 ConnectFamiliesScreen', () {
    testWidgets('loading, error retry, empty, and double-tap protection',
        (tester) async {
      await pumpSmall(
        tester,
        const ConnectFamiliesScreen(isLoading: true),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byType(QuietLoading), findsWidgets);

      var retries = 0;
      await pumpSmall(
        tester,
        ConnectFamiliesScreen(
          errorMessage: 'Could not load request.',
          onRetry: () async => retries++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('connect-families-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        const ConnectFamiliesScreen(),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('connect-families-empty')), findsOneWidget);

      final completer = Completer<void>();
      var calls = 0;
      await pumpSmall(
        tester,
        ConnectFamiliesScreen(
          info: _connectInfo(),
          onAskToConnect: () async {
            calls++;
            await completer.future;
          },
          onCancel: () {},
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('Connect families'), findsOneWidget);
      expect(find.text('परिवार जोड्नुहोस्'), findsNothing);
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('connect-families-ask')),
        completer,
      );
      expect(calls, 1);
    });

    testWidgets('pending state supports withdraw and Nepali wording',
        (tester) async {
      var withdrawn = 0;
      await pumpSmall(
        tester,
        ConnectFamiliesScreen(
          info: _connectInfo(ne: true, pending: true),
          onWithdrawRequest: () async => withdrawn++,
        ),
        language: 'ne',
        dark: true,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('परिवार जोड्नुहोस्'), findsOneWidget);
      expect(find.text('Connect families'), findsNothing);
      await _press(tester, find.byKey(const Key('connect-families-withdraw')));
      expect(withdrawn, 1);
    });

    testWidgets('shows friendly error when send throws', (tester) async {
      var attempt = 0;
      await pumpSmall(
        tester,
        ConnectFamiliesScreen(
          info: _connectInfo(),
          onAskToConnect: () async {
            attempt++;
            if (attempt == 1) throw Exception('offline');
          },
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('connect-families-ask')));
      expect(
        find.byKey(const Key('connect-families-action-error')),
        findsOneWidget,
      );
      await _press(
        tester,
        find.byKey(const Key('connect-families-action-retry')),
      );
      expect(attempt, 2);
      expect(
        find.byKey(const Key('connect-families-action-error')),
        findsNothing,
      );
    });
  });

  group('8 ConnectAnswerScreen', () {
    testWidgets('loading, error, closed, admin note, and double-tap protection',
        (tester) async {
      await pumpSmall(
        tester,
        const ConnectAnswerScreen(isLoading: true),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byType(QuietLoading), findsWidgets);

      var retries = 0;
      await pumpSmall(
        tester,
        ConnectAnswerScreen(
          errorMessage: 'अनुरोध खुल्न सकेन।',
          onRetry: () async => retries++,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('connect-answer-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        ConnectAnswerScreen(info: _answerInfo(isOpen: false)),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.text('This request is no longer open.'), findsOneWidget);

      final completer = Completer<void>();
      var yesCount = 0;
      var notNowCount = 0;
      var askCount = 0;
      await pumpSmall(
        tester,
        ConnectAnswerScreen(
          info: _answerInfo(ne: true, otherHasAccount: false),
          onYes: () async {
            yesCount++;
            await completer.future;
          },
          onNotNow: () async => notNowCount++,
          onAskFamilyFirst: () async => askCount++,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('connect-answer-admin-note')),
        findsOneWidget,
      );
      expect(find.text('सहमति भयो'), findsOneWidget);
      expect(find.text('तपाईंको पालो'), findsOneWidget);
      expect(find.text('Yes, connect'), findsNothing);
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('connect-answer-yes')),
        completer,
      );
      await _press(tester, find.byKey(const Key('connect-answer-not-now')));
      await _press(tester, find.byKey(const Key('connect-answer-ask-family')));
      expect(yesCount, 1);
      expect(notNowCount, 1);
      expect(askCount, 1);
    });
  });

  group('9 FamilySwitcherSheet', () {
    testWidgets('loading, error, empty, single family, and share-both flow',
        (tester) async {
      await pumpSmall(
        tester,
        _wrapSheet(const FamilySwitcherSheet(isLoading: true)),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byType(QuietLoading), findsWidgets);

      var retries = 0;
      await pumpSmall(
        tester,
        _wrapSheet(
          FamilySwitcherSheet(
            errorMessage: 'Could not load families.',
            onRetry: () async => retries++,
          ),
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('family-switcher-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        _wrapSheet(const FamilySwitcherSheet()),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('family-switcher-empty')), findsOneWidget);

      await pumpSmall(
        tester,
        _wrapSheet(FamilySwitcherSheet(families: [_families().first])),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('family-switcher-share-all')), findsNothing);

      final completer = Completer<void>();
      final selections = <FamilySwitcherSelection>[];
      await pumpSmall(
        tester,
        _wrapSheet(
          FamilySwitcherSheet(
            families: _families(),
            onConfirm: (selection) async {
              selections.add(selection);
              await completer.future;
            },
          ),
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('Use Thakali Family'), findsOneWidget);
      await _press(tester, find.byKey(const Key('family-switcher-option-f2')));
      expect(find.text('Use Maharjan Family'), findsOneWidget);
      await _press(tester, find.byKey(const Key('family-switcher-share-all')));
      expect(find.text('Share with both families'), findsNWidgets(2));
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('family-switcher-confirm')),
        completer,
      );
      expect(selections.length, 1);
      expect(selections.single.shareWithAll, isTrue);
      expect(selections.single.familyIds, ['f1', 'f2']);
    });
  });

  group('10 PossibleDuplicateScreen', () {
    testWidgets('hides nullable names, shows not added, guards double tap',
        (tester) async {
      await pumpSmall(
        tester,
        const PossibleDuplicateScreen(isLoading: true),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byType(QuietLoading), findsWidgets);

      var retries = 0;
      await pumpSmall(
        tester,
        PossibleDuplicateScreen(
          errorMessage: 'Failed to load.',
          onRetry: () async => retries++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('possible-duplicate-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        const PossibleDuplicateScreen(),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('possible-duplicate-empty')), findsOneWidget);

      await pumpSmall(
        tester,
        PossibleDuplicateScreen(
          info: _duplicateInfo(hideSecondName: true, missingDetails: true),
          onSamePerson: noop,
          onDifferentPeople: noop,
          onNotSure: noop,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('someone in the other family'), findsOneWidget);
      expect(find.text('Manoj K. Yadav'), findsNothing);
      expect(find.text('Born (BS): Not added'), findsOneWidget);
      expect(find.text('Father: Not added'), findsOneWidget);
      expect(find.text('Not added'), findsOneWidget);
      expect(find.textContaining('Bansaj'), findsOneWidget);

      await pumpSmall(
        tester,
        PossibleDuplicateScreen(
          info: _duplicateInfo(ne: true, hideSecondName: true),
          onSamePerson: noop,
          onDifferentPeople: noop,
          onNotSure: noop,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('अर्को परिवारको एक व्यक्ति'), findsOneWidget);
      expect(find.textContaining('वंशज एप'), findsOneWidget);
      expect(find.text('निश्चित छैन'), findsOneWidget);

      final completer = Completer<void>();
      var sameCalls = 0;
      var undoCalls = 0;
      var notSureCalls = 0;
      await pumpSmall(
        tester,
        PossibleDuplicateScreen(
          info: _duplicateInfo(),
          onSamePerson: () async {
            sameCalls++;
            await completer.future;
          },
          onUndoLink: () async => undoCalls++,
          onDifferentPeople: noop,
          onNotSure: () async => notSureCalls++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('possible-duplicate-same')),
        completer,
      );
      expect(sameCalls, 1);
      expect(find.byKey(const Key('possible-duplicate-linked')), findsOneWidget);
      await _press(tester, find.byKey(const Key('possible-duplicate-undo')));
      expect(undoCalls, 1);
      expect(find.byKey(const Key('possible-duplicate-linked')), findsNothing);
      await _press(tester, find.byKey(const Key('possible-duplicate-not-sure')));
      expect(notSureCalls, 1);
    });
  });

  group('16 HowRelatedPathScreen', () {
    testWidgets('shows Name not known, keeps Not sure open, guards double tap',
        (tester) async {
      await pumpSmall(
        tester,
        const HowRelatedPathScreen(isLoading: true),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byType(QuietLoading), findsWidgets);

      var retries = 0;
      await pumpSmall(
        tester,
        HowRelatedPathScreen(
          errorMessage: 'Failed to load path.',
          onRetry: () async => retries++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('how-related-retry')));
      expect(retries, 1);

      var emptyNotSure = 0;
      await pumpSmall(
        tester,
        HowRelatedPathScreen(
          onNextRelative: noop,
          onNotSure: () async => emptyNotSure++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('how-related-empty')), findsOneWidget);
      await _press(tester, find.byKey(const Key('how-related-not-sure')));
      expect(emptyNotSure, 1);

      final completer = Completer<void>();
      var addCalls = 0;
      var notSureCalls = 0;
      var saveCalls = 0;
      await pumpSmall(
        tester,
        HowRelatedPathScreen(
          info: _howRelatedInfo(
            warning: 'Gopal Chaudhary may already be in the tree.',
          ),
          onAddMissingPeople: () async {
            addCalls++;
            await completer.future;
          },
          onNotSure: () async => notSureCalls++,
          onSaveForLater: () async => saveCalls++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('Name not known'), findsOneWidget);
      expect(find.text('2 already in tree'), findsOneWidget);
      expect(find.text('3 will be added'), findsOneWidget);
      expect(find.text('Add these 3 missing people'), findsOneWidget);
      expect(find.byKey(const Key('how-related-warning')), findsOneWidget);
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('how-related-add')),
        completer,
      );
      await _press(tester, find.byKey(const Key('how-related-not-sure')));
      await _press(tester, find.byKey(const Key('how-related-save-later')));
      expect(addCalls, 1);
      expect(notSureCalls, 1);
      expect(saveCalls, 1);
    });
  });

  group('17 SecondYesScreen', () {
    testWidgets('handles loading, error, empty, expired, answered, double tap',
        (tester) async {
      await pumpSmall(
        tester,
        const SecondYesScreen(isLoading: true),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byType(QuietLoading), findsWidgets);

      var retries = 0;
      await pumpSmall(
        tester,
        SecondYesScreen(
          errorMessage: 'पठाउन सकिएन।',
          onRetry: () async => retries++,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('second-yes-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        const SecondYesScreen(),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('second-yes-empty')), findsOneWidget);

      await pumpSmall(
        tester,
        SecondYesScreen(info: _secondYesInfo(isExpired: true)),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('second-yes-expired')), findsOneWidget);

      await pumpSmall(
        tester,
        SecondYesScreen(info: _secondYesInfo(alreadyAnswered: true)),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('second-yes-answered')), findsOneWidget);

      final completer = Completer<void>();
      var yesCalls = 0;
      var otherCalls = 0;
      var unsureCalls = 0;
      await pumpSmall(
        tester,
        SecondYesScreen(
          info: _secondYesInfo(ne: true),
          onConfirmYes: () async {
            yesCalls++;
            await completer.future;
          },
          onSomeoneElse: () async => otherCalls++,
          onNotSure: () async => unsureCalls++,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('नाम थाहा छैन'), findsOneWidget);
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('second-yes-confirm')),
        completer,
      );
      await _press(tester, find.byKey(const Key('second-yes-someone-else')));
      await _press(tester, find.byKey(const Key('second-yes-not-sure')));
      expect(yesCalls, 1);
      expect(otherCalls, 1);
      expect(unsureCalls, 1);
    });
  });

  group('18 PlaceNotKnownScreen', () {
    testWidgets('loading, error, empty, unavailable inviter, double tap',
        (tester) async {
      await pumpSmall(
        tester,
        const PlaceNotKnownScreen(isLoading: true),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byType(QuietLoading), findsWidgets);

      var retries = 0;
      await pumpSmall(
        tester,
        PlaceNotKnownScreen(
          errorMessage: 'Could not load.',
          onRetry: () async => retries++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('place-not-known-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        const PlaceNotKnownScreen(),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('place-not-known-empty')), findsOneWidget);

      await pumpSmall(
        tester,
        PlaceNotKnownScreen(
          info: _placeNotKnownInfo(inviterAvailable: false, inviteCount: 0),
          onChat: noop,
          onViewInvites: noop,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(
        find.byKey(const Key('place-not-known-inviter-unavailable')),
        findsOneWidget,
      );
      expect(
        find.text('No posts or events invited by name yet.'),
        findsOneWidget,
      );

      final completer = Completer<void>();
      var chatCalls = 0;
      var inviteCalls = 0;
      await pumpSmall(
        tester,
        PlaceNotKnownScreen(
          info: _placeNotKnownInfo(),
          onChat: () async {
            chatCalls++;
            await completer.future;
          },
          onViewInvites: () async => inviteCalls++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('place-not-known-chat')),
        completer,
      );
      await _press(tester, find.byKey(const Key('place-not-known-invites')));
      expect(chatCalls, 1);
      expect(inviteCalls, 1);
    });
  });

  group('19 FindTheirPlaceScreen', () {
    testWidgets('loading, error, empty, counts, mit card, and double tap',
        (tester) async {
      await pumpSmall(
        tester,
        const FindTheirPlaceScreen(
          familyName: 'Magar Family',
          isLoading: true,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byType(QuietLoading), findsWidgets);

      var retries = 0;
      await pumpSmall(
        tester,
        FindTheirPlaceScreen(
          familyName: 'Magar Family',
          errorMessage: 'सूची लोड भएन।',
          onRetry: () async => retries++,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('find-place-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        const FindTheirPlaceScreen(familyName: 'Magar Family'),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('find-place-empty')), findsOneWidget);

      final completer = Completer<void>();
      final placed = <String>[];
      final chatted = <String>[];
      final viewed = <String>[];
      var elderCalls = 0;
      await pumpSmall(
        tester,
        FindTheirPlaceScreen(
          familyName: 'मगर परिवार',
          members: _waitingMembers(ne: true),
          onPlaceInTree: (m) async {
            placed.add(m.id);
            await completer.future;
          },
          onChat: (m) async => chatted.add(m.id),
          onViewDetails: (m) async => viewed.add(m.id),
          onAskElder: () async => elderCalls++,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('३ जना बाँकी'), findsOneWidget);
      expect(find.text('२ स्थान खोज्नुपर्ने'), findsOneWidget);
      expect(find.text('१ मित / साथी'), findsOneWidget);
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('find-place-place-m1')),
        completer,
      );
      await _press(tester, find.byKey(const Key('find-place-chat-m2')));
      await _press(tester, find.byKey(const Key('find-place-details-m3')));
      await _press(tester, find.byKey(const Key('find-place-ask-elder')));
      expect(placed, ['m1']);
      expect(chatted, ['m2']);
      expect(viewed, ['m3']);
      expect(elderCalls, 1);
    });
  });

  group('pictures (UI_SNAPSHOT_DIR)', () {
    for (final look in looks) {
      final ne = look.language == 'ne';
      final pages = <String, Widget>{
        '7-connect-families': ConnectFamiliesScreen(
          info: _connectInfo(ne: ne),
          onAskToConnect: noop,
          onCancel: () {},
        ),
        '8-connect-answer': ConnectAnswerScreen(
          info: _answerInfo(ne: ne),
          onYes: noop,
          onNotNow: noop,
          onAskFamilyFirst: noop,
          onBack: () {},
        ),
        '9-family-switcher': _wrapSheet(
          FamilySwitcherSheet(
            families: _families(ne: ne),
            onConfirm: noopSelection,
          ),
        ),
        '10-possible-duplicate': PossibleDuplicateScreen(
          info: _duplicateInfo(ne: ne),
          onSamePerson: noop,
          onDifferentPeople: noop,
          onNotSure: noop,
          onBack: () {},
        ),
        '16-how-related-path': HowRelatedPathScreen(
          info: _howRelatedInfo(ne: ne),
          onAddMissingPeople: noop,
          onNotSure: noop,
          onSaveForLater: noop,
          onBack: () {},
        ),
        '17-second-yes': SecondYesScreen(
          info: _secondYesInfo(ne: ne),
          onConfirmYes: noop,
          onSomeoneElse: noop,
          onNotSure: noop,
          onBack: () {},
        ),
        '18-place-not-known': PlaceNotKnownScreen(
          info: _placeNotKnownInfo(ne: ne),
          onChat: noop,
          onViewInvites: noop,
        ),
        '19-find-their-place': FindTheirPlaceScreen(
          familyName: ne ? 'मगर परिवार' : 'Magar Family',
          members: _waitingMembers(ne: ne),
          onPlaceInTree: noopMember,
          onChat: noopMember,
          onViewDetails: noopMember,
          onAskElder: noop,
          onBack: () {},
        ),
      };

      for (final MapEntry(key: name, value: page) in pages.entries) {
        testWidgets('$name ${look.name}', (tester) async {
          await pumpSmall(
            tester,
            page,
            language: look.language,
            dark: look.dark,
            width: 390,
            height: 844,
            scale: 1,
          );
          await tester.pumpAndSettle();
          await picture(tester, '$name-${look.name}');
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
