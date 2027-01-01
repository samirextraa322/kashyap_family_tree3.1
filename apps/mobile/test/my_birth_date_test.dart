import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/my_birth_date.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';

const token = 'h.eyJzdWIiOiJmaWN0aW9uYWwifQ.s';

GenealogyApiService api(
    {Map<String, Object?> person = const {},
    List<http.Request>? sent,
    http.Response? answer,
    String? reason}) {
  final service = GenealogyApiService(client: MockClient((request) async {
    sent?.add(request);
    return switch (request.url.path) {
      '/profile/me' => jsonResponse({
          'personId': 'me',
          'person': {'primaryNameEnglish': 'Fictional Member', ...person},
        }),
      '/change-requests/my-birth-date' =>
        answer ?? jsonResponse({'status': 'SAVED', 'sentToRelatives': 1}),
      '/change-requests' => jsonResponse({
          'confirmation': 'ADMIN',
          if (reason != null) 'confirmationReason': reason,
        }),
      _ => jsonResponse(<String, Object>{}),
    };
  }))
    ..setAuthToken(token);
  addTearDown(service.dispose);
  return service;
}

const field = Key('my-birth-date-field');
const save = Key('my-birth-date-save');

Future<void> press(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);

  testWidgets('Edit profile saves a first birth year', (tester) async {
    final sent = <http.Request>[];
    await pumpSmall(tester, ProfilePrivacyScreen(apiService: api(sent: sent)),
        language: 'en', dark: false, height: 5000);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(field));
    await tester.enterText(find.byKey(field), '२०४०');
    await press(tester, save);
    final body = sent.last.body;
    expect(sent.last.url.path, '/change-requests/my-birth-date');
    expect(jsonDecode(body), {'calendar': 'BS', 'value': '2040'});
    expect(find.textContaining('relatives can now confirm'), findsOneWidget);
    expect(find.byKey(const Key('my-birth-date-recorded')), findsOneWidget);
    expect(find.byKey(field), findsNothing);
  });

  testWidgets('an AD year alone is asked for in full, and nothing is sent',
      (tester) async {
    final sent = <http.Request>[];
    await pumpSmall(
        tester, MyBirthDateScreen(api: api(sent: sent)),
        language: 'en', dark: false, height: 1400);
    await tester.pumpAndSettle();
    await press(tester, const Key('my-birth-date-ad'));
    await tester.enterText(find.byKey(field), '1980');
    await press(tester, save);
    expect(find.textContaining('Write the whole date'), findsOneWidget);
    expect(sent.where((r) => r.method == 'POST'), isEmpty);
    expect(find.text('1980'), findsOneWidget);
  });

  testWidgets('a protected record keeps what was typed and points to an admin',
      (tester) async {
    await pumpSmall(
        tester,
        MyBirthDateScreen(
            api: api(
                answer: http.Response(
                    jsonEncode({'errorCode': 'BIRTH_DATE_NEEDS_REVIEW'}),
                    409))),
        language: 'en',
        dark: false,
        height: 1400);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(field), '2040');
    await press(tester, save);
    expect(find.textContaining('nothing was changed'), findsOneWidget);
    expect(find.text('Send it to an admin'), findsOneWidget);
    expect(find.byKey(field), findsOneWidget);
  });

  testWidgets('a recorded date is only changed by asking', (tester) async {
    await pumpSmall(tester,
        MyBirthDateScreen(api: api(person: {'birthYearBs': 2040})),
        language: 'en', dark: false, height: 1000);
    await tester.pumpAndSettle();
    expect(find.byKey(field), findsNothing);
    await press(tester, const Key('my-birth-date-change'));
    expect(find.byType(ChangeRequestScreen), findsOneWidget);
  });

  testWidgets('a date kept in AD is told in words in both calendars',
      (tester) async {
    await pumpSmall(tester,
        MyBirthDateScreen(api: api(person: {'birthDateAd': '1993-07-27'})),
        language: 'en', dark: false, height: 1000);
    await tester.pumpAndSettle();
    expect(find.text('12 Shrawan 2050 BS (27 Jul 1993 AD)'), findsOneWidget);
  });

  for (final look in looks) {
    testWidgets('after an addition waits only for the birth date (${look.name})',
        (tester) async {
      final ne = look.language == 'ne';
      await pumpSmall(
          tester,
          ChangeRequestScreen(
              personId: 'me',
              personName: 'Fictional Member',
              initialType: 'ADD_CHILD',
              apiService: api(reason: 'REQUESTER_BIRTH_DATE_MISSING')),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('child-nepali-name')), 'काल्पनिक बच्चा');
      final female = find.text(ne ? 'महिला' : 'Female');
      await tester.ensureVisible(female);
      await tester.pumpAndSettle();
      await tester.tap(female);
      await tester.pumpAndSettle();
      final living = find.text(ne ? 'जीवित' : 'Living');
      await tester.ensureVisible(living);
      await tester.pumpAndSettle();
      await tester.tap(living);
      await tester.pumpAndSettle();
      final submit = find.byKey(const ValueKey('new-proposal-submit'));
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(
          find.text(ne
              ? 'आफ्नो जन्म मिति थप्नुहोस्, अनि तपाईंका नातेदारले नै यो पुष्टि गर्न सक्छन्।'
              : 'Add your birth date, and your relatives can confirm it themselves.'),
          findsOneWidget);
      await picture(tester, 'birth-date-hint-${look.name}');
      await press(tester, const ValueKey('proposal-add-birth-date'));
      expect(find.byKey(field), findsOneWidget);
      expect(tester.takeException(), isNull);
      await picture(tester, 'birth-date-page-${look.name}');
    });
  }

  testWidgets('asking to change it asks for the birth date and nothing else',
      (tester) async {
    await pumpSmall(tester,
        MyBirthDateScreen(api: api(person: {'birthDateBs': '2052-11-02'})),
        language: 'en', dark: false, height: 1000);
    await tester.pumpAndSettle();
    await press(tester, const Key('my-birth-date-change'));
    expect(find.text('Now: 2 Falgun 2052 BS'), findsOneWidget);
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('edit-birth-date')))
            .controller!
            .text,
        '2052-11-02');
    for (final words in ['Add child', 'Record a passing', 'Birthplace']) {
      expect(find.text(words), findsNothing, reason: words);
    }
    expect(find.byKey(const ValueKey('edit-nepali-name')), findsNothing);
    // The recorded date sent back would change nothing.
    await press(tester, const ValueKey('new-proposal-submit'));
    expect(find.text('Write the right birth date.'), findsOneWidget);
  });
}
