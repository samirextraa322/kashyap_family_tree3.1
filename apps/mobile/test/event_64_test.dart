import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:kashyap_mobile/localization/bs_calendar_labels.dart';

Future<String> _said(WidgetTester tester, String language, DateTime wall) async {
  late String said;
  await tester.pumpWidget(MaterialApp(
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Builder(builder: (context) {
        said = context.chosenDayAndTime(wall);
        return const SizedBox.shrink();
      })));
  await tester.pumpAndSettle();
  return said;
}

/// docs/redesign/EVENT-64.md
void main() {
  final wall = DateTime.utc(2027, 1, 2, 10);

  testWidgets('a chosen day is said in the Nepali calendar first', (tester) async {
    final said = await _said(tester, 'ne', wall);
    expect(said, startsWith('१८ पुस २०८३'));
    expect(said, contains('जनवरी २०२७'));
  });

  testWidgets('in English it stays as it was', (tester) async {
    expect(await _said(tester, 'en', wall), startsWith('2 Jan 2027'));
  });
}
