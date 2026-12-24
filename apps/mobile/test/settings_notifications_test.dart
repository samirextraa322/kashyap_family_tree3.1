import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/notification_settings_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

void main() {
  testWidgets('Settings leads to turning notifications on', (tester) async {
    var asked = 0;
    final api = GenealogyApiService(
        client: MockClient((_) async => http.Response('{}', 500)))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: SettingsScreen(
            api: api,
            onEnablePush: () async {
              asked++;
              return true;
            },
            onDisablePush: () async {})));
    // The preferences never load from this fake server, so no pumpAndSettle.
    await tester.tap(find.text('Notifications'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final toggle = find.byKey(const Key('device-notifications'));
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pump();
    await tester.pump();
    expect(asked, 1);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
  });

  testWidgets('the switch never shows off while the server is still answering',
      (tester) async {
    final gate = Completer<void>();
    var disabled = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.url.path.endsWith('/notifications/preferences')) {
        return http.Response('{}', 500);
      }
      await gate.future;
      return http.Response('{"registration":{"id":"fictional"}}', 200,
          headers: {'content-type': 'application/json'});
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: NotificationSettingsScreen(
            apiService: api,
            onEnablePush: () async => true,
            onDisablePush: () async => disabled++)));
    await tester.pump();
    final toggle = find.byKey(const Key('device-notifications'));
    expect(tester.widget<SwitchListTile>(toggle).onChanged, isNull);
    await tester.tap(toggle);
    await tester.pump();
    expect(disabled, 0);

    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(tester.widget<SwitchListTile>(toggle).onChanged, isNotNull);
  });
}
