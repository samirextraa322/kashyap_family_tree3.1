import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kashyap_mobile/dev_preview/preview_app.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
      'offline preview enters without credentials and opens all catalog screens',
      (tester) async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    addTearDown(() => WidgetController.hitTestWarningShouldBeFatal = false);
    await tester.pumpWidget(const DevelopmentPreviewApp());
    await tester.pumpAndSettle();
    await binding.convertFlutterSurfaceToImage();
    Future<void> capture(String name) async {
      await tester.pumpAndSettle();
      await binding.takeScreenshot(name);
    }

    await capture('preview-login');
    final entry = find.byKey(const Key('enter-development-preview'));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('Welcome, Synthetic'), findsOneWidget);
    await capture('preview-dashboard');
    const screens = {
      'Family tree': 'preview-tree',
      'Member profile': 'preview-profile',
      'Calendar': 'preview-calendar',
      'Calendar month/day/agenda': null,
      'Community': 'preview-community',
      'Messaging': 'preview-chat',
      'Notifications': 'preview-notifications',
      'Official notices': null,
      'Account and settings': 'preview-settings',
      'Privacy form': null,
      'Claim form': null,
      'Profile requests': null,
      'Change proposal form': null,
      'My corrections': null,
      'Approved cultural content': null,
      'Administration / role inspection': 'preview-administration',
      'Locations and maps': null,
    };
    for (final screen in screens.entries) {
      await tester.tap(find.byKey(const Key('preview-catalog')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text(screen.key), 220,
          scrollable: find.byType(Scrollable).last);
      final destination = find.text(screen.key);
      await Scrollable.ensureVisible(tester.element(destination), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(destination.hitTestable(), findsOneWidget, reason: screen.key);
      debugPrint('[OFFLINE PREVIEW DEVICE] Opening ${screen.key}');
      await tester.tap(destination.hitTestable());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: screen.key);
      if (screen.key == 'Notifications') {
        expect(
            find.text('Synthetic notification — offline only'), findsOneWidget);
      }
      if (screen.value != null) await capture(screen.value!);
      expect(find.text('Preview screen catalog'), findsNothing, reason: screen.key);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Preview screen catalog'), findsOneWidget, reason: screen.key);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('preview-switch-persona')));
    await tester.pumpAndSettle();
    expect(find.text('New / Unclaimed Member'), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview-exit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('enter-development-preview')), findsOneWidget);
    debugPrint(
        '[OFFLINE PREVIEW DEVICE] Credential-free entry,17 catalog destinations,persona switch and exit verified with synthetic data only');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
