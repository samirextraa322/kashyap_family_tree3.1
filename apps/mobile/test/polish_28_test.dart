import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/calendar_event_card.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/family_date_tile.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';
import 'package:kashyap_mobile/widgets/messages_icon_button.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

// The design faults put right for version 28. Fictional people only.

Future<void> _open(WidgetTester tester, Widget Function(GalleryApi) page,
    {String language = 'en',
    bool dark = false,
    double width = 390,
    double height = 844,
    double scale = 1.3}) async {
  final api = GalleryApi(
      fixture: GalleryFixture(nepali: language == 'ne'), signedIn: true);
  addTearDown(api.dispose);
  await pumpSmall(tester, page(api),
      language: language,
      dark: dark,
      width: width,
      height: height,
      scale: scale);
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, AppTab tab) async {
  await tester.tap(find.byKey(ValueKey('tab-${tab.name}')));
  await tester.pumpAndSettle();
}

Finder get _down => find.byWidgetPredicate((widget) =>
    widget is Scrollable && widget.axisDirection == AxisDirection.down);

/// Looks at [page] at rest at its top and at its end.
Future<void> _atRest(
    WidgetTester tester, Finder page, void Function() look) async {
  look();
  final position = tester.state<ScrollableState>(page).position;
  for (var i = 0; i < 8; i++) {
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
  }
  look();
}

void _clear(WidgetTester tester, Finder button, List<Finder> kept) {
  expect(button.hitTestable(), findsOneWidget);
  final at = tester.getRect(button);
  // Only what of a thing is seen: the list cuts off the rest.
  final seen = tester.getRect(_down.first);
  for (final finder in kept) {
    for (final found in finder.evaluate()) {
      final part =
          seen.intersect(tester.getRect(find.byWidget(found.widget)));
      if (part.width <= 0 || part.height <= 0) continue;
      expect(at.overlaps(part), isFalse,
          reason: 'Add event lies on ${found.widget}');
    }
  }
}

void main() {
  setUpAll(loadFonts);

  for (final language in ['en', 'ne']) {
    testWidgets('Add event rests on no date in the list ($language)',
        (tester) async {
      await _open(tester, (api) => PersonSearchScreen(apiService: api),
          language: language);
      await _tab(tester, AppTab.events);
      final add = find.byKey(const ValueKey('events-add'));
      Finder inTiles(Type type) => find.descendant(
          of: find.byType(FamilyDateTile), matching: find.byType(type));
      expect(find.byType(FamilyDateTile), findsWidgets);
      await _atRest(
          tester,
          _down.first,
          () => _clear(tester, add, [
                inTiles(DateTile),
                inTiles(SoftPill),
                find.byKey(const ValueKey('events-past')),
              ]));
    });

    testWidgets('Add event rests on no answer button of the calendar '
        '($language)', (tester) async {
      await _open(tester, (api) => CalendarEventsScreen(apiService: api),
          language: language);
      final add = find.byKey(const ValueKey('calendar-add'));
      expect(find.byType(CalendarEventCard), findsWidgets);
      await _atRest(
          tester,
          _down.first,
          () => _clear(tester, add, [
                find.byType(CalendarRsvpChoices),
                find.byType(PopupMenuButton<CalendarEventAction>),
              ]));
    });
  }

  testWidgets('Past events is a row with an arrow', (tester) async {
    await _open(tester, (api) => PersonSearchScreen(apiService: api));
    await _tab(tester, AppTab.events);
    final row = find.byKey(const ValueKey('events-past'));
    await tester.scrollUntilVisible(row, 200, scrollable: _down.first);
    expect(
        find.descendant(
            of: row,
            matching: find.byWidgetPredicate(
                (w) => w is AppIcon && w.glyph == AppGlyph.next)),
        findsOneWidget);
    expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
  });

  for (final dark in [false, true]) {
    testWidgets('the page fades out under the bar, dark $dark',
        (tester) async {
      await _open(tester, (api) => PersonSearchScreen(apiService: api),
          dark: dark);
      final fade = find.byKey(const ValueKey('nav-fade'));
      final strip = tester.getRect(fade);
      final bar = tester.getRect(find.byKey(const ValueKey('nav-bar')));
      expect(strip.bottom, 844);
      expect(strip.width, 390);
      expect(strip.top, lessThan(bar.top + 1));
      final ground =
          tester.element(find.byType(PageHeader)).colors.background;
      final shade = (tester.widget<DecoratedBox>(fade).decoration
          as BoxDecoration)
          .gradient! as LinearGradient;
      expect(shade.colors.first.a, 0);
      expect(shade.colors.last, ground);
      // Nothing of it takes a tap.
      expect(fade.hitTestable(), findsNothing);
    });

    testWidgets('the room under the bar on Tree is the page colour, dark $dark',
        (tester) async {
      await _open(tester, (api) => PersonSearchScreen(apiService: api),
          dark: dark, scale: 1);
      await _tab(tester, AppTab.tree);
      final tree = find.byType(ReadOnlyTreeScreen);
      final ground = AppTheme.tabLook(dark ? AppTheme.dark : AppTheme.light)
          .extension<AppColors>()!
          .background;
      final behind = find.ancestor(
          of: tree,
          matching: find.byWidgetPredicate(
              (w) => w is ColoredBox && w.color == ground));
      expect(behind, findsWidgets);
      expect(tester.getRect(behind.last).bottom, 844);
    });
  }

  for (final (language, scale) in [('en', 1.0), ('ne', 1.3), ('en', 2.0)]) {
    testWidgets('the unread number stays off the chat picture $language $scale',
        (tester) async {
      await _open(
          tester,
          (api) => Scaffold(
              body: Center(
                  child: MessagesIconButton(unreadCount: 3, onPressed: () {}))),
          language: language,
          scale: scale);
      final number = tester.getRect(find.text(language == 'ne' ? '३' : '3'));
      final picture = tester.getRect(find.byType(AppIcon));
      expect(number.overlaps(picture), isFalse, reason: '$number $picture');
    });
  }

  for (final (width, scale) in [(390.0, 1.3), (320.0, 1.3), (390.0, 2.0)]) {
    testWidgets('Profile pictures stand in line, $width at ${scale}x',
        (tester) async {
      await _open(tester, (api) => PersonSearchScreen(apiService: api),
          width: width, scale: scale);
      await _tab(tester, AppTab.profile);
      final keys = [
        const ValueKey('profile-details'),
        const ValueKey('profile-family'),
        const ValueKey('profile-requests'),
        const Key('profile-change-photo'),
        const ValueKey('profile-privacy'),
        const ValueKey('profile-settings'),
      ];
      final rows = <double, Set<double>>{};
      for (final key in keys) {
        final tile = find.byKey(key, skipOffstage: false);
        final icon = find.descendant(
            of: tile,
            matching: find.byType(AppIcon, skipOffstage: false),
            skipOffstage: false);
        final glyph = tester.widget<AppIcon>(icon);
        // The same line on the screen as the bottom bar's 22 wide icons.
        expect(glyph.stroke! * glyph.size! / 24, closeTo(1.7 * 22 / 24, .01));
        rows
            .putIfAbsent(tester.getRect(tile).top, () => {})
            .add(tester.getRect(icon).top);
      }
      for (final tops in rows.values) {
        expect(tops, hasLength(1), reason: '$rows');
      }
    });
  }

  test('a time never breaks apart', () {
    final wall = DateTime.utc(2027, 1, 3, 10, 45);
    expect(friendlyClock(wall, nepali: false), '10:45\u00A0AM');
    expect(friendlyClock(wall, nepali: true), 'बिहान\u00A0१०:४५');
    final away = friendlyEventDateTime('2027-01-03T05:00:00Z',
        nepali: false, deviceOffset: Duration.zero);
    expect(away, endsWith('10:45\u00A0AM · Nepal\u00A0time'));
    expect(
        friendlyEventDateTime('2027-01-03T05:00:00Z',
            nepali: true, deviceOffset: Duration.zero),
        endsWith('नेपाल\u00A0समय'));
  });
}
