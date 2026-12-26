import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/person_avatar.dart';

void main() {
  test('the same name is the same colour, with or without a note', () {
    expect(HeritageAvatar.colorsFor('Maya  Adhikari (Fictional)'),
        HeritageAvatar.colorsFor('Maya Adhikari'));
    expect(HeritageAvatar.initialsFor('Maya Adhikari'), 'MA');
    expect(HeritageAvatar.initialsFor('माया अधिकारी'), 'मा');
  });

  testWidgets('a person page and a chat row give one person one colour',
      (tester) async {
    Color? ground() => (tester
            .widget<Container>(find.descendant(
                of: find.byType(HeritageAvatar),
                matching: find.byType(Container)))
            .decoration as BoxDecoration)
        .color;
    final api = GenealogyApiService();
    addTearDown(api.dispose);
    for (final name in ['Maya Adhikari', 'Govinda Adhikari', 'गोविन्द अधिकारी']) {
      // A tree page knows the person; a chat or post without a photo does not.
      await tester.pumpWidget(MaterialApp(
          home: Center(
              child: PersonAvatar(
                  api: api,
                  personId: 'person-$name',
                  photoVersion: null,
                  name: name))));
      await tester.pumpAndSettle();
      final onTree = ground();
      await tester.pumpWidget(MaterialApp(
          home: Center(
              child: MemberAvatar(api: api, photo: null, name: name))));
      await tester.pumpAndSettle();
      expect(ground(), onTree, reason: name);
    }
  });
}
