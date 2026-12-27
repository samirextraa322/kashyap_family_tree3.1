import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/screens/tree_layout.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/person_avatar.dart';
import 'tree_navigation_test.dart' show TreeApi;

TreeNode _person(String id,
        {LivingStatus status = LivingStatus.living,
        List<TreeNode> ancestors = const [],
        List<TreeNode> children = const [],
        List<TreeNode> spouses = const []}) =>
    TreeNode(
        id: id,
        nameNepali: 'श्री हरिप्रसाद बहादुर अधिकारी काश्यप $id',
        nameEnglish: 'Hari Prasad Bahadur Adhikari Kashyap $id',
        gender: Gender.other,
        generation: 4,
        livingStatus: status,
        ancestors: ancestors,
        children: children,
        spouses: spouses);

final _family = _person('root', ancestors: [
  _person('dad', status: LivingStatus.deceased, ancestors: [_person('gran')])
], children: [
  _person('kid', children: [_person('grandkid')])
], spouses: [
  _person('spouse')
]);

Widget _app(Widget home, {String language = 'en', bool still = false}) =>
    MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
              disableAnimations: still),
          child: child!),
      home: home,
    );

Matrix4 _view(WidgetTester tester) => tester
    .widget<InteractiveViewer>(find.byType(InteractiveViewer))
    .transformationController!
    .value
    .clone();

/// Chooses how many generations are drawn, from the menu.
Future<void> showGenerations(WidgetTester tester, int count) async {
  await tester.tap(find.byKey(const ValueKey('tree-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('tree-show')));
  await tester.pumpAndSettle();
  final choice = find.byKey(ValueKey('tree-depth-$count'));
  await tester.ensureVisible(choice);
  await tester.tap(choice);
  await tester.pumpAndSettle();
}

void main() {
  Future<TreeApi> open(WidgetTester tester,
      {String language = 'en', bool still = false}) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = TreeApi()..response = (_) async => _family;
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(
        ReadOnlyTreeScreen(rootPersonId: 'root', apiService: api),
        language: language,
        still: still));
    return api;
  }

  for (final language in ['en', 'ne']) {
    testWidgets('tree fits 360 wide at large text in $language',
        (tester) async {
      await open(tester, language: language);
      await tester.pumpAndSettle();
      final name = language == 'ne'
          ? 'श्री हरिप्रसाद बहादुर अधिकारी काश्यप root'
          : 'Hari Prasad Bahadur Adhikari Kashyap root';
      final other = language == 'ne'
          ? 'Hari Prasad Bahadur Adhikari Kashyap root'
          : 'श्री हरिप्रसाद बहादुर अधिकारी काश्यप root';
      expect(find.text(name), findsOneWidget);
      expect(find.text(other), findsNothing);
      expect(find.text(language == 'ne' ? 'स्मृतिमा' : 'In memory'),
          findsOneWidget);
      // What does not fit at a readable size is folded, not made tiny.
      expect(find.textContaining(' gran'), findsNothing);
      expect(find.byKey(const ValueKey('tree-more-up-dad')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('every line is gold, and only what is recorded has one',
      (tester) async {
    await open(tester);
    await tester.pumpAndSettle();
    await showGenerations(tester, 3);
    final canvas = tester.widget<TreeCanvas>(find.byType(TreeCanvas));
    expect(canvas.line, const Color(0xFFC49A45));
    final plan =
        tester.renderObject<RenderTreeCanvas>(find.byType(TreeCanvas)).plan;
    // Two up, one marriage, the child and the grandchild. Nobody said that the
    // spouse is the child's parent, so it hangs from one.
    expect(plan.lines, hasLength(5));
    expect(plan.lines.where((line) => line.kind == TreeLineKind.couple),
        hasLength(1));
    expect(plan.lines.every((line) => line.from.length == 1), isTrue);
  });

  testWidgets('opens with readable names and whole faces', (tester) async {
    await open(tester);
    await tester.pumpAndSettle();
    final scale = _view(tester).getMaxScaleOnAxis();
    final name = tester
        .widget<Text>(find.text('Hari Prasad Bahadur Adhikari Kashyap root'))
        .style!
        .fontSize!;
    // Drawn at this page's one and a half times text.
    expect(name * 1.5 * scale, greaterThanOrEqualTo(14));
    final page = tester.getRect(find.byType(InteractiveViewer));
    for (final id in ['root', 'dad', 'kid']) {
      final face = tester.getRect(find
          .descendant(
              of: find.byKey(ValueKey('tree-node-$id')),
              matching: find.byType(PersonAvatar))
          .first);
      expect(page.contains(face.topLeft) && page.contains(face.bottomRight),
          isTrue,
          reason: id);
    }
  });

  testWidgets('tapping twice comes closer and twice again goes back',
      (tester) async {
    await open(tester, still: true);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Zoom in'), findsNothing);
    final start = _view(tester).getMaxScaleOnAxis();
    Future<void> twice(Finder at) async {
      await tester.tap(at);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(at, warnIfMissed: false);
      await tester.pumpAndSettle();
    }

    // On a face: the page about the person does not open.
    final face = find.byKey(const ValueKey('tree-node-root'));
    final before = tester.getCenter(face);
    await twice(face);
    expect(_view(tester).getMaxScaleOnAxis(), greaterThan(start * 1.5));
    expect(find.byKey(const ValueKey('tree-detail-root')), findsNothing);
    // What was tapped stays under the finger.
    expect((tester.getCenter(face) - before).distance, lessThan(3));
    await twice(face);
    expect(_view(tester).getMaxScaleOnAxis(), closeTo(start, .01));
    // One tap still opens it.
    await tester.tap(face);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tree-detail-root')), findsOneWidget);
  });

  testWidgets('a screen reader can still make the tree bigger', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, still: true);
    await tester.pumpAndSettle();
    final labels = tester
        .widgetList<Semantics>(find.byType(Semantics))
        .expand((s) =>
            s.properties.customSemanticsActions?.keys ??
            const <CustomSemanticsAction>[])
        .map((action) => action.label);
    expect(labels, containsAll(['Zoom in', 'Zoom out']));
    semantics.dispose();
  });

  testWidgets('reduce motion opens the tree without a zoom', (tester) async {
    await open(tester, still: true);
    await tester.pump();
    await tester.pump();
    final start = _view(tester);
    await tester.pumpAndSettle();
    expect(_view(tester), start);
  });

  testWidgets('caller actions appear in the app bar', (tester) async {
    final api = TreeApi()..response = (_) async => _family;
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(ReadOnlyTreeScreen(
        rootPersonId: 'root',
        apiService: api,
        actions: const [Icon(Icons.star, key: Key('extra-action'))])));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byType(AppBar),
            matching: find.byKey(const Key('extra-action'))),
        findsOneWidget);
  });

  testWidgets('light tree export leaves out folded buttons and keeps card gap',
      (tester) async {
    await open(tester, language: 'en');
    await tester.pumpAndSettle();
    final more = find.byKey(const ValueKey('tree-more-up-dad'));
    expect(more, findsOneWidget);
    final canvas =
        tester.renderObject<RenderTreeCanvas>(find.byType(TreeCanvas));
    final before = canvas.plan.size;
    final chipHeight = tester.renderObject<RenderBox>(more).size.height;
    final aboveCells =
        canvas.plan.cells.values.where((cell) => cell.above > 0).toList();
    expect(aboveCells, hasLength(1));
    expect(aboveCells.single.above - chipHeight, closeTo(12, 0.01));

    await tester.tap(find.byKey(const ValueKey('tree-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tree-share')));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
    }
    await tester.pumpAndSettle();

    final picture = tester.widget<RawImage>(find.byType(RawImage).last).image!;
    expect(picture.width / picture.height,
        greaterThan(before.width / before.height));
    // The button comes back on screen after the picture is taken.
    expect(more, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
