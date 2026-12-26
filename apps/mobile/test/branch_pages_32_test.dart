import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/new_family/branch_pages_models.dart';
import 'package:kashyap_mobile/screens/new_family/branch_privacy_screen.dart';
import 'package:kashyap_mobile/screens/new_family/branches_screen.dart';
import 'package:kashyap_mobile/screens/new_family/move_done_undo_screen.dart';
import 'package:kashyap_mobile/screens/new_family/new_branch_from_ancestor_screen.dart';
import 'package:kashyap_mobile/screens/new_family/private_branch_outside_screen.dart';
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
  // The button may already be gone, which also makes a second tap harmless.
  if (finder.evaluate().isNotEmpty) {
    await tester.tap(finder, warnIfMissed: false);
  }
  await tester.pump();
  completer.complete();
  await tester.pumpAndSettle();
}

BranchesListInfo _branchesInfo({
  bool ne = false,
  bool canCreateBranch = true,
  bool hidePrivateDetails = false,
  int? totalPeopleCount = 140,
}) =>
    BranchesListInfo(
      familyName: ne ? 'गुरुङ परिवार' : 'Gurung Family',
      totalPeopleCount: totalPeopleCount,
      canCreateBranch: canCreateBranch,
      branches: [
        BranchSummary(
          id: 'b1',
          name: ne ? 'पोखरा शाखा' : 'Pokhara branch',
          firstAncestorName: ne ? 'हरि गुरुङ' : 'Hari Gurung',
          personCount: 43,
          adminNames: ne
              ? const ['मीना गुरुङ', 'राजु गुरुङ']
              : const ['Mina Gurung', 'Raju Gurung'],
        ),
        BranchSummary(
          id: 'b2',
          name: ne ? 'काठमाडौँ शाखा' : 'Kathmandu branch',
          firstAncestorName: ne ? 'पूर्ण महर्जन' : 'Purna Maharjan',
          personCount: 68,
          adminNames: ne
              ? const ['सुमन महर्जन', 'कमला तामाङ']
              : const ['Suman Maharjan', 'Kamala Tamang'],
        ),
        BranchSummary(
          id: 'b3',
          name: ne ? 'धरान शाखा' : 'Dharan branch',
          isPrivate: true,
          canViewDetails: !hidePrivateDetails,
          firstAncestorName: ne ? 'डम्बर गुरुङ' : 'Dambar Gurung',
          personCount: 29,
          adminNames: ne
              ? const ['दीपक राई', 'आशा गुरुङ']
              : const ['Deepak Rai', 'Asha Gurung'],
        ),
      ],
    );

NewBranchFromAncestorInfo _newBranchInfo({
  bool ne = false,
  int totalPeople = 43,
  bool overlapsPrivate = false,
  String? suggestedName,
  List<String> existingNames = const ['Kathmandu branch', 'Dharan branch'],
}) =>
    NewBranchFromAncestorInfo(
      suggestedBranchName:
          suggestedName ?? (ne ? 'पोखरा शाखा' : 'Pokhara branch'),
      existingBranchNames: existingNames,
      overlapsPrivateBranch: overlapsPrivate,
      chosenAncestor: BranchAncestorInfo(
        id: 'a1',
        name: ne ? 'हरि गुरुङ' : 'Hari Gurung',
        place: ne ? 'पोखरा' : 'Pokhara',
        familyName: ne ? 'गुरुङ परिवार' : 'Gurung Family',
        totalPeopleToMove: totalPeople,
        directChildren: totalPeople == 0
            ? const []
            : [
                DescendantPreviewChild(
                  id: 'c1',
                  name: ne ? 'विष्णु' : 'Bishnu',
                  belowCount: 13,
                ),
                DescendantPreviewChild(
                  id: 'c2',
                  name: ne ? 'लक्ष्मी' : 'Laxmi',
                  belowCount: 16,
                ),
                DescendantPreviewChild(
                  id: 'c3',
                  name: ne ? 'रमेश' : 'Ramesh',
                  belowCount: 11,
                ),
              ],
      ),
    );

MoveDoneUndoInfo _moveDoneInfo({
  bool ne = false,
  String? movedPersonName,
  bool canUndo = true,
  bool isUndoExpired = false,
  bool changedSinceMove = false,
  bool hasBeenUndone = false,
  DateTime? undoDeadline,
  String? helpContactLabel,
  String? notificationWarning,
}) =>
    MoveDoneUndoInfo(
      branchName: ne ? 'पोखरा शाखा' : 'Pokhara branch',
      movedCount: movedPersonName != null ? 1 : 43,
      movedPersonName: movedPersonName,
      firstAncestorName: ne ? 'हरि गुरुङ' : 'Hari Gurung',
      adminNames: ne
          ? const ['मीना गुरुङ', 'कमला चौधरी']
          : const ['Mina Gurung', 'Kamala Chaudhary'],
      membersNotified: true,
      notificationWarning: notificationWarning,
      canUndo: canUndo,
      isUndoExpired: isUndoExpired,
      changedSinceMove: changedSinceMove,
      hasBeenUndone: hasBeenUndone,
      undoDeadline: undoDeadline ?? DateTime(2027, 1, 2),
      helpContactLabel: helpContactLabel,
    );

BranchPrivacyInfo _privacyInfo({
  bool ne = false,
  bool isPrivate = false,
  bool isBranchAdmin = true,
  bool hasConnectedHouseholds = true,
  bool changedToday = false,
}) =>
    BranchPrivacyInfo(
      branchName: ne ? 'धरान शाखा' : 'Dharan branch',
      firstAncestorName: ne ? 'डम्बर गुरुङ' : 'Dambar Gurung',
      isPrivate: isPrivate,
      isBranchAdmin: isBranchAdmin,
      adminNames: ne
          ? const ['दीपक राई', 'आशा गुरुङ']
          : const ['Deepak Rai', 'Asha Gurung'],
      hasConnectedHouseholds: hasConnectedHouseholds,
      changedToday: changedToday,
    );

PrivateBranchOutsideInfo _outsideInfo({
  bool ne = false,
  bool isActive = true,
  bool justBecamePrivate = false,
  bool includeConnected = true,
  String? askContactLabel,
}) =>
    PrivateBranchOutsideInfo(
      branchName: ne ? 'धरान शाखा' : 'Dharan branch',
      viewerBranchName: ne ? 'पोखरा शाखा' : 'Pokhara branch',
      firstAncestorName: ne ? 'डम्बर गुरुङ' : 'Dambar Gurung',
      askContactLabel: askContactLabel ??
          (ne ? 'परिवारका मुख्य व्यवस्थापक' : 'the family owner'),
      isActive: isActive,
      justBecamePrivate: justBecamePrivate,
      connectedHouseholds: includeConnected
          ? [
              ConnectedHouseholdLink(
                id: 'l1',
                firstPersonName: ne ? 'आशा गुरुङ' : 'Asha Gurung',
                secondPersonName: ne ? 'कमल मगर' : 'Kamal Magar',
                relationNote: ne
                    ? 'विवाहबाट जोडिएको घरपरिवार'
                    : 'Household connected by marriage',
              ),
              ConnectedHouseholdLink(
                id: 'l2',
                firstPersonName: ne ? 'सलमा अन्सारी' : 'Salma Ansari',
                secondPersonName: ne ? 'इमरान अन्सारी' : 'Imran Ansari',
              ),
            ]
          : const [],
    );

void main() {
  setUpAll(loadFonts);

  Future<void> noop() async {}
  Future<void> noopBranch(BranchSummary _) async {}
  Future<void> noopName(String _) async {}
  Future<void> noopBool(bool _) async {}

  group('320px at 2.0 text scale without overflow', () {
    final pages = <(String, Widget Function(bool ne))>[
      (
        '11-branches',
        (ne) => BranchesScreen(
              info: _branchesInfo(ne: ne),
              onSelectBranch: noopBranch,
              onCreateBranch: noop,
              onViewMainTree: noop,
              onHelp: () {},
            ),
      ),
      (
        '12-new-branch-from-ancestor',
        (ne) => NewBranchFromAncestorScreen(
              info: _newBranchInfo(ne: ne),
              onChangeAncestor: noop,
              onConfirmMove: noopName,
              onCancel: () {},
            ),
      ),
      (
        '13-move-done-undo',
        (ne) => MoveDoneUndoScreen(
              info: _moveDoneInfo(ne: ne),
              onUndo: noop,
              onViewBranch: noop,
              onViewAllBranches: noop,
              onBack: () {},
            ),
      ),
      (
        '14-branch-private-switch',
        (ne) => BranchPrivacyScreen(
              info: _privacyInfo(ne: ne, isPrivate: true),
              onSavePrivacy: noopBool,
              onBack: () {},
            ),
      ),
      (
        '15-branch-seen-from-outside',
        (ne) => PrivateBranchOutsideScreen(
              info: _outsideInfo(ne: ne),
              onAsk: noop,
              onBackToViewerBranch: noop,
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

  group('11 BranchesScreen', () {
    testWidgets(
        'loading, error retry, empty, owner guard, custom word, double tap',
        (tester) async {
      await pumpSmall(
        tester,
        const BranchesScreen(isLoading: true),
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
        BranchesScreen(
          errorMessage: 'शाखाहरू लोड गर्न सकिएन।',
          onRetry: () async => retries++,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('branches-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        BranchesScreen(
          info: BranchesListInfo(
            familyName: 'Gurung Family',
            canCreateBranch: true,
          ),
          branchWord: const BranchWord(singularNe: 'खलक', singularEn: 'khalak'),
          onCreateBranch: noop,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('branches-empty')), findsOneWidget);
      expect(find.text('Create first khalak'), findsOneWidget);

      await pumpSmall(
        tester,
        BranchesScreen(
          info: _branchesInfo(
            canCreateBranch: false,
            hidePrivateDetails: true,
            totalPeopleCount: null,
          ),
          onSelectBranch: noopBranch,
          onViewMainTree: noop,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('branches-create')), findsNothing);
      expect(find.byKey(const Key('branches-owner-only-note')), findsOneWidget);
      expect(find.text('29 people'), findsNothing);
      expect(find.textContaining('Deepak Rai'), findsNothing);
      expect(find.textContaining('140'), findsNothing);
      expect(find.text('Ancestor: Dambar Gurung'), findsOneWidget);

      final completer = Completer<void>();
      var createCalls = 0;
      await pumpSmall(
        tester,
        BranchesScreen(
          info: _branchesInfo(ne: true),
          onCreateBranch: () async {
            createCalls++;
            await completer.future;
          },
          onViewMainTree: noop,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('गुरुङ परिवार'), findsOneWidget);
      expect(find.text('Gurung Family'), findsNothing);
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('branches-create')),
        completer,
      );
      expect(createCalls, 1);
    });
  });

  group('12 NewBranchFromAncestorScreen', () {
    testWidgets(
        'loading, error retry, empty, validation, edge cases, double tap',
        (tester) async {
      await pumpSmall(
        tester,
        const NewBranchFromAncestorScreen(isLoading: true),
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
        NewBranchFromAncestorScreen(
          errorMessage: 'Could not load ancestor.',
          onRetry: () async => retries++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('new-branch-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        NewBranchFromAncestorScreen(
          info: NewBranchFromAncestorInfo(),
          onChangeAncestor: noop,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('new-branch-empty')), findsOneWidget);

      await pumpSmall(
        tester,
        NewBranchFromAncestorScreen(
          info: _newBranchInfo(totalPeople: 0),
          onConfirmMove: noopName,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(
        find.byKey(const Key('new-branch-no-descendants')),
        findsOneWidget,
      );

      await pumpSmall(
        tester,
        NewBranchFromAncestorScreen(
          info: _newBranchInfo(overlapsPrivate: true),
          onConfirmMove: noopName,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(
        find.byKey(const Key('new-branch-overlap-error')),
        findsOneWidget,
      );

      final completer = Completer<void>();
      final submitted = <String>[];
      await pumpSmall(
        tester,
        NewBranchFromAncestorScreen(
          info: _newBranchInfo(suggestedName: 'Kathmandu branch'),
          branchWord: const BranchWord(singularNe: 'खलक', singularEn: 'khalak'),
          onConfirmMove: (name) async {
            submitted.add(name);
            await completer.future;
          },
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('new-branch-confirm')));
      expect(find.byKey(const Key('new-branch-name-error')), findsOneWidget);
      expect(submitted, isEmpty);

      await tester.enterText(
        find.byKey(const Key('new-branch-name-input')),
        'Pokhara khalak',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new-branch-name-error')), findsNothing);
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('new-branch-confirm')),
        completer,
      );
      expect(submitted, ['Pokhara khalak']);
    });

    testWidgets('shows Nothing was moved error and retries', (tester) async {
      var attempt = 0;
      await pumpSmall(
        tester,
        NewBranchFromAncestorScreen(
          info: _newBranchInfo(),
          onConfirmMove: (_) async {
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
      await _press(tester, find.byKey(const Key('new-branch-confirm')));
      expect(find.byKey(const Key('new-branch-action-error')), findsOneWidget);
      await _press(tester, find.byKey(const Key('new-branch-action-retry')));
      expect(attempt, 2);
      expect(find.byKey(const Key('new-branch-action-error')), findsNothing);
    });
  });

  group('13 MoveDoneUndoScreen', () {
    testWidgets(
        'shows 7-day deadline, guards double tap, retries undo, hides after expiry',
        (tester) async {
      await pumpSmall(
        tester,
        const MoveDoneUndoScreen(isLoading: true),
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
        MoveDoneUndoScreen(
          errorMessage: 'लोड हुन सकेन।',
          onRetry: () async => retries++,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('move-done-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        const MoveDoneUndoScreen(),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('move-done-empty')), findsOneWidget);

      await pumpSmall(
        tester,
        MoveDoneUndoScreen(
          info: _moveDoneInfo(
            isUndoExpired: true,
            undoDeadline: DateTime(2027, 1, 2),
            helpContactLabel: 'Mina Gurung (family owner)',
          ),
          onUndo: noop,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('move-done-undo-button')), findsNothing);
      expect(find.byKey(const Key('move-done-undo-expired')), findsOneWidget);
      expect(
        find.textContaining('Mina Gurung (family owner)'),
        findsOneWidget,
      );
      expect(find.textContaining('2 Jan 2027'), findsOneWidget);

      final completer = Completer<void>();
      var undoAttempts = 0;
      await pumpSmall(
        tester,
        MoveDoneUndoScreen(
          info: _moveDoneInfo(
            movedPersonName: 'Bishnu Gurung',
            undoDeadline: DateTime(2027, 1, 2),
          ),
          onUndo: () async {
            undoAttempts++;
            if (undoAttempts == 1) throw Exception('offline');
            await completer.future;
          },
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.text('Bishnu Gurung was moved'), findsOneWidget);
      expect(find.textContaining('2 Jan 2027'), findsOneWidget);
      await _press(tester, find.byKey(const Key('move-done-undo-button')));
      expect(find.byKey(const Key('move-done-action-error')), findsOneWidget);
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('move-done-action-retry')),
        completer,
      );
      expect(undoAttempts, 2);
      expect(find.byKey(const Key('move-done-undone-card')), findsOneWidget);
    });
  });

  group('14 BranchPrivacyScreen', () {
    testWidgets(
        'hides switch for non-admin, warns before turning on, respects cooldown',
        (tester) async {
      await pumpSmall(
        tester,
        const BranchPrivacyScreen(isLoading: true),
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
        BranchPrivacyScreen(
          errorMessage: 'Failed to load privacy.',
          onRetry: () async => retries++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('branch-privacy-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        const BranchPrivacyScreen(),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('branch-privacy-empty')), findsOneWidget);

      await pumpSmall(
        tester,
        BranchPrivacyScreen(
          info: _privacyInfo(isBranchAdmin: false),
          onSavePrivacy: noopBool,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('branch-privacy-switch')), findsNothing);
      expect(find.byKey(const Key('branch-privacy-save')), findsNothing);
      expect(find.byKey(const Key('branch-privacy-non-admin')), findsOneWidget);

      await pumpSmall(
        tester,
        BranchPrivacyScreen(
          info: _privacyInfo(
            hasConnectedHouseholds: false,
            changedToday: true,
          ),
          onSavePrivacy: noopBool,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('branch-privacy-cooldown')), findsOneWidget);
      expect(
        find.byKey(const Key('branch-privacy-no-connections')),
        findsOneWidget,
      );

      final completer = Completer<void>();
      final savedValues = <bool>[];
      await pumpSmall(
        tester,
        BranchPrivacyScreen(
          info: _privacyInfo(isPrivate: false),
          onSavePrivacy: (value) async {
            savedValues.add(value);
            await completer.future;
          },
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.text('What other branches will see'), findsOneWidget);
      expect(find.text('What other branches will not see'), findsOneWidget);
      expect(
        find.text('Connected relatives still see each other'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Everyone in the branch'),
        findsOneWidget,
      );
      await _press(tester, find.byKey(const Key('branch-privacy-switch')));
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('branch-privacy-save')),
        completer,
      );
      expect(savedValues, [true]);
      expect(find.byKey(const Key('branch-privacy-saved')), findsOneWidget);
    });
  });

  group('15 PrivateBranchOutsideScreen', () {
    testWidgets(
        'shows only name, ancestor, who to ask, connected relatives; double tap',
        (tester) async {
      await pumpSmall(
        tester,
        const PrivateBranchOutsideScreen(isLoading: true),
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
        PrivateBranchOutsideScreen(
          errorMessage: 'विवरण खुल्न सकेन।',
          onRetry: () async => retries++,
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await _press(tester, find.byKey(const Key('outside-branch-retry')));
      expect(retries, 1);

      await pumpSmall(
        tester,
        const PrivateBranchOutsideScreen(),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('outside-branch-empty')), findsOneWidget);

      await pumpSmall(
        tester,
        PrivateBranchOutsideScreen(
          info: _outsideInfo(isActive: false),
          onBack: () {},
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(find.byKey(const Key('outside-branch-inactive')), findsOneWidget);

      await pumpSmall(
        tester,
        PrivateBranchOutsideScreen(
          info: _outsideInfo(
            justBecamePrivate: true,
            includeConnected: false,
          ),
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      expect(
        find.byKey(const Key('outside-branch-just-private')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('outside-branch-no-connected')),
        findsOneWidget,
      );

      final completer = Completer<void>();
      var askCalls = 0;
      await pumpSmall(
        tester,
        PrivateBranchOutsideScreen(
          info: _outsideInfo(ne: true),
          onAsk: () async {
            askCalls++;
            await completer.future;
          },
          onBackToViewerBranch: noop,
        ),
        language: 'ne',
        dark: true,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('धरान शाखा'), findsNWidgets(2));
      expect(find.text('डम्बर गुरुङ'), findsOneWidget);
      expect(find.text('परिवारका मुख्य व्यवस्थापक'), findsOneWidget);
      expect(find.text('आशा गुरुङ ↔ कमल मगर'), findsOneWidget);
      expect(find.text('सलमा अन्सारी ↔ इमरान अन्सारी'), findsOneWidget);
      expect(find.text('२९ जना'), findsNothing);
      expect(find.text('Dharan branch'), findsNothing);
      await _tapTwiceWhilePending(
        tester,
        find.byKey(const Key('outside-branch-ask')),
        completer,
      );
      expect(askCalls, 1);
    });
  });

  group('pictures (UI_SNAPSHOT_DIR)', () {
    for (final look in looks) {
      final ne = look.language == 'ne';
      final pages = <String, Widget>{
        '11-branches': BranchesScreen(
          info: _branchesInfo(ne: ne),
          onSelectBranch: noopBranch,
          onCreateBranch: noop,
          onViewMainTree: noop,
          onHelp: () {},
        ),
        '12-new-branch-from-ancestor': NewBranchFromAncestorScreen(
          info: _newBranchInfo(ne: ne),
          onChangeAncestor: noop,
          onConfirmMove: noopName,
          onCancel: () {},
        ),
        '13-move-done-undo': MoveDoneUndoScreen(
          info: _moveDoneInfo(ne: ne),
          onUndo: noop,
          onViewBranch: noop,
          onViewAllBranches: noop,
          onBack: () {},
        ),
        '14-branch-private-switch': BranchPrivacyScreen(
          info: _privacyInfo(ne: ne, isPrivate: true),
          onSavePrivacy: noopBool,
          onBack: () {},
        ),
        '15-branch-seen-from-outside': PrivateBranchOutsideScreen(
          info: _outsideInfo(ne: ne),
          onAsk: noop,
          onBackToViewerBranch: noop,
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
