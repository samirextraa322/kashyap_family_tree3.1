import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/services/families.dart';

import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show Families, family;
import 'support/pictures.dart';

void main() {
  setUpAll(loadFonts);

  test('NEXT-51 older family answers keep sharing available', () {
    expect(Family.fromJson(family()).mayShareCode, isTrue);
    expect(Family.fromJson(family()).codeSharing, 'EVERYBODY');
    expect(Family.fromJson(family()).canEditCodeSharing, isFalse);
  });

  for (final look in looks) {
    testWidgets('NEXT-51 owner sharing setting ${look.name} at 320px and 2x text', (tester) async {
      final s = Families()..made = true;
      s.current = {...family(), 'codeSharing': 'EVERYBODY', 'mayShareCode': true, 'canEditCodeSharing': true};
      final writes = <Map<String, dynamic>>[];
      s.also = (request) {
        if (request.method == 'PATCH' && request.url.path == '/families/family-1') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          writes.add(body);
          s.current = {...s.current, ...body};
          return jsonResponse(s.current);
        }
        return null;
      };
      addTearDown(s.api.dispose);
      await pumpSmall(tester, FamilyGroupScreen(api: s.api), language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      final radio = find.byKey(const Key('family-code-sharing-ADMINS'));
      await tester.scrollUntilVisible(radio, 250, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(radio);
      await tester.pumpAndSettle();
      await tester.tap(radio);
      await tester.pumpAndSettle();
      expect(writes, [{'codeSharing': 'ADMINS'}]);
      expect(tester.widget<RadioListTile<String>>(radio).value, 'ADMINS');
      expect(find.text(look.language == 'ne' ? 'व्यवस्थापक मात्र' : 'Only admins'), findsOneWidget);
      await picture(tester, 'next-51-setting-${look.name}');
      expect(tester.takeException(), isNull);
    });

    testWidgets('NEXT-51 restricted member sees admin names instead of share button ${look.name}', (tester) async {
      final s = Families()..made = true;
      s.current = {
        ...family(role: 'MEMBER', admins: [
          {'personId': 'fictional-admin', 'nameEnglish': 'Fictional Admin', 'nameNepali': 'काल्पनिक व्यवस्थापक', 'role': 'ADMIN'},
        ]),
        'codeSharing': 'ADMINS', 'mayShareCode': false, 'canEditCodeSharing': false,
        'codeSharers': [{'nameEnglish': 'Fictional Sharer', 'nameNepali': 'काल्पनिक सदस्य'}],
      };
      addTearDown(s.api.dispose);
      await pumpSmall(tester, AccessInviteScreen(api: s.api), language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('family-code-show')), findsNothing);
      expect(find.byKey(const Key('access-invite-share')), findsNothing);
      final message = find.text(look.language == 'ne'
        ? 'तपाईंको परिवारका व्यवस्थापकले मात्र कोड बाँड्नुहुन्छ। उहाँहरूमध्ये एक जनालाई सोध्नुहोस्।'
        : 'Only admins of your family share the code. Ask one of them.');
      expect(message, findsOneWidget);
      expect(find.text(look.language == 'ne' ? 'काल्पनिक व्यवस्थापक' : 'Fictional Admin'), findsNothing);
      expect(find.text(look.language == 'ne' ? 'काल्पनिक सदस्य' : 'Fictional Sharer'), findsOneWidget);
      await tester.ensureVisible(message);
      await picture(tester, 'next-51-member-${look.name}');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('NEXT-51 first family setting can appear without name edit; members cannot edit it', (tester) async {
    final s = Families()..made = true;
    s.current = {...family(firstFamily: true), 'codeSharing': 'ADMINS', 'canEditCodeSharing': true};
    addTearDown(s.api.dispose);
    await pumpSmall(tester, FamilyGroupScreen(api: s.api), language: 'en', dark: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('family-code-sharing-ADMINS')), findsOneWidget);
    expect(find.byKey(const Key('family-group-edit')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    s.current = {...family(role: 'MEMBER'), 'codeSharing': 'ADMINS', 'canEditCodeSharing': false};
    await pumpSmall(tester, FamilyGroupScreen(api: s.api), language: 'en', dark: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('family-code-sharing-ADMINS')), findsNothing);
  });
}
