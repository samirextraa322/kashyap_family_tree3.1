import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

/// Where everybody in the family tree stands and how the lines run. Only
/// numbers go in and out, so every family shape can be tested without a screen.
///
/// Each generation stands on one height. A person's spouses stand beside them,
/// their parents above and their children below. Three or more children without
/// a family of their own stand two and two under one stem, so a large family
/// is read downwards on a narrow phone.
///
/// A line that touches the side of a card, or arches over from top to top, is
/// a marriage. A line from above into the top of a card says whose child it
/// is, and from nobody else.

/// Somebody's place, with the people who hang on it.
class TreeSpot {
  const TreeSpot(this.id,
      {this.mates = const [],
      this.parents = const [],
      this.kids = const [],
      this.siblings = const [],
      this.parentPair = false,
      this.waiting = false});

  final String id;
  final List<TreeMate> mates;

  /// Drawn only for the person in the middle and for those above them.
  final List<TreeSpot> parents;

  /// True only when [parents] has at least two people who are recorded as
  /// spouses of each other (so a gold couple line + ring joins them).
  final bool parentPair;

  /// Drawn only for the person in the middle and for those below them.
  final List<TreeKid> kids;

  /// Siblings of the focus person (drawn in generation 0 beside them).
  final List<TreeSibling> siblings;

  /// The line that joins this place to the rest is not confirmed yet.
  final bool waiting;
}

class TreeSibling {
  const TreeSibling(this.spot,
      {required this.parentIndices, this.waiting = false});

  final TreeSpot spot;

  /// Which indices of the focus spot's [TreeSpot.parents] are recorded as
  /// parents of this sibling. Only when both parents of a confirmed couple
  /// are listed does the line start from the couple's ring.
  final List<int> parentIndices;

  /// Dashed connecting line (e.g. an empty "Add brother or sister" place).
  final bool waiting;
}

class TreeMate {
  const TreeMate(this.id, {this.waiting = false});
  final String id;
  final bool waiting;
}

class TreeKid {
  const TreeKid(this.spot, {this.mate});
  final TreeSpot spot;

  /// Which of the parent's [TreeSpot.mates] is recorded as the other parent.
  /// Null when nobody drawn here is known to be.
  final int? mate;
}

/// How high a card is, with what stands right above and below it.
class TreeCell {
  const TreeCell(this.card, {this.above = 0, this.below = 0, this.face = 0});
  final double card, above, below;

  /// Round face diameter at the top of the slot. Zero for legacy box cards.
  final double face;
}

/// A soft band behind one generation (horizontal row, or vertical column).
class TreeBand {
  const TreeBand(this.delta, this.start, this.end);

  /// Relative to the focus person: -1 parents, 0 same generation, +1 children.
  final int delta;

  /// Top/bottom in top-to-bottom layout; left/right in sideways layout.
  final double start, end;
}

/// Position of a small gold ring on a confirmed couple line.
class TreeCoupleRing {
  const TreeCoupleRing(this.center, this.a, this.b, {this.waiting = false});

  final Offset center;
  final String a, b;
  final bool waiting;
}

enum TreeLineKind { couple, descent }

class TreeLine {
  const TreeLine(this.kind, this.from, this.to, this.points,
      {this.waiting = false});

  final TreeLineKind kind;

  /// The parent, or both; for a couple the person themself.
  final List<String> from;
  final String to;

  /// Straight pieces, only across or down.
  final List<Offset> points;
  final bool waiting;
}

class TreePlan {
  const TreePlan(
    this.size,
    this.cards,
    this.lines, {
    this.cells = const {},
    this.bands = const [],
    this.rings = const [],
    this.labelScale = 1,
  });
  final Size size;
  final Map<String, Rect> cards;
  final List<TreeLine> lines;

  /// What each card was measured at, with the buttons above and below it.
  final Map<String, TreeCell> cells;

  /// Generation bands, sorted from oldest (smallest delta) to youngest.
  final List<TreeBand> bands;

  /// Gold rings drawn at the midpoint of confirmed adjacent couple lines.
  final List<TreeCoupleRing> rings;

  /// How much larger than usual the generation labels are written; their room
  /// at the top of each band has grown by the same.
  final double labelScale;

  /// The smallest frame around those of [ids] that are drawn.
  Rect? around(Iterable<String> ids) {
    Rect? all;
    for (final id in ids) {
      final card = cards[id];
      if (card != null) all = all?.expandToInclude(card) ?? card;
    }
    return all;
  }

  /// Like [around], also including the measured space of any chips standing
  /// right above or below those cards.
  Rect? aroundWithParts(Iterable<String> ids) {
    Rect? all;
    for (final id in ids) {
      final card = cards[id];
      if (card == null) continue;
      final cell = cells[id];
      final full = cell == null
          ? card
          : Rect.fromLTRB(card.left, card.top - cell.above, card.right,
              card.bottom + cell.below);
      all = all?.expandToInclude(full) ?? full;
    }
    return all;
  }
}

/// Oldest generation first, and in each one a person before their spouses: the
/// order in which a screen reader reads the tree.
List<String> treeOrder(TreeSpot root) {
  Iterable<String> people(TreeSpot spot) =>
      [spot.id, for (final mate in spot.mates) mate.id];
  final up = <List<String>>[];
  var level = root.parents;
  while (level.isNotEmpty) {
    up.add([for (final spot in level) ...people(spot)]);
    level = [for (final spot in level) ...spot.parents];
  }
  final order = [for (final row in up.reversed) ...row];
  level = [root];
  while (level.isNotEmpty) {
    final withSibs = [
      for (final spot in level) ...[
        for (final sib in spot.siblings) sib.spot,
        spot,
      ]
    ];
    order.addAll(withSibs.expand(people));
    level = [
      for (final spot in withSibs)
        for (final kid in spot.kids) kid.spot,
    ];
  }
  return order;
}

/// Space between two cards or two families beside each other.
const treeGap = 24.0;

/// Between two lines that run beside each other.
const _lane = 10.0;

/// From a card down to the first line across, and from the last one down.
const _drop = 16.0, _rise = 18.0;

/// Between two rows of the same brothers and sisters.
const _rowGap = 30.0;
const _edge = 8.0;

/// Padding inside every generation band (top clearance is bandHead, bottom is
/// _bandPad) and minimum gap between neighbouring bands.
const _bandPad = 10.0;
const _bandGap = 10.0;
const _bandHeadUsual = 34.0;

/// Pure: the same family and heights always give the same drawing.
TreePlan layoutTree(
  TreeSpot root,
  Map<String, TreeCell> cells, {
  double width = 166,
  double gap = treeGap,
  double bandHead = 0,
}) =>
    _Layout(cells, width, gap, bandHead).run(root);

/// Pure View B (sideways, left to right): oldest generation on the left,
/// spouses stacked vertically beside each other, children to the right.
TreePlan layoutTreeSideways(
  TreeSpot root,
  Map<String, TreeCell> cells, {
  double width = 166,
  double gap = treeGap,
  double bandHead = 0,
}) =>
    _SidewaysLayout(cells, width, gap, bandHead).run(root);

/// Who stands on which side; the nearest first.
enum _Side { both, left, right }

/// A person and their spouses, with places counted from the left end.
class _Row {
  _Row(this.spot, _Side side, double w, double gap) {
    final left = <int>[], right = <int>[];
    for (var i = 0; i < spot.mates.length; i++) {
      final toLeft = switch (side) {
        _Side.left => true,
        _Side.right => false,
        // Two spouses stand one on each side.
        _Side.both => i == 0 && spot.mates.length > 1,
      };
      (toLeft ? left : right).add(i);
    }
    final step = w + gap;
    face = left.length * step + w / 2;
    width = (left.length + right.length) * step + w;
    for (final (side, mates) in [(-1, left), (1, right)]) {
      for (var i = 0; i < mates.length; i++) {
        seats.add(_Seat(mates[i], side, i, face + side * step * (i + 1),
            face + side * (step * (i + .5))));
      }
      arches = math.max(arches, mates.length - 1);
    }
  }

  final TreeSpot spot;
  final seats = <_Seat>[];
  late final double face, width;

  /// Marriages that have to pass over somebody standing between.
  int arches = 0;

  _Seat seat(int mate) => seats.firstWhere((seat) => seat.mate == mate);
}

class _Seat {
  const _Seat(this.mate, this.side, this.place, this.x, this.middle);
  final int mate, side, place;

  /// The middle of the card, and of the space on its inner side.
  final double x, middle;
}

/// Something that hangs on a line from above.
sealed class _Part {
  double get width;

  /// Where the line from above comes down.
  double get anchor;

  /// Everywhere it is left again on the height of the first line across.
  List<double> get anchors => [anchor];
}

/// A person with everybody below them.
class _Family extends _Part {
  _Family(this.row, this.level);
  final _Row row;
  final int level;
  double rowX = 0;
  final groups = <_Group>[];

  @override
  late final double width;
  @override
  double get anchor => rowX + row.face;
}

/// Brothers and sisters without a family below them, in rows under one stem.
class _Shelf extends _Part {
  _Shelf(this.level);
  final int level;

  /// Each with where it starts from the left end.
  final rows = <List<(double, _Family)>>[];
  @override
  double width = 0;
  @override
  double anchor = 0;
  @override
  List<double> get anchors => [
        anchor,
        for (final (at, kid) in rows.first) at + kid.row.face,
      ];
}

/// The children of one couple, or of one parent alone.
class _Group {
  _Group(this.mate, this.drop);
  final int? mate;
  double drop;
  final parts = <(double, _Part)>[];
  int lane = 0;
}

class _Level {
  double card = 0, above = 0, below = 0, top = 0, face = 0;
  int arches = 0, lanes = 0;
  final shelves = <_Shelf>[];
}

class _Layout {
  _Layout(this.cells, this.w, this.gap, this.bandHead);
  final Map<String, TreeCell> cells;
  final double w, gap, bandHead;
  final cards = <String, Rect>{};
  final lines = <TreeLine>[];
  final rings = <TreeCoupleRing>[];
  final bands = <TreeBand>[];
  final _down = <_Level>[];
  final _sibAnchors = <(TreeSibling, double)>[];
  final _genOf = <String, int>{};
  final _archesOf = <String, int>{};
  final _chipBelowOf = <String, double>{};

  TreeCell _cell(String id) => cells[id] ?? const TreeCell(0);

  Iterable<TreeCell> _people(_Row row) sync* {
    yield _cell(row.spot.id);
    for (final mate in row.spot.mates) {
      yield _cell(mate.id);
    }
  }

  void _measure(_Level level, _Row row, {required bool below}) {
    level.arches = math.max(level.arches, row.arches);
    for (final cell in _people(row)) {
      level.card = math.max(level.card, cell.card);
      level.above = math.max(level.above, cell.above);
      level.face = math.max(level.face, cell.face);
      if (below) level.below = math.max(level.below, cell.below);
    }
  }

  TreePlan run(TreeSpot root) {
    final family = _family(root, 0);
    final sibFamilies = <(TreeSibling, _Family)>[
      for (final sib in root.siblings) (sib, _family(sib.spot, 0)),
    ];
    if (bandHead > 0) {
      // Ensure every generation's bottom clears all multi-row shelves (and
      // any chips attached to shelf members) so bands never overlap.
      for (final level in _down) {
        for (final shelf in level.shelves) {
          var used = 0.0;
          for (var r = 0; r < shelf.rows.length; r++) {
            final row = shelf.rows[r];
            var rAbove = 0.0, rCard = 0.0, rBelow = 0.0, rArches = 0;
            for (final (_, kid) in row) {
              rArches = math.max(rArches, kid.row.arches);
              for (final cell in _people(kid.row)) {
                rAbove = math.max(rAbove, cell.above);
                rCard = math.max(rCard, cell.card);
                rBelow = math.max(rBelow, cell.below);
              }
            }
            if (r == 0) {
              used = level.card + rBelow;
            } else {
              used += _rowGap + rAbove + rArches * _lane + rCard + rBelow;
            }
          }
          level.below = math.max(level.below, math.max(0.0, used - level.card));
        }
      }
    }
    for (var i = 1; i < _down.length; i++) {
      final over = _down[i - 1], level = _down[i];
      level.top = bandHead > 0
          ? over.top +
              over.card +
              over.below +
              _bandPad +
              _bandGap +
              over.lanes * _lane +
              bandHead +
              level.arches * _lane +
              level.above
          : over.top +
              over.card +
              over.below +
              _drop +
              over.lanes * _lane +
              _rise +
              level.arches * _lane +
              level.above;
    }
    _placeFamily(family, 0);
    // Place root's siblings cleanly to the left of root's family in gen 0.
    var leftEdge = -gap;
    for (var i = sibFamilies.length - 1; i >= 0; i--) {
      final (sib, sibFam) = sibFamilies[i];
      final x = leftEdge - sibFam.width;
      _placeFamily(sibFam, x);
      _sibAnchors.add((sib, x + sibFam.anchor));
      leftEdge = x - gap;
    }
    final rootSpanLeft = sibFamilies.isEmpty ? 0.0 : leftEdge + gap;
    _placeAbove(family.row, family.rowX,
        spanLeft: rootSpanLeft, spanRight: family.width);
    if (bandHead > 0) {
      // Compute every generation band from its actual placed cards, chips,
      // arches, and shelf rows so every person lies strictly inside their own
      // band and no other.
      final ranges = <int, (double top, double bottom)>{};
      for (final entry in cards.entries) {
        final gen = _genOf[entry.key]!;
        final cell = _cell(entry.key);
        final top = entry.value.top - cell.above - (_archesOf[entry.key] ?? 0) * _lane;
        final below = _chipBelowOf[entry.key] ?? cell.below;
        final bottom = entry.value.bottom + below;
        final old = ranges[gen];
        ranges[gen] = old == null
            ? (top, bottom)
            : (math.min(old.$1, top), math.max(old.$2, bottom));
      }
      final sortedGens = ranges.keys.toList()..sort();
      for (final gen in sortedGens) {
        final r = ranges[gen]!;
        bands.add(TreeBand(gen, r.$1 - bandHead, r.$2 + _bandPad));
      }
    }
    return _finish();
  }

  // Below.

  _Family _family(TreeSpot spot, int depth) {
    final row = _Row(spot, _Side.both, w, gap);
    if (_down.length == depth) _down.add(_Level());
    final level = _down[depth];
    if (depth == 0) _measure(level, row, below: true);
    final family = _Family(row, depth);
    // From left to right as the lines leave the couple, so none has to cross.
    final drops = <(int?, double)>[
      (null, row.face),
      for (final seat in row.seats) (seat.mate, seat.middle),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    var x = 0.0;
    for (final (mate, drop) in drops) {
      final kids = [
        for (final kid in spot.kids)
          if (kid.mate == mate) _family(kid.spot, depth + 1),
      ];
      if (kids.isEmpty) continue;
      final group = _Group(mate, drop);
      for (final part in _parts(kids, depth + 1)) {
        if (x > 0) x += gap;
        group.parts.add((x, part));
        x += part.width;
      }
      family.groups.add(group);
    }
    family.width = math.max(row.width, x);
    family.rowX = (family.width - row.width) / 2;
    final kidsX = (family.width - x) / 2;
    for (final group in family.groups) {
      group.drop += family.rowX;
      for (var i = 0; i < group.parts.length; i++) {
        final (at, part) = group.parts[i];
        group.parts[i] = (at + kidsX, part);
      }
    }
    final lanes = _lanes([
      for (final group in family.groups)
        (group.drop, [
          for (final (at, part) in group.parts)
            for (final anchor in part.anchors) at + anchor,
        ]),
    ]);
    for (var i = 0; i < lanes.length; i++) {
      family.groups[i].lane = lanes[i];
      level.lanes = math.max(level.lanes, lanes[i]);
    }
    return family;
  }

  /// Those with children of their own stand side by side; others who follow
  /// each other share a shelf.
  List<_Part> _parts(List<_Family> kids, int level) {
    final parts = <_Part>[];
    var run = <_Family>[];
    void add(_Family kid) {
      parts.add(kid);
      _measure(_down[level], kid.row,
          below: bandHead > 0 || kid.groups.isNotEmpty);
    }

    void close() {
      final singles = run.every((kid) => kid.row.spot.mates.isEmpty);
      if (run.length < 2 || singles && run.length == 2) {
        run.forEach(add);
      } else {
        parts.add(_shelf(run, level, singles));
      }
      run = [];
    }

    for (final kid in kids) {
      if (kid.groups.isEmpty) {
        run.add(kid);
      } else {
        close();
        add(kid);
      }
    }
    close();
    return parts;
  }

  _Shelf _shelf(List<_Family> kids, int level, bool singles) {
    final shelf = _Shelf(level);
    // Between couples the middle belongs to their own line: the stem of a
    // shelf with couples runs down on the left.
    final left = singles ? 0.0 : 12.0;
    for (final kid in kids) {
      final alone = kid.row.spot.mates.isEmpty;
      final last = shelf.rows.lastOrNull;
      if (alone && last?.length == 1 && last!.single.$2.row.spot.mates.isEmpty) {
        last.add((left + w + gap, kid));
      } else {
        shelf.rows.add([(left, kid)]);
      }
    }
    // The first row stands with the whole generation, the others by themselves.
    for (final (_, kid) in shelf.rows.first) {
      _measure(_down[level], kid.row, below: bandHead > 0);
    }
    _down[level].shelves.add(shelf);
    if (singles) {
      shelf.width = 2 * w + gap;
      shelf.anchor = shelf.width / 2;
      if (shelf.rows.last.length == 1) {
        shelf.rows.last[0] = ((w + gap) / 2, shelf.rows.last[0].$2);
      }
    } else {
      for (final row in shelf.rows) {
        shelf.width =
            math.max(shelf.width, row.last.$1 + row.last.$2.row.width);
      }
    }
    return shelf;
  }

  void _placeFamily(_Family family, double x) {
    final level = _down[family.level];
    _placeRow(family.row, x + family.rowX, level.top, level.card, level.above,
        level.face, family.level);
    for (final group in family.groups) {
      final seat = group.mate == null ? null : family.row.seat(group.mate!);
      final start = Offset(
          x + group.drop,
          seat == null
              ? level.top + level.card
              : _marriageY(seat, level.top, level.card, level.above, level.face));
      final across = level.top +
          level.card +
          level.below +
          (bandHead > 0 ? _bandPad + _bandGap / 2 : _drop) +
          group.lane * _lane;
      final from = [
        family.row.spot.id,
        if (seat != null) family.row.spot.mates[seat.mate].id,
      ];
      for (final (at, part) in group.parts) {
        final turn = [start, Offset(start.dx, across)];
        final stem = x + at + part.anchor;
        switch (part) {
          case _Family():
            _placeFamily(part, x + at);
            _hang(from, part, [
              ...turn,
              Offset(stem, across),
              Offset(stem, _down[part.level].top),
            ]);
          case _Shelf():
            _placeShelf(part, x + at, from, [...turn, Offset(stem, across)]);
        }
      }
    }
  }

  void _placeShelf(
      _Shelf shelf, double x, List<String> from, List<Offset> stem) {
    final level = _down[shelf.level];
    var top = level.top;
    var above = level.above + level.arches * _lane, height = level.card;
    for (final row in shelf.rows) {
      if (row != shelf.rows.first) {
        above = height = 0;
        for (final (_, kid) in row) {
          for (final cell in _people(kid.row)) {
            above = math.max(above, cell.above);
            height = math.max(height, cell.card);
          }
        }
        above += _lane * row.map((kid) => kid.$2.row.arches).reduce(math.max);
        top += _rowGap + above;
      }
      // The first row hangs right on the line from above.
      final across =
          row == shelf.rows.first ? stem.last.dy : top - above - 12;
      for (final (at, kid) in row) {
        final own = kid.row;
        final chips = _people(own).map((cell) => cell.above).reduce(math.max);
        final rowFace =
            _people(own).map((cell) => cell.face).reduce(math.max);
        _placeRow(own, x + at, top, height, chips, rowFace, shelf.level);
        final face = x + at + own.face;
        _hang(from, kid, [
          ...stem,
          Offset(stem.last.dx, across),
          Offset(face, across),
          Offset(face, top),
        ]);
      }
      top += height;
      var below = 0.0;
      for (final (_, kid) in row) {
        for (final cell in _people(kid.row)) {
          below = math.max(below, cell.below);
        }
      }
      top += below;
    }
  }

  void _hang(List<String> from, _Family kid, List<Offset> points) =>
      lines.add(TreeLine(TreeLineKind.descent, from, kid.row.spot.id,
          _plain(points),
          waiting: kid.row.spot.waiting));

  double _marriageY(
          _Seat seat, double top, double card, double above, double rowFace) =>
      seat.place == 0
          ? (rowFace > 0 ? top + rowFace / 2 : top + card / 2)
          : top - above - seat.place * _lane;

  void _placeRow(_Row row, double x, double top, double card, double above,
      double rowFace, int genDelta) {
    void put(String id, double middle) {
      cards[id] = Rect.fromLTWH(middle - w / 2, top, w, card);
      _genOf[id] = genDelta;
      _archesOf[id] = row.arches;
      _chipBelowOf[id] = _cell(id).below;
    }
    final face = x + row.face;
    put(row.spot.id, face);
    for (final seat in row.seats) {
      final mate = row.spot.mates[seat.mate];
      put(mate.id, x + seat.x);
      final y = _marriageY(seat, top, card, above, rowFace);
      // The one standing farthest leaves nearest the middle and arches
      // highest, so the arches lie inside each other.
      final leave = face +
          seat.side * math.max(8.0, w * .38 - (seat.place - 1) * _lane);
      final startEdge = face + seat.side * w / 2;
      final endEdge = x + seat.x - seat.side * w / 2;
      lines.add(TreeLine(
          TreeLineKind.couple,
          [row.spot.id],
          mate.id,
          seat.place == 0
              ? [
                  Offset(startEdge, y),
                  Offset(endEdge, y),
                ]
              : [
                  Offset(leave, top),
                  Offset(leave, y),
                  Offset(x + seat.x, y),
                  Offset(x + seat.x, top),
                ],
          waiting: mate.waiting));
      if (seat.place == 0) {
        rings.add(TreeCoupleRing(
          Offset((startEdge + endEdge) / 2, y),
          row.spot.id,
          mate.id,
          waiting: mate.waiting,
        ));
      }
    }
  }

  // Above.

  void _placeAbove(_Row root, double x,
      {double? spanLeft, double? spanRight}) {
    var below = [(root.spot, x + root.face)];
    var under = _down.first;
    var top = under.top;
    var lowest = spanLeft ?? x, highest = spanRight ?? (x + root.width);
    var genDelta = 0;
    while (below.any((person) => person.$1.parents.isNotEmpty)) {
      genDelta--;
      final level = _Level();
      final groups = <_Parents>[];
      for (final (spot, middle) in below) {
        if (spot.parents.isEmpty) continue;
        final group = _Parents(spot.id, middle);
        group.spot = spot;
        for (var i = 0; i < spot.parents.length; i++) {
          // Spouses who are not a parent stand on the outside.
          final row = _Row(
              spot.parents[i],
              i == 0 && spot.parents.length > 1 ? _Side.left : _Side.right,
              w,
              gap);
          _measure(level, row, below: true);
          if (i > 0) group.width += gap;
          group.rows.add((group.width, row));
          group.width += row.width;
        }
        // Over their child as nearly as there is room.
        final anchors = [for (final (at, row) in group.rows) at + row.face];
        group.x = middle - (anchors.first + anchors.last) / 2;
        groups.add(group);
      }
      _pack(groups, lowest, highest, gap);
      lowest = math.min(lowest, groups.first.x);
      highest = math.max(highest, groups.last.x + groups.last.width);
      final lanes = _lanes([
        for (final group in groups)
          (group.child, [
            for (final (at, row) in group.rows) group.x + at + row.face,
            if (group.spot == root.spot)
              for (final (_, sibX) in _sibAnchors) sibX,
          ]),
      ]);
      final first = bandHead > 0
          ? top - under.above - under.arches * _lane - bandHead - _bandGap / 2
          : top - under.above - under.arches * _lane - _rise;
      level.top = first -
          lanes.reduce(math.max) * _lane -
          (bandHead > 0 ? _bandGap / 2 + _bandPad : _drop) -
          level.below -
          level.card;
      final next = <(TreeSpot, double)>[];
      for (var i = 0; i < groups.length; i++) {
        final group = groups[i];
        final across = first - lanes[i] * _lane;
        final spot = group.spot;
        final pair = spot != null &&
            spot.parentPair &&
            group.rows.length >= 2;
        Offset? pairRing;
        double? pairDrop;
        for (var j = 0; j < group.rows.length; j++) {
          final (at, row) = group.rows[j];
          _placeRow(row, group.x + at, level.top, level.card, level.above,
              level.face, genDelta);
          final face = group.x + at + row.face;
          if (!pair || j > 1) {
            lines.add(TreeLine(
                TreeLineKind.descent,
                [row.spot.id],
                group.id,
                _plain([
                  Offset(face, level.top + level.card),
                  Offset(face, across),
                  Offset(group.child, across),
                  Offset(group.child, top),
                ]),
                waiting: row.spot.waiting));
          }
          next.add((row.spot, face));
        }
        if (pair) {
          final (at0, row0) = group.rows[0];
          final (at1, row1) = group.rows[1];
          final c0 = cards[row0.spot.id]!;
          final c1 = cards[row1.spot.id]!;
          final y = level.face > 0
              ? level.top + level.face / 2
              : level.top + level.card / 2;
          final w0 = row0.spot.waiting;
          final w1 = row1.spot.waiting;
          final bothWaiting = w0 && w1;
          pairDrop = (c0.right + c1.left) / 2;
          pairRing = Offset(pairDrop, y);
          // Only empty/waiting halves are dotted; recorded links stay solid.
          if (w0 == w1) {
            lines.add(TreeLine(
              TreeLineKind.couple,
              [row0.spot.id],
              row1.spot.id,
              [Offset(c0.right, y), Offset(c1.left, y)],
              waiting: bothWaiting,
            ));
          } else {
            lines.add(TreeLine(
              TreeLineKind.couple,
              [row0.spot.id],
              row1.spot.id,
              [Offset(c0.right, y), pairRing],
              waiting: w0,
            ));
            lines.add(TreeLine(
              TreeLineKind.couple,
              [row0.spot.id],
              row1.spot.id,
              [pairRing, Offset(c1.left, y)],
              waiting: w1,
            ));
          }
          rings.add(TreeCoupleRing(
            pairRing,
            row0.spot.id,
            row1.spot.id,
            waiting: bothWaiting,
          ));
          // Avoid unused local warning.
          assert(at0 <= at1);
          lines.add(TreeLine(
            TreeLineKind.descent,
            [row0.spot.id, row1.spot.id],
            group.id,
            _plain([
              pairRing,
              Offset(pairDrop, across),
              Offset(group.child, across),
              Offset(group.child, top),
            ]),
            waiting: (spot.waiting) || bothWaiting,
          ));
        }
        // Connect siblings of root from their real recorded parent(s).
        if (spot == root.spot && _sibAnchors.isNotEmpty) {
          for (final (sib, sibX) in _sibAnchors) {
            final idx = sib.parentIndices
                .where((k) => k >= 0 && k < group.rows.length)
                .toList();
            final fromBoth = pair && idx.contains(0) && idx.contains(1);
            if (fromBoth && pairRing != null && pairDrop != null) {
              final r0 = group.rows[0].$2.spot;
              final r1 = group.rows[1].$2.spot;
              lines.add(TreeLine(
                TreeLineKind.descent,
                [r0.id, r1.id],
                sib.spot.id,
                _plain([
                  pairRing,
                  Offset(pairDrop, across),
                  Offset(sibX, across),
                  Offset(sibX, top),
                ]),
                waiting: sib.waiting || sib.spot.waiting || (r0.waiting && r1.waiting),
              ));
            } else {
              for (final k in idx) {
                final (at, row) = group.rows[k];
                final pFace = group.x + at + row.face;
                lines.add(TreeLine(
                  TreeLineKind.descent,
                  [row.spot.id],
                  sib.spot.id,
                  _plain([
                    Offset(pFace, level.top + level.card),
                    Offset(pFace, across),
                    Offset(sibX, across),
                    Offset(sibX, top),
                  ]),
                  waiting: sib.waiting || sib.spot.waiting || row.spot.waiting,
                ));
              }
            }
          }
        }
      }
      below = next;
      under = level;
      top = level.top;
    }
  }

  /// As near as possible to where each wants to be, in order and never over
  /// each other, within the tree's width when there is room.
  static void _pack(List<_Parents> groups, double from, double to, double gap) {
    final need = groups.fold(0.0, (sum, group) => sum + group.width) +
        gap * (groups.length - 1);
    if (need > to - from) {
      final middle = (from + to) / 2;
      from = middle - need / 2;
      to = middle + need / 2;
    }
    var next = from;
    for (final group in groups) {
      group.x = math.max(group.x, next);
      next = group.x + group.width + gap;
    }
    next = to;
    for (final group in groups.reversed) {
      group.x = math.min(group.x, next - group.width);
      next = group.x - gap;
    }
  }

  TreePlan _finish() {
    var frame = cards.values.first;
    for (final MapEntry(key: id, value: card) in cards.entries) {
      final cell = _cell(id);
      frame = frame.expandToInclude(Rect.fromLTRB(card.left,
          card.top - cell.above, card.right, card.bottom + cell.below));
    }
    for (final line in lines) {
      for (final point in line.points) {
        frame = frame.expandToInclude(point & Size.zero);
      }
    }
    for (final band in bands) {
      frame = frame.expandToInclude(Rect.fromLTRB(
          frame.left, band.start, frame.right, band.end));
    }
    final move = const Offset(_edge, _edge) - frame.topLeft;
    final shiftedBands = [
      for (final b in bands) TreeBand(b.delta, b.start + move.dy, b.end + move.dy),
    ]..sort((a, b) => a.delta.compareTo(b.delta));
    return TreePlan(
        labelScale: math.max(1, bandHead / _bandHeadUsual),
        Size(frame.width + 2 * _edge, frame.height + 2 * _edge),
        {for (final entry in cards.entries) entry.key: entry.value.shift(move)},
        [
          for (final line in lines)
            TreeLine(line.kind, line.from, line.to,
                [for (final point in line.points) point + move],
                waiting: line.waiting),
        ],
        cells: cells,
        bands: shiftedBands,
        rings: [
          for (final r in rings)
            TreeCoupleRing(r.center + move, r.a, r.b, waiting: r.waiting),
        ]);
  }
}

// View B: sideways (left to right).

class _SideSeat {
  const _SideSeat(
    this.mate,
    this.side,
    this.place,
    this.centerY,
    this.topY,
    this.bottomY,
    this.gapMidY,
  );
  final int mate;

  /// -1 = above primary, +1 = below primary.
  final int side;
  final int place;
  final double centerY;
  final double topY;
  final double bottomY;

  /// Midpoint of the vertical gap between primary and this mate (for place 0).
  final double gapMidY;
}

class _SideCol {
  _SideCol(this.spot, _Side side, Map<String, TreeCell> cells) {
    TreeCell cellOf(String id) => cells[id] ?? const TreeCell(0);
    final aboveMates = <int>[], belowMates = <int>[];
    for (var i = 0; i < spot.mates.length; i++) {
      final toAbove = switch (side) {
        _Side.left => true,
        _Side.right => false,
        _Side.both => i == 0 && spot.mates.length > 1,
      };
      (toAbove ? aboveMates : belowMates).add(i);
    }

    // Build ordered slots from top to bottom inside this vertical couple unit.
    // Record index of primary so we know its exact vertical center (`face`).
    final ordered = <(int? mate, int side, int place)>[];
    for (var i = aboveMates.length - 1; i >= 0; i--) {
      ordered.add((aboveMates[i], -1, i));
    }
    ordered.add((null, 0, 0));
    for (var i = 0; i < belowMates.length; i++) {
      ordered.add((belowMates[i], 1, i));
    }

    const coupleGap = 24.0;
    var y = 0.0;
    final positions = <int?, (double top, double card, double above, double below)>{};
    for (var i = 0; i < ordered.length; i++) {
      final (mate, _, _) = ordered[i];
      final id = mate == null ? spot.id : spot.mates[mate].id;
      final c = cellOf(id);
      if (i > 0) y += coupleGap;
      y += c.above;
      positions[mate] = (y, c.card, c.above, c.below);
      y += c.card + c.below;
    }
    height = y;
    final pPos = positions[null]!;
    primaryTop = pPos.$1;
    primaryHeight = pPos.$2;
    face = primaryTop + primaryHeight / 2;

    for (final (mate, mSide, place) in ordered) {
      if (mate == null) continue;
      final mPos = positions[mate]!;
      // The space between this spouse and whoever stands next to them
      // towards the person.
      final gapMidY = mSide < 0
          ? mPos.$1 + mPos.$2 + mPos.$4 + coupleGap / 2
          : mPos.$1 - mPos.$3 - coupleGap / 2;
      seats.add(_SideSeat(
        mate,
        mSide,
        place,
        mPos.$1 + mPos.$2 / 2,
        mPos.$1,
        mPos.$1 + mPos.$2,
        gapMidY,
      ));
    }
    arches = math.max(
      0,
      math.max(aboveMates.length - 1, belowMates.length - 1),
    );
  }

  final TreeSpot spot;
  final seats = <_SideSeat>[];
  late final double height, face, primaryTop, primaryHeight;
  int arches = 0;

  _SideSeat seat(int mate) => seats.firstWhere((s) => s.mate == mate);
}

class _SideGroup {
  _SideGroup(this.mate, this.dropY);
  final int? mate;
  double dropY;
  final kids = <(double atY, _SideFamily family)>[];
  int lane = 0;
}

class _SideFamily {
  _SideFamily(this.col, this.depth);
  final _SideCol col;
  final int depth;
  double colY = 0;
  double height = 0;
  final groups = <_SideGroup>[];

  double get anchorY => colY + col.face;
}

class _SideLevel {
  double left = 0;
  int arches = 0;
  int lanes = 0;
}

class _SideParents {
  _SideParents(this.id, this.childY);
  final String id;
  final double childY;
  TreeSpot? spot;
  final cols = <(double atY, _SideCol col)>[];
  double height = 0;
  double y = 0;
}

class _SidewaysLayout {
  _SidewaysLayout(this.cells, this.w, this.gap, this.bandHead);
  final Map<String, TreeCell> cells;
  final double w, gap, bandHead;
  final cards = <String, Rect>{};
  final lines = <TreeLine>[];
  final rings = <TreeCoupleRing>[];
  final bands = <TreeBand>[];
  final _right = <_SideLevel>[];
  final _sibAnchors = <(TreeSibling, double)>[];

  static const _colDrop = 22.0;
  static const _colRise = 26.0;

  TreeCell _cell(String id) => cells[id] ?? const TreeCell(0);

  TreePlan run(TreeSpot root) {
    final family = _family(root, 0);
    final sibFamilies = <(TreeSibling, _SideFamily)>[
      for (final sib in root.siblings) (sib, _family(sib.spot, 0)),
    ];
    for (var i = 1; i < _right.length; i++) {
      final over = _right[i - 1], level = _right[i];
      level.left = over.left +
          w +
          _colDrop +
          over.lanes * _lane +
          _colRise +
          level.arches * _lane;
    }
    _placeFamily(family, 0);
    var aboveEdge = -gap;
    for (var i = sibFamilies.length - 1; i >= 0; i--) {
      final (sib, sibFam) = sibFamilies[i];
      final y = aboveEdge - sibFam.height;
      _placeFamily(sibFam, y);
      _sibAnchors.add((sib, y + sibFam.anchorY));
      aboveEdge = y - gap;
    }
    _placeLeft(family.col, family.colY,
        spanTop: sibFamilies.isEmpty ? null : aboveEdge + gap,
        spanBottom: sibFamilies.isEmpty ? null : family.height);
    if (bandHead > 0) {
      for (var i = 0; i < _right.length; i++) {
        bands.add(TreeBand(i, _right[i].left - 8, _right[i].left + w + 8));
      }
    }
    return _finish();
  }

  _SideFamily _family(TreeSpot spot, int depth) {
    final col = _SideCol(spot, _Side.both, cells);
    if (_right.length == depth) _right.add(_SideLevel());
    final level = _right[depth];
    level.arches = math.max(level.arches, col.arches);
    final family = _SideFamily(col, depth);

    final drops = <(int?, double)>[
      (null, col.face),
      for (final seat in col.seats) (seat.mate, seat.gapMidY),
    ]..sort((a, b) => a.$2.compareTo(b.$2));

    var y = 0.0;
    for (final (mate, dropY) in drops) {
      final kids = [
        for (final kid in spot.kids)
          if (kid.mate == mate) _family(kid.spot, depth + 1),
      ];
      if (kids.isEmpty) continue;
      final group = _SideGroup(mate, dropY);
      for (final kid in kids) {
        if (y > 0) y += treeGap;
        group.kids.add((y, kid));
        y += kid.height;
      }
      family.groups.add(group);
    }

    family.height = math.max(col.height, y);
    family.colY = (family.height - col.height) / 2;
    final kidsY = (family.height - y) / 2;
    for (final group in family.groups) {
      group.dropY += family.colY;
      for (var i = 0; i < group.kids.length; i++) {
        final (atY, kid) = group.kids[i];
        group.kids[i] = (atY + kidsY, kid);
      }
    }

    final lanes = _lanes([
      for (final group in family.groups)
        (group.dropY, [for (final (atY, kid) in group.kids) atY + kid.anchorY]),
    ]);
    for (var i = 0; i < lanes.length; i++) {
      family.groups[i].lane = lanes[i];
      level.lanes = math.max(level.lanes, lanes[i]);
    }
    return family;
  }

  void _placeFamily(_SideFamily family, double y) {
    final level = _right[family.depth];
    _placeCol(family.col, level.left, y + family.colY);
    for (final group in family.groups) {
      final seat = group.mate == null ? null : family.col.seat(group.mate!);
      // From a couple: on their line, then across the gap between them.
      final startX = seat == null
          ? level.left + w
          : seat.place == 0
              ? level.left + w / 2
              : level.left - seat.place * _lane;
      final startY = y + group.dropY;
      final acrossX = level.left + w + _colDrop + group.lane * _lane;
      final from = [
        family.col.spot.id,
        if (seat != null) family.col.spot.mates[seat.mate].id,
      ];
      for (final (atY, kid) in group.kids) {
        _placeFamily(kid, y + atY);
        final endX = _right[kid.depth].left;
        final endY = y + atY + kid.anchorY;
        lines.add(TreeLine(
          TreeLineKind.descent,
          from,
          kid.col.spot.id,
          _plain([
            Offset(startX, startY),
            Offset(acrossX, startY),
            Offset(acrossX, endY),
            Offset(endX, endY),
          ]),
          waiting: kid.col.spot.waiting,
        ));
      }
    }
  }

  void _placeCol(_SideCol col, double left, double top) {
    final primaryRect = Rect.fromLTWH(left, top + col.primaryTop, w, col.primaryHeight);
    cards[col.spot.id] = primaryRect;

    for (final seat in col.seats) {
      final mate = col.spot.mates[seat.mate];
      final mCell = _cell(mate.id);
      final mRect = Rect.fromLTWH(left, top + seat.topY, w, mCell.card);
      cards[mate.id] = mRect;
      if (seat.place == 0) {
        final x = left + w / 2;
        final y1 = seat.side < 0 ? primaryRect.top : primaryRect.bottom;
        final y2 = seat.side < 0 ? mRect.bottom : mRect.top;
        lines.add(TreeLine(
          TreeLineKind.couple,
          [col.spot.id],
          mate.id,
          [Offset(x, y1), Offset(x, y2)],
          waiting: mate.waiting,
        ));
        rings.add(TreeCoupleRing(
          Offset(x, (y1 + y2) / 2),
          col.spot.id,
          mate.id,
          waiting: mate.waiting,
        ));
      } else {
        // Arches stand on the left, where no line to a child runs. The one
        // standing farthest leaves nearest the middle, so they nest.
        final archX = left - seat.place * _lane;
        final lean = primaryRect.height / 2 * seat.place / (col.arches + 1);
        final leaveY = seat.side < 0
            ? primaryRect.top + lean
            : primaryRect.bottom - lean;
        lines.add(TreeLine(
          TreeLineKind.couple,
          [col.spot.id],
          mate.id,
          [
            Offset(primaryRect.left, leaveY),
            Offset(archX, leaveY),
            Offset(archX, mRect.center.dy),
            Offset(mRect.left, mRect.center.dy),
          ],
          waiting: mate.waiting,
        ));
      }
    }
  }

  void _placeLeft(_SideCol root, double y,
      {double? spanTop, double? spanBottom}) {
    var right = [(root.spot, y + root.face)];
    var left = _right.first.left;
    var under = _right.first;
    var lowest = spanTop ?? y, highest = spanBottom ?? (y + root.height);
    var genDelta = 0;

    while (right.any((p) => p.$1.parents.isNotEmpty)) {
      genDelta--;
      final level = _SideLevel();
      final groups = <_SideParents>[];
      for (final (spot, midY) in right) {
        if (spot.parents.isEmpty) continue;
        final group = _SideParents(spot.id, midY);
        group.spot = spot;
        for (var i = 0; i < spot.parents.length; i++) {
          final col = _SideCol(
            spot.parents[i],
            i == 0 && spot.parents.length > 1 ? _Side.left : _Side.right,
            cells,
          );
          level.arches = math.max(level.arches, col.arches);
          if (i > 0) group.height += gap;
          group.cols.add((group.height, col));
          group.height += col.height;
        }
        final anchors = [for (final (atY, col) in group.cols) atY + col.face];
        group.y = midY - (anchors.first + anchors.last) / 2;
        groups.add(group);
      }
      _packSide(groups, lowest, highest, gap);
      lowest = math.min(lowest, groups.first.y);
      highest = math.max(highest, groups.last.y + groups.last.height);
      final lanes = _lanes([
        for (final group in groups)
          (group.childY, [
            for (final (atY, col) in group.cols) group.y + atY + col.face,
            if (group.spot == root.spot)
              for (final (_, sibY) in _sibAnchors) sibY,
          ]),
      ]);
      final firstX = left - under.arches * _lane - _colRise;
      level.left = firstX - lanes.reduce(math.max) * _lane - _colDrop - w;
      final next = <(TreeSpot, double)>[];
      for (var i = 0; i < groups.length; i++) {
        final group = groups[i];
        final acrossX = firstX - lanes[i] * _lane;
        final spot = group.spot;
        final pair = spot != null && spot.parentPair && group.cols.length >= 2;
        Offset? pairRing;
        for (var j = 0; j < group.cols.length; j++) {
          final (atY, col) = group.cols[j];
          _placeCol(col, level.left, group.y + atY);
          final faceY = group.y + atY + col.face;
          if (!pair || j > 1) {
            lines.add(TreeLine(
              TreeLineKind.descent,
              [col.spot.id],
              group.id,
              _plain([
                Offset(level.left + w, faceY),
                Offset(acrossX, faceY),
                Offset(acrossX, group.childY),
                Offset(left, group.childY),
              ]),
              waiting: col.spot.waiting,
            ));
          }
          next.add((col.spot, faceY));
        }
        if (pair) {
          final c0 = cards[group.cols[0].$2.spot.id]!;
          final c1 = cards[group.cols[1].$2.spot.id]!;
          final rx = level.left + w / 2;
          final w0 = group.cols[0].$2.spot.waiting;
          final w1 = group.cols[1].$2.spot.waiting;
          final bothWaiting = w0 && w1;
          pairRing = Offset(rx, (c0.bottom + c1.top) / 2);
          if (w0 == w1) {
            lines.add(TreeLine(
              TreeLineKind.couple,
              [group.cols[0].$2.spot.id],
              group.cols[1].$2.spot.id,
              [Offset(rx, c0.bottom), Offset(rx, c1.top)],
              waiting: bothWaiting,
            ));
          } else {
            lines.add(TreeLine(
              TreeLineKind.couple,
              [group.cols[0].$2.spot.id],
              group.cols[1].$2.spot.id,
              [Offset(rx, c0.bottom), pairRing],
              waiting: w0,
            ));
            lines.add(TreeLine(
              TreeLineKind.couple,
              [group.cols[0].$2.spot.id],
              group.cols[1].$2.spot.id,
              [pairRing, Offset(rx, c1.top)],
              waiting: w1,
            ));
          }
          rings.add(TreeCoupleRing(
            pairRing,
            group.cols[0].$2.spot.id,
            group.cols[1].$2.spot.id,
            waiting: bothWaiting,
          ));
          lines.add(TreeLine(
            TreeLineKind.descent,
            [group.cols[0].$2.spot.id, group.cols[1].$2.spot.id],
            group.id,
            _plain([
              pairRing,
              Offset(acrossX, pairRing.dy),
              Offset(acrossX, group.childY),
              Offset(left, group.childY),
            ]),
            waiting: (spot.waiting) || bothWaiting,
          ));
        }
        if (spot == root.spot && _sibAnchors.isNotEmpty) {
          for (final (sib, sibY) in _sibAnchors) {
            final idx = sib.parentIndices
                .where((k) => k >= 0 && k < group.cols.length)
                .toList();
            final fromBoth = pair && idx.contains(0) && idx.contains(1);
            if (fromBoth && pairRing != null) {
              lines.add(TreeLine(
                TreeLineKind.descent,
                [group.cols[0].$2.spot.id, group.cols[1].$2.spot.id],
                sib.spot.id,
                _plain([
                  pairRing,
                  Offset(acrossX, pairRing.dy),
                  Offset(acrossX, sibY),
                  Offset(left, sibY),
                ]),
                waiting: sib.waiting || sib.spot.waiting,
              ));
            } else {
              for (final k in idx) {
                final (atY, col) = group.cols[k];
                final pFaceY = group.y + atY + col.face;
                lines.add(TreeLine(
                  TreeLineKind.descent,
                  [col.spot.id],
                  sib.spot.id,
                  _plain([
                    Offset(level.left + w, pFaceY),
                    Offset(acrossX, pFaceY),
                    Offset(acrossX, sibY),
                    Offset(left, sibY),
                  ]),
                  waiting: sib.waiting || sib.spot.waiting || col.spot.waiting,
                ));
              }
            }
          }
        }
      }
      if (bandHead > 0) {
        bands.add(TreeBand(genDelta, level.left - 8, level.left + w + 8));
      }
      right = next;
      left = level.left;
      under = level;
    }
  }

  static void _packSide(
      List<_SideParents> groups, double from, double to, double gap) {
    final need = groups.fold(0.0, (sum, g) => sum + g.height) +
        gap * (groups.length - 1);
    if (need > to - from) {
      final middle = (from + to) / 2;
      from = middle - need / 2;
      to = middle + need / 2;
    }
    var next = from;
    for (final g in groups) {
      g.y = math.max(g.y, next);
      next = g.y + g.height + gap;
    }
    next = to;
    for (final g in groups.reversed) {
      g.y = math.min(g.y, next - g.height);
      next = g.y - gap;
    }
  }

  TreePlan _finish() {
    var frame = cards.values.first;
    for (final MapEntry(key: id, value: card) in cards.entries) {
      final cell = _cell(id);
      frame = frame.expandToInclude(Rect.fromLTRB(
        card.left,
        card.top - cell.above,
        card.right,
        card.bottom + cell.below,
      ));
    }
    for (final line in lines) {
      for (final point in line.points) {
        frame = frame.expandToInclude(point & Size.zero);
      }
    }
    for (final band in bands) {
      frame = frame.expandToInclude(
          Rect.fromLTRB(band.start, frame.top, band.end, frame.bottom));
    }
    final move = const Offset(_edge, _edge) - frame.topLeft;
    final shiftedBands = [
      for (final b in bands) TreeBand(b.delta, b.start + move.dx, b.end + move.dx),
    ]..sort((a, b) => a.delta.compareTo(b.delta));
    return TreePlan(
      labelScale: math.max(1, bandHead / _bandHeadUsual),
      Size(frame.width + 2 * _edge, frame.height + 2 * _edge),
      {for (final entry in cards.entries) entry.key: entry.value.shift(move)},
      [
        for (final line in lines)
          TreeLine(
            line.kind,
            line.from,
            line.to,
            [for (final point in line.points) point + move],
            waiting: line.waiting,
          ),
      ],
      cells: cells,
      bands: shiftedBands,
      rings: [
        for (final r in rings)
          TreeCoupleRing(r.center + move, r.a, r.b, waiting: r.waiting),
      ]);
  }
}

/// The parents of one person.
class _Parents {
  _Parents(this.id, this.child);
  final String id;
  final double child;
  TreeSpot? spot;
  final rows = <(double, _Row)>[];
  double width = 0, x = 0;
}

/// Several families' lines run across the same space, each from where it
/// leaves ([$1]) to where it arrives ([$2]). They are in order from left to
/// right. A line that has to pass where another leaves runs one lane farther
/// on, so no two families' lines ever cross or touch.
List<int> _lanes(List<(double, List<double>)> groups) {
  final lanes = List.filled(groups.length, 0);
  final spans = [
    for (final (leave, arrive) in groups)
      (
        arrive.fold(leave, math.min) - 4,
        arrive.fold(leave, math.max) + 4,
      ),
  ];
  var moved = true;
  for (var round = 0; moved && round <= groups.length; round++) {
    moved = false;
    for (var i = 0; i < groups.length; i++) {
      for (var j = 0; j < groups.length; j++) {
        if (i == j) continue;
        final leaves = groups[j].$1;
        if (leaves > spans[i].$1 &&
            leaves < spans[i].$2 &&
            lanes[i] <= lanes[j]) {
          lanes[i] = lanes[j] + 1;
          moved = true;
        }
      }
    }
  }
  return lanes;
}

/// Without points that change nothing.
List<Offset> _plain(List<Offset> points) {
  final plain = <Offset>[];
  for (final point in points) {
    if (plain.isNotEmpty && (plain.last - point).distance < .5) continue;
    if (plain.length > 1) {
      final a = plain[plain.length - 2], b = plain.last;
      if ((a.dx - b.dx).abs() < .5 && (b.dx - point.dx).abs() < .5 ||
          (a.dy - b.dy).abs() < .5 && (b.dy - point.dy).abs() < .5) {
        plain.removeLast();
      }
    }
    plain.add(point);
  }
  return plain;
}
