// DESIGN-96: one check for each repair. Made-up family.
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/material.dart';
import 'package:kashyap_mobile/screens/notification_settings_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/my_requests_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'start_right_test.dart' show Server;
import 'support/gallery_api.dart';

GalleryApi _api() {
  final api = GalleryApi(
      fixture: GalleryFixture(
          nepali: false, homeScenario: GalleryHomeScenario.feedNormal));
  addTearDown(api.dispose);
  return api;
}

Future<void> _show(WidgetTester tester, Widget page,
    {double width = 412, double height = 915, double scale = 1}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.theme,
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale), disableAnimations: true),
        child: child!),
    home: page,
  ));
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 6));
}

/// The colour a text button writes in.
Color? _ink(WidgetTester tester, String key) => DefaultTextStyle.of(tester
        .element(find
            .descendant(of: find.byKey(Key(key)), matching: find.byType(Text))
            .first))
    .style
    .color;

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  final pages = <String, Widget Function(GalleryApi)>{
    'Settings': (api) => SettingsScreen(api: api),
    'My requests': (api) => MyRequestsScreen(api: api),
    'Profile': (api) => MemberAccountScreen(api: api),
  };
  for (final page in pages.entries) {
    testWidgets('${page.key}: every row wears one of the slim icons',
        (tester) async {
      await _show(tester, page.value(_api()), height: 3000);
      final rows = tester.widgetList<LinkRow>(find.byType(LinkRow)).toList();
      expect(rows, isNotEmpty);
      expect(
          find.descendant(
              of: find.byType(LinkRow), matching: find.byType(Icon)),
          findsNothing);
      await _close(tester);
    });
  }

  testWidgets('taking away on My family looks plain', (tester) async {
    final server = Server();
    final mine = family(role: 'OWNER', members: 3, people: 9, admins: [
      {'personId': 'me', 'nameEnglish': 'Lakpa Test', 'role': 'OWNER'},
      {'personId': 'p-2', 'nameEnglish': 'Mina Test', 'role': 'ADMIN'},
    ]);
    server.on = (request) => switch (request.url.path) {
          '/capabilities' => jsonResponse({'familiesStart': true}),
          '/families/mine' =>
            jsonResponse({'families': [mine], 'canStartFamily': false}),
          '/families/family-1' => jsonResponse(mine),
          _ => null,
        };
    await _show(tester, FamilyGroupScreen(api: server.api()), height: 2000);
    final text = AppTheme.theme.extension<AppColors>()!.text;
    expect(_ink(tester, 'family-remove-p-2'), text);
    expect(_ink(tester, 'family-hand-over'), text);
    await _close(tester);
  });

  testWidgets('a person\'s page keeps red for its one main button',
      (tester) async {
    await _show(
        tester, PersonDetailScreen(personId: 'p-hari', apiService: _api()),
        height: 2000);
    final text = AppTheme.theme.extension<AppColors>()!.text;
    expect(_ink(tester, 'person-fix-details'), text);
    expect(_ink(tester, 'person-add-relative'), text);
    await _close(tester);
  });

  testWidgets('deleting the account looks plain',
      (tester) async {
    await _show(tester, ProfilePrivacyScreen(apiService: _api()), height: 3000);
    final text = AppTheme.theme.extension<AppColors>()!.text;
    expect(_ink(tester, 'account-deletion-open'), text);
    await _close(tester);
  });

  testWidgets('the battery row wears a slim icon', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await _show(tester, NotificationSettingsScreen(apiService: _api()));
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('oem-battery-checklist-tile')),
            matching: find.byType(AppIcon)),
        findsWidgets);
    await _close(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('searching folds Home\'s header, and back brings it again',
      (tester) async {
    await _show(tester, PersonSearchScreen(apiService: _api()));
    final box = find.byKey(const Key('family-search-query'));
    const folded = ValueKey('home-header-folded');
    await tester.tap(find.byKey(const ValueKey('home-search-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(folded), findsOneWidget);
    expect(find.byKey(const ValueKey('home-search-button')), findsNothing);
    final top = tester.getTopLeft(box).dy;
    expect(top, lessThan(40));
    await tester.enterText(box, 'a');
    await tester.pumpAndSettle();

    // The keyboard closing and opening moves nothing.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(box).dy, top);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(box).dy, top);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(folded), findsNothing);
    expect(box, findsNothing);
    expect(find.byKey(const ValueKey('home-search-button')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('the folded search fits large words on a small phone',
      (tester) async {
    await _show(tester, PersonSearchScreen(apiService: _api()),
        width: 320, height: 640, scale: 2);
    await tester.tap(find.byKey(const ValueKey('home-search-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('family-search-query')), 'a');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('Home\'s Share is plain, like the other section actions',
      (tester) async {
    await _show(tester, PersonSearchScreen(apiService: _api()), height: 3000);
    final share = tester
        .widget<TextButton>(find.byKey(const ValueKey('home-news-share')));
    expect(share.style!.foregroundColor!.resolve({}),
        AppTheme.theme.extension<AppColors>()!.muted);
    expect(share.style!.backgroundColor?.resolve({}), isNull);
    await _close(tester);
  });
}
