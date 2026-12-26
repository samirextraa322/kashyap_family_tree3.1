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
    Future<Color?> shown(Widget face) async {
      await tester.pumpWidget(MaterialApp(home: Center(child: face)));
      await tester.pumpAndSettle();
      return ground();
    }

    for (final name in ['Maya Adhikari', 'Govinda Adhikari', 'गोविन्द अधिकारी']) {
      // A chat or post row knows the person when the server names a photo.
      final onTree = await shown(PersonAvatar(
          api: api, personId: 'person-7', photoVersion: null, name: name));
      expect(
          await shown(MemberAvatar(
              api: api, photo: const {'personId': 'person-7'}, name: name)),
          onTree,
          reason: name);
      // Without an id the shown name is all there is.
      expect(await shown(MemberAvatar(api: api, photo: null, name: name)),
          HeritageAvatar.colorsFor(name).$1,
          reason: name);
    }
  });
}
