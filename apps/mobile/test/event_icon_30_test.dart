import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/calendar_event_card.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/widgets/family_date_tile.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/look/calendar_day.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

// Events: the calendar button at the bottom right. Home: the tree opens in the
// Tree tab. Fictional people only.

Future<GalleryApi> _open(WidgetTester tester,
    {String language = 'en',
    bool dark = false,
    double width = 390,
    double height = 844,
    double scale = 1,
    GalleryFixture? fixture,
    Widget Function(GalleryApi)? page}) async {
  final api = GalleryApi(
      fixture: fixture ?? GalleryFixture(nepali: language == 'ne'),
      signedIn: true);
  addTearDown(api.dispose);
  await pumpSmall(
      tester,
      page?.call(api) ??
          PersonSearchScreen(apiService: api, canFindFamily: true),
      language: language,
      dark: dark,
      width: width,
      height: height,
      scale: scale);
  await tester.pumpAndSettle();
  return api;
}

Future<void> _tab(WidgetTester tester, AppTab tab) async {
  await tester.tap(find.byKey(ValueKey('tab-${tab.name}')));
  await tester.pumpAndSettle();
}

final _add = find.byKey(const ValueKey('events-add'));

ScrollPosition _page(WidgetTester tester) => tester
    .state<ScrollableState>(find
        .byWidgetPredicate((widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down)
        .first)
    .position;

Future<void> _toEnd(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    final page = _page(tester);
    page.jumpTo(page.maxScrollExtent);
    await tester.pumpAndSettle();
  }
}

/// Dates, answer buttons and links, found by what they are and not by the
/// button's own marks.
List<Finder> _kept(WidgetTester tester) {
  Finder inTiles(Finder what) =>
      find.descendant(of: find.byType(FamilyDateTile), matching: what);
  return [
    inTiles(find.byType(DateTile)),
    inTiles(find.byType(SoftPill)),
    inTiles(find.byWidgetPredicate((w) =>
        w is Text && RegExp(r'BS|२०८|208|\d{4}').hasMatch(w.data ?? ''))),
    find.byKey(const ValueKey('events-past')),
    find.byKey(const ValueKey('events-view-switch')),
    find.byType(CalendarDay),
    find.byType(CalendarWeekdays),
    find.byTooltip('Next month'),
    find.byTooltip('अर्को महिना'),
    find.textContaining(' – '),
    find.byType(LinkRow),
    find.ancestor(
        of: find.byType(AppIcon), matching: find.byType(ListTile)),
    find.byKey(const ValueKey('nav-bar')),
  ];
}

void _covers(WidgetTester tester, Finder button, List<Finder> kept) {
  // Put away altogether, it lies on nothing.
  if (button.hitTestable().evaluate().isEmpty) return;
  final at = tester.getRect(button);
  for (final finder in kept) {
    for (final element in finder.evaluate()) {
      final box = element.renderObject as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      expect(at.overlaps(rect), isFalse,
          reason: 'the button $at lies on ${element.widget} at $rect');
    }
  }
  // Moved out of the way, never up into the top half.
  expect(at.center.dy, greaterThan(tester.view.physicalSize.height / 3));
}

void main() {
  setUpAll(loadFonts);

  for (final (language, words) in [
    ('en', 'Add event'),
    ('ne', 'कार्यक्रम थप्नुहोस्'),
  ]) {
    testWidgets('one calendar button at the bottom right ($language)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester, language: language);
      await _tab(tester, AppTab.events);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(ListView), matching: find.text(words)),
          findsNothing,
          reason: 'the old button in the page is gone');
      final icon = find.descendant(of: _add, matching: find.byType(AppIcon));
      expect(tester.widget<AppIcon>(icon).glyph.name, 'eventAdd');
      expect(find.descendant(of: _add, matching: find.text(words)),
          findsOneWidget);
      expect(find.bySemanticsLabel(words), findsOneWidget);
      expect(
          tester.getSemantics(find.bySemanticsLabel(words)),
          isSemantics(isButton: true, hasTapAction: true));
      final at = tester.getRect(_add);
      expect(at.right, closeTo(390 - 16, 1));
      expect(
          at.bottom,
          lessThanOrEqualTo(
              tester.getRect(find.byKey(const ValueKey('nav-bar'))).top));

      // Going down it is the icon alone; at the top the word is back.
      await tester.drag(find.byType(ListView).first, const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(tester.getSize(_add).width, lessThan(at.width));
      expect(tester.getSize(_add).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(_add).height, greaterThanOrEqualTo(48));
      _page(tester).jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.getSize(_add).width, closeTo(at.width, 1));
      semantics.dispose();
    });
  }

  for (final (language, width, scale) in [
    ('en', 390.0, 1.0),
    ('ne', 390.0, 1.3),
    ('en', 320.0, 1.0),
    ('ne', 320.0, 1.3),
    ('en', 320.0, 1.3),
  ]) {
    testWidgets('covers nothing at rest, $language $width ${scale}x',
        (tester) async {
      await _open(tester,
          language: language, width: width, height: 700, scale: scale);
      await _tab(tester, AppTab.events);
      // The list always has a place for it.
      expect(_add.hitTestable(), findsOneWidget);
      _covers(tester, _add, _kept(tester));
      await _toEnd(tester);
      expect(_add.hitTestable(), findsOneWidget);
      _covers(tester, _add, _kept(tester));

      _page(tester).jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('events-calendar')));
      await tester.pumpAndSettle();
      expect(find.byType(CalendarDay), findsWidgets);
      _covers(tester, _add, _kept(tester));
      await _toEnd(tester);
      expect(_add.hitTestable(), findsOneWidget);
      _covers(tester, _add, _kept(tester));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'the full calendar page has the same button, $language $width ${scale}x',
        (tester) async {
      await _open(tester,
          language: language,
          width: width,
          height: 700,
          scale: scale,
          page: (api) => CalendarEventsScreen(apiService: api));
      final add = find.byKey(const ValueKey('calendar-add'));
      expect(tester.widget(add), isA<FloatingActionButton>());
      List<Finder> kept() => [
            for (final what in [
              find.byType(CalendarRsvpChoices),
              find.byType(PopupMenuButton<CalendarEventAction>),
            ])
              find.descendant(
                  of: find.byType(CalendarEventCard), matching: what),
          ];
      _covers(tester, add, kept());
      await _toEnd(tester);
      _covers(tester, add, kept());
    });
  }

  for (final language in ['en', 'ne']) {
    testWidgets('a small phone: the icon stays down, not over a title ($language)',
        (tester) async {
      await _open(tester, language: language, width: 320, height: 640);
      await _tab(tester, AppTab.events);
      expect(_add.hitTestable(), findsOneWidget);
      final bar = tester.getRect(find.byKey(const ValueKey('nav-bar')));
      expect(bar.top - tester.getRect(_add).bottom, lessThan(60),
          reason: 'it gives up its word before it climbs');
    });
  }

  testWidgets('on a month with no free place the button waits for a move',
      (tester) async {
    await _open(tester, width: 320, height: 640);
    await _tab(tester, AppTab.events);
    await tester.tap(find.byKey(const ValueKey('events-calendar')));
    await tester.pumpAndSettle();
    expect(_add.hitTestable(), findsNothing);
    await tester.drag(find.byType(ListView).first, const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(_add.hitTestable(), findsOneWidget);
  });

  testWidgets('on a taller phone it is there at the top of the month',
      (tester) async {
    await _open(tester);
    await _tab(tester, AppTab.events);
    await tester.tap(find.byKey(const ValueKey('events-calendar')));
    await tester.pumpAndSettle();
    expect(_add.hitTestable(), findsOneWidget);
    _covers(tester, _add, _kept(tester));
  });

  testWidgets('the button opens the form, from both sides', (tester) async {
    await _open(tester);
    await _tab(tester, AppTab.events);
    for (final side in ['events-upcoming', 'events-calendar']) {
      await tester.tap(find.byKey(ValueKey(side)));
      await tester.pumpAndSettle();
      expect(_add.hitTestable(), findsOneWidget, reason: side);
      await tester.tap(_add);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsWidgets, reason: side);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing, reason: side);
    }
  });

  final bar = find.byKey(const ValueKey('nav-bar'));
  ReadOnlyTreeScreen tree(WidgetTester tester) =>
      tester.widget(find.byType(ReadOnlyTreeScreen));
  void selected(WidgetTester tester, AppTab tab) => expect(
      tester.getSemantics(find.byKey(ValueKey('tab-${tab.name}'))),
      isSemantics(isSelected: true));
  final away = find.byKey(const ValueKey('tree-back-to-me'));
  final seenFrom = find.byKey(const ValueKey('tree-seen-from'));

  /// Brings [what] to the middle of Home, clear of the bar, and taps it.
  Future<void> press(WidgetTester tester, Finder what) async {
    await Scrollable.ensureVisible(tester.element(what), alignment: .4);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<void> myTree(WidgetTester tester) =>
      press(tester, find.text('View tree', skipOffstage: false));

  Future<void> relative(WidgetTester tester) async {
    final field =
        find.byKey(const Key('family-search-query'), skipOffstage: false);
    await Scrollable.ensureVisible(tester.element(field), alignment: .2);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'Hari');
    await tester.pumpAndSettle();
    await press(tester,
        find.byKey(const ValueKey('search-tree-p-hari'), skipOffstage: false));
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  testWidgets('my own tree from Home is the Tree tab', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);
    await myTree(tester);
    expect(bar, findsOneWidget);
    selected(tester, AppTab.tree);
    expect(tree(tester).asTab, isTrue);
    expect(tree(tester).rootPersonId, GalleryFixture.mePersonId);
    expect(away, findsNothing);
    await back(tester);
    selected(tester, AppTab.home);
    expect(find.byType(ReadOnlyTreeScreen), findsNothing);
    semantics.dispose();
  });

  testWidgets('a relative from Home: the Tree tab, then Back twice',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);
    await relative(tester);
    expect(bar, findsOneWidget);
    selected(tester, AppTab.tree);
    expect(tree(tester).asTab, isTrue);
    expect(away, findsOneWidget);
    expect(tester.widget<Text>(seenFrom).data, contains('Hari'));

    await back(tester);
    selected(tester, AppTab.tree);
    expect(away, findsNothing);
    await back(tester);
    selected(tester, AppTab.home);
    semantics.dispose();
  });

  testWidgets('"Back to me" leads home in the tab', (tester) async {
    await _open(tester);
    await relative(tester);
    await tester.tap(away);
    await tester.pumpAndSettle();
    expect(away, findsNothing);
    expect(bar, findsOneWidget);
  });

  testWidgets('tapping Tree on the bar afterwards shows my own tree',
      (tester) async {
    await _open(tester);
    await relative(tester);
    expect(away, findsOneWidget);
    await _tab(tester, AppTab.tree);
    expect(away, findsNothing);
    expect(tree(tester).rootPersonId, GalleryFixture.mePersonId);
    // And after going elsewhere.
    await _tab(tester, AppTab.home);
    await relative(tester);
    await _tab(tester, AppTab.events);
    await _tab(tester, AppTab.tree);
    expect(away, findsNothing);
  });

  testWidgets('with the Tree tab hidden, a page of its own as before',
      (tester) async {
    await _open(tester,
        page: (api) => PersonSearchScreen(
            apiService: api,
            canFindFamily: true,
            tabs: appTabs.where((t) => t.tab != AppTab.tree).toList()));
    await myTree(tester);
    expect(find.byType(ReadOnlyTreeScreen), findsOneWidget);
    expect(tree(tester).asTab, isFalse);
    expect(bar, findsNothing);
  });

  testWidgets('with no place in the tree, the joining page', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester,
        fixture: GalleryFixture(
            nepali: false, homeScenario: GalleryHomeScenario.feedNewUser));
    // Home offers them no tree; the Tree tab is for joining.
    expect(find.text('View tree', skipOffstage: false), findsNothing);
    await _tab(tester, AppTab.tree);
    expect(find.byType(ReadOnlyTreeScreen), findsNothing);
    expect(find.text('Find my family'), findsOneWidget);
    semantics.dispose();
  });
}
