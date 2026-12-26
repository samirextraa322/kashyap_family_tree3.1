import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';
import 'package:kashyap_mobile/screens/start/start_family_screen.dart';

import 'join_29_test.dart' show key, newcomerHome;
import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show Families, family;
import 'start_right_test.dart' show press;
import 'support/pictures.dart';

/// Every new page in light, dark, both languages, and on a 320 px phone with
/// text at twice the size. Pictures with --dart-define=UI_SNAPSHOT_DIR=<folder>.
final _members = jsonResponse({
  'hasMore': false,
  'items': [
    {
      'id': 'c',
      'primaryNameNepali': 'मिङ्मा तामाङ',
      'primaryNameEnglish': 'Mingma Tamang',
      'isClaimed': true,
      'livingStatus': 'LIVING',
    }
  ]
});

void main() {
  setUpAll(loadFonts);

  final sizes = [
    (name: '', width: 390.0, height: 844.0, scale: 1.0),
    (name: '-small', width: 320.0, height: 640.0, scale: 2.0),
  ];

  Families owner(bool ne) => Families()
    ..made = true
    ..current = family(
        ne: 'तामाङ परिवार',
        en: ne ? null : 'Tamang Family',
        place: ne ? 'लमजुङ' : 'Lamjung',
        members: 3,
        people: 12,
        admins: [
          {
            'personId': 'me',
            'nameNepali': 'लाक्पा तामाङ',
            'nameEnglish': 'Lakpa Tamang',
            'role': 'OWNER'
          },
          {
            'personId': 'b',
            'nameNepali': 'दावा तामाङ',
            'nameEnglish': 'Dawa Tamang',
            'role': 'ADMIN'
          },
        ]);

  final pages = <String,
      (Widget Function(bool ne), Future<void> Function(WidgetTester)?)>{
    'choice': (
      (ne) => StartChoiceScreen(
          onInvited: () {},
          onStartNew: () {},
          onLater: () {},
          onChangeLanguage: () {}),
      null
    ),
    'name': ((ne) => StartFamilyScreen(api: Families().api), null),
    'place': (
      (ne) => StartFamilyScreen(api: Families().api),
      (tester) => press(tester, key('family-name-skip-bottom'))
    ),
    'people': (
      (ne) => StartFamilyScreen(api: Families().api),
      (tester) async {
        await press(tester, key('family-name-skip-bottom'));
        await press(tester, key('photo-place-skip-bottom'));
      }
    ),
    'refused': (
      (ne) => StartFamilyScreen(
          api: Families(refused: 'ADULT_AGE_NOT_KNOWN').api),
      null
    ),
    'group': ((ne) => FamilyGroupScreen(api: owner(ne).api), null),
    'group-end': (
      (ne) => FamilyGroupScreen(api: owner(ne).api),
      (tester) async {
        await tester.drag(find.byType(ListView), const Offset(0, -2000));
      }
    ),
    'edit': (
      (ne) => FamilyGroupScreen(api: owner(ne).api),
      (tester) => press(tester, key('family-group-edit'))
    ),
    'hand-over': (
      (ne) {
        final s = owner(ne);
        s.also = (request) => request.url.path == '/genealogy/search'
            ? _members
            : null;
        return FamilyGroupScreen(api: s.api);
      },
      (tester) async {
        await tester.scrollUntilVisible(key('family-hand-over'), 200,
            scrollable: find.byType(Scrollable).first);
        await press(tester, key('family-hand-over'));
        await press(tester, key('family-member-c'));
      }
    ),
    'home-row': (
      (ne) => newcomerHome(Families().api),
      (tester) => tester.ensureVisible(key('newcomer-start-family'))
    ),
  };

  for (final look in looks) {
    for (final size in sizes) {
      for (final MapEntry(key: name, value: page) in pages.entries) {
        testWidgets('$name ${look.name}${size.name}', (tester) async {
          await pumpSmall(tester, page.$1(look.language == 'ne'),
              language: look.language,
              dark: look.dark,
              width: size.width,
              height: size.height,
              scale: size.scale);
          await tester.pumpAndSettle();
          await page.$2?.call(tester);
          await tester.pumpAndSettle();
          await picture(tester, '$name-${look.name}${size.name}');
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
