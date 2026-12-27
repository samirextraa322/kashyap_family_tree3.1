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
      this.waiting = false});

  final String id;
  final List<TreeMate> mates;

  /// Drawn only for the person in the middle and for those above them.
  final List<TreeSpot> parents;

  /// Drawn only for the person in the middle and for those below them.
  final List<TreeKid> kids;

  /// The line that joins this place to the rest is not confirmed yet.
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
  const TreeCell(this.card, {this.above = 0, this.below = 0});
  final double card, above, below;
}

enum TreeLineKind { couple, descent }

enum TreeOrientation { vertical, horizontal }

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
    this.orientation = TreeOrientation.vertical,
    this.genBands = const {},
    this.nodeGens = const {},
  });
  final Size size;
  final Map<String, Rect> cards;
  final List<TreeLine> lines;
  final Map<String, TreeCell> cells;
  final TreeOrientation orientation;

  /// Maps relative generation (`0` = focus, `+1` = parents, `-1` = children)
  /// to row Y center (vertical) or column X center (horizontal).
  final Map<int, double> genBands;

  /// Maps node id to relative generation from focus (`0` = focus).
  final Map<String, int> nodeGens;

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
    order.addAll(level.expand(people));
    level = [
      for (final spot in level)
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

/// Pure: the same family and heights always give the same drawing.
TreePlan layoutTree(TreeSpot root, Map<String, TreeCell> cells,
        {double width = 166}) =>
    _Layout(cells, width).run(root);

/// Pure View B (sideways, left to right): oldest generation on the left,
/// spouses stacked vertically beside each other, children to the right.
TreePlan layoutTreeSideways(TreeSpot root, Map<String, TreeCell> cells,
        {double width = 166}) =>
    _SidewaysLayout(cells, width).run(root);

/// Who stands on which side; the nearest first.
enum _Side { both, left, right }

/// A person and their spouses, with places counted from the left end.
class _Row {
  _Row(this.spot, _Side side, double w) {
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
    final step = w + treeGap;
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
  double card = 0, above = 0, below = 0, top = 0;
  int arches = 0, lanes = 0;
}

class _Layout {
  _Layout(this.cells, this.w);
  final Map<String, TreeCell> cells;
  final double w;
  final cards = <String, Rect>{};
  final lines = <TreeLine>[];
  final _down = <_Level>[];
  final _genBands = <int, double>{};
  final _nodeGens = <String, int>{};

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
      if (below) level.below = math.max(level.below, cell.below);
    }
  }

  TreePlan run(TreeSpot root) {
    final family = _family(root, 0);
    for (var i = 1; i < _down.length; i++) {
      final over = _down[i - 1], level = _down[i];
      level.top = over.top +
          over.card +
          over.below +
          _drop +
          over.lanes * _lane +
          _rise +
          level.arches * _lane +
          level.above;
    }
    _placeFamily(family, 0);
    _genBands[0] = _down.first.top + _down.first.card / 2;
    for (var i = 1; i < _down.length; i++) {
      _genBands[-i] = _down[i].top + _down[i].card / 2;
    }
    _placeAbove(family.row, family.rowX);
    return _finish();
  }

  // Below.

  _Family _family(TreeSpot spot, int depth) {
    final row = _Row(spot, _Side.both, w);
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
        if (x > 0) x += treeGap;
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
      _measure(_down[level], kid.row, below: kid.groups.isNotEmpty);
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
        last.add((left + w + treeGap, kid));
      } else {
        shelf.rows.add([(left, kid)]);
      }
    }
    // The first row stands with the whole generation, the others by themselves.
    for (final (_, kid) in shelf.rows.first) {
      _measure(_down[level], kid.row, below: false);
    }
    if (singles) {
      shelf.width = 2 * w + treeGap;
      shelf.anchor = shelf.width / 2;
      if (shelf.rows.last.length == 1) {
        shelf.rows.last[0] = ((w + treeGap) / 2, shelf.rows.last[0].$2);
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
        gen: -family.level);
    for (final group in family.groups) {
      final seat = group.mate == null ? null : family.row.seat(group.mate!);
      final start = Offset(
          x + group.drop,
          seat == null
              ? level.top + level.card
              : _marriageY(seat, level.top, level.card, level.above));
      final across =
          level.top + level.card + level.below + _drop + group.lane * _lane;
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
        _placeRow(own, x + at, top, height, chips, gen: -shelf.level);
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

  double _marriageY(_Seat seat, double top, double card, double above) =>
      seat.place == 0 ? top + card / 2 : top - above - seat.place * _lane;

  void _placeRow(_Row row, double x, double top, double card, double above,
      {required int gen}) {
    void put(String id, double middle) {
      cards[id] = Rect.fromLTWH(middle - w / 2, top, w, card);
      _nodeGens[id] = gen;
    }
    final face = x + row.face;
    put(row.spot.id, face);
    for (final seat in row.seats) {
      final mate = row.spot.mates[seat.mate];
      put(mate.id, x + seat.x);
      final y = _marriageY(seat, top, card, above);
      // The one standing farthest leaves nearest the middle and arches
      // highest, so the arches lie inside each other.
      final leave = face +
          seat.side * math.max(8.0, w * .38 - (seat.place - 1) * _lane);
      lines.add(TreeLine(
          TreeLineKind.couple,
          [row.spot.id],
          mate.id,
          seat.place == 0
              ? [
                  Offset(face + seat.side * w / 2, y),
                  Offset(x + seat.x - seat.side * w / 2, y),
                ]
              : [
                  Offset(leave, top),
                  Offset(leave, y),
                  Offset(x + seat.x, y),
                  Offset(x + seat.x, top),
                ],
          waiting: mate.waiting));
    }
  }

  // Above.

  void _placeAbove(_Row root, double x) {
    var below = [(root.spot, x + root.face)];
    var under = _down.first;
    var top = under.top;
    var lowest = x, highest = x + root.width;
    var gen = 0;
    while (below.any((person) => person.$1.parents.isNotEmpty)) {
      gen++;
      final level = _Level();
      final groups = <_Parents>[];
      for (final (spot, middle) in below) {
        if (spot.parents.isEmpty) continue;
        final group = _Parents(spot.id, middle);
        for (var i = 0; i < spot.parents.length; i++) {
          // Spouses who are not a parent stand on the outside.
          final row = _Row(
              spot.parents[i],
              i == 0 && spot.parents.length > 1 ? _Side.left : _Side.right,
              w);
          _measure(level, row, below: true);
          if (i > 0) group.width += treeGap;
          group.rows.add((group.width, row));
          group.width += row.width;
        }
        // Over their child as nearly as there is room.
        final anchors = [for (final (at, row) in group.rows) at + row.face];
        group.x = middle - (anchors.first + anchors.last) / 2;
        groups.add(group);
      }
      _pack(groups, lowest, highest);
      lowest = math.min(lowest, groups.first.x);
      highest = math.max(highest, groups.last.x + groups.last.width);
      final lanes = _lanes([
        for (final group in groups)
          (group.child, [
            for (final (at, row) in group.rows) group.x + at + row.face,
          ]),
      ]);
      final first = top - under.above - under.arches * _lane - _rise;
      level.top = first -
          lanes.reduce(math.max) * _lane -
          _drop -
          level.below -
          level.card;
      final next = <(TreeSpot, double)>[];
      for (var i = 0; i < groups.length; i++) {
        final group = groups[i];
        final across = first - lanes[i] * _lane;
        for (final (at, row) in group.rows) {
          _placeRow(row, group.x + at, level.top, level.card, level.above,
              gen: gen);
          final face = group.x + at + row.face;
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
          next.add((row.spot, face));
        }
      }
      below = next;
      under = level;
      _genBands[gen] = level.top + level.card / 2;
      top = level.top;
    }
  }

  /// As near as possible to where each wants to be, in order and never over
  /// each other, within the tree's width when there is room.
  static void _pack(List<_Parents> groups, double from, double to) {
    final need = groups.fold(0.0, (sum, group) => sum + group.width) +
        treeGap * (groups.length - 1);
    if (need > to - from) {
      final middle = (from + to) / 2;
      from = middle - need / 2;
      to = middle + need / 2;
    }
    var next = from;
    for (final group in groups) {
      group.x = math.max(group.x, next);
      next = group.x + group.width + treeGap;
    }
    next = to;
    for (final group in groups.reversed) {
      group.x = math.min(group.x, next - group.width);
      next = group.x - treeGap;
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
    final move = const Offset(_edge, _edge) - frame.topLeft;
    return TreePlan(
        Size(frame.width + 2 * _edge, frame.height + 2 * _edge),
        {for (final entry in cards.entries) entry.key: entry.value.shift(move)},
        [
          for (final line in lines)
            TreeLine(line.kind, line.from, line.to,
                [for (final point in line.points) point + move],
                waiting: line.waiting),
        ],
        cells: Map.unmodifiable(cells),
        orientation: TreeOrientation.vertical,
        genBands: {
          for (final entry in _genBands.entries)
            entry.key: entry.value + move.dy,
        },
        nodeGens: Map.unmodifiable(_nodeGens));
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
      final gapMidY = mSide < 0
          ? mPos.$1 + mPos.$2 + mPos.$4 + coupleGap / 2
          : pPos.$1 + pPos.$2 + pPos.$4 + coupleGap / 2;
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
  final cols = <(double atY, _SideCol col)>[];
  double height = 0;
  double y = 0;
}

class _SidewaysLayout {
  _SidewaysLayout(this.cells, this.w);
  final Map<String, TreeCell> cells;
  final double w;
  final cards = <String, Rect>{};
  final lines = <TreeLine>[];
  final _right = <_SideLevel>[];
  final _genBands = <int, double>{};
  final _nodeGens = <String, int>{};

  static const _colDrop = 22.0;
  static const _colRise = 26.0;

  TreeCell _cell(String id) => cells[id] ?? const TreeCell(0);

  TreePlan run(TreeSpot root) {
    final family = _family(root, 0);
    for (var i = 1; i < _right.length; i++) {
      final over = _right[i - 1], level = _right[i];
      level.left = over.left +
          w +
          over.arches * _lane +
          _colDrop +
          over.lanes * _lane +
          _colRise;
    }
    _placeFamily(family, 0);
    _genBands[0] = _right.first.left + w / 2;
    for (var i = 1; i < _right.length; i++) {
      _genBands[-i] = _right[i].left + w / 2;
    }
    _placeLeft(family.col, family.colY);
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
      for (final seat in col.seats)
        (seat.mate, seat.place == 0 ? seat.gapMidY : seat.centerY),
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
    _placeCol(family.col, level.left, y + family.colY, gen: -family.depth);
    for (final group in family.groups) {
      final seat = group.mate == null ? null : family.col.seat(group.mate!);
      final startX = seat == null
          ? level.left + w
          : seat.place == 0
              ? level.left + w / 2
              : level.left + w + seat.place * _lane;
      final startY = y + group.dropY;
      final acrossX =
          level.left + w + level.arches * _lane + _colDrop + group.lane * _lane;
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

  void _placeCol(_SideCol col, double left, double top, {required int gen}) {
    final primaryRect = Rect.fromLTWH(left, top + col.primaryTop, w, col.primaryHeight);
    cards[col.spot.id] = primaryRect;
    _nodeGens[col.spot.id] = gen;

    for (final seat in col.seats) {
      final mate = col.spot.mates[seat.mate];
      final mCell = _cell(mate.id);
      final mRect = Rect.fromLTWH(left, top + seat.topY, w, mCell.card);
      cards[mate.id] = mRect;
      _nodeGens[mate.id] = gen;
      if (seat.place == 0) {
        final x = left + w / 2;
        final y1 = seat.side < 0 ? mRect.bottom : primaryRect.bottom;
        final y2 = seat.side < 0 ? primaryRect.top : mRect.top;
        lines.add(TreeLine(
          TreeLineKind.couple,
          [col.spot.id],
          mate.id,
          [Offset(x, y1), Offset(x, y2)],
          waiting: mate.waiting,
        ));
      } else {
        final archX = left + w + seat.place * _lane;
        final leaveY = seat.side < 0
            ? primaryRect.top + math.min(primaryRect.height * 0.35, 10.0 + (seat.place - 1) * _lane)
            : primaryRect.bottom - math.min(primaryRect.height * 0.35, 10.0 + (seat.place - 1) * _lane);
        lines.add(TreeLine(
          TreeLineKind.couple,
          [col.spot.id],
          mate.id,
          [
            Offset(primaryRect.right, leaveY),
            Offset(archX, leaveY),
            Offset(archX, mRect.center.dy),
            Offset(mRect.right, mRect.center.dy),
          ],
          waiting: mate.waiting,
        ));
      }
    }
  }

  void _placeLeft(_SideCol root, double y) {
    var right = [(root.spot, y + root.face)];
    var left = _right.first.left;
    var lowest = y, highest = y + root.height;
    var gen = 0;

    while (right.any((p) => p.$1.parents.isNotEmpty)) {
      gen++;
      final level = _SideLevel();
      final groups = <_SideParents>[];
      for (final (spot, midY) in right) {
        if (spot.parents.isEmpty) continue;
        final group = _SideParents(spot.id, midY);
        for (var i = 0; i < spot.parents.length; i++) {
          final col = _SideCol(
            spot.parents[i],
            i == 0 && spot.parents.length > 1 ? _Side.left : _Side.right,
            cells,
          );
          level.arches = math.max(level.arches, col.arches);
          if (i > 0) group.height += treeGap;
          group.cols.add((group.height, col));
          group.height += col.height;
        }
        final anchors = [for (final (atY, col) in group.cols) atY + col.face];
        group.y = midY - (anchors.first + anchors.last) / 2;
        groups.add(group);
      }
      _packSide(groups, lowest, highest);
      lowest = math.min(lowest, groups.first.y);
      highest = math.max(highest, groups.last.y + groups.last.height);
      final lanes = _lanes([
        for (final group in groups)
          (group.childY, [for (final (atY, col) in group.cols) group.y + atY + col.face]),
      ]);
      final firstX = left - _colRise;
      level.left = firstX -
          lanes.reduce(math.max) * _lane -
          _colDrop -
          level.arches * _lane -
          w;
      final next = <(TreeSpot, double)>[];
      for (var i = 0; i < groups.length; i++) {
        final group = groups[i];
        final acrossX = firstX - lanes[i] * _lane;
        for (final (atY, col) in group.cols) {
          _placeCol(col, level.left, group.y + atY, gen: gen);
          final faceY = group.y + atY + col.face;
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
          next.add((col.spot, faceY));
        }
      }
      right = next;
      _genBands[gen] = level.left + w / 2;
      left = level.left;
    }
  }

  static void _packSide(List<_SideParents> groups, double from, double to) {
    final need = groups.fold(0.0, (sum, g) => sum + g.height) +
        treeGap * (groups.length - 1);
    if (need > to - from) {
      final middle = (from + to) / 2;
      from = middle - need / 2;
      to = middle + need / 2;
    }
    var next = from;
    for (final g in groups) {
      g.y = math.max(g.y, next);
      next = g.y + g.height + treeGap;
    }
    next = to;
    for (final g in groups.reversed) {
      g.y = math.min(g.y, next - g.height);
      next = g.y - treeGap;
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
    final move = const Offset(_edge, _edge) - frame.topLeft;
    return TreePlan(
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
      cells: Map.unmodifiable(cells),
      orientation: TreeOrientation.horizontal,
      genBands: {
        for (final entry in _genBands.entries)
          entry.key: entry.value + move.dx,
      },
      nodeGens: Map.unmodifiable(_nodeGens),
    );
  }
}

/// The parents of one person.
class _Parents {
  _Parents(this.id, this.child);
  final String id;
  final double child;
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
