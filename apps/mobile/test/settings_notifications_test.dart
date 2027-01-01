import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/notification_settings_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/oem_battery_service.dart';

void main() {
  testWidgets('Settings leads to turning notifications on', (tester) async {
    var asked = 0;
    final api = GenealogyApiService(
        client: MockClient((request) async =>
            request.url.path.endsWith('/push-registration')
                ? http.Response('{"registration":null}', 200)
                : http.Response('{}', 500)))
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

  testWidgets('N5: says so when the phone allows no notices, asks, then opens the phone setting',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('test/notices');
    var allowed = false;
    var opened = 0, asked = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'openNoticeSettings') opened++;
      return call.method == 'noticesAllowed' ? allowed : true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final api = GenealogyApiService(
        client: MockClient((request) async => http.Response(
            request.url.path.endsWith('/preferences')
                ? '{"inAppEnabled":true}'
                : '{"registration":{"id":"fictional"}}',
            200)))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(
                size: Size(320, 700), textScaler: TextScaler.linear(2)),
            child: NotificationSettingsScreen(
                apiService: api,
                oemBatteryService: OemBatteryService(
                    channel: channel, hasShown: () async => true),
                onEnablePush: () async {
                  asked++;
                  return false;
                },
                onDisablePush: () async {}))));
    await tester.pumpAndSettle();
    final line = find.byKey(const Key('phone-blocks-notices'));
    expect(line, findsOneWidget);
    // Registered on the server or not, nothing can arrive: the switch is off.
    final toggle =
        find.byKey(const Key('device-notifications'), skipOffstage: false);
    await tester.scrollUntilVisible(toggle, 100);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.scrollUntilVisible(
        find.byKey(const Key('allow-notices')), -100);
    await tester.tap(find.byKey(const Key('allow-notices')));
    await tester.pumpAndSettle();
    expect((asked, opened), (1, 1));
    // Back from the phone's settings.
    allowed = true;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(line, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
