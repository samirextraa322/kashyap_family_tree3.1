import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/new_family/family_name_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_photo_place_screen.dart';
import 'package:kashyap_mobile/screens/new_family/first_people_screen.dart';
import 'package:kashyap_mobile/screens/new_family/new_family_draft.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';

import 'support/pictures.dart';

/// Pictures only: --dart-define=UI_SNAPSHOT_DIR=<folder>.
void main() {
  setUpAll(loadFonts);
  void nothing([Object? _, Object? __]) {}
  for (final look in looks) {
    final ne = look.language == 'ne';
    final pages = <String, Widget>{
      '1-start': StartChoiceScreen(
          onInvited: nothing, onStartNew: nothing, onChangeLanguage: nothing),
      '2-name': FamilyNameScreen(
          initialName: ne ? 'तामाङ परिवार' : 'Tamang family',
          onContinue: nothing,
          onSkip: nothing,
          onBack: nothing),
      '3-photo-place': FamilyPhotoPlaceScreen(
          onContinue: nothing, onSkip: nothing, onBack: nothing),
      '4-people': FirstPeopleScreen(
          familyName: ne ? 'शेर्पा परिवार' : 'Sherpa family',
          selfName: ne ? 'लाक्पा शेर्पा' : 'Lakpa Sherpa',
          initialPeople: [
            DraftPerson(
                relation: DraftRelation.father,
                name: ne ? 'दावा शेर्पा' : 'Dawa Sherpa')
          ],
          onFinish: nothing,
          onSkip: nothing,
          onBack: nothing),
    };
    for (final MapEntry(key: name, value: page) in pages.entries) {
      testWidgets('$name ${look.name}', (tester) async {
        await pumpSmall(tester, page,
            language: look.language,
            dark: look.dark,
            width: 390,
            height: 844,
            scale: 1);
        await tester.pumpAndSettle();
        await picture(tester, '$name-${look.name}');
        expect(tester.takeException(), isNull);
      });
    }
  }
}
