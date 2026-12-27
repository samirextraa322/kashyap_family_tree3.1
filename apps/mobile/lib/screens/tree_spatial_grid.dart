import 'dart:ui' show Offset, Rect, Size;

import 'tree_layout.dart';

/// Which cards and lines are near a part of a large drawing, without looking at
/// all of them.
class TreeGrid {
  TreeGrid(this.plan, {this.cell = 480}) {
    plan.cards.forEach((id, card) => _put(_cards, card, id));
    for (var i = 0; i < plan.lines.length; i++) {
      var box = plan.lines[i].points.first & Size.zero;
      for (final point in plan.lines[i].points) {
        box = box.expandToInclude(point & Size.zero);
      }
      box = box.inflate(2);
      _boxes.add(box);
      // A line across half the family would be written into thousands of
      // squares; such lines are few enough to look through one by one.
      if ((box.width / cell + 1) * (box.height / cell + 1) > 12) {
        _long.add(i);
      } else {
        _put(_lines, box, i);
      }
    }
  }

  final TreePlan plan;
  final double cell;
  final _cards = <(int, int), List<String>>{};
  final _lines = <(int, int), List<int>>{};
  final _boxes = <Rect>[];
  final _long = <int>[];

  Iterable<(int, int)> _squares(Rect area) sync* {
    for (var x = (area.left / cell).floor();
        x <= (area.right / cell).floor();
        x++) {
      for (var y = (area.top / cell).floor();
          y <= (area.bottom / cell).floor();
          y++) {
        yield (x, y);
      }
    }
  }

  void _put<T>(Map<(int, int), List<T>> map, Rect area, T what) {
    for (final square in _squares(area)) {
      (map[square] ??= []).add(what);
    }
  }

  Set<T> _find<T>(Map<(int, int), List<T>> map, Rect area) {
    // Zoomed far out the area has more squares than the drawing has filled.
    final squares = (area.width / cell + 2) * (area.height / cell + 2);
    if (squares > map.length) {
      return {for (final here in map.values) ...here};
    }
    return {for (final square in _squares(area)) ...?map[square]};
  }

  List<String> cardsIn(Rect area) => [
        for (final id in _find(_cards, area))
          if (plan.cards[id]!.overlaps(area)) id,
      ];

  List<int> linesIn(Rect area) => [
        for (final i in _find(_lines, area))
          if (_boxes[i].overlaps(area)) i,
        for (final i in _long)
          if (_boxes[i].overlaps(area)) i,
      ];

  /// The card at [point], or the nearest within [reach] of it.
  String? cardAt(Offset point, {double reach = 0}) {
    String? best;
    var distance = double.infinity;
    for (final id
        in cardsIn(Rect.fromCircle(center: point, radius: reach + 1))) {
      final card = plan.cards[id]!;
      if (card.contains(point)) return id;
      final away = (card.center - point).distance;
      if (away < distance) (best, distance) = (id, away);
    }
    return best;
  }
}
