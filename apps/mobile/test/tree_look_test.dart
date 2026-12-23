import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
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
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('only the focus line is drawn thicker', (tester) async {
    await open(tester);
    await tester.pumpAndSettle();
    final painter = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<TreeLinesPainter>()
        .single;
    // Two ancestor lines and one child line; spouse and grandchild stay thin.
    expect(painter.links.where((link) => link.own).length, 3);
    expect(painter.links.where((link) => !link.own).length, 2);
    expect(TreeLinesPainter.ownWidth, greaterThan(TreeLinesPainter.otherWidth));
  });

  testWidgets('opens readable, and Centre shows the whole family', (tester) async {
    await open(tester);
    await tester.pump();
    await tester.pump();
    final start = _view(tester);
    await tester.pumpAndSettle();
    final end = _view(tester);
    expect(start, isNot(end));
    // The opening stays close enough to read; Centre shows the whole family.
    expect(end.getMaxScaleOnAxis(), greaterThanOrEqualTo(.82));
    await tester.tap(find.byTooltip('Center family tree'));
    await tester.pump();
    expect(_view(tester).getMaxScaleOnAxis(),
        lessThanOrEqualTo(end.getMaxScaleOnAxis()));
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
}
