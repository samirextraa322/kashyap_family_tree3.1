import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/localization/account_deletion_labels.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/localized_counter.dart';
import 'package:kashyap_mobile/widgets/stale_notice.dart';

Widget _app(Widget home, {Locale locale = const Locale('ne')}) => MaterialApp(
      theme: AppTheme.light,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: home),
    );

void main() {
  test('point 2: Nepali deletion warning names everyone in the chat', () {
    final deletedBody = accountDeletionLabels(nepali: true)['deletedBody']!;
    expect(
      deletedBody,
      contains(
          'तपाईंले पठाएका सन्देशहरू मेटिन्छन् र तपाईं समूहबाट बाहिरिनुहुन्छ। '
          'कुराकानीमा भएका सबै जनाले मेटाएपछि वा समूह बन्द भएको ९० दिनपछि पूरा कुराकानी हट्छ।'),
    );
    expect(deletedBody, isNot(contains('दुई जनाले')));
    expect(deletedBody, isNot(contains('अक्षरहरू')));
  });

  testWidgets('point 13: StaleNotice uses Nepali 12-hour clock',
      (tester) async {
    final now = DateTime.now();
    final saved = DateTime(now.year, now.month, now.day, 21, 40);
    await tester.pumpWidget(_app(
      StaleNotice(savedAt: saved, onRetry: () async {}),
      locale: const Locale('ne'),
    ));
    await tester.pump();
    final text =
        tester.widget<Text>(find.byKey(const ValueKey('stale-notice'))).data!;
    expect(text, contains('राति\u00A0९:४०'));
    expect(text, isNot(contains('२१:४०')));
  });

  testWidgets('point 13: localizedCounter formats Nepali and English digits',
      (tester) async {
    final controller = TextEditingController(text: '1234567890');
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(
      TextField(
        maxLength: 150,
        controller: controller,
        buildCounter: localizedCounter,
      ),
      locale: const Locale('ne'),
    ));
    await tester.pump();
    expect(find.text('१०/१५०'), findsOneWidget);
    expect(find.text('10/150'), findsNothing);

    await tester.pumpWidget(_app(
      TextField(
        maxLength: 150,
        controller: controller,
        buildCounter: localizedCounter,
      ),
      locale: const Locale('en'),
    ));
    await tester.pump();
    expect(find.text('10/150'), findsOneWidget);
  });
}
