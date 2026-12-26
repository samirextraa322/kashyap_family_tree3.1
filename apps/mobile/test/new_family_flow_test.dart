import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/new_family/family_name_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_photo_place_screen.dart';
import 'package:kashyap_mobile/screens/new_family/first_people_screen.dart';
import 'package:kashyap_mobile/screens/new_family/new_family_draft.dart';
import 'package:kashyap_mobile/screens/new_family/new_family_flow.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';

import 'support/pictures.dart';

/// Valid 1x1 transparent PNG so Image.memory decodes cleanly in widget tests.
final Uint8List _testPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String value) async {
  final field = find.byKey(Key(key));
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);

  group('NewFamilyDraft', () {
    test('starts empty and supports add, edit, remove, and clearing', () {
      final empty = NewFamilyDraft();
      expect(empty.isEmpty, isTrue);
      expect(empty.familyName, isNull);
      expect(empty.homePlace, isNull);
      expect(empty.photoBytes, isNull);
      expect(empty.people, isEmpty);
      expect(empty.memberCount, 1);

      final withFather = empty.withPerson(DraftRelation.father, '  Bir Bahadur  ');
      expect(withFather.isEmpty, isFalse);
      expect(withFather.memberCount, 2);
      expect(
        withFather.personFor(DraftRelation.father),
        const DraftPerson(relation: DraftRelation.father, name: 'Bir Bahadur'),
      );

      final edited = withFather.withPerson(DraftRelation.father, 'Ram Bahadur');
      expect(edited.people.length, 1);
      expect(edited.personFor(DraftRelation.father)?.name, 'Ram Bahadur');

      final removed = edited.withPerson(DraftRelation.father, '   ');
      expect(removed.people, isEmpty);

      final full = removed.copyWith(
        familyName: 'Tamang Family',
        homePlace: 'Dharan',
        photoBytes: _testPng,
      );
      expect(
        full,
        NewFamilyDraft(
          familyName: 'Tamang Family',
          homePlace: 'Dharan',
          photoBytes: Uint8List.fromList(_testPng),
        ),
      );
      expect(
        full.copyWith(clearFamilyName: true).familyName,
        isNull,
      );
      expect(
        full.copyWith(clearHomePlace: true, clearPhoto: true).isEmpty,
        isFalse,
      );
    });
  });

  group('responsive layout without overflow', () {
    const sizes = [
      (width: 320.0, height: 640.0, scale: 1.0),
      (width: 320.0, height: 640.0, scale: 1.3),
      (width: 320.0, height: 640.0, scale: 2.0),
      (width: 390.0, height: 844.0, scale: 1.0),
      (width: 390.0, height: 844.0, scale: 1.3),
      (width: 390.0, height: 844.0, scale: 2.0),
    ];

    final pages = <(String, Widget Function())>[
      (
        'start-choice',
        () => StartChoiceScreen(
              onInvited: () {},
              onStartNew: () {},
              onChangeLanguage: () {},
            ),
      ),
      (
        'family-name',
        () => FamilyNameScreen(
              onContinue: (_) {},
              onSkip: () {},
              onBack: () {},
            ),
      ),
      (
        'photo-place',
        () => FamilyPhotoPlaceScreen(
              onContinue: (_, __) {},
              onSkip: () {},
              onBack: () {},
            ),
      ),
      (
        'first-people',
        () => FirstPeopleScreen(
              familyName: 'Sherpa Family',
              selfName: 'Lakpa Sherpa',
              onFinish: (_) {},
              onSkip: () {},
              onBack: () {},
            ),
      ),
    ];

    for (final (name, buildPage) in pages) {
      for (final lang in ['en', 'ne']) {
        for (final size in sizes) {
          testWidgets(
            '$name ($lang ${size.width.toInt()}px @${size.scale}x) has no overflow',
            (tester) async {
              await pumpSmall(
                tester,
                buildPage(),
                language: lang,
                dark: false,
                width: size.width,
                height: size.height,
                scale: size.scale,
              );
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }

    for (final (name, buildPage) in pages) {
      for (final look in looks) {
        testWidgets(
          '$name renders in ${look.name}',
          (tester) async {
            await pumpSmall(
              tester,
              buildPage(),
              language: look.language,
              dark: look.dark,
              width: 390,
              height: 844,
              scale: 1,
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('StartChoiceScreen wording and actions', () {
    testWidgets('shows English wording only and fires callbacks', (tester) async {
      var invited = 0;
      var started = 0;
      var langChanged = 0;
      await pumpSmall(
        tester,
        StartChoiceScreen(
          isOffline: true,
          onInvited: () => invited++,
          onStartNew: () => started++,
          onChangeLanguage: () => langChanged++,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      expect(find.text('Where would you like to begin?'), findsOneWidget);
      expect(find.text('My family invited me'), findsOneWidget);
      expect(find.text("Start my family's tree"), findsOneWidget);
      expect(find.text('Change language'), findsOneWidget);
      expect(
        find.text('No connection right now. Try again when you are back online.'),
        findsOneWidget,
      );
      expect(find.text('वंशावली'), findsNothing);

      expect(
        tester.getSize(find.byKey(const Key('start-choice-language'))).height,
        greaterThanOrEqualTo(48),
      );

      await _press(tester, find.byKey(const Key('start-choice-invited')));
      await _press(tester, find.byKey(const Key('start-choice-new')));
      await _press(tester, find.byKey(const Key('start-choice-language')));
      expect(invited, 1);
      expect(started, 1);
      expect(langChanged, 1);
    });

    testWidgets('shows Nepali wording only', (tester) async {
      await pumpSmall(
        tester,
        StartChoiceScreen(
          onInvited: () {},
          onStartNew: () {},
          onChangeLanguage: () {},
        ),
        language: 'ne',
        dark: true,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      expect(find.text('तपाईं कहाँबाट सुरु गर्न चाहनुहुन्छ?'), findsOneWidget);
      expect(find.text('मेरो परिवारले निम्तो पठाएको छ'), findsOneWidget);
      expect(find.text('मेरो परिवारको वृक्ष सुरु गर्नुहोस्'), findsOneWidget);
      expect(find.text('भाषा बदल्नुहोस्'), findsOneWidget);
      expect(find.text('Bansawali'), findsNothing);
    });
  });

  group('FamilyNameScreen', () {
    testWidgets('updates live preview, allows empty continue, guards length', (tester) async {
      String? submitted = 'sentinel';
      var skipped = 0;
      await pumpSmall(
        tester,
        FamilyNameScreen(
          onContinue: (value) => submitted = value,
          onSkip: () => skipped++,
          onBack: () {},
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      expect(find.text('Step 1 of 3'), findsOneWidget);
      expect(find.text('My Family'), findsOneWidget);

      await _enter(tester, 'family-name-input', 'Tamang Family');
      expect(find.text('Tamang Family'), findsNWidgets(2));

      await _press(tester, find.byKey(const Key('family-name-continue')));
      expect(submitted, 'Tamang Family');

      // Over 60 characters shows inline note and disables Continue, while Skip works.
      await _enter(tester, 'family-name-input', 'A' * 61);
      expect(find.byKey(const Key('family-name-error')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('family-name-continue')))
            .onPressed,
        isNull,
      );
      await _press(tester, find.byKey(const Key('family-name-skip-bottom')));
      expect(skipped, 1);

      // Clearing allows continuing with null.
      await _enter(tester, 'family-name-input', '   ');
      await _press(tester, find.byKey(const Key('family-name-continue')));
      expect(submitted, isNull);
    });

    testWidgets('uses Nepali numerals and wording', (tester) async {
      await pumpSmall(
        tester,
        FamilyNameScreen(
          onContinue: (_) {},
          onSkip: () {},
          onBack: () {},
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      expect(find.text('चरण १ / ३'), findsOneWidget);
      expect(find.text('परिवारको नाम के राख्ने?'), findsOneWidget);
      expect(find.text('मेरो परिवार'), findsOneWidget);
      expect(find.text('१ सदस्य · भर्खरै सुरु भएको'), findsOneWidget);
    });
  });

  group('FamilyPhotoPlaceScreen', () {
    testWidgets('handles injected photo picker, remove, chips, and empty state', (tester) async {
      Uint8List? pickedPhoto;
      String? pickedPlace;
      await pumpSmall(
        tester,
        FamilyPhotoPlaceScreen(
          pickPhoto: () async => _testPng,
          onContinue: (photo, place) {
            pickedPhoto = photo;
            pickedPlace = place;
          },
          onSkip: () {},
          onBack: () {},
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      // Home place starts empty — never pre-filled.
      final field = tester.widget<TextField>(find.byKey(const Key('photo-place-input')));
      expect(field.controller?.text, isEmpty);

      // Pick photo via injected callback.
      await _press(tester, find.byKey(const Key('photo-place-add-photo')));
      expect(find.byKey(const Key('photo-place-remove-photo')), findsOneWidget);

      // Remove photo clears it cleanly.
      await _press(tester, find.byKey(const Key('photo-place-remove-photo')));
      expect(find.byKey(const Key('photo-place-add-photo')), findsOneWidget);

      // Pick again and choose a quick chip.
      await _press(tester, find.byKey(const Key('photo-place-add-photo')));
      await _press(tester, find.byKey(const Key('photo-place-chip-1')));
      expect(field.controller?.text, 'Pokhara');

      await _press(tester, find.byKey(const Key('photo-place-continue')));
      expect(pickedPhoto, _testPng);
      expect(pickedPlace, 'Pokhara');
    });

    testWidgets('shows friendly error on permission denial and oversized photo', (tester) async {
      var mode = 'permission';
      await pumpSmall(
        tester,
        FamilyPhotoPlaceScreen(
          pickPhoto: () async {
            if (mode == 'permission') {
              throw PlatformException(code: 'permission_denied');
            }
            return Uint8List(NewFamilyDraft.maxPhotoBytes + 1);
          },
          onContinue: (_, __) {},
          onSkip: () {},
          onBack: () {},
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      await _press(tester, find.byKey(const Key('photo-place-add-photo')));
      expect(
        find.text('Allow photo access in phone settings to pick an image, or skip for now.'),
        findsOneWidget,
      );

      mode = 'large';
      await _press(tester, find.byKey(const Key('photo-place-add-photo')));
      expect(
        find.text('That photo is too large. Try a smaller photo or continue without one.'),
        findsOneWidget,
      );
    });
  });

  group('FirstPeopleScreen', () {
    testWidgets('never invents self name and lets user add, edit, and remove', (tester) async {
      List<DraftPerson>? saved;
      await pumpSmall(
        tester,
        FirstPeopleScreen(
          onFinish: (people) => saved = people,
          onSkip: () {},
          onBack: () {},
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      // Neutral fallback labels only.
      expect(find.text('My Family'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('Lakpa Sherpa'), findsNothing);

      // Add father.
      await _press(tester, find.byKey(const Key('first-people-slot-father')));
      await _enter(tester, 'first-people-person-input', 'Bir Bahadur Magar');
      await _press(tester, find.byKey(const Key('first-people-person-save')));
      expect(find.text('Bir Bahadur Magar'), findsOneWidget);

      // Edit and remove father.
      await _press(tester, find.byKey(const Key('first-people-slot-father')));
      await _press(tester, find.byKey(const Key('first-people-person-remove')));
      expect(find.text('Bir Bahadur Magar'), findsNothing);

      // Add mother and finish.
      await _press(tester, find.byKey(const Key('first-people-slot-mother')));
      await _enter(tester, 'first-people-person-input', 'Maya Magar');
      await _press(tester, find.byKey(const Key('first-people-person-save')));

      await _press(tester, find.byKey(const Key('first-people-finish')));
      expect(saved, const [
        DraftPerson(relation: DraftRelation.mother, name: 'Maya Magar'),
      ]);
    });

    testWidgets('shows Nepali wording and opens help dialog', (tester) async {
      await pumpSmall(
        tester,
        FirstPeopleScreen(
          familyName: 'शेर्पा परिवार',
          selfName: 'लाक्पा शेर्पा',
          onFinish: (_) {},
          onSkip: () {},
          onBack: () {},
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      expect(find.text('शेर्पा परिवार'), findsOneWidget);
      expect(find.text('लाक्पा शेर्पा'), findsOneWidget);
      expect(find.text('बुबा'), findsOneWidget);
      expect(find.text('आमा'), findsOneWidget);
      expect(find.text('जीवनसाथी'), findsOneWidget);
      expect(find.text('सन्तान'), findsOneWidget);
      expect(find.text('मेरो परिवारको वृक्ष हेर्नुहोस्'), findsOneWidget);

      await _press(tester, find.byKey(const Key('first-people-help')));
      expect(find.text('तपाईंबाट सुरु गर्नुहोस्'), findsOneWidget);
      await _press(tester, find.text('ठीक छ'));
      expect(find.text('तपाईंबाट सुरु गर्नुहोस्'), findsNothing);
    });
  });

  group('NewFamilyFlow end-to-end', () {
    testWidgets('Back keeps answers and onFinished gets exactly what was typed', (tester) async {
      NewFamilyDraft? finished;
      await pumpSmall(
        tester,
        NewFamilyFlow(
          pickPhoto: () async => _testPng,
          onFinished: (draft) => finished = draft,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      await _press(tester, find.byKey(const Key('start-choice-new')));
      await _enter(tester, 'family-name-input', 'Rai Family');
      await _press(tester, find.byKey(const Key('family-name-continue')));

      await _press(tester, find.byKey(const Key('photo-place-add-photo')));
      await _enter(tester, 'photo-place-input', 'Dhankuta');

      // Back to step 1 keeps family name and going forward keeps photo + place.
      await _press(tester, find.byKey(const Key('photo-place-back')));
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('family-name-input')))
            .controller
            ?.text,
        'Rai Family',
      );
      await _press(tester, find.byKey(const Key('family-name-continue')));
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('photo-place-input')))
            .controller
            ?.text,
        'Dhankuta',
      );
      expect(find.byKey(const Key('photo-place-remove-photo')), findsOneWidget);

      await _press(tester, find.byKey(const Key('photo-place-continue')));
      expect(find.text('Rai Family'), findsOneWidget);

      await _press(tester, find.byKey(const Key('first-people-slot-father')));
      await _enter(tester, 'first-people-person-input', 'Dhan Bahadur Rai');
      await _press(tester, find.byKey(const Key('first-people-person-save')));

      // Back to step 2 and forward again keeps the added person.
      await _press(tester, find.byKey(const Key('first-people-back')));
      await _press(tester, find.byKey(const Key('photo-place-continue')));
      expect(find.text('Dhan Bahadur Rai'), findsOneWidget);

      await _press(tester, find.byKey(const Key('first-people-finish')));
      expect(finished, isNotNull);
      expect(finished!.familyName, 'Rai Family');
      expect(finished!.homePlace, 'Dhankuta');
      expect(finished!.photoBytes, _testPng);
      expect(finished!.people, const [
        DraftPerson(relation: DraftRelation.father, name: 'Dhan Bahadur Rai'),
      ]);
    });

    testWidgets('Skip leaves out only the skipped step answers', (tester) async {
      NewFamilyDraft? finished;
      await pumpSmall(
        tester,
        NewFamilyFlow(
          pickPhoto: () async => _testPng,
          onFinished: (draft) => finished = draft,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      await _press(tester, find.byKey(const Key('start-choice-new')));
      await _enter(tester, 'family-name-input', 'Discarded Name');
      await _press(tester, find.byKey(const Key('family-name-skip-bottom')));

      await _enter(tester, 'photo-place-input', 'Discarded Place');
      await _press(tester, find.byKey(const Key('photo-place-add-photo')));
      await _press(tester, find.byKey(const Key('photo-place-skip-bottom')));

      await _press(tester, find.byKey(const Key('first-people-slot-spouse')));
      await _enter(tester, 'first-people-person-input', 'Sita Rai');
      await _press(tester, find.byKey(const Key('first-people-person-save')));
      await _press(tester, find.byKey(const Key('first-people-skip')));

      expect(finished, isNotNull);
      expect(finished!.isEmpty, isTrue);
      expect(finished!.familyName, isNull);
      expect(finished!.homePlace, isNull);
      expect(finished!.photoBytes, isNull);
      expect(finished!.people, isEmpty);
    });

    testWidgets('Skip on one step keeps answers from other steps', (tester) async {
      NewFamilyDraft? finished;
      await pumpSmall(
        tester,
        NewFamilyFlow(
          pickPhoto: () async => _testPng,
          onFinished: (draft) => finished = draft,
        ),
        language: 'ne',
        dark: true,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      await _press(tester, find.byKey(const Key('start-choice-new')));
      await _enter(tester, 'family-name-input', 'लिम्बू परिवार');
      await _press(tester, find.byKey(const Key('family-name-continue')));

      await _press(tester, find.byKey(const Key('photo-place-skip-bottom')));

      await _press(tester, find.byKey(const Key('first-people-slot-child')));
      await _enter(tester, 'first-people-person-input', 'अनिश लिम्बू');
      await _press(tester, find.byKey(const Key('first-people-person-save')));
      await _press(tester, find.byKey(const Key('first-people-finish')));

      expect(finished, isNotNull);
      expect(finished!.familyName, 'लिम्बू परिवार');
      expect(finished!.homePlace, isNull);
      expect(finished!.photoBytes, isNull);
      expect(finished!.people, const [
        DraftPerson(relation: DraftRelation.child, name: 'अनिश लिम्बू'),
      ]);
    });
  });
}
