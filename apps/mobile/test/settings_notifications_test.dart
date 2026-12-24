import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
}
