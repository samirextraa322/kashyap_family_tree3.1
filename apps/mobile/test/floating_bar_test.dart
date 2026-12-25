import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

/// The top of the drawn bar, not of the room left around it.
double _barTop(WidgetTester tester) => tester
    .getRect(find
        .descendant(
            of: find.byType(HeritageNavigation),
            matching: find.byType(DecoratedBox))
        .first)
    .top;

Future<void> _open(WidgetTester tester,
    {required String language,
    double width = 320,
    double scale = 1.3,
    bool dark = false}) async {
  final fixture = GalleryFixture(nepali: language == 'ne');
  final api = GalleryApi(fixture: fixture, signedIn: true);
  addTearDown(api.dispose);
  await pumpSmall(tester, PersonSearchScreen(apiService: api),
      language: language,
      dark: dark,
      width: width,
      height: 700,
      scale: scale);
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, AppTab tab) async {
  await tester.tap(find.byKey(ValueKey('tab-${tab.name}')));
  await tester.pumpAndSettle();
}

/// Scrolls the page to its very end and returns the lowest line of words on it.
Future<double> _lastWords(WidgetTester tester) async {
  final page = find.byWidgetPredicate((widget) =>
      widget is Scrollable && widget.axisDirection == AxisDirection.down);
  final state = tester.state<ScrollableState>(page.first);
  for (var i = 0; i < 12; i++) {
    state.position.jumpTo(state.position.maxScrollExtent);
    await tester.pumpAndSettle();
  }
  var lowest = 0.0;
  for (final element in find
      .descendant(of: page.first, matching: find.byType(RichText))
      .evaluate()) {
    final box = element.renderObject as RenderBox;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
    if (bottom > lowest) lowest = bottom;
  }
  return lowest;
}

void main() {
  setUpAll(loadFonts);

  for (final tab in AppTab.values) {
    testWidgets('${tab.name}: the last words end above the bar',
        (tester) async {
      await _open(tester, language: 'en');
      if (tab != AppTab.home) await _tab(tester, tab);
      if (tab == AppTab.tree) {
        // A drawing does not scroll: its buttons stand above the bar.
        final add = find.byKey(const ValueKey('tree-add'));
        expect(tester.getRect(add).bottom, lessThanOrEqualTo(_barTop(tester)));
        expect(add.hitTestable(), findsOneWidget);
      } else {
        expect(await _lastWords(tester), lessThanOrEqualTo(_barTop(tester)));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('${tab.name}: a passing message stands above the bar',
        (tester) async {
      await _open(tester, language: 'en');
      if (tab != AppTab.home) await _tab(tester, tab);
      final inside = find
          .descendant(
              of: find.byType(PersonSearchScreen),
              matching: find.byType(RichText))
          .evaluate()
          .first;
      ScaffoldMessenger.of(inside)
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Saved')));
      await tester.pumpAndSettle();
      final bar = _barTop(tester);
      expect(tester.getRect(find.byType(SnackBar).first).bottom,
          lessThanOrEqualTo(bar + 8));
      expect(tester.getRect(find.text('Saved').first).bottom,
          lessThanOrEqualTo(bar));
    });
  }

  testWidgets('the event and tree round buttons can be pressed',
      (tester) async {
    await _open(tester, language: 'en', width: 390, scale: 1);
    await _tab(tester, AppTab.events);
    final add = find.byKey(const ValueKey('events-add'));
    expect(add.hitTestable(), findsOneWidget);
    expect(tester.getRect(add).bottom, lessThanOrEqualTo(_barTop(tester)));
  });

  testWidgets('a sheet covers the bar, and its last row can be pressed',
      (tester) async {
    await _open(tester, language: 'en');
    final context =
        tester.element(find.byKey(const ValueKey('tab-home')));
    showModalBottomSheet<void>(
        context: context,
        builder: (context) => SafeArea(
            child: ListTile(title: const Text('Last row'), onTap: () {})));
    await tester.pumpAndSettle();
    expect(find.text('Last row').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('tab-home')).hitTestable(), findsNothing);
  });

  testWidgets('the bar leaves while typing and comes back', (tester) async {
    await _open(tester, language: 'en');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tab-home')), findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tab-home')), findsOneWidget);
  });

  testWidgets('the bar keeps clear of the phone\'s gesture area',
      (tester) async {
    tester.view.padding = const FakeViewPadding(bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await _open(tester, language: 'en');
    final bar = tester.getRect(find.byKey(const ValueKey('tab-home')));
    expect(bar.bottom, lessThanOrEqualTo(700 - 34));
  });

  for (final language in ['en', 'ne']) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('$language at ${scale}x: every name whole on a 320 phone',
          (tester) async {
        await _open(tester, language: language, scale: scale);
        var right = 0.0;
        for (final entry in visibleAppTabs) {
          final tab = find.byKey(ValueKey('tab-${entry.tab.name}'));
          final rect = tester.getRect(tab);
          final name = find.descendant(
              of: tab,
              matching: find
                  .text(language == 'ne' ? entry.labelNe : entry.labelEn));
          final words = tester.getRect(name);
          expect(words.left, greaterThanOrEqualTo(rect.left));
          expect(words.right, lessThanOrEqualTo(rect.right));
          // One line, and never smaller than it can be read.
          expect(words.height, lessThan(13 * scale * 1.6));
          expect(words.height, greaterThanOrEqualTo(13 * 1.3));
          expect(rect.height, greaterThanOrEqualTo(48));
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.left, greaterThanOrEqualTo(right - .01));
          right = rect.right;
        }
        expect(right, lessThanOrEqualTo(320));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('a screen reader hears the chosen tab and its place',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _open(tester, language: 'en');
    expect(
        tester.getSemantics(find.byKey(const ValueKey('tab-home'))),
        matchesSemantics(
            label: 'Home\nTab 1 of 5',
            isButton: true,
            isSelected: true,
            hasSelectedState: true,
            hasTapAction: true));
    expect(
        tester.getSemantics(find.byKey(const ValueKey('tab-tree'))),
        matchesSemantics(
            label: 'Tree\nTab 3 of 5',
            isButton: true,
            hasSelectedState: true,
            hasTapAction: true));
    handle.dispose();
  });

  test('the dark bar\'s and light bar\'s words can be read', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
    }

    for (final colors in [AppColors.light, AppColors.dark]) {
      final ground = Color.alphaBlend(colors.bar, colors.background);
      expect(contrast(colors.barInk, ground), greaterThanOrEqualTo(4.5));
    }
    expect(contrast(AppTheme.onSindoor, AppTheme.sindoor),
        greaterThanOrEqualTo(4.5));
  });
}
