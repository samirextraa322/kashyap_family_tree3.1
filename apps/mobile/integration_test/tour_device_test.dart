import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/session_store.dart';

import 'm4_live_api_device_test.dart'
    show
        api,
        completeFirstProfile,
        drawer,
        parentId,
        phone,
        press,
        reviewerLogin,
        rootId,
        search,
        until;

/// A look at the real app as a new relative sees it, with fictional data.
/// The laptop photographs the emulator whenever "[TOUR] name" is printed.
/// A missed step is reported and the tour goes on; this is for reviewing.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Tour', (tester) async {
    Future<void> snap(String name) async {
      await tester.pumpAndSettle(const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate, const Duration(seconds: 8));
      debugPrint('[TOUR] $name');
      await tester.pump(const Duration(seconds: 2));
    }

    Future<void> step(String name, Future<void> Function() open) async {
      try {
        await open();
        await snap(name);
      } catch (error) {
        debugPrint('[TOUR MISSED] $name ${error.runtimeType}');
      }
    }

    Future<void> home() async {
      for (var i = 0; i < 6 && find.byType(NavigationBar).hitTestable().evaluate().isEmpty; i++) {
        final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
        await navigator.maybePop();
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    Finder tab(String label) => find.descendant(
        of: find.byType(NavigationBar), matching: find.text(label));

    Future<void> tabs(String who) async {
      for (final label in ['Home', 'Events', 'Tree', 'Community', 'Profile']) {
        await step('$who-${label.toLowerCase()}', () async {
          await home();
          await press(tester, tab(label));
        });
      }
    }

    await SecureSessionStore().clear();
    final service = GenealogyApiService();
    addTearDown(service.dispose);
    await tester.pumpWidget(KashyapApp(apiService: service));
    await until(tester, find.byKey(const Key('sign-in-phone')));
    await tester.enterText(find.byKey(const Key('sign-in-phone')), phone);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await until(tester, find.byKey(const Key('sign-in-code')));
    await snap('01-code');
    final otp =
        await api('/auth/test-otp?phoneNumber=${Uri.encodeComponent(phone)}');
    await tester.enterText(
        find.byKey(const Key('sign-in-code')), otp['otp'] as String);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await completeFirstProfile(tester, service, 'Maya Adhikari');
    await tabs('10-new');
    await step('15-new-find', () async {
      await home();
      await press(tester, tab('Home'));
      await press(tester, find.text('Find my family').first);
    });
    await step('16-new-chat', () async {
      await home();
      await press(tester, tab('Home'));
      await press(tester, find.byTooltip('Messages'));
    });

    // Join the tree through the real two reviews, then open the app afresh.
    final admin = await reviewerLogin('+9779800000001');
    final claim = await api('/claims', token: service.authToken, data: {
      'targetPersonId': rootId,
      'relationshipDescription': 'Fictional tour member',
      'statementOfTruth': true,
    });
    await api('/claims/${claim['id']}/tier1-review',
        token: await reviewerLogin('+9779800000002'),
        data: {'decision': 'VOUCHED', 'notes': 'Fictional first review'});
    await api('/claims/${claim['id']}/tier2-review',
        token: admin,
        data: {'decision': 'APPROVED', 'notes': 'Fictional final review'});
    await tester.pumpWidget(const SizedBox.shrink());
    final linked = GenealogyApiService();
    addTearDown(linked.dispose);
    await tester.pumpWidget(KashyapApp(apiService: linked));
    await until(tester, find.byType(PersonSearchScreen));
    await tabs('20-member');
    await step('30-add-relative', () async {
      await home();
      await press(tester, tab('Home'));
      await press(tester, find.byKey(const ValueKey('home-add-family')));
    });
    await step('31-search', () async {
      await home();
      await press(tester, tab('Home'));
      await tester.scrollUntilVisible(find.byType(TextField).first, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.enterText(find.byType(TextField).first, search);
      await tester.pump(const Duration(seconds: 2));
    });
    await step('32-person', () async {
      await press(tester, find.textContaining('पितामह').first);
    });
    for (final entry in [
      'Calendar',
      'Family connections',
      'Invite family member',
      'Following',
      'My requests',
      'Settings',
    ]) {
      await step('40-${entry.toLowerCase().replaceAll(' ', '-')}', () async {
        await home();
        await press(tester, tab('Home'));
        await drawer(tester, entry);
      });
    }
    await step('50-notifications', () async {
      await home();
      await press(tester, tab('Home'));
      await press(tester, find.byTooltip('Notifications'));
    });
    await step('51-chat', () async {
      await home();
      await press(tester, tab('Home'));
      await press(tester, find.byTooltip('Messages'));
    });
    expect(parentId, isNotEmpty);
    debugPrint('[TOUR DONE]');
  }, timeout: const Timeout(Duration(minutes: 9)));
}
