import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/date_typing.dart';

import 'native_session_test.dart' show jsonResponse;

/// Types one character at a time, the way a keyboard does.
String type(String keys, [String start = '']) {
  var value = TextEditingValue(
      text: start, selection: TextSelection.collapsed(offset: start.length));
  for (final key in keys.split('')) {
    final text = value.text + key;
    value = const DateTypingFormatter().formatEditUpdate(
        value,
        TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length)));
  }
  return value.text;
}

String erase(String text) {
  final next = text.substring(0, text.length - 1);
  return const DateTypingFormatter()
      .formatEditUpdate(
          TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length)),
          TextEditingValue(
              text: next,
              selection: TextSelection.collapsed(offset: next.length)))
      .text;
}

void main() {
  test('plain numbers, short months and Nepali digits become one form', () {
    expect(type('20400514'), '2040-05-14');
    expect(type('2040-5-14'), '2040-05-14');
    expect(type('2040/5/14'), '2040-05-14');
    expect(type('२०४०५१४'), '2040-51-4');
    expect(type('२०४०-५-१४'), '2040-05-14');
    expect(type('204005149'), '2040-05-14');
    expect(type('1990'), '1990');
  });

  test('a dash after the year or month stays, and alone means nothing', () {
    expect(type('2040-'), '2040-');
    expect(type('२०४०-'), '2040-');
    expect(type('2040-5-'), '2040-05-');
    expect(type('204005-'), '2040-05-');
    expect(type('2040--05'), '2040-05');
    expect(type('-'), '');
    expect(erase('2040-'), '2040');
    expect(typedDate('2040-'), '2040');
    expect(typedDate(' 2040-05-14 '), '2040-05-14');
  });

  test('erasing never gets stuck on a dash', () {
    var text = '2040-05-14';
    for (var i = 0; i < 10 && text.isNotEmpty; i++) {
      final next = erase(text);
      expect(next.length, lessThan(text.length));
      text = next;
    }
    expect(text, isEmpty);
  });

  test('a correction in the middle keeps the cursor where it was', () {
    const fixed = TextEditingValue(
        text: '2040-0-14', selection: TextSelection.collapsed(offset: 6));
    expect(
        const DateTypingFormatter().formatEditUpdate(
            const TextEditingValue(
                text: '2040-05-14',
                selection: TextSelection.collapsed(offset: 7)),
            fixed),
        fixed);
  });

  Future<List<Map<String, dynamic>>> openBirth(
      WidgetTester tester, bool approved) async {
    final saved = <Map<String, dynamic>>[];
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.url.path == '/capabilities') {
        return jsonResponse({'bsConversionApproved': approved});
      }
      if (request.method != 'GET') {
        saved.add(jsonDecode(request.body) as Map<String, dynamic>);
      }
      return jsonResponse({
        'onboarding': {'required': true, 'completed': false},
        'personalProfile': null,
      });
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: PersonalProfileGate(
            api: api,
            onSignOut: () async {},
            content: (_, __) => const Text('Home destination'))));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('onboarding-name')), 'Fictional Member');
    await tester.ensureVisible(find.byKey(const Key('onboarding-next')));
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    return saved;
  }

  testWidgets('an approved Nepali calendar comes first at sign-up',
      (tester) async {
    final saved = await openBirth(tester, true);
    expect(find.text('BS (Bikram Sambat)'), findsOneWidget);
    expect(find.textContaining('cannot be saved yet'), findsNothing);
    await tester.enterText(
        find.byKey(const Key('onboarding-birth')), '20400514');
    await tester.pumpAndSettle();
    expect(find.text('14 Bhadra 2040 BS'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('onboarding-save')));
    await tester.tap(find.byKey(const Key('onboarding-save')));
    await tester.pumpAndSettle();
    expect(saved.single['birthDate'], {'calendar': 'BS', 'value': '2040-05-14'});
  });

  testWidgets('a Nepali year the server cannot take points to AD',
      (tester) async {
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.url.path == '/capabilities') {
        return jsonResponse({'bsConversionApproved': true});
      }
      if (request.method != 'GET') return jsonResponse({}, 400);
      return jsonResponse({
        'onboarding': {'required': true, 'completed': false},
        'personalProfile': {
          'fullName': 'Fictional Elder',
          'birthDate': {'calendar': 'BS', 'value': '1995-05-14'}
        },
      });
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: PersonalProfileGate(
            api: api,
            onSignOut: () async {},
            content: (_, __) => const Text('Home destination'))));
    await tester.pumpAndSettle();
    for (final key in ['next', 'save']) {
      final button = find.byKey(Key('onboarding-$key'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('This BS date could not be saved'),
        findsOneWidget);
  });

  testWidgets('without approval AD stays first and BS says why',
      (tester) async {
    await openBirth(tester, false);
    expect(find.text('AD (Gregorian)'), findsOneWidget);
    await tester.tap(find.text('AD (Gregorian)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BS (Bikram Sambat)').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('cannot be saved yet'), findsOneWidget);
  });
}
