import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/screens/tree_layout.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';
import 'tree_look_test.dart' show showGenerations;

// The tree as cards, with the real server's answers. Fictional people only.

/// One made-up family: who is whose parent and who is married to whom. It
/// answers as the server does: a tree names the children of one parent only.
class Family {
  Family(this.me);
  final String me;
  final people = <String, Map<String, Object?>>{};
  final parents = <(String, String)>[];
  final couples = <(String, String)>[];
  final asked = <String>[];
  bool knowsChildren = true;

  String add(String id, String ne, String en,
      {String gender = 'OTHER', bool memory = false}) {
    people[id] = {
      'id': id,
      'nameNepali': ne,
      'nameEnglish': en,
      'gender': gender,
      'generation': 3,
      'livingStatus': memory ? 'DECEASED' : 'LIVING',
    };
    return id;
  }

  void child(String id, List<String> of) {
    for (final parent in of) {
      parents.add((parent, id));
    }
  }

  void marry(String a, String b) => couples.add((a, b));

  Map<String, Object?> tree(String root, int up, int down) {
    final shown = {root};
    final places = <String, Map<String, List<String>>>{};
    Map<String, List<String>> place(String id) => places.putIfAbsent(
        id, () => {'spouses': [], 'children': [], 'ancestors': []});
    List<String> of(String kind, String id) => switch (kind) {
          'ancestors' => [for (final (p, c) in parents) if (c == id) p],
          'children' => [for (final (p, c) in parents) if (p == id) c],
          _ => [
              for (final (a, b) in couples)
                if (a == id) b else if (b == id) a,
            ],
        };
    void take(String kind, List<String> ids, Set<String> not) {
      for (final id in ids) {
        for (final other in of(kind, id)) {
          if (not.contains(other) || !shown.add(other)) continue;
          place(id)[kind]!.add(other);
        }
      }
    }

    var level = [root];
    for (var i = 0; i < up; i++) {
      take('ancestors', level, {});
      level = [for (final id in level) ...place(id)['ancestors']!];
      if (i + 1 < up) take('spouses', level, level.toSet());
    }
    take('spouses', [root], {});
    level = [root];
    for (var i = 0; i < down; i++) {
      take('children', level, {});
      level = [for (final id in level) ...place(id)['children']!];
      if (i + 1 < down) take('spouses', level, {});
    }
    int hidden(String kind, String id) =>
        of(kind, id).where((other) => !shown.contains(other)).length;
    Map<String, Object?> draw(String id) => {
          ...people[id]!,
          for (final kind in ['spouses', 'children', 'ancestors'])
            kind: [for (final other in place(id)[kind]!) draw(other)],
          'hiddenChildren': hidden('children', id),
          'hiddenAncestors': hidden('ancestors', id),
          'hasMoreDescendants': hidden('children', id) > 0,
          'hasMoreAncestors': hidden('ancestors', id) > 0,
        };
    return draw(root);
  }

  Future<http.Response> answer(http.Request request) async {
    final match = RegExp(r'^/genealogy/people/([^/]+)/tree$')
        .firstMatch(request.url.path);
    if (match == null) return jsonResponse([], 200);
    final id = match[1]!;
    final query = request.url.queryParameters;
    final up = int.parse(query['ancestorGenerations']!);
    if (up == 1) {
      asked.add(id);
      if (!knowsChildren) return jsonResponse({'message': 'Not here'}, 404);
    }
    return jsonResponse(
        tree(id, up, int.parse(query['descendantGenerations']!)), 200);
  }
}

Family sample() {
  final f = Family('maya')
    ..add('maya', 'माया अधिकारी', 'Maya Adhikari', gender: 'FEMALE')
    ..add('anil', 'अनिल अधिकारी', 'Anil Adhikari', gender: 'MALE')
    ..add('govinda', 'गोविन्द अधिकारी', 'Govinda Adhikari', gender: 'MALE')
    ..add('sarita', 'सरिता अधिकारी', 'Sarita Adhikari', gender: 'FEMALE')
    ..add('hari', 'हरि अधिकारी', 'Hari Adhikari', gender: 'MALE', memory: true)
    ..add('laxmi', 'लक्ष्मी अधिकारी', 'Laxmi Adhikari', gender: 'FEMALE')
    ..add('nisha', 'निशा अधिकारी', 'Nisha Adhikari')
    ..add('rohan', 'रोहन अधिकारी', 'Rohan Adhikari')
    ..marry('maya', 'anil')
    ..marry('govinda', 'sarita')
    ..child('govinda', ['hari', 'laxmi'])
    ..child('maya', ['govinda', 'sarita']);
  return f
    ..child('nisha', ['maya', 'anil'])
    ..child('rohan', ['maya', 'anil']);
}

const _ne = ['राम', 'सीता', 'कृष्णप्रसाद', 'गीता', 'मोहन', 'राधा', 'श्याम', 'कमला', 'बिष्णु', 'सरस्वती', 'दीपक', 'अनिता'];
const _en = ['Ram', 'Sita', 'Krishnaprasad', 'Gita', 'Mohan', 'Radha', 'Shyam', 'Kamala', 'Bishnu', 'Saraswati', 'Deepak', 'Anita'];

Family withChildren(int count) {
  final f = Family('me')
    ..add('me', 'माया अधिकारी', 'Maya Adhikari')
    ..add('spouse', 'अनिल अधिकारी', 'Anil Adhikari')
    ..add('dad', 'गोविन्द अधिकारी', 'Govinda Adhikari', gender: 'MALE')
    ..add('mum', 'सरिता अधिकारी', 'Sarita Adhikari', gender: 'FEMALE')
    ..child('me', ['dad', 'mum'])
    ..marry('me', 'spouse');
  for (var i = 0; i < count; i++) {
    f
      ..add('k$i', '${_ne[i]} अधिकारी', '${_en[i]} Adhikari')
      ..child('k$i', ['me', 'spouse']);
  }
  return f;
}

Family twoMarriages() => Family('me')
  ..add('me', 'मोहन अधिकारी', 'Mohan Adhikari')
  ..add('first', 'गीता अधिकारी', 'Gita Adhikari', memory: true)
  ..add('second', 'राधा अधिकारी', 'Radha Adhikari')
  ..add('dad', 'गोविन्द अधिकारी', 'Govinda Adhikari', gender: 'MALE')
  ..add('mum', 'सरिता अधिकारी', 'Sarita Adhikari', gender: 'FEMALE')
  ..add('a1', 'राम अधिकारी', 'Ram Adhikari')
  ..add('a2', 'सीता अधिकारी', 'Sita Adhikari')
  ..add('own', 'दीपक अधिकारी', 'Deepak Adhikari')
  ..add('b1', 'श्याम अधिकारी', 'Shyam Adhikari')
  ..add('b2', 'कमला अधिकारी', 'Kamala Adhikari')
  ..add('b3', 'अनिता अधिकारी', 'Anita Adhikari')
  ..child('me', ['dad', 'mum'])
  ..marry('me', 'first')
  ..marry('me', 'second')
  ..child('a1', ['me', 'first'])
  ..child('b1', ['me', 'second'])
  ..child('a2', ['me', 'first'])
  ..child('own', ['me'])
  ..child('b2', ['me', 'second'])
  ..child('b3', ['me', 'second']);

Family oneParent() => Family('me')
  ..add('me', 'माया अधिकारी', 'Maya Adhikari')
  ..add('mum', 'सरिता अधिकारी', 'Sarita Adhikari', gender: 'FEMALE')
  ..add('gran', 'लक्ष्मी अधिकारी', 'Laxmi Adhikari', gender: 'FEMALE', memory: true)
  ..add('spouse', 'अनिल अधिकारी', 'Anil Adhikari')
  ..add('hers', 'निशा अधिकारी', 'Nisha Adhikari')
  ..add('ours', 'रोहन अधिकारी', 'Rohan Adhikari')
  ..child('me', ['mum'])
  ..child('mum', ['gran'])
  ..marry('me', 'spouse')
  ..child('hers', ['me'])
  ..child('ours', ['me', 'spouse']);

/// Seven uncles and aunts with a wide generation of cousins.
Family wide() {
  final f = Family('old')
    ..add('old', 'हरि अधिकारी', 'Hari Adhikari')
    ..add('older', 'लक्ष्मी अधिकारी', 'Laxmi Adhikari')
    ..marry('old', 'older');
  for (var i = 0; i < 7; i++) {
    f
      ..add('u$i', '${_ne[i]} अधिकारी', '${_en[i]} Adhikari')
      ..child('u$i', ['old', 'older']);
    if (i == 4) continue;
    f
      ..add('w$i', '${_ne[11 - i]} अधिकारी', '${_en[11 - i]} Adhikari')
      ..marry('u$i', 'w$i');
    for (var j = 0; j < i; j++) {
      f
        ..add('c$i$j', '${_ne[j]} अधिकारी', '${_en[j]} Adhikari')
        ..child('c$i$j', ['u$i', 'w$i']);
    }
  }
  return f;
}

Family longNames() => Family('me')
  ..add('me', 'श्री हरिप्रसाद बहादुर अधिकारी काश्यप', 'Hari Prasad Bahadur Adhikari Kashyap')
  ..add('dad', 'श्री कृष्णप्रसादशर्मा अधिकारी', 'Krishnaprasadsharma Adhikari', gender: 'MALE', memory: true)
  ..add('mum', 'सरस्वतीदेवी अधिकारी', 'Saraswatidevi Adhikari', gender: 'FEMALE')
  ..add('kid', 'राम', 'Ram')
  ..child('me', ['dad', 'mum'])
  ..child('kid', ['me']);

final families = <String, Family Function()>{
  'sample': sample,
  'children-1': () => withChildren(1),
  'children-9': () => withChildren(9),
  'children-12': () => withChildren(12),
  'two-marriages': twoMarriages,
  'one-parent': oneParent,
  'wide': wide,
  'long-names': longNames,
};

void main() {
  setUpAll(loadFonts);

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
        // As on the Tree tab: the floating bar takes 84 at the bottom.
        Padding(
            padding: const EdgeInsets.only(bottom: 84),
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

  RenderTreeCanvas canvas(WidgetTester tester) =>
      tester.renderObject<RenderTreeCanvas>(find.byType(TreeCanvas));

  Rect card(WidgetTester tester, String id) =>
      tester.getRect(find.byKey(ValueKey('tree-node-$id')));

  /// The lines, by the people they join, checked against where the cards
  /// really are on the screen.
  Set<String> lines(WidgetTester tester, Family family) {
    final box = canvas(tester);
    final onScreen = {
      for (final id in family.people.keys)
        if (tester.any(find.byKey(ValueKey('tree-node-$id'))))
          id: card(tester, id),
    };
    String who(Offset point) {
      final at = box.localToGlobal(point);
      final hit = [
        for (final MapEntry(key: id, value: card) in onScreen.entries)
          if (card.inflate(1).contains(at)) id,
      ];
      expect(hit, hasLength(1), reason: 'a line ends at $at on $hit');
      return hit.single;
    }

    final couples = {
      for (final line in box.plan.lines)
        if (line.kind == TreeLineKind.couple)
          line.to: '${who(line.points.first)}+${who(line.points.last)}',
    };
    return {
      ...couples.values,
      for (final line in box.plan.lines)
        if (line.kind == TreeLineKind.descent)
          '${line.from.length == 2 ? couples[line.from.last] : who(line.points.first)}'
              '>${who(line.points.last)}',
    };
  }

  void noOverlap(WidgetTester tester) {
    final cards = [
      for (final element in find.byType(TreePerson).evaluate())
        tester.getRect(find.byWidget(element.widget)),
    ];
    for (var i = 0; i < cards.length; i++) {
      for (var j = i + 1; j < cards.length; j++) {
        expect(cards[i].overlaps(cards[j]), isFalse);
      }
    }
  }

  testWidgets('the sample: children hang from both, me from both parents',
      (tester) async {
    final family = sample();
    await open(tester, family);
    expect(lines(tester, family), {
      // Four generations, all readable on a usual phone.
      'maya+anil', 'govinda>maya', 'sarita>maya', //
      'hari>govinda', 'laxmi>govinda',
      'maya+anil>nisha', 'maya+anil>rohan',
    });
    // One small question, about the one spouse beside a parent.
    expect(family.asked, ['anil']);
  });

  testWidgets('without an answer nothing is claimed about the other parent',
      (tester) async {
    final family = sample()..knowsChildren = false;
    await open(tester, family);
    expect(lines(tester, family),
        containsAll(['maya>nisha', 'maya>rohan', 'maya+anil']));
    expect(tester.takeException(), isNull);
  });

  testWidgets('two marriages: half brothers and sisters each with their own',
      (tester) async {
    final family = twoMarriages();
    await open(tester, family);
    expect(lines(tester, family), {
      'me+first', 'me+second', 'dad>me', 'mum>me', 'me>own', //
      'me+first>a1', 'me+first>a2',
      'me+second>b1', 'me+second>b2', 'me+second>b3',
    });
  });

  testWidgets('one known parent and a child from before', (tester) async {
    final family = oneParent();
    await open(tester, family);
    expect(
        lines(tester, family),
        containsAll(
            ['mum>me', 'me+spouse', 'me>hers', 'me+spouse>ours']));
  });

  testWidgets('three wide generations, when asked for', (tester) async {
    final family = wide();
    await open(tester, family);
    await showGenerations(tester, 3);
    final drawn = lines(tester, family);
    expect(drawn, containsAll(['old+older>u4', 'u6+w6>c65', 'u1+w1>c10']));
    // Every relation once, and no other: couples and children.
    expect(drawn, hasLength(7 + 7 + (1 + 2 + 3 + 5 + 6)));
    noOverlap(tester);
  });

  testWidgets('moving the tree paints no card anew', (tester) async {
    await open(tester, withChildren(12));
    final layers = [
      for (final element in find
          .descendant(
              of: find.byType(InteractiveViewer),
              matching: find.byType(RepaintBoundary))
          .evaluate())
        element.renderObject! as RenderRepaintBoundary,
    ];
    // One for the drawing and at least one for each of the 16 people.
    expect(layers.length, greaterThan(16));
    for (final layer in layers) {
      layer.debugResetMetrics();
    }
    final before = card(tester, 'me');
    final finger = await tester.startGesture(const Offset(200, 400));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, -12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(card(tester, 'me').top, lessThan(before.top - 50));
    // The first holds the whole drawing: it is only put in another place.
    for (final layer in layers) {
      expect(layer.debugSymmetricPaintCount, 0);
      if (layer != layers.first) expect(layer.debugAsymmetricPaintCount, 0);
    }
    await finger.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a screen reader hears me before both spouses, parents first',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, twoMarriages(), width: 1400);
    final heard = [
      for (final node in tester.semantics.simulatedAccessibilityTraversal())
        if (node.label.contains('Adhikari')) node.label.split(' ').first,
    ];
    expect(heard, [
      'Govinda', 'Sarita', 'Mohan', 'Gita', 'Radha', //
      'Ram', 'Shyam', 'Sita', 'Deepak', 'Kamala', 'Anita',
    ]);
    semantics.dispose();
  });

  for (final name in ['wide', 'two-marriages', 'children-9']) {
    testWidgets('the whole drawing of $name', (tester) async {
      await open(tester, families[name]!(), width: 2900, height: 1300);
      if (name == 'wide') await showGenerations(tester, 3);
      noOverlap(tester);
      await picture(tester, 'whole-$name');
    });
  }

  for (final name in families.keys) {
    for (final (width, height, scale) in [
      (390.0, 844.0, 1.0),
      (390.0, 844.0, 1.3),
      (320.0, 640.0, 1.0),
      (320.0, 640.0, 1.3),
      (320.0, 640.0, 2.0),
    ]) {
      for (final look in looks) {
        testWidgets('$name opens on me, ${width.round()} at $scale (${look.name})',
            (tester) async {
          final family = families[name]!();
          await open(tester, family,
              language: look.language,
              dark: look.dark,
              width: width,
              height: height,
              scale: scale);
          expect(tester.takeException(), isNull);
          noOverlap(tester);
          lines(tester, family);

          // Whole, below the header and above the button.
          final page = tester.getRect(find.byType(InteractiveViewer));
          bool whole(String id) {
            final at = card(tester, id);
            return page.inflate(.5).contains(at.topLeft) &&
                page.inflate(.5).contains(at.bottomRight);
          }

          expect(page.bottom,
              lessThan(tester.getRect(find.byKey(const ValueKey('tree-add'))).top));
          expect(whole(family.me), isTrue, reason: 'my own card');
          final close = [
            for (final (parent, child) in family.parents)
              if (child == family.me) parent,
            // Three cards beside each other cannot be read on a phone at once.
            if (family.couples.where((c) => c.$1 == family.me).length == 1)
              for (final (a, b) in family.couples)
                if (a == family.me) b,
          ];
          if (scale == 1) {
            for (final id in close) {
              expect(whole(id), isTrue, reason: id);
            }
          }
          // Read without zooming.
          final zoom = tester
              .widget<InteractiveViewer>(find.byType(InteractiveViewer))
              .transformationController!
              .value
              .getMaxScaleOnAxis();
          expect(TreePerson.nameSize * scale * zoom,
              greaterThanOrEqualTo(scale == 1 ? 14 : 14 * scale * .85));

          final size = '${width.round()}${scale == 1 ? '' : '-${scale}x'}';
          await picture(tester, '$name-$size-${look.name}');
          if (name == 'wide' && scale == 1) {
            await showGenerations(tester, 3);
            await picture(tester, '$name-3-$size-${look.name}');
          }
        });
      }
    }
  }
}
