import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/family_choice.dart';
import 'native_session_test.dart' show jsonResponse;

Future<void> choose(WidgetTester tester, String key, String label) async {
  final question = find.byKey(ValueKey(key));
  final answer = find.descendant(of: question, matching: find.text(label));
  await tester.ensureVisible(answer);
  await tester.pumpAndSettle();
  await tester.tap(answer);
  await tester.pumpAndSettle();
}

Future<void> spouseForm(WidgetTester tester, GenealogyApiService api) async {
  await tester.pumpWidget(MaterialApp(
      home: ChangeRequestScreen(
          personId: 'target-person',
          personName: 'Synthetic target',
          apiService: api)));
  await tester.pumpAndSettle();
  await choose(tester, 'proposal-request-type', 'Add spouse');
}

Future<void> submit(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('new-proposal-submit'));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> nameAndReason(WidgetTester tester) async {
  await tester.enterText(
      find.byKey(const ValueKey('spouse-nepali-name')), '  परीक्षण जीवनसाथी  ');
  await tester.enterText(find.byKey(const ValueKey('new-proposal-reason')),
      '  Synthetic new-person proposal for review  ');
}

void main() {
  for (final state in {
    'LIVING': 'Living',
    'DECEASED': 'Passed away',
    'UNKNOWN': 'Not sure'
  }.entries) {
    testWidgets(
        'new spouse proposal sends explicitly selected ${state.key} facts only',
        (tester) async {
      Map<String, dynamic>? sent;
      final api = GenealogyApiService(client: MockClient((r) async {
        expect(r.method, 'POST');
        expect(r.url.path, '/change-requests');
        sent = jsonDecode(r.body);
        return jsonResponse({'id': 'spouse-request'}, 201);
      }))
        ..setAuthToken('mock-access');
      addTearDown(api.dispose);
      await spouseForm(tester, api);
      expect(
          tester
              .widget<FamilyChoice<String>>(
                  find.byKey(const ValueKey('spouse-gender')))
              .value,
          isNull);
      expect(
          tester
              .widget<FamilyChoice<String>>(
                  find.byKey(const ValueKey('spouse-living-status')))
              .value,
          isNull);
      await nameAndReason(tester);
      await tester.enterText(find.byKey(const ValueKey('spouse-english-name')),
          '  Synthetic spouse  ');
      await choose(tester, 'spouse-gender', 'Unknown');
      await choose(tester, 'spouse-living-status', state.value);
      await submit(tester);
      expect(sent?['clientRequestId'], isA<String>());
      sent?.remove('clientRequestId');
      expect(sent, {
        'targetPersonId': 'target-person',
        'type': 'ADD_SPOUSE',
        'proposedChanges': {
          'primaryNameNepali': 'परीक्षण जीवनसाथी',
          'primaryNameEnglish': 'Synthetic spouse',
          'gender': 'UNKNOWN',
          'livingStatus': state.key
        },
        'reason': 'Synthetic new-person proposal for review',
      });
    });
  }
  testWidgets(
      'spouse name, gender and living status are required, the note is optional',
      (tester) async {
    var writes = 0;
    final api = GenealogyApiService(client: MockClient((r) async {
      if (r.method != 'POST') return jsonResponse([], 200);
      writes++;
      return jsonResponse({'id': 'request'}, 201);
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await spouseForm(tester, api);
    await tester.enterText(
        find.byKey(const ValueKey('new-proposal-reason')), 'Synthetic reason');
    await submit(tester);
    expect(writes, 0);
    await tester.enterText(
        find.byKey(const ValueKey('spouse-nepali-name')), 'Synthetic name');
    await submit(tester);
    expect(writes, 0);
    await choose(tester, 'spouse-gender', 'Other');
    await submit(tester);
    expect(writes, 0);
    await choose(tester, 'spouse-living-status', 'Living');
    await tester.enterText(
        find.byKey(const ValueKey('new-proposal-reason')), ' ');
    await submit(tester);
    expect(writes, 1);
    expect(find.textContaining('is sent'), findsOneWidget);
  });
  testWidgets(
      'switching other request drafts into spouse does not leak fields or inferred identity',
      (tester) async {
    Map<String, dynamic>? sent;
    final api = GenealogyApiService(client: MockClient((r) async {
      sent = jsonDecode(r.body);
      return jsonResponse({'id': 'request'}, 201);
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: ChangeRequestScreen(
            personId: 'target-person',
            personName: 'Synthetic target',
            apiService: api)));
    await tester.enterText(
        find.byType(TextField).at(0), 'Do not copy birth place');
    await tester.enterText(
        find.byType(TextField).at(1), 'Do not copy occupation');
    await choose(
        tester, 'proposal-request-type', 'Record a passing');
    await tester.enterText(
        find.byKey(const ValueKey('death-date-bs')), '2083-01-02');
    await tester.enterText(find.byKey(const ValueKey('death-year-bs')), '2083');
    await choose(tester, 'proposal-request-type', 'Add child');
    await tester.enterText(find.byKey(const ValueKey('child-nepali-name')),
        'Do not copy child name');
    await choose(tester, 'proposal-request-type', 'Add spouse');
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('spouse-nepali-name')))
            .controller!
            .text,
        isEmpty);
    expect(
        tester
            .widget<FamilyChoice<String>>(
                find.byKey(const ValueKey('spouse-gender')))
            .value,
        isNull);
    await nameAndReason(tester);
    await choose(tester, 'spouse-gender', 'Other');
    await choose(tester, 'spouse-living-status', 'Passed away');
    await submit(tester);
    expect(sent!['proposedChanges'], {
      'primaryNameNepali': 'परीक्षण जीवनसाथी',
      'gender': 'OTHER',
      'livingStatus': 'DECEASED'
    });
  });
  testWidgets(
      'replacement session clears spouse draft and prevents retained submit',
      (tester) async {
    var writes = 0;
    final api = GenealogyApiService(client: MockClient((r) async {
      if (r.method != 'POST') return jsonResponse([], 200);
      writes++;
      return jsonResponse({'id': 'request'}, 201);
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await spouseForm(tester, api);
    await nameAndReason(tester);
    await choose(tester, 'spouse-gender', 'Other');
    await choose(tester, 'spouse-living-status', 'Living');
    final callback = tester
        .widget<FilledButton>(
            find.byKey(const ValueKey('new-proposal-submit')))
        .onPressed!;
    api.setAuthToken('replacement-session');
    await tester.pumpAndSettle();
    callback();
    await tester.pumpAndSettle();
    expect(writes, 0);
    expect(find.byKey(const ValueKey('spouse-nepali-name')), findsNothing);
    expect(find.text('Your sign-in changed'), findsOneWidget);
  });
  testWidgets(
      'duplicate retained submission sends once while spouse request is pending',
      (tester) async {
    var writes = 0;
    final response = Completer<void>();
    final api = GenealogyApiService(client: MockClient((r) async {
      if (r.method != 'POST') return jsonResponse([], 200);
      writes++;
      await response.future;
      return jsonResponse({'id': 'request'}, 201);
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await spouseForm(tester, api);
    await nameAndReason(tester);
    await choose(tester, 'spouse-gender', 'Female');
    await choose(tester, 'spouse-living-status', 'Living');
    final callback = tester
        .widget<FilledButton>(
            find.byKey(const ValueKey('new-proposal-submit')))
        .onPressed!;
    callback();
    callback();
    await tester.pump();
    expect(writes, 1);
    expect(
        tester
            .widget<FilledButton>(
                find.byKey(const ValueKey('new-proposal-submit')))
            .onPressed,
        isNull);
    response.complete();
    await tester.pumpAndSettle();
    expect(writes, 1);
  });
}
