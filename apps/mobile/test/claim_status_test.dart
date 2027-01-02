import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/localization/claim_labels.dart';
import 'package:kashyap_mobile/screens/claim_status_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'native_session_test.dart' show jsonResponse;
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

void main() {
  testWidgets(
      'owned pending claim withdraws only after confirmation and reloads authoritative state',
      (tester) async {
    final jwt = 'fixture.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': 'owner'
        })))}.fixture';
    var withdrawn = false, writes = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.method == 'POST') {
        expect(request.url.path, '/claims/claim/withdraw');
        writes++;
        withdrawn = true;
        return jsonResponse({'id': 'claim', 'status': 'WITHDRAWN'});
      }
      return jsonResponse({
        'id': 'claim',
        'claimantUserId': 'owner',
        'status': withdrawn ? 'WITHDRAWN' : 'PENDING_TIER1',
        'version': withdrawn ? 2 : 1
      });
    }))
      ..setAuthToken(jwt);
    addTearDown(api.dispose);
    await tester.pumpWidget(
        MaterialApp(home: ClaimStatusScreen(claimId: 'claim', api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('claim-withdraw')));
    await tester.pumpAndSettle();
    expect(writes, 0);
    await tester.tap(find.text('Confirm withdrawal'));
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(find.text(claimStatusLabels()['WITHDRAWN']!), findsOneWidget);
    expect(find.byKey(const ValueKey('claim-withdraw')), findsNothing);
  });

  testWidgets(
      'pending changes to a verified family link only after a fresh read',
      (tester) async {
    final jwt = 'fixture.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'owner'})))}.fixture';
    var reads = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      expect(request.method, 'GET');
      return jsonResponse({
        'id': 'claim',
        'claimantUserId': 'owner',
        'status': ++reads == 1 ? 'PENDING_TIER2' : 'APPROVED',
        'tier1ReviewedBy': 'private-reviewer',
      });
    }))
      ..setAuthToken(jwt);
    addTearDown(api.dispose);

    await tester.pumpWidget(
        MaterialApp(home: ClaimStatusScreen(claimId: 'claim', api: api)));
    await tester.pumpAndSettle();
    final verified = find.textContaining('Your account is linked to your family');
    expect(find.textContaining('An independent reviewer'), findsOneWidget);
    expect(verified, findsNothing);

    await tester.tap(find.text(claimLabels()['statusRefresh']!));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(verified, findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.shield), findsOneWidget);
    expect(find.textContaining('private-reviewer'), findsNothing);
  });

  for (final tier in ['tier1', 'tier2']) {
    testWidgets(
        '$tier rejection shows claimant feedback and safe next action without reviewer identity',
        (tester) async {
      final jwt = 'fixture.${base64Url.encode(utf8.encode(jsonEncode({
            'sub': 'owner'
          })))}.fixture';
      final api = GenealogyApiService(
          client: MockClient((_) async => jsonResponse({
                'id': 'claim',
                'claimantUserId': 'owner',
                'status': 'REJECTED',
                '${tier}Decision': 'REJECTED',
                '${tier}Notes': 'Fictional rejection reason',
                '${tier}ReviewedBy': 'private-reviewer',
                'claimantPhoneNumber': 'private-phone',
                'evidenceAttachments': [
                  {'mediaUrl': 'private-evidence'}
                ],
              })))
        ..setAuthToken(jwt);
      addTearDown(api.dispose);
      await tester.pumpWidget(
          MaterialApp(home: ClaimStatusScreen(claimId: 'claim', api: api)));
      await tester.pumpAndSettle();
      expect(find.text('Fictional rejection reason'), findsOneWidget);
      expect(find.text(claimLabels()['rejectedNext']!), findsOneWidget);
      expect(find.textContaining('private-'), findsNothing);
      expect(find.widgetWithText(FilledButton, claimLabels()['resubmit']!),
          findsNothing);
      api.setAuthToken('replacement');
      await tester.pumpAndSettle();
      expect(find.text('Fictional rejection reason'), findsNothing);
      expect(find.text(claimLabels()['session']!), findsOneWidget);
    });
  }
  testWidgets(
      'malformed rejection feedback fails closed without rendering stale status',
      (tester) async {
    final jwt = 'fixture.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': 'owner'
        })))}.fixture';
    final api = GenealogyApiService(
        client: MockClient((_) async => jsonResponse({
              'id': 'claim',
              'claimantUserId': 'owner',
              'status': 'REJECTED',
              'tier1Decision': 'REJECTED',
              'tier1Notes': 42,
            })))
      ..setAuthToken(jwt);
    addTearDown(api.dispose);
    await tester.pumpWidget(
        MaterialApp(home: ClaimStatusScreen(claimId: 'claim', api: api)));
    await tester.pumpAndSettle();
    expect(find.text(claimStatusLabels()['REJECTED']!), findsNothing);
    expect(find.text(claimLabels()['statusUnavailable']!), findsOneWidget);
  });

  testWidgets(
      'fresh authorized claim shows correction instructions without private reviewer metadata',
      (tester) async {
    final api = GenealogyApiService(client: MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/claims/claim');
      return jsonResponse({
        'id': 'claim',
        'status': 'CORRECTION_REQUESTED',
        'correctionRequestNotes': 'Fictional correction instruction',
        'claimantPhoneNumber': 'private-phone',
        'tier1ReviewedBy': 'private-reviewer',
        'evidenceAttachments': [
          {'mediaUrl': 'private-evidence'}
        ]
      });
    }))
      ..setAuthToken('old');
    addTearDown(api.dispose);
    await tester.pumpWidget(
        MaterialApp(home: ClaimStatusScreen(claimId: 'claim', api: api)));
    await tester.pumpAndSettle();
    expect(
        find.text(claimStatusLabels()['CORRECTION_REQUESTED']!), findsOneWidget);
    expect(find.text('Fictional correction instruction'), findsOneWidget);
    expect(find.textContaining('private-'), findsNothing);
  });

  testWidgets(
      'failed refresh clears old decision and suppresses server diagnostic',
      (tester) async {
    var reads = 0;
    final api = GenealogyApiService(
        client: MockClient((_) async => ++reads == 1
            ? jsonResponse({'id': 'claim', 'status': 'APPROVED'})
            : http.Response('{"message":"Private diagnostic"}', 403)))
      ..setAuthToken('old');
    addTearDown(api.dispose);
    await tester.pumpWidget(
        MaterialApp(home: ClaimStatusScreen(claimId: 'claim', api: api)));
    await tester.pumpAndSettle();
    expect(find.text(claimStatusLabels()['APPROVED']!), findsOneWidget);
    await tester.tap(
        find.text(claimLabels()['statusRefresh']!));
    await tester.pumpAndSettle();
    expect(find.text(claimStatusLabels()['APPROVED']!), findsNothing);
    expect(find.text(claimLabels()['statusUnavailable']!), findsOneWidget);
    expect(find.textContaining('Private diagnostic'), findsNothing);
  });

  testWidgets(
      'account replacement fences delayed status and removes reload controls',
      (tester) async {
    final response = Completer<http.Response>();
    var reads = 0;
    final api = GenealogyApiService(client: MockClient((_) {
      reads++;
      return response.future;
    }))
      ..setAuthToken('old');
    addTearDown(api.dispose);
    await tester.pumpWidget(
        MaterialApp(home: ClaimStatusScreen(claimId: 'claim', api: api)));
    await tester.pump();
    api.setAuthToken('replacement');
    response.complete(jsonResponse({
      'id': 'claim',
      'status': 'CORRECTION_REQUESTED',
      'correctionRequestNotes': 'Private old note'
    }));
    await tester.pumpAndSettle();
    expect(find.text('Private old note'), findsNothing);
    expect(find.text(claimLabels()['statusRefresh']!), findsNothing);
    expect(find.text(claimLabels()['session']!), findsOneWidget);
    expect(reads, 1);
  });

  testWidgets('mismatched returned claim identity fails closed',
      (tester) async {
    final api = GenealogyApiService(
        client: MockClient(
            (_) async => jsonResponse({'id': 'other', 'status': 'APPROVED'})))
      ..setAuthToken('old');
    addTearDown(api.dispose);
    await tester.pumpWidget(
        MaterialApp(home: ClaimStatusScreen(claimId: 'claim', api: api)));
    await tester.pumpAndSettle();
    expect(find.text(claimStatusLabels()['APPROVED']!), findsNothing);
    expect(find.text(claimLabels()['statusUnavailable']!), findsOneWidget);
  });
}
