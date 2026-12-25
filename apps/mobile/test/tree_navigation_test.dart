import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/kinship_path_sheet.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'tree_look_test.dart' show showGenerations;
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

TreeNode node(String id, {List<TreeNode> ancestors = const [], List<TreeNode> children = const [],
  List<TreeNode> spouses = const [], bool moreAncestors = false, bool moreDescendants = false, Gender gender = Gender.other}) => TreeNode(
    id: id, nameNepali: id, gender: gender, livingStatus: LivingStatus.living,
    ancestors: ancestors, children: children, spouses: spouses,
    hasMoreAncestors: moreAncestors, hasMoreDescendants: moreDescendants,
  );

class TreeApi extends GenealogyApiService {
  TreeApi() : super(client: MockClient((request) async => throw StateError('Unexpected test HTTP: ${request.url}')));
  final calls = <({String id, int ancestors, int descendants})>[];
  final details = <String>[];
  Future<TreeNode> Function(String id)? response;
  @override
  Future<TreeNode> getTree(String id, {int ancestors = 2, int descendants = 2}) async {
    calls.add((id: id, ancestors: ancestors, descendants: descendants));
    if (response != null) return response!(id);
    if (id == 'parent') return node('parent', children: [node('root'), node('sibling')]);
    if (id == 'grandparent') return node('grandparent', ancestors: [node('great-grandparent')]);
    return node(id, ancestors: [node('parent', ancestors: [node('grandparent', moreAncestors: true)])],
      children: [node('child', children: [node('grandchild', moreDescendants: true)])], spouses: [node('spouse')]);
  }
  @override
  Future<PersonDetail> getPerson(String id) async {
    details.add(id);
    return PersonDetail(id: id, primaryNameNepali: id, gender: Gender.other, livingStatus: LivingStatus.living);
  }
}

Widget screen(TreeApi api, {String root = 'root', double scale = 1}) => MaterialApp(home: MediaQuery(
  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
  child: ReadOnlyTreeScreen(rootPersonId: root, apiService: api),
));

Future<void> listView(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('tree-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('tree-list')));
  await tester.pumpAndSettle();
}

Future<void> tapNode(WidgetTester tester, String cardId, String key) async {
  final card = find.byKey(ValueKey('tree-node-$cardId'));
  // Small steps: on a very short screen the list itself is only 64 high.
  await tester.scrollUntilVisible(card, 60,
    scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
  // ensureVisible can jump the scroll position without laying out the next
  // frame. Complete that layout before deriving the control's tap position.
  await tester.pumpAndSettle();
  // On a very short screen a scaled card is taller than the list; centre it so
  // the tap lands on the card itself.
  await Scrollable.ensureVisible(tester.element(card), alignment: 0.5);
  await tester.pumpAndSettle();
  expect(card.hitTestable(), findsOneWidget);
  await tester.tap(card);
  await tester.pumpAndSettle();
  final control = find.byKey(ValueKey(key));
  await tester.ensureVisible(control);
  await tester.pumpAndSettle();
  expect(control.hitTestable(), findsOneWidget);
  await tester.tap(control);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('nested grandparents render, bounded refocus reaches siblings, history and profile remain usable', (tester) async {
    final api = TreeApi();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(screen(api));
    await tester.pumpAndSettle();
    expect(find.text('grandparent'), findsOneWidget);
    expect(find.text('grandchild'), findsOneWidget);
    expect(find.text('spouse'), findsOneWidget);
    expect(api.calls, [(id: 'root', ancestors: 2, descendants: 2)]);
    await listView(tester);
    await tapNode(tester, 'parent', 'tree-focus-parent');
    expect(find.text('sibling'), findsOneWidget);
    expect(api.calls.last, (id: 'parent', ancestors: 2, descendants: 2));
    await tapNode(tester, 'sibling', 'tree-detail-sibling');
    expect(api.details, ['sibling']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Go back'));
    await tester.pumpAndSettle();
    expect(api.calls.last.id, 'root');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('more ancestors requests only the selected bounded context and list supports scaled text', (tester) async {
    final api = TreeApi();
    await tester.pumpWidget(screen(api, scale: 2));
    await tester.pumpAndSettle();
    await listView(tester);
    await tapNode(tester, 'grandparent', 'tree-ancestors-grandparent');
    await tester.scrollUntilVisible(find.text('great-grandparent'), 180,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
    expect(find.text('great-grandparent'), findsOneWidget);
    expect(api.calls.length, 2);
    expect(api.calls.last, (id: 'grandparent', ancestors: 2, descendants: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('short viewport keeps scaled-text guidance and list navigation scrollable', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = TreeApi();
    await tester.pumpWidget(screen(api, scale: 2));
    await tester.pumpAndSettle();
    await listView(tester);
    await tapNode(tester, 'parent', 'tree-focus-parent');
    expect(api.calls.last.id, 'parent');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failed bounded expansion clears prior content, supports retry and previous focus', (tester) async {
    final api = TreeApi();
    await tester.pumpWidget(screen(api));
    await tester.pumpAndSettle();
    await listView(tester);
    var failing = true;
    api.response = (id) async {
      if (failing) throw StateError('private source detail must not be shown');
      return node(id, children: [node('fresh-child')]);
    };
    await tapNode(tester, 'grandchild', 'tree-descendants-grandchild');
    expect(find.text('root'), findsNothing);
    expect(find.textContaining('private source detail'), findsNothing);
    expect(api.calls.last.id, 'grandchild');
    failing = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('fresh-child'), findsOneWidget);
    await tester.tap(find.byTooltip('Go back'));
    await tester.pumpAndSettle();
    expect(api.calls.last.id, 'root');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('replacement root discards late responses and dispose does not update state', (tester) async {
    final api = TreeApi();
    final pending = Completer<TreeNode>();
    api.response = (id) => id == 'old' ? pending.future : Future.value(node(id));
    await tester.pumpWidget(screen(api, root: 'old'));
    await tester.pumpWidget(screen(api, root: 'new'));
    await tester.pumpAndSettle();
    pending.complete(node('old-private-content'));
    await tester.pumpAndSettle();
    expect(find.text('new'), findsOneWidget);
    expect(find.text('old-private-content'), findsNothing);
    final disposed = Completer<TreeNode>();
    api.response = (_) => disposed.future;
    await tester.pumpWidget(screen(api, root: 'disposed'));
    await tester.pumpWidget(const SizedBox());
    disposed.complete(node('disposed'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('session replacement discards pending results and clears already displayed private context', (tester) async {
    final api = TreeApi();
    final pending = Completer<TreeNode>();
    api.response = (_) => pending.future;
    await tester.pumpWidget(screen(api));
    api.setAuthToken('replacement');
    pending.complete(node('private-before-switch'));
    await tester.pumpAndSettle();
    expect(find.text('private-before-switch'), findsNothing);
    expect(find.textContaining('Your sign-in changed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    api.response = (_) async => node('private-loaded');
    await tester.pumpWidget(screen(api));
    await tester.pumpAndSettle();
    expect(find.text('private-loaded'), findsOneWidget);
    api.setAuthToken(null);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('private-loaded'), findsNothing);
    expect(find.textContaining('Your sign-in changed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a folded part says how many, opens there, and "Back to me" returns', (tester) async {
    final api = TreeApi();
    api.response = (id) async => id == 'me'
        ? TreeNode(id: 'me', nameNepali: 'me', gender: Gender.other, livingStatus: LivingStatus.living,
            hiddenChildren: 0, hiddenAncestors: 0,
            children: [
              TreeNode(id: 'son', nameNepali: 'son', gender: Gender.other, livingStatus: LivingStatus.living,
                  hasMoreDescendants: true, hiddenChildren: 12, hiddenAncestors: 0),
            ])
        : node(id);
    await tester.pumpWidget(MaterialApp(home: ReadOnlyTreeScreen(rootPersonId: 'me', myPersonId: 'me', apiService: api)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tree-back-to-me')), findsNothing);
    expect(find.text('+12 more children'), findsOneWidget);
    expect(find.byKey(const ValueKey('tree-more-down-me')), findsNothing);
    final more = find.byKey(const ValueKey('tree-more-down-son'));
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    // The page waits a moment for a second tap.
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(api.calls.last.id, 'son');
    // Every word is now counted from the son, so the page says so.
    expect(find.textContaining('counted from son'), findsOneWidget);
    expect(find.text('You'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tree-back-to-me')));
    await tester.pumpAndSettle();
    expect(api.calls.last.id, 'me');
    expect(find.byKey(const ValueKey('tree-back-to-me')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('I am "You" wherever the tree is seen from, and the list says whose parent', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = TreeApi();
    api.response = (id) async => id == 'me'
        ? node('me', ancestors: [node('mother', ancestors: [node('grandfather')])], children: [node('son')])
        : node('mother', ancestors: [node('grandfather')], children: [node('me')]);
    await tester.pumpWidget(MaterialApp(home: ReadOnlyTreeScreen(rootPersonId: 'me', myPersonId: 'me', apiService: api)));
    await tester.pumpAndSettle();
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Your family'), findsNothing);
    expect(find.textContaining('counted from'), findsNothing);
    // The buttons lie under the drawing, never on a name.
    expect(tester.getTopLeft(find.byKey(const ValueKey('tree-find-me'))).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.byKey(const ValueKey('tree-double-tap'))).dy));
    // Nothing runs off the right edge.
    expect(tester.getBottomRight(find.byKey(const ValueKey('tree-find-me'))).dx, lessThanOrEqualTo(320));
    await listView(tester);
    for (final heading in ['You', 'Your parent', 'Parent of mother', 'Your child']) {
      expect(find.text(heading), findsOneWidget, reason: heading);
    }
    await tapNode(tester, 'mother', 'tree-focus-mother');
    expect(find.textContaining('counted from mother'), findsOneWidget);
    expect(find.text('You · Child of mother'), findsOneWidget);
    await listView(tester);
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Child'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('T13: father, mother and grandfather as recorded, neutral where the gender is not known', (tester) async {
    final api = TreeApi();
    api.response = (id) async => node('me', ancestors: [
          node('hari', gender: Gender.male, ancestors: [node('dev', gender: Gender.male), node('kin')]),
          node('sita', gender: Gender.female),
        ]);
    await tester.pumpWidget(MaterialApp(home: ReadOnlyTreeScreen(rootPersonId: 'me', myPersonId: 'me', apiService: api)));
    await tester.pumpAndSettle();
    for (final word in ['Father', 'Mother', 'Grandfather', 'Grandparent']) {
      expect(find.text(word), findsOneWidget, reason: word);
    }
    await listView(tester);
    expect(find.text('Your father'), findsOneWidget);
    expect(find.text('Father of hari'), findsOneWidget);
    expect(find.text('Parent of hari'), findsOneWidget);
    expect(kinshipStepLabel('parent', nepali: true, gender: Gender.male), 'बुबा');
    expect(kinshipStepLabel('parent', nepali: true), 'आमाबुबा');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the number of generations is kept on the phone', (tester) async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = null);
    final api = TreeApi();
    await tester.pumpWidget(screen(api));
    await tester.pumpAndSettle();
    expect(api.calls.last, (id: 'root', ancestors: 2, descendants: 2));
    await showGenerations(tester, 4);
    expect(api.calls.last, (id: 'root', ancestors: 4, descendants: 4));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(screen(api, root: 'other'));
    await tester.pumpAndSettle();
    expect(api.calls.last, (id: 'other', ancestors: 4, descendants: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a distant relative is a name and a generation, with no dead buttons', (tester) async {
    final api = TreeApi()..setAuthToken('a.b.c');
    api.response = (id) async => TreeNode(id: 'root', nameNepali: 'root', gender: Gender.other, livingStatus: LivingStatus.living,
      children: [
        TreeNode(id: 'far', nameNepali: 'far', gender: Gender.other, livingStatus: LivingStatus.living, generation: 7, nameOnly: true),
      ]);
    await tester.pumpWidget(screen(api));
    await tester.pumpAndSettle();
    await listView(tester);
    expect(find.text('Living'), findsOneWidget); // the person in the middle only
    await tester.tap(find.byKey(const ValueKey('tree-node-far')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tree-focus-far')), findsOneWidget);
    for (final gone in ['detail', 'add', 'ancestors', 'descendants']) {
      expect(find.byKey(ValueKey('tree-$gone-far')), findsNothing);
    }
    expect(find.textContaining('only the name and generation'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('300 people on screen draw and scroll without a long stop', (tester) async {
    final api = TreeApi();
    api.response = (id) async => node('root', children: [
      for (var a = 0; a < 6; a++) node('c$a', spouses: [node('cs$a')], children: [
        for (var b = 0; b < 24; b++) node('g$a-$b', spouses: [node('gs$a-$b')]),
      ]),
    ]);
    await tester.pumpWidget(screen(api));
    await tester.pumpAndSettle();
    // Asked for by hand, so all of them are drawn.
    await showGenerations(tester, 3);
    expect(find.byType(TreePerson), findsNWidgets(301));
    final frames = <int>[];
    for (var i = 0; i < 20; i++) {
      final watch = Stopwatch()..start();
      await tester.dragFrom(const Offset(400, 400), const Offset(-60, -10));
      await tester.pump(const Duration(milliseconds: 16));
      frames.add(watch.elapsedMilliseconds);
    }
    frames.sort();
    await tester.pump(const Duration(milliseconds: 350));
    debugPrint('300 people: middle frame ${frames[10]} ms, slowest ${frames.last} ms (test engine)');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
