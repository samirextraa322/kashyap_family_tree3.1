import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/tree_layout.dart';
import 'package:kashyap_mobile/screens/tree_spatial_grid.dart';

import 'support/big_family.dart';

void main() {
  test('thousands of children of one couple: the grid is made at once', () {
    final root = TreeSpot('p', mates: const [TreeMate('q')], kids: [
      for (var i = 0; i < 10000; i++) TreeKid(TreeSpot('$i'), mate: 0),
    ]);
    for (final layout in [layoutTree, layoutTreeSideways]) {
      final plan = layout(root,
          {for (final id in treeOrder(root)) id: const TreeCell(100)});
      final watch = Stopwatch()..start();
      TreeGrid(plan);
      // ignore: avoid_print
      print('10000 of one couple: grid ${watch.elapsedMilliseconds} ms');
      expect(watch.elapsedMilliseconds, lessThan(1500));
    }
  });

  for (final (name, layout) in [
    ('top to bottom', layoutTree),
    ('sideways', layoutTreeSideways),
  ]) {
    for (final people in [50, 500, 3000, 10000]) {
      test('$name: $people people, everybody once, no card on another', () {
        final root = bigFamily(people);
        final order = treeOrder(root);
        expect(order.toSet(), hasLength(people));
        final cells = {for (final id in order) id: const TreeCell(100, below: 60)};
        final watch = Stopwatch()..start();
        final plan = layout(root, cells);
        final laid = watch.elapsedMilliseconds;
        final grid = TreeGrid(plan);
        // ignore: avoid_print
        print('$name $people: layout $laid ms, grid '
            '${watch.elapsedMilliseconds - laid} ms, '
            '${plan.size.width.round()}x${plan.size.height.round()}');
        expect(plan.cards, hasLength(people));
        final bounds = Offset.zero & plan.size;
        for (final MapEntry(key: id, value: card) in plan.cards.entries) {
          expect(bounds.contains(card.topLeft) && card.right <= plan.size.width,
              isTrue);
          for (final other in grid.cardsIn(card)) {
            if (other == id) continue;
            final both = card.intersect(plan.cards[other]!);
            expect(both.width > .5 && both.height > .5, isFalse,
                reason: '$id on $other');
          }
          expect(grid.cardAt(card.center), id);
        }
        // Every line near a screen is found, long ones too.
        final window = Rect.fromCenter(
            center: plan.cards['0']!.center, width: 500, height: 900);
        expect(grid.linesIn(window).toSet(), {
          for (var i = 0; i < plan.lines.length; i++)
            if (plan.lines[i].points
                .fold(plan.lines[i].points.first & Size.zero,
                    (box, point) => box.expandToInclude(point & Size.zero))
                .inflate(2)
                .overlaps(window))
              i,
        });
        // What is found near a screen is what is really there.
        final screen = Rect.fromCenter(
            center: plan.cards['0']!.center, width: 500, height: 900);
        expect(grid.cardsIn(screen).toSet(), {
          for (final MapEntry(key: id, value: card) in plan.cards.entries)
            if (card.overlaps(screen)) id,
        });
      });
    }
  }
}

