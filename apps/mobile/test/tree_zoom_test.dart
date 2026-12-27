// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/screens/tree_zoom.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';
import 'tree_cards_test.dart' show Family, decoded, soft;

// Zoom levels, large families, folding, the sideways view, the small map and
// the way between two people. Made-up people only.

/// [count] children of one couple, each with [each] children of their own.
Family crowd(int count, [int each = 0]) {
  final f = Family('me')
    ..add('me', 'माया अधिकारी', 'Maya Adhikari', gender: 'FEMALE')
    ..add('mate', 'अनिल अधिकारी', 'Anil Adhikari', gender: 'MALE')
    ..add('dad', 'गोविन्द अधिकारी', 'Govinda Adhikari', gender: 'MALE')
    ..add('gran', 'हरि अधिकारी', 'Hari Adhikari', gender: 'MALE')
    ..child('me', ['dad'])
    ..child('dad', ['gran'])
    ..marry('me', 'mate');
  for (var i = 0; i < count; i++) {
    f
      ..add('k$i', 'सीता$i अधिकारी', 'Sita$i Adhikari')
      ..child('k$i', ['me', 'mate']);
    for (var j = 0; j < each; j++) {
      f
        ..add('g$i-$j', 'राम$j अधिकारी', 'Ram$j Adhikari')
        ..child('g$i-$j', ['k$i']);
    }
  }
  return f;
}

/// The same family as [crowd] with no grandchildren, answered at once: the
/// made-up server takes seconds over thousands.
class Ready extends Family {
  Ready(int count) : super('me') {
    Map<String, Object?> person(String id, String name,
            [Map<String, Object?> more = const {}]) =>
        {
          'id': id,
          'nameNepali': '$name अधिकारी',
          'nameEnglish': '$name Adhikari',
          'gender': 'OTHER',
          'livingStatus': 'LIVING',
          ...more,
        };
    _answer = jsonEncode(person('me', 'Maya', {
      'spouses': [person('mate', 'Anil')],
      'ancestors': [person('dad', 'Govinda')],
      'children': [
        for (var i = 0; i < count; i++) person('k$i', 'Sita$i')
      ],
    }));
  }

  late final String _answer;

  @override
  Future<http.Response> answer(http.Request request) async =>
      request.url.path.endsWith('/tree')
          ? http.Response(_answer, 200,
              headers: {'content-type': 'application/json; charset=utf-8'})
          : jsonResponse([], 200);
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  Future<void> open(WidgetTester tester, Family family,
      {String language = 'en',
      bool dark = false,
      double width = 390,
      double height = 844,
      double scale = 1}) async {
    final api = GenealogyApiService(client: MockClient(family.answer))
      ..setAuthToken(
          'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.y');
    addTearDown(api.dispose);
    await pumpSmall(
        tester,
        ColoredBox(
            color: AppTheme.tabLook(dark ? AppTheme.dark : AppTheme.light)
                .extension<AppColors>()!
                .background,
            child: ReadOnlyTreeScreen(
                asTab: true,
                rootPersonId: family.me,
                myPersonId: family.me,
                apiService: api)),
        language: language,
        dark: dark,
        width: width,
        height: height,
        scale: scale);
    await tester.pumpAndSettle();
  }

  TransformationController view(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!;

  double zoom(WidgetTester tester) => view(tester).value.getMaxScaleOnAxis();

  Finder key(String value) => find.byKey(ValueKey(value));

  /// Holds the tree at [scale]: the same spot in the middle, or person [id].
  Future<void> holdAt(WidgetTester tester, double scale, [String? id]) async {
    final centre =
        tester.getSize(find.byType(InteractiveViewer)).center(Offset.zero);
    var scene = view(tester).toScene(centre);
    if (id != null) {
      scene = view(tester).toScene(tester.getCenter(key('tree-node-$id')) -
          tester.getTopLeft(find.byType(InteractiveViewer)));
    }
    view(tester).value = Matrix4.identity()
      ..translateByDouble(
          centre.dx - scene.dx * scale, centre.dy - scene.dy * scale, 0, 1)
      ..scaleByDouble(scale, scale, scale, 1);
    await tester.pumpAndSettle();
  }

  /// A tap counts once it can no longer become a double tap.
  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
  }

  Future<void> menu(WidgetTester tester, String item) async {
    await tester.tap(key('tree-menu'));
    await tester.pumpAndSettle();
    await tester.tap(key(item));
    await tester.pumpAndSettle();
  }

  Future<void> sheet(WidgetTester tester, String id, String item) async {
    await tap(tester, key('tree-node-$id'));
    await tester.ensureVisible(key(item));
    await tester.pumpAndSettle();
    await tester.tap(key(item));
    await tester.pumpAndSettle();
  }

  testWidgets('farther off: round pictures with first names, then soft shapes, and back',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, crowd(3));
    expect(find.byType(TreeFace), findsNothing);
    // Just before they turn into dots the faces are still faces.
    await holdAt(tester, .385);
    expect(
        tester.getRect(find.byKey(const ValueKey('tree-face-me'))).width,
        greaterThanOrEqualTo(24));
    await holdAt(tester, .4);
    expect(find.byType(TreeFace), findsWidgets);
    // Thirteen on the screen: never too small to read.
    final name = tester.widget<Text>(find.text('Maya'));
    expect(name.style!.fontSize! * zoom(tester), greaterThanOrEqualTo(11));
    expect([
      for (final node in tester.semantics.simulatedAccessibilityTraversal())
        if (node.label.startsWith('Maya Adhikari')) node,
    ], hasLength(1));
    await tap(tester, key('tree-face-me'));
    expect(key('tree-detail-me'), findsOneWidget);
    Navigator.pop(tester.element(key('tree-detail-me')));
    await tester.pumpAndSettle();

    await holdAt(tester, .2);
    expect(find.byType(TreeFace), findsNothing);
    expect(key('tree-far'), findsOneWidget);
    // A tap on a shape comes close to it.
    await tester.tapAt(tester.getCenter(find.byType(InteractiveViewer)));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(zoom(tester), greaterThanOrEqualTo(.82));
    expect(key('tree-far'), findsNothing);
    expect(find.byType(TreePerson), findsWidgets);
    semantics.dispose();
  });

  for (final people in [500, 3000, 10000]) {
    testWidgets('$people people: only those near the screen are built',
        (tester) async {
      final family = Ready(people - 4);
      final watch = Stopwatch()..start();
      await open(tester, family);
      // ignore: avoid_print
      print('$people: first drawing ${watch.elapsedMilliseconds} ms');
      expect(find.byType(TreeCanvas), findsNothing);
      expect(find.byType(TreePerson).evaluate().length, inInclusiveRange(1, 60));
      expect(key('tree-node-me'), findsOneWidget);

      await holdAt(tester, 1.5);
      expect(find.byType(TreePerson).evaluate().length, lessThanOrEqualTo(30));
      watch.reset();
      for (var i = 0; i < 20; i++) {
        final moved = view(tester).value.clone()
          ..translateByDouble(-20, 0, 0, 1);
        view(tester).value = moved;
        await tester.pump();
      }
      // ignore: avoid_print
      print('$people: 20 moves near ${watch.elapsedMilliseconds} ms');
      expect(find.byType(TreePerson).evaluate().length, inInclusiveRange(1, 30));

      await holdAt(tester, .4);
      expect(find.byType(TreeFace).evaluate().length, lessThanOrEqualTo(200));
      await holdAt(tester, .05);
      expect(key('tree-far'), findsOneWidget);
      expect(find.byType(TreePerson), findsNothing);
      expect(tester.takeException(), isNull);
      // A tap still opens the person.
      await tester.tap(key('tree-find-me'));
      await tester.pumpAndSettle();
      await tap(tester, key('tree-node-me'));
      expect(key('tree-detail-me'), findsOneWidget);
    });
  }

  testWidgets('two fingers take a large tree all the way out and back',
      (tester) async {
    await open(tester, crowd(60));
    final middle = tester.getCenter(find.byType(InteractiveViewer));
    Future<void> pinch(double from, double to) async {
      final a = await tester.startGesture(middle - Offset(from, 0), pointer: 1);
      final b = await tester.startGesture(middle + Offset(from, 0), pointer: 2);
      for (var i = 1; i <= 8; i++) {
        final half = from + (to - from) * i / 8;
        await a.moveTo(middle - Offset(half, 0));
        await b.moveTo(middle + Offset(half, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
    }

    for (var i = 0; i < 3; i++) {
      await pinch(160, 40);
    }
    expect(key('tree-far'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await pinch(40, 160);
    }
    expect(key('tree-far'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a large tree is shared as it is on the screen, without buttons',
      (tester) async {
    await open(tester, Ready(500));
    await menu(tester, 'tree-share');
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(key('tree-picture-share'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a family is folded and opened while that person stays put',
      (tester) async {
    await open(tester, crowd(2, 2), width: 1400);
    final before = tester.getRect(key('tree-node-k0'));
    expect(key('tree-node-g0-0'), findsOneWidget);
    await sheet(tester, 'k0', 'tree-fold-k0');
    expect(key('tree-node-g0-0'), findsNothing);
    expect(find.text('+2 people'), findsOneWidget);
    expect((tester.getTopLeft(key('tree-node-k0')) - before.topLeft).distance,
        lessThan(1));
    await tap(tester, key('tree-unfold-k0'));
    expect(key('tree-node-g0-0'), findsOneWidget);
    expect((tester.getTopLeft(key('tree-node-k0')) - before.topLeft).distance,
        lessThan(1));
  });

  testWidgets('sideways is chosen in the menu, keeps the person in the middle and is remembered',
      (tester) async {
    final family = crowd(3);
    await open(tester, family);
    Offset at(String id) => tester.getCenter(key('tree-node-$id'));
    expect(at('dad').dy, lessThan(at('me').dy));
    final middle = tester.getCenter(find.byType(InteractiveViewer));
    await holdAt(tester, 1);
    final nearest = ['me', 'mate', 'dad', 'gran', 'k0', 'k1', 'k2'].reduce(
        (a, b) =>
            (at(a) - middle).distance < (at(b) - middle).distance ? a : b);
    await menu(tester, 'tree-layout');
    expect((at(nearest) - middle).distance, lessThan(2));
    expect(at('dad').dx, lessThan(at('me').dx));
    expect(at('k0').dx, greaterThan(at('me').dx));

    // Another visit opens the same way.
    await tester.pumpWidget(const SizedBox());
    await open(tester, family);
    expect(at('dad').dx, lessThan(at('me').dx));
    await menu(tester, 'tree-layout');
    expect(at('dad').dy, lessThan(at('me').dy));
  });

  testWidgets('the small map shows only for a large tree, moves it, and stays hidden once hidden',
      (tester) async {
    await open(tester, crowd(3));
    expect(key('tree-map'), findsNothing);
    final family = crowd(30);
    await tester.pumpWidget(const SizedBox());
    await open(tester, family);
    expect(key('tree-map'), findsOneWidget);
    final before = view(tester).value.getTranslation().x;
    await tester.tapAt(tester.getRect(key('tree-map')).centerRight -
        const Offset(4, 0));
    await tester.pumpAndSettle();
    expect(view(tester).value.getTranslation().x, lessThan(before - 100));
    await tester.tap(key('tree-map-hide'));
    await tester.pumpAndSettle();
    expect(key('tree-map'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await open(tester, family);
    expect(key('tree-map'), findsNothing);
    await tester.tap(key('tree-map-show'));
    await tester.pumpAndSettle();
    expect(key('tree-map'), findsOneWidget);
  });

  testWidgets('how we are related: the way is lit, the rest fades, and words say each step',
      (tester) async {
    await open(tester, crowd(2), width: 900);
    await sheet(tester, 'gran', 'tree-related-gran');
    expect(key('tree-way'), findsOneWidget);
    expect(find.text('You'), findsWidgets);
    expect(find.text('1. father (Govinda Adhikari)'), findsOneWidget);
    expect(find.text('2. father (Hari Adhikari)'), findsOneWidget);
    double faded(String id) => tester
        .widget<Opacity>(find
            .ancestor(of: key('tree-node-$id'), matching: find.byType(Opacity))
            .first)
        .opacity;
    expect(faded('gran'), 1);
    expect(faded('dad'), 1);
    expect(faded('k0'), lessThan(1));
    await tester.tap(key('tree-way-close'));
    await tester.pumpAndSettle();
    expect(key('tree-way'), findsNothing);
    expect(faded('k0'), 1);
    // Nothing to show about oneself.
    await tap(tester, key('tree-node-me'));
    expect(key('tree-related-me'), findsNothing);
  });

  testWidgets('every new thing fits 320 px at twice the text', (tester) async {
    await open(tester, crowd(12, 1),
        language: 'ne', width: 320, height: 640, scale: 2);
    await menu(tester, 'tree-layout');
    expect(tester.takeException(), isNull);
    await menu(tester, 'tree-layout');
    await holdAt(tester, .4);
    expect(tester.takeException(), isNull);
    await holdAt(tester, .2);
    expect(tester.takeException(), isNull);
    await tester.tap(key('tree-find-me'));
    await tester.pumpAndSettle();
    await holdAt(tester, .9, 'me');
    await sheet(tester, 'me', 'tree-fold-me');
    expect(tester.takeException(), isNull);
  });

  for (final look in looks) {
    testWidgets('pictures of a large family ${look.name}', (tester) async {
      await soft(() async {
        for (final sideways in [false, true]) {
          SharedPreferencesAsyncPlatform.instance =
              InMemorySharedPreferencesAsync.empty();
          await SharedPreferencesAsync().setString(
              'kashyap_tree_layout_choice',
              sideways ? 'sideways' : 'top_to_bottom');
          await open(tester, crowd(40),
              language: look.language, dark: look.dark);
          final name = 'large-${sideways ? 'B' : 'A'}-${look.name}';
          await decoded(tester);
          await picture(tester, '$name-opening');
          await holdAt(tester, .36);
          await picture(tester, '$name-middle');
          await holdAt(tester, .12);
          await picture(tester, '$name-far');
          await tester.pumpWidget(const SizedBox());
        }
      });
    });
  }

  for (final look in looks) {
    testWidgets('pictures ${look.name}', (tester) async {
      await soft(() async {
        for (final sideways in [false, true]) {
          await open(tester, crowd(7, 2),
              language: look.language, dark: look.dark);
          if (sideways) await menu(tester, 'tree-layout');
          final name = '${sideways ? 'B' : 'A'}-${look.name}';
          await decoded(tester);
          await picture(tester, '$name-near');
          await holdAt(tester, .42);
          await picture(tester, '$name-middle');
          await holdAt(tester, .2);
          await picture(tester, '$name-far');
          if (sideways) await menu(tester, 'tree-layout');
          await tester.pumpWidget(const SizedBox());
        }
        await open(tester, crowd(7, 2),
            language: look.language, dark: look.dark);
        await sheet(tester, 'dad', 'tree-related-dad');
        await picture(tester, 'related-${look.name}');
        await tester.tap(key('tree-way-close'));
        await tester.pumpAndSettle();
        await tester.tap(key('tree-find-me'));
        await tester.pumpAndSettle();
        await sheet(tester, 'me', 'tree-fold-me');
        await picture(tester, 'folded-${look.name}');
      });
    });
  }
}
