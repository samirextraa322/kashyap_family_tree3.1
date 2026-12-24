import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';

void main() {
  test('a person keeps one colour in both languages', () {
    expect(HeritageAvatar.colorsFor('person-1'),
        HeritageAvatar.colorsFor('person-1'));
    expect(HeritageAvatar.initialsFor('Maya Adhikari'), 'MA');
    expect(HeritageAvatar.initialsFor('माया अधिकारी'), 'मा');
  });

  testWidgets('the avatar colour follows the id, not the shown name',
      (tester) async {
    Color? ground() => (tester
            .widget<Container>(find.descendant(
                of: find.byType(HeritageAvatar),
                matching: find.byType(Container)))
            .decoration as BoxDecoration)
        .color;
    Future<Color?> draw(String name) async {
      await tester.pumpWidget(MaterialApp(
          home: Center(child: HeritageAvatar(name: name, colorKey: 'person-1'))));
      return ground();
    }

    final english = await draw('Maya Adhikari');
    expect(await draw('माया अधिकारी'), english);
  });
}
