import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/person_invitation_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'native_session_test.dart' show jsonResponse;

void main() {
  final token = 'a' * 43;
  testWidgets('only confirmed canonical link completes invitation without persisting token', (tester) async {
    var writes = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.url.path.endsWith('/mine')) return jsonResponse({'waiting': true});
      expect(request.url.path, '/person-invitations/redeem');
      expect(jsonDecode(request.body), {'token': token});
      writes++;
      return jsonResponse({'status': 'LINKED', 'personId': 'fictional-person'});
    }))..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: PersonInvitationScreen(api: api)));
    await tester.enterText(find.byKey(const Key('person-invitation-token')), token);
    await tester.tap(find.byKey(const Key('person-invitation-redeem')));
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(find.textContaining('Your account is connected'), findsOneWidget);
    expect(find.byKey(const Key('person-invitation-token')), findsNothing);
  });
  testWidgets('malformed token sends no request and server denial never reports success', (tester) async {
    var writes = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.url.path.endsWith('/mine')) return jsonResponse({'waiting': true});
      writes++;
      return jsonResponse({'message': 'Denied'}, 403);
    }))..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: PersonInvitationScreen(api: api)));
    await tester.enterText(find.byKey(const Key('person-invitation-token')), 'partial');
    await tester.tap(find.byKey(const Key('person-invitation-redeem')));
    await tester.pumpAndSettle();
    expect(writes, 0);
    await tester.enterText(find.byKey(const Key('person-invitation-token')), token);
    await tester.tap(find.byKey(const Key('person-invitation-redeem')));
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(find.textContaining('This code could not be accepted'), findsOneWidget);
    expect(find.textContaining('Denied'), findsNothing);
    expect(find.textContaining('Your account is connected'), findsNothing);
  });
  testWidgets('replacement session clears token and cannot inherit a late link result', (tester) async {
    final pending = Completer<void>();
    var writes = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.url.path.endsWith('/mine')) return jsonResponse({'waiting': true});
      writes++;
      await pending.future;
      return jsonResponse({'status': 'LINKED', 'personId': 'fictional-person'});
    }))..setAuthToken('original-session');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: PersonInvitationScreen(api: api)));
    await tester.enterText(find.byKey(const Key('person-invitation-token')), token);
    await tester.tap(find.byKey(const Key('person-invitation-redeem')));
    await tester.tap(find.byKey(const Key('person-invitation-redeem')));
    await tester.pump();
    expect(writes, 1);
    api.setAuthToken('other-session');
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Your sign-in changed'), findsOneWidget);
    expect(find.textContaining('Your account is connected'), findsNothing);
  });
}
