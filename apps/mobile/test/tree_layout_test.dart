import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/tree_layout.dart';

import 'support/tree_rules.dart';

TreeSpot one(String id, {List<TreeSpot> parents = const []}) =>
    TreeSpot(id, parents: parents);

List<TreeKid> kids(String name, int count, {int? mate}) => [
      for (var i = 0; i < count; i++) TreeKid(one('$name$i'), mate: mate),
    ];

Map<String, TreeCell> same(TreeSpot root, [double card = 72]) =>
    {for (final id in treeOrder(root)) id: TreeCell(card)};

TreePlan check(TreeSpot root, [Map<String, TreeCell>? cells]) {
  final sizes = cells ?? same(root);
  final plan = layoutTree(root, sizes);
  checkPlan(root, plan, sizes);
  return plan;
}

void main() {
  test('nobody but me', () {
    final plan = check(const TreeSpot('me'));
    expect(plan.lines, isEmpty);
  });

  for (var count = 1; count <= 12; count++) {
    test('$count children of a couple hang from both, on a phone\'s width', () {
      final plan = check(TreeSpot('me',
          mates: const [TreeMate('spouse')], kids: kids('kid', count, mate: 0)));
      expect(plan.size.width, 372);
      for (final line in plan.lines.where((l) => l.to.startsWith('kid'))) {
        expect(line.from, ['me', 'spouse']);
      }
    });
  }

  test('a child of one parent hangs from that one, not from the couple', () {
    final plan = check(TreeSpot('me', mates: const [
      TreeMate('spouse')
    ], kids: [
      TreeKid(one('hers')),
      TreeKid(one('ours'), mate: 0),
    ]));
    TreeLine to(String id) => plan.lines.singleWhere((line) => line.to == id);
    expect(to('hers').from, ['me']);
    expect(to('hers').points.first, plan.cards['me']!.bottomCenter);
    expect(to('ours').from, ['me', 'spouse']);
    expect(to('ours').points.first.dx,
        (plan.cards['me']!.right + plan.cards['spouse']!.left) / 2);
  });

  test('two marriages: one on each side, each with its own children', () {
    final plan = check(TreeSpot('me', mates: const [
      TreeMate('first'),
      TreeMate('second')
    ], kids: [
      ...kids('a', 3, mate: 0),
      ...kids('b', 4, mate: 1),
      ...kids('own', 1),
    ]));
    expect(plan.cards['first']!.right, lessThan(plan.cards['me']!.left));
    expect(plan.cards['second']!.left, greaterThan(plan.cards['me']!.right));
    expect(plan.cards['a2']!.right, lessThan(plan.cards['own0']!.left));
    expect(plan.cards['own0']!.right, lessThan(plan.cards['b0']!.left));
  });

  test('three, four and five marriages with children of each', () {
    for (final count in [3, 4, 5]) {
      check(TreeSpot('me', mates: [
        for (var i = 0; i < count; i++) TreeMate('m$i')
      ], kids: [
        for (var i = 0; i < count; i++) ...kids('k$i-', i + 1, mate: i),
        ...kids('own', 2),
      ], parents: [
        one('dad'),
        one('mum')
      ]));
    }
  });

  test('parents stand over the couple, their other spouses outside', () {
    final plan = check(const TreeSpot('me', mates: [
      TreeMate('spouse')
    ], parents: [
      TreeSpot('dad', mates: [TreeMate('step1'), TreeMate('step2')]),
      TreeSpot('mum', mates: [TreeMate('step3')]),
    ]));
    expect(plan.cards['step1']!.right, lessThan(plan.cards['dad']!.left));
    expect(plan.cards['step3']!.left, greaterThan(plan.cards['mum']!.right));
    final small = check(TreeSpot('me',
        mates: const [TreeMate('spouse')],
        parents: [
          one('dad', parents: [one('gf'), one('gm')]),
          one('mum')
        ],
        kids: kids('kid', 2, mate: 0)));
    // Four generations on the width of two cards, as in the picture.
    expect(small.size.width, 372);
  });

  test('one known parent, on every side and height', () {
    final plan = check(TreeSpot('me', parents: [
      one('mum', parents: [
        one('gran', parents: [one('great')])
      ])
    ], kids: [
      TreeKid(TreeSpot('kid', kids: kids('grandkid', 1)))
    ]));
    expect({for (final card in plan.cards.values) card.center.dx}, hasLength(1));
    check(TreeSpot('me', parents: [
      one('dad'),
      one('mum', parents: [
        one('gran', parents: [one('a'), one('b')])
      ]),
    ]));
  });

  test('all eight great-grandparents', () {
    TreeSpot up(String id, int more) => TreeSpot(id,
        parents: more == 0 ? const [] : [up('${id}f', more - 1), up('${id}m', more - 1)]);
    check(up('me', 3));
    check(up('me', 4));
  });

  test('three wide generations, some without a family, each on one height', () {
    final root = TreeSpot('old', mates: const [
      TreeMate('older')
    ], kids: [
      for (var i = 0; i < 8; i++)
        TreeKid(
            TreeSpot('u$i',
                mates: [if (i != 3) TreeMate('w$i')],
                kids: i == 5 ? const [] : kids('c$i-', i, mate: i == 3 ? null : 0)),
            mate: 0),
    ]);
    final plan = check(root);
    expect(plan.cards['u1']!.top, plan.cards['u7']!.top);
    expect(plan.cards['c1-0']!.top, plan.cards['c7-0']!.top);
  });

  test('long names, folded parts and waiting people keep their room', () {
    final root = TreeSpot('me', mates: const [
      TreeMate('spouse'),
      TreeMate('asked', waiting: true)
    ], parents: [
      one('dad', parents: const [TreeSpot('old', waiting: true)]),
      const TreeSpot('mum', waiting: true),
    ], kids: [
      for (var i = 0; i < 5; i++) TreeKid(one('kid$i'), mate: 0),
      const TreeKid(TreeSpot('baby', waiting: true)),
    ]);
    final sizes = {
      for (final id in treeOrder(root))
        id: TreeCell(id == 'kid1' ? 200 : 80,
            above: id == 'dad' || id == 'kid3' ? 56 : 0,
            below: id == 'spouse' || id == 'kid0' ? 120 : 0),
    };
    checkPlan(root, layoutTree(root, sizes), sizes);
  });

  test('a screen reader goes from the oldest down, each before their spouse',
      () {
    expect(
        treeOrder(TreeSpot('me', mates: const [
          TreeMate('m1'),
          TreeMate('m2')
        ], parents: [
          one('dad', parents: [one('gf'), one('gm')]),
          one('mum')
        ], kids: [
          TreeKid(TreeSpot('k1',
              mates: const [TreeMate('k1m')], kids: kids('g', 1))),
          TreeKid(one('k2')),
        ])),
        [
          'gf', 'gm', 'dad', 'mum', 'me', 'm1', 'm2', 'k1', 'k1m', 'k2', 'g0' //
        ]);
  });

  test('two thousand made-up families of any shape', () {
    for (var seed = 0; seed < 2000; seed++) {
      final random = Random(seed);
      var next = 0;
      String id() => 'p${next++}';
      bool chance(double of) => random.nextDouble() < of;
      List<TreeMate> mates() => [
            for (var i = chance(.5) ? 0 : 1 + (chance(.2) ? random.nextInt(4) : 0);
                i > 0;
                i--)
              TreeMate(id(), waiting: chance(.1)),
          ];
      TreeSpot up(int more) => TreeSpot(id(),
          waiting: chance(.1),
          mates: chance(.2) ? mates() : const [],
          parents: more == 0
              ? const []
              : [for (var i = random.nextInt(chance(.05) ? 5 : 3); i > 0; i--) up(more - 1)]);
      TreeSpot down(int more, {bool top = false}) {
        final beside = mates();
        return TreeSpot(id(),
            waiting: !top && chance(.1),
            mates: beside,
            parents: top
                ? [for (var i = random.nextInt(3); i > 0; i--) up(random.nextInt(3))]
                : const [],
            kids: more == 0 || !top && chance(.4)
                ? const []
                : [
                    for (var i = random.nextInt(chance(.2) ? 13 : 5); i > 0; i--)
                      TreeKid(down(more - 1),
                          mate: beside.isEmpty || chance(.3)
                              ? null
                              : random.nextInt(beside.length)),
                  ]);
      }

      final root = down(random.nextInt(4), top: true);
      final sizes = {
        for (final id in treeOrder(root))
          id: TreeCell(60 + random.nextInt(90).toDouble(),
              above: chance(.1) ? 56 : 0, below: chance(.1) ? 60 : 0),
      };
      checkPlan(root, layoutTree(root, sizes), sizes, reason: 'family $seed');
      checkPlan(root, layoutTreeSideways(root, sizes), sizes,
          reason: 'sideways family $seed', sideways: true);
    }
  });

  test('150 people are laid out well inside one frame', () {
    final root = TreeSpot('me', mates: const [
      TreeMate('spouse')
    ], kids: [
      for (var a = 0; a < 7; a++)
        TreeKid(
            TreeSpot('c$a',
                mates: [TreeMate('cs$a')],
                kids: kids('g$a-', 19, mate: 0)),
            mate: 0),
    ]);
    final sizes = same(root);
    expect(sizes.length, inInclusiveRange(149, 160));
    for (var i = 0; i < 50; i++) {
      layoutTree(root, sizes);
    }
    final watch = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      layoutTree(root, sizes);
    }
    final each = watch.elapsedMicroseconds / 100000;
    debugPrint('layout of ${sizes.length} people: ${each.toStringAsFixed(2)} ms');
    expect(each, lessThan(8));
  });

  test('every person lies strictly inside its own generation band across 2000 random families', () {
    Map<String, int> genOf(TreeSpot root) {
      final out = <String, int>{};
      void put(TreeSpot s, int g) {
        out[s.id] = g;
        for (final m in s.mates) {
          out[m.id] = g;
        }
      }
      void up(TreeSpot s, int g) {
        put(s, g);
        for (final p in s.parents) {
          up(p, g - 1);
        }
      }
      void down(TreeSpot s, int g) {
        put(s, g);
        for (final k in s.kids) {
          down(k.spot, g + 1);
        }
      }
      down(root, 0);
      for (final p in root.parents) {
        up(p, -1);
      }
      return out;
    }

    for (var seed = 0; seed < 2000; seed++) {
      final random = Random(seed);
      var next = 0;
      String id() => 'p${next++}';
      bool chance(double of) => random.nextDouble() < of;
      List<TreeMate> mates() => [
            for (var i = chance(.5) ? 0 : 1 + (chance(.2) ? random.nextInt(4) : 0);
                i > 0;
                i--)
              TreeMate(id(), waiting: chance(.1)),
          ];
      TreeSpot up(int more) => TreeSpot(id(),
          waiting: chance(.1),
          mates: chance(.2) ? mates() : const [],
          parents: more == 0
              ? const []
              : [for (var i = random.nextInt(chance(.05) ? 5 : 3); i > 0; i--) up(more - 1)]);
      TreeSpot down(int more, {bool top = false}) {
        final beside = mates();
        return TreeSpot(id(),
            waiting: !top && chance(.1),
            mates: beside,
            parents: top
                ? [for (var i = random.nextInt(3); i > 0; i--) up(random.nextInt(3))]
                : const [],
            kids: more == 0 || !top && chance(.4)
                ? const []
                : [
                    for (var i = random.nextInt(chance(.2) ? 13 : 5); i > 0; i--)
                      TreeKid(down(more - 1),
                          mate: beside.isEmpty || chance(.3)
                              ? null
                              : random.nextInt(beside.length)),
                  ]);
      }

      final root = down(random.nextInt(4), top: true);
      final sizes = {
        for (final id in treeOrder(root))
          id: TreeCell(60 + random.nextInt(90).toDouble(),
              above: chance(.1) ? 56 : 0, below: chance(.1) ? 60 : 0),
      };
      final plan = layoutTree(root, sizes, width: 104, gap: 16, bandHead: 34);
      final gens = genOf(root);
      final byDelta = {for (final b in plan.bands) b.delta: b};

      for (var i = 1; i < plan.bands.length; i++) {
        expect(
          plan.bands[i].start - plan.bands[i - 1].end,
          greaterThanOrEqualTo(8.0),
          reason: 'family $seed bands ${plan.bands[i - 1].delta} & ${plan.bands[i].delta} too close/overlap',
        );
      }

      for (final entry in plan.cards.entries) {
        final g = gens[entry.key]!;
        final cell = sizes[entry.key]!;
        final top = entry.value.top - cell.above;
        final bottom = entry.value.bottom + cell.below;
        final own = byDelta[g]!;
        expect(top, greaterThanOrEqualTo(own.start + 8.0),
            reason: 'family $seed ${entry.key} top $top escapes band $g (${own.start}..${own.end})');
        expect(bottom, lessThanOrEqualTo(own.end - 8.0),
            reason: 'family $seed ${entry.key} bottom $bottom escapes band $g (${own.start}..${own.end})');
        for (final other in plan.bands) {
          if (other.delta == g) continue;
          final insideOther = bottom > other.start && top < other.end;
          expect(insideOther, isFalse,
              reason: 'family $seed ${entry.key} (gen $g) overlaps band ${other.delta}');
        }
      }
    }
  });
}
