import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/tree_layout.dart';

/// What must hold for the drawing of any family.
void checkPlan(TreeSpot root, TreePlan plan, Map<String, TreeCell> cells,
    {String reason = '', bool sideways = false}) {
  Rect whole(String id) {
    final card = plan.cards[id]!, cell = cells[id]!;
    return Rect.fromLTRB(card.left, card.top - cell.above, card.right,
        card.bottom + cell.below);
  }

  final ids = plan.cards.keys.toList();
  expect(ids.toSet(), treeOrder(root).toSet(), reason: reason);
  expect(treeOrder(root).toSet(), hasLength(treeOrder(root).length));

  // Nobody lies on anybody, and everybody is inside the drawing.
  final frame = Offset.zero & plan.size;
  for (var i = 0; i < ids.length; i++) {
    final a = whole(ids[i]);
    expect(frame.contains(a.topLeft) && frame.contains(a.bottomRight), isTrue,
        reason: '$reason ${ids[i]} is outside');
    for (var j = i + 1; j < ids.length; j++) {
      expect(a.inflate(5).overlaps(whole(ids[j]).inflate(5)), isFalse,
          reason: '$reason ${ids[i]} on ${ids[j]}');
    }
  }

  // Exactly the recorded relations, each drawn once.
  final wanted = <String>[];
  void couple(TreeSpot spot) {
    for (final mate in spot.mates) {
      wanted.add('${spot.id}=${mate.id}${mate.waiting ? '?' : ''}');
    }
  }

  void up(TreeSpot spot) {
    for (final parent in spot.parents) {
      couple(parent);
      wanted.add('${parent.id}>${spot.id}${parent.waiting ? '?' : ''}');
      up(parent);
    }
  }

  void down(TreeSpot spot) {
    for (final kid in spot.kids) {
      final both = [spot.id, if (kid.mate != null) spot.mates[kid.mate!].id];
      wanted.add(
          '${both.join('+')}>${kid.spot.id}${kid.spot.waiting ? '?' : ''}');
      couple(kid.spot);
      down(kid.spot);
    }
  }

  couple(root);
  up(root);
  down(root);
  final couples = {
    for (final line in plan.lines)
      if (line.kind == TreeLineKind.couple) '${line.from.single}+${line.to}': line,
  };
  expect([
    for (final line in plan.lines)
      '${line.from.join('+')}${line.kind == TreeLineKind.couple ? '=' : '>'}'
          '${line.to}${line.waiting ? '?' : ''}',
  ]..sort(), wanted..sort(), reason: reason);

  Iterable<(Offset, Offset)> pieces(TreeLine line) sync* {
    for (var i = 1; i < line.points.length; i++) {
      yield (line.points[i - 1], line.points[i]);
    }
  }

  bool onEdge(Offset point, Rect card) =>
      card.inflate(.01).contains(point) && !card.deflate(.01).contains(point);

  for (final line in plan.lines) {
    final name = '$reason ${line.from}>${line.to}';
    final start = line.points.first, end = line.points.last;
    final to = plan.cards[line.to]!;
    expect(onEdge(end, to), isTrue, reason: '$name ends off the card');
    if (line.kind == TreeLineKind.descent) {
      expect((end - (sideways ? to.centerLeft : to.topCenter)).distance,
          lessThan(.01),
          reason: name);
    }
    if (line.from.length == 1) {
      expect(onEdge(start, plan.cards[line.from.single]!), isTrue,
          reason: '$name starts off the card');
      if (line.kind == TreeLineKind.descent) {
        final from = plan.cards[line.from.single]!;
        expect(
            (start - (sideways ? from.centerRight : from.bottomCenter))
                .distance,
            lessThan(.01),
            reason: name);
      }
    } else {
      // From both parents: it starts on the line of that very couple.
      expect(
          pieces(couples[line.from.join('+')]!).any((piece) =>
              Rect.fromPoints(piece.$1, piece.$2)
                  .inflate(.01)
                  .contains(start)),
          isTrue,
          reason: '$name does not start on their marriage');
    }
    for (final (a, b) in pieces(line)) {
      expect((a.dx - b.dx).abs() < .01 || (a.dy - b.dy).abs() < .01, isTrue,
          reason: '$name runs aslant');
      final piece = Rect.fromPoints(a, b).inflate(.5);
      for (final MapEntry(key: id, value: card) in plan.cards.entries) {
        expect(piece.overlaps(card.deflate(1)), isFalse,
            reason: '$name runs through $id');
        if (id != line.to && !line.from.contains(id)) {
          expect(piece.inflate(4).overlaps(card), isFalse,
              reason: '$name touches $id');
        }
      }
    }
  }

  // Lines of different families never meet, so nobody can follow a line to
  // somebody else's parents. A marriage and the children hung on it do meet.
  String family(TreeLine line) => line.kind == TreeLineKind.couple
      ? '${line.from.single}+${line.to}'
      : line.from.length == 2
          ? line.from.join('+')
          : plan.lines.any((other) =>
                  other.to == line.to &&
                  other.kind == TreeLineKind.descent &&
                  other != line)
              ? 'parents of ${line.to}'
              : line.from.single;
  for (var i = 0; i < plan.lines.length; i++) {
    for (var j = i + 1; j < plan.lines.length; j++) {
      final a = plan.lines[i], b = plan.lines[j];
      if (family(a) == family(b)) continue;
      for (final (a1, a2) in pieces(a)) {
        final one = Rect.fromPoints(a1, a2).inflate(2);
        for (final (b1, b2) in pieces(b)) {
          expect(one.overlaps(Rect.fromPoints(b1, b2).inflate(2)), isFalse,
              reason: '$reason lines of ${family(a)} (to ${a.to}) and '
                  '${family(b)} (to ${b.to}) meet');
        }
      }
    }
  }
}
