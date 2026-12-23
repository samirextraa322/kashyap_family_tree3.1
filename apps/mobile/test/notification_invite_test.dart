import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/notification_invite.dart';

import 'native_session_test.dart' show jsonResponse;

void main() {
  Future<GenealogyApiService> open(
    WidgetTester tester, {
    required bool asked,
    required List<String> log,
    Object? registration,
  }) async {
    final api = GenealogyApiService(
        client: MockClient(
            (_) async => jsonResponse({'registration': registration})))
      ..setAuthToken('fictional');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => offerNotificationsOnce(context,
                api: api,
                onEnable: () async {
                  log.add('enable');
                  return true;
                },
                alreadyAsked: () async => asked,
                rememberAsked: () async => log.add('asked')),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('asks once, and only a yes turns reminders on', (tester) async {
    final log = <String>[];
    await open(tester, asked: false, log: log);
    expect(find.text('Never miss a family day'), findsOneWidget);
    expect(log, ['asked']);
    await tester.tap(find.byKey(const Key('notification-invite-accept')));
    await tester.pumpAndSettle();
    expect(log, ['asked', 'enable']);
  });

  testWidgets('"Not now" leaves reminders off', (tester) async {
    final log = <String>[];
    await open(tester, asked: false, log: log);
    await tester.tap(find.byKey(const Key('notification-invite-later')));
    await tester.pumpAndSettle();
    expect(log, ['asked']);
  });

  testWidgets('stays away after an earlier answer or when already on',
      (tester) async {
    final log = <String>[];
    await open(tester, asked: true, log: log);
    expect(find.text('Never miss a family day'), findsNothing);
    await open(tester,
        asked: false, log: log, registration: {'platform': 'ANDROID'});
    expect(find.text('Never miss a family day'), findsNothing);
    expect(log, isEmpty);
  });
}
