import 'dart:math';

import 'package:kashyap_mobile/screens/tree_layout.dart';

/// A made-up family of exactly [people], the same for the same [seed].
TreeSpot bigFamily(int people, {int seed = 7}) {
  final random = Random(seed);
  var left = people - 1;
  var next = 0;
  String id() => '${next++}';
  List<TreeMate> mates(int most) {
    final count = left == 0
        ? 0
        : random.nextInt(10) == 0
            ? min(2, left)
            : random.nextInt(3) == 0
                ? 0
                : min(1, min(most, left));
    left -= count;
    return [
      for (var i = 0; i < count; i++)
        TreeMate(id(), waiting: random.nextInt(20) == 0)
    ];
  }

  final rootId = id();
  final rootMates = mates(2);
  List<TreeSpot> parents(int depth) {
    if (depth == 0 || left < 2) return const [];
    left -= 2;
    return [
      for (var i = 0; i < 2; i++)
        TreeSpot(id(), parents: parents(depth - 1), mates: mates(0))
    ];
  }

  final above = parents(people > 100 ? 4 : 2);
  // The children, one generation after another, until nobody is left.
  final kids = <String, List<(String, List<TreeMate>, int?)>>{};
  final open = <(String, int)>[(rootId, rootMates.length)];
  while (left > 0) {
    final (parent, spouses) = open.removeAt(0);
    final count = min(left, 1 + random.nextInt(5));
    for (var i = 0; i < count && left > 0; i++) {
      left--;
      final child = id();
      final own = mates(1);
      (kids[parent] ??= []).add((
        child,
        own,
        spouses == 0 || random.nextInt(8) == 0
            ? null
            : random.nextInt(spouses)
      ));
      open.add((child, own.length));
    }
  }
  TreeSpot build(String at, List<TreeMate> spouses,
          [List<TreeSpot> up = const []]) =>
      TreeSpot(at, mates: spouses, parents: up, kids: [
        for (final (child, own, mate) in kids[at] ?? const <(String, List<TreeMate>, int?)>[])
          TreeKid(build(child, own), mate: mate),
      ]);
  return build(rootId, rootMates, above);
}
