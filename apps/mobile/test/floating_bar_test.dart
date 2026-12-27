import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/events/event_summary.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_logo.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

/// The top of the drawn bar, not of the room left around it.
double _barTop(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey('nav-bar'))).top;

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

  testWidgets('Add event can be pressed, above the bar',
      (tester) async {
    await _open(tester, language: 'en', width: 390, scale: 1);
    await _tab(tester, AppTab.events);
    final add = find.byKey(const ValueKey('events-add'));
    expect(add.hitTestable(), findsOneWidget);
    expect(tester.getRect(add).bottom, lessThanOrEqualTo(_barTop(tester)));
  });

  testWidgets('the events list runs on behind the bar and can be read to '
      'the end', (tester) async {
    await _open(tester, language: 'en', width: 390, scale: 1);
    await _tab(tester, AppTab.events);
    final list = find
        .ancestor(of: find.byType(PageHeader), matching: find.byType(ListView))
        .first;
    // Not cut off by a strip of its own.
    expect(tester.getRect(list).bottom, 700);
    expect(await _lastWords(tester), lessThanOrEqualTo(_barTop(tester)));
  });

  for (final (language, width, scale) in [
    ('en', 390.0, 1.0),
    ('ne', 390.0, 1.0),
    ('en', 320.0, 1.3),
  ]) {
    testWidgets('one header on all five tabs, $language $width ${scale}x',
        (tester) async {
      await _open(tester, language: language, width: width, scale: scale);
      final heights = <double>{}, titles = <double>{}, buttons = <double>{};
      final buttonSizes = <Size>{};
      double? treeHeight;
      double? homeHeaderBottom;
      double? homeContentTop;
      for (final tab in AppTab.values) {
        await _tab(tester, tab);
        final header = find.byType(PageHeader);
        final headerRect = tester.getRect(header);
        if (tab == AppTab.home) {
          homeHeaderBottom = headerRect.bottom;
          final firstContent = find.byWidgetPredicate((w) =>
              w.key == const ValueKey('home-to-review') ||
              w.key == const ValueKey('home-waiting') ||
              w.key == const ValueKey('home-section-nextInFamily'));
          homeContentTop = tester
              .widgetList(firstContent)
              .map((w) => tester.getRect(find.byWidget(w)).top)
              .reduce((a, b) => a < b ? a : b);
        } else {
          if (tab == AppTab.tree) {
            treeHeight = headerRect.height;
          } else {
            heights.add(headerRect.height);
          }
          // The title is the largest writing on the header.
          final words = tester
              .widgetList<RichText>(find.descendant(
                  of: header, matching: find.byType(RichText)))
              .where((w) => RegExp(r'[A-Za-z\u0900-\u097F]{2}')
                  .hasMatch(w.text.toPlainText()))
              .toList()
            ..sort((a, b) => (b.text.style?.fontSize ?? 0)
                .compareTo(a.text.style?.fontSize ?? 0));
          titles.add(tester.getRect(find.byWidget(words.first)).top);
        }
        final topButtons = tester.widgetList<IconButton>(
            find.descendant(of: header, matching: find.byType(IconButton)));
        expect(topButtons, isNotEmpty, reason: tab.name);
        expect(
            find.descendant(of: header, matching: find.byType(AppLogo)),
            findsOneWidget,
            reason: '${tab.name} shows the app logo');
        for (final btn in topButtons) {
          final rect = tester.getRect(find.byWidget(btn));
          buttons.add(rect.center.dy);
          buttonSizes.add(rect.size);
        }
      }
      expect(heights, hasLength(1), reason: '$heights');
      expect(treeHeight, lessThan(heights.single),
          reason: 'Tree header is lower to give the drawing more room');
      expect(titles, hasLength(1), reason: '$titles');
      expect(buttons, hasLength(1), reason: '$buttons');
      expect(buttonSizes, hasLength(1), reason: '$buttonSizes');
      expect(homeContentTop, greaterThanOrEqualTo(homeHeaderBottom!),
          reason: 'Home content begins below its header');
      expect(homeContentTop! - homeHeaderBottom, lessThanOrEqualTo(24),
          reason: 'Home content begins close below its header');
    });
  }

  for (final dark in [false, true]) {
    testWidgets('all five pages are one colour, dark $dark', (tester) async {
      await _open(tester, language: 'en', width: 390, scale: 1, dark: dark);
      final colours = <Color>{};
      for (final tab in AppTab.values) {
        await _tab(tester, tab);
        colours.add(tester.element(find.byType(PageHeader)).colors.background);
      }
      expect(colours, hasLength(1), reason: '$colours');
    });
  }

  test('the bar is solid: no words shine through it', () {
    expect(AppColors.light.bar.a, 1);
    expect(AppColors.dark.bar.a, 1);
  });

  testWidgets('Home: the three answers look alike until one is given',
      (tester) async {
    await _open(tester, language: 'en', width: 390, scale: 1);
    final strip = find.byType(HomeComingUpStrip);
    Finder chip(String answer) => find.descendant(
        of: strip,
        matching: find.byWidgetPredicate((w) =>
            w is ChoiceChip &&
            '${(w.key as ValueKey?)?.value}'.endsWith(answer)));
    ChoiceChip of(String answer) => tester.widget(chip(answer).first);
    final answers = ['GOING', 'MAYBE', 'DECLINED'];
    await tester.scrollUntilVisible(chip('MAYBE'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    for (final answer in answers) {
      expect(of(answer).selected, isFalse);
      expect(of(answer).backgroundColor, isNull);
    }
    expect({for (final a in answers) of(a).labelStyle?.color}, hasLength(1));
    expect(
        tester
            .widget<EventReplyButtons>(
                find.descendant(of: strip, matching: find.byType(EventReplyButtons)))
            .red,
        isTrue);
  });

  testWidgets('the answer given on Home is the one red button',
      (tester) async {
    String? answer;
    await pumpSmall(
        tester,
        Scaffold(
            body: StatefulBuilder(
                builder: (context, set) => EventReplyButtons(
                    compact: true,
                    red: true,
                    selected: answer,
                    onSelected: (value) => set(() => answer = value)))),
        language: 'en',
        dark: false);
    await tester.tap(find.byKey(const ValueKey('detail-rsvp-MAYBE')));
    await tester.pumpAndSettle();
    ChoiceChip of(String a) =>
        tester.widget(find.byKey(ValueKey('detail-rsvp-$a')));
    expect(of('MAYBE').selected, isTrue);
    expect(of('MAYBE').selectedColor, AppTheme.sindoor);
    expect(of('MAYBE').labelStyle?.color, AppTheme.onSindoor);
    expect(of('GOING').selected, isFalse);
  });

  testWidgets('Profile says the recorded gotra and branch under the name',
      (tester) async {
    await _open(tester, language: 'en', width: 390, scale: 1);
    await _tab(tester, AppTab.profile);
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('profile-family-line')))
            .data,
        'Kashyap gotra · Kaski branch');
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
          // One line, and never smaller than it can be read. With five equal
          // tabs "Community" alone has to give way a little on this phone.
          expect(words.height, lessThan(13 * scale * 1.6));
          expect(words.height, greaterThanOrEqualTo(10.5 * 1.3));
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

  // POLISH-28 11: the middle tab stands in the middle of the screen.
  for (final (language, width, scale, dark) in [
    for (final language in ['en', 'ne'])
      for (final width in [390.0, 320.0])
        for (final scale in [1.0, 1.3])
          (language, width, scale, width == 320 && scale == 1.0),
  ]) {
    testWidgets('Tree is in the middle, $language $width ${scale}x',
        (tester) async {
      await _open(tester,
          language: language, width: width, scale: scale, dark: dark);
      final widths = <double>{};
      for (final tab in AppTab.values) {
        await _tab(tester, tab);
        final tree = find.byKey(const ValueKey('tab-tree'));
        expect(tester.getRect(tree).center.dx, closeTo(width / 2, 1),
            reason: 'with ${tab.name} chosen');
        final chosen = find.byKey(ValueKey('tab-${tab.name}'));
        widths.add(tester.getSize(chosen).width.roundToDouble());
        expect(tester.getSize(chosen).height, greaterThanOrEqualTo(48));
        for (final entry in visibleAppTabs) {
          final name = language == 'ne' ? entry.labelNe : entry.labelEn;
          final box = tester.getRect(find.byKey(ValueKey('tab-${entry.tab.name}')));
          final words = tester.getRect(find.descendant(
              of: find.byKey(ValueKey('tab-${entry.tab.name}')),
              matching: find.text(name)));
          expect(words.left - box.left, greaterThanOrEqualTo(2), reason: name);
          expect(box.right - words.right, greaterThanOrEqualTo(2), reason: name);
        }
        await picture(tester,
            'bar-$language-${width.round()}-${scale}x${dark ? '-dark' : ''}-${tab.name}');
      }
      expect(widths, hasLength(1), reason: 'the pill keeps its width: $widths');
      expect(tester.takeException(), isNull);
    });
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
