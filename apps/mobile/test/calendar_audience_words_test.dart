import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/calendar_event_card.dart';

void main() {
  for (final (locale, family, branch, invited) in [
    (
      'en',
      'Close family and invited people only',
      'Everyone in the branch',
      'Invited people only'
    ),
    (
      'ne',
      'नजिकको परिवार र निम्तो पाएकाहरू मात्र',
      'शाखाका सबैले देख्छन्',
      'निम्तो पाएकाहरू मात्र'
    ),
  ]) {
    testWidgets('who sees an event is said in words that mean it ($locale)',
        (tester) async {
      final said = <String, String>{};
      await tester.pumpWidget(MaterialApp(
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(builder: (context) {
          for (final scope in [
            'FAMILY',
            'IMMEDIATE_FAMILY',
            'BRANCH',
            'INVITED_ONLY'
          ]) {
            said[scope] = calendarAudienceText(context, scope);
          }
          return const SizedBox.shrink();
        }),
      ));
      await tester.pumpAndSettle();
      expect(said, {
        'FAMILY': family,
        'IMMEDIATE_FAMILY': family,
        'BRANCH': branch,
        'INVITED_ONLY': invited,
      });
    });
  }
}
