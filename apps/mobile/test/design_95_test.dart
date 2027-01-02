// DESIGN-95: one check for each repair to the app's look. Made-up family.
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/cultural_content_screen.dart';
import 'package:kashyap_mobile/screens/family_events_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/gallery_api.dart';

GalleryApi _api([GalleryHomeScenario scenario = GalleryHomeScenario.feedNormal]) {
  final api = GalleryApi(
      fixture: GalleryFixture(nepali: false, homeScenario: scenario));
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

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  testWidgets('Home and Community cards stand on the header\'s margin',
      (tester) async {
    await _show(tester, PersonSearchScreen(apiService: _api()));
    Rect card() => tester.getRect(find
        .descendant(
            of: find.byType(Card).first, matching: find.byType(Material))
        .first);
    expect(card().left, 20);
    expect(card().right, 392);
    await tester.tap(find.byKey(const ValueKey('tab-community')));
    await tester.pumpAndSettle();
    expect(card().left, 20);
    expect(card().right, 392);
    await _close(tester);
  });

  test('cards have one corner, on the tabs and on the pages over them', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      expect(theme.cardTheme.shape, AppTheme.tabLook(theme).cardTheme.shape);
    }
  });

  testWidgets('rows beside a picture begin their words on one line',
      (tester) async {
    await _show(
        tester,
        Scaffold(
            body: RowsCard(children: [
          LinkRow(glyph: AppGlyph.user, title: 'My family', onTap: () {}),
          LinkRow(
              leading: const SizedBox.square(dimension: 44),
              title: 'Our roots',
              onTap: () {}),
          LinkRow(icon: Icons.help_outline, title: 'Help', onTap: () {}),
        ])));
    final left = tester.getTopLeft(find.text('Our roots')).dx;
    expect(tester.getTopLeft(find.text('My family')).dx, left);
    expect(tester.getTopLeft(find.text('Help')).dx, left);
  });

  testWidgets('the arrows of a person\'s relatives are the rows\' size',
      (tester) async {
    await _show(tester,
        PersonDetailScreen(personId: 'p-hari', apiService: _api()));
    final arrows = tester
        .widgetList<AppIcon>(find.byType(AppIcon))
        .where((icon) => icon.glyph == AppGlyph.next)
        .toList();
    expect(arrows, isNotEmpty);
    expect(arrows.map((icon) => icon.size).toSet(), {20.0});
    await _close(tester);
  });

  testWidgets('Home\'s next step is the same soft button as its invite',
      (tester) async {
    await _show(
        tester,
        Scaffold(
            body: HomeGrowTreeCard(
                stepTitle: 'Add your photo',
                stepGlyph: AppGlyph.camera,
                onAdd: () {})));
    final button =
        tester.widget<TextButton>(find.byKey(const ValueKey('home-grow-add')));
    expect(button.style!.backgroundColor!.resolve({}),
        AppColors.light.softPeach);
  });

  testWidgets('an empty feed has one red button to write with',
      (tester) async {
    await _show(
        tester,
        CommunityScreen(
            apiService: _api(GalleryHomeScenario.feedNothingHappening)));
    expect(find.byKey(const ValueKey('community-empty-write')), findsOneWidget);
    expect(find.byKey(const ValueKey('community-write')), findsNothing);
    await _close(tester);
  });

  testWidgets('no dates coming up says what to do', (tester) async {
    await _show(
        tester,
        FamilyEventsScreen(
            api: _api(GalleryHomeScenario.feedNothingHappening)));
    expect(find.text('Add a puja or a gathering and invite the family.'),
        findsOneWidget);
    await _close(tester);
  });

  testWidgets('closing a new event is quiet, with the slim cross',
      (tester) async {
    await _show(tester, FamilyEventsScreen(api: _api()));
    await tester.tap(find.byKey(const ValueKey('events-add')));
    await tester.pumpAndSettle();
    final close = find.ancestor(
        of: find.text('Close'), matching: find.bySubtype<TextButton>());
    expect(
        tester.widget<TextButton>(close).style!.foregroundColor!.resolve({}),
        AppColors.light.muted);
    expect(
        tester
            .widget<AppIcon>(
                find.descendant(of: close, matching: find.byType(AppIcon)))
            .glyph,
        AppGlyph.close);
    await _close(tester);
  });

  testWidgets('My relatives\' pages are listed in a card like other rows',
      (tester) async {
    await _show(tester, MyFamilyScreen(api: _api()));
    expect(
        find.ancestor(
            of: find.text('Our roots'), matching: find.byType(RowsCard)),
        findsOneWidget);
    await _close(tester);
  });

  testWidgets('the culture search has its magnifier on the left',
      (tester) async {
    await _show(tester, CulturalContentScreen(apiService: _api()));
    final box = tester.widget<TextField>(find.byType(TextField));
    expect(box.decoration!.prefixIcon, isNotNull);
    expect(box.decoration!.suffixIcon, isNull);
    await _close(tester);
  });
}
