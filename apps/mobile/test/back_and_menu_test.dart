import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';

import 'api_smoke_flow_test.dart' show FakeGenealogyApiService;

void main() {
  testWidgets('Back closes the menu, then goes Home, then leaves the app',
      (tester) async {
    var left = 0;
    // What Android was last told: true means the app wants to hear about Back.
    // While it is false the phone leaves the app without asking.
    bool? hearsBack;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') left++;
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
        hearsBack = call.arguments as bool;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final service = FakeGenealogyApiService()..setAuthToken('mock-access');
    addTearDown(service.dispose);
    await tester.pumpWidget(
        MaterialApp(home: PersonSearchScreen(apiService: service)));
    await tester.pumpAndSettle();
    AppTab selected() => tester
        .widget<HeritageNavigation>(find.byType(HeritageNavigation))
        .selected;

    await tester.tap(find.text('Events'));
    await tester.pumpAndSettle();
    expect(selected(), AppTab.events);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(selected(), AppTab.home);
    expect(left, 0);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsOneWidget);
    expect(hearsBack, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    expect(left, 0);
    expect(hearsBack, isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(left, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
