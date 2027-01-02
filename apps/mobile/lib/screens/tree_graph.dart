import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import 'tree_layout.dart';
import 'tree_look_helpers.dart';
import '../widgets/look/app_icon.dart';

/// Slot width for a round face with its name and relation underneath.
const treeCardWidth = 104.0;

/// Horizontal spacing between neighbouring slots in the round-face tree.
const treeFaceGap = 16.0;

/// True where the phone's letters are so large that the tree's cards and
/// labels grow with them. Below this nothing changes.
bool treeLargeWords(TextScaler scaler) => scaler.scale(10) > 13;

/// The widest a card grows for large letters: half of a small phone.
const treeCardWidthMost = 176.0;

/// How much larger the generation labels are written.
double treeLabelScale(TextScaler scaler) =>
    treeLargeWords(scaler) ? (scaler.scale(13) / 13).clamp(1.0, 1.6) : 1;

/// The pieces of [text] a line may end between. A Nepali word is never one of
/// them, so no letter group is broken.
Iterable<String> _words(String text) => text
    .replaceAll('/', '/ ')
    .split(RegExp(r'[\s\u200B]+'))
    .where((word) => word.isNotEmpty);

double _wide(String text, TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1)
    ..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// The narrowest room in which [text] stands on two lines without cutting a
/// word.
double _twoLines(String text, TextStyle style, TextScaler scaler,
    Map<(String, TextStyle), double> seen) {
  final widths = [
    for (final word in _words(text))
      seen[(word, style)] ??= _wide(word, style, scaler)
  ];
  if (widths.isEmpty) return 0;
  final space = seen[(' ', style)] ??= _wide(' ', style, scaler);
  final all = widths.reduce((a, b) => a + b) + space * (widths.length - 1);
  var best = all, first = -space;
  for (final width in widths) {
    first += width + space;
    best = math.min(best, math.max(first, all - first - space));
  }
  return best;
}

/// The letters for [text] in a room [width] wide: the phone's own size, or the
/// next smaller one in which its longest word fits whole. Null leaves them be.
TextScaler? treeWholeWords(
    String text, TextStyle style, TextScaler scaler, double width) {
  if (!treeLargeWords(scaler) || !width.isFinite) return null;
  var widest = 0.0;
  for (final word in _words(text)) {
    widest = math.max(widest, _wide(word, style, scaler));
  }
  if (widest <= width) return null;
  final size = style.fontSize ?? 14;
  return TextScaler.linear(scaler.scale(size) / size * width / widest * .99);
}

/// The thin gold of the lines.
Color treeGold(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFB3935A)
        : const Color(0xFFC49A45);

/// Stronger gold for couple rings.
Color treeRingGold(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFD9B56B)
        : AppTheme.gold;

/// What stands at somebody's place: their card, or a button right above or
/// below it.
enum TreePart { above, card, below }

/// One card or button of the drawing, for the place called [id].
class TreeSlot extends ParentDataWidget<_SlotData> {
  const TreeSlot(
      {super.key, required this.id, required this.part, required super.child});

  final String id;
  final TreePart part;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _SlotData;
    if (data.id == id && data.part == part) return;
    data
      ..id = id
      ..part = part;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => TreeCanvas;
}

class _SlotData extends ContainerBoxParentData<RenderBox> {
  String id = '';
  TreePart part = TreePart.card;
}

/// Style options for painting generation bands behind [TreeCanvas].
class TreeBandStyle {
  const TreeBandStyle({
    required this.sideways,
    required this.dark,
    required this.nepali,
    required this.isSelf,
    required this.focusName,
    this.labelStyle,
    this.forPicture = false,
    this.numberedBands = false,
  });

  final bool sideways, dark, nepali, isSelf, forPicture, numberedBands;
  final String focusName;
  final TextStyle? labelStyle;

  @override
  bool operator ==(Object other) =>
      other is TreeBandStyle &&
      other.sideways == sideways &&
      other.dark == dark &&
      other.nepali == nepali &&
      other.isSelf == isSelf &&
      other.focusName == focusName &&
      other.labelStyle == labelStyle &&
      other.forPicture == forPicture &&
      other.numberedBands == numberedBands;

  @override
  int get hashCode => Object.hash(sideways, dark, nepali, isSelf, focusName,
      labelStyle, forPicture, numberedBands);
}

/// Measures the cards, asks [layoutTree] where they stand, and draws the lines
/// behind them from the same numbers: a line cannot miss its card.
class TreeCanvas extends MultiChildRenderObjectWidget {
  const TreeCanvas(
      {super.key,
      required this.root,
      required this.line,
      required List<TreeSlot> slots,
      this.sideways = false,
      this.accent = const Color(0x00000000),
      this.ringGround = const Color(0xFFFFFFFF),
      this.ringStroke = AppTheme.gold,
      this.gap = treeFaceGap,
      this.bandHead = treeBandLabelHeight,
      this.cardWidth = treeCardWidth,
      this.faces = const {},
      this.bandStyle,
      this.view,
      this.viewMatrix,
      this.viewport,
      this.lit})
      : super(children: slots);

  final TreeSpot root;
  final Color line, accent, ringGround, ringStroke;
  final double gap, bandHead, cardWidth;

  /// Face diameter for each slot id (so couple lines meet the face circles).
  final Map<String, double> faces;

  /// Left to right instead of top to bottom.
  final bool sideways;

  /// Optional live generation bands painted directly from the current plan.
  final TreeBandStyle? bandStyle;
  final Listenable? view;
  final Matrix4 Function()? viewMatrix;
  final Size Function()? viewport;

  /// The lines of the way being shown; the rest are faded. Null for none.
  final bool Function(TreeLine line)? lit;

  @override
  RenderTreeCanvas createRenderObject(BuildContext context) => RenderTreeCanvas(
      root,
      line,
      sideways,
      accent,
      ringGround,
      ringStroke,
      gap,
      bandHead,
      faces,
      bandStyle,
      view,
      viewMatrix,
      viewport,
      lit)
    ..cardWidth = cardWidth;

  @override
  void updateRenderObject(
          BuildContext context, RenderTreeCanvas renderObject) =>
      renderObject
        ..root = root
        ..line = line
        ..style(ringGround, ringStroke)
        ..layoutParams(gap, bandHead, faces)
        ..cardWidth = cardWidth
        ..bands(bandStyle, view, viewMatrix, viewport)
        ..way(sideways, accent, lit);
}

class RenderTreeCanvas extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SlotData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SlotData> {
  RenderTreeCanvas(
    this._root,
    this._line,
    this._sideways,
    this._accent,
    this._ringGround,
    this._ringStroke,
    this._gap,
    this._bandHead,
    this._faces,
    this._bandStyle,
    this._view,
    this._viewMatrix,
    this._viewport,
    this._lit,
  );

  bool _sideways;
  Color _accent, _ringGround, _ringStroke;
  double _gap, _bandHead;
  Map<String, double> _faces;
  TreeBandStyle? _bandStyle;
  Listenable? _view;
  Matrix4 Function()? _viewMatrix;
  Size Function()? _viewport;
  bool Function(TreeLine line)? _lit;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _view?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _view?.removeListener(markNeedsPaint);
    super.detach();
  }

  void bands(
    TreeBandStyle? style,
    Listenable? view,
    Matrix4 Function()? viewMatrix,
    Size Function()? viewport,
  ) {
    final viewChanged = view != _view;
    if (viewChanged && attached) {
      _view?.removeListener(markNeedsPaint);
    }
    final dirty = viewChanged || style != _bandStyle;
    _bandStyle = style;
    _view = view;
    _viewMatrix = viewMatrix;
    _viewport = viewport;
    if (viewChanged && attached) {
      _view?.addListener(markNeedsPaint);
    }
    if (dirty) markNeedsPaint();
  }

  void way(
      bool sideways, Color accent, bool Function(TreeLine line)? lit) {
    _sideways = sideways;
    _accent = accent;
    _lit = lit;
    markNeedsLayout();
  }

  void style(Color ringGround, Color ringStroke) {
    if (ringGround == _ringGround && ringStroke == _ringStroke) return;
    _ringGround = ringGround;
    _ringStroke = ringStroke;
    markNeedsPaint();
  }

  void layoutParams(double gap, double bandHead, Map<String, double> faces) {
    if (gap == _gap && bandHead == _bandHead && faces == _faces) return;
    _gap = gap;
    _bandHead = bandHead;
    _faces = faces;
    markNeedsLayout();
  }

  double _cardWidth = treeCardWidth;
  set cardWidth(double value) {
    if (value == _cardWidth) return;
    _cardWidth = value;
    markNeedsLayout();
  }

  TreeSpot _root;
  set root(TreeSpot value) {
    _root = value;
    markNeedsLayout();
  }

  Color _line;
  set line(Color value) {
    if (value == _line) return;
    _line = value;
    markNeedsPaint();
  }

  static const lineWidth = 2.0;

  /// Between a face slot and a pill/chip below it.
  static const _space = 12.0;

  TreePlan? _plan;
  TreePlan get plan => _plan!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SlotData) child.parentData = _SlotData();
  }

  @override
  void performLayout() {
    final heights = <String, List<double>>{};
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as _SlotData;
      child.layout(
          data.part == TreePart.card
              ? BoxConstraints.tightFor(width: _cardWidth)
              : BoxConstraints(maxWidth: _cardWidth + 8),
          parentUsesSize: true);
      final own = heights.putIfAbsent(data.id, () => [0, 0, 0]);
      own[data.part.index] +=
          child.size.height + (data.part == TreePart.card ? 0 : _space);
      child = data.nextSibling;
    }
    final plan = _plan = (_sideways ? layoutTreeSideways : layoutTree)(
      _root,
      {
        for (final MapEntry(key: id, value: [above, card, below])
            in heights.entries)
          id: TreeCell(
            card,
            above: above,
            below: below,
            face: _faces[id] ?? 0,
          ),
      },
      width: _cardWidth,
      gap: _gap,
      bandHead: _bandHead,
    );

    final under = <String, double>{};
    child = firstChild;
    while (child != null) {
      final data = child.parentData! as _SlotData;
      final card = plan.cards[data.id]!;
      switch (data.part) {
        case TreePart.card:
          // Tight, so what changes inside one card moves nothing else.
          child.layout(BoxConstraints.tight(card.size));
          data.offset = card.topLeft;
        case TreePart.above:
          data.offset = Offset(card.center.dx - child.size.width / 2,
              card.top - _space - child.size.height);
        case TreePart.below:
          final top = under[data.id] ?? card.bottom + _space;
          data.offset = Offset(card.center.dx - child.size.width / 2, top);
          under[data.id] = top + child.size.height + _space;
      }
      child = data.nextSibling;
    }
    size = constraints.constrain(plan.size);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final bandStyle = _bandStyle;
    TreeBandsPainter? bandsPainter;
    if (bandStyle != null && plan.bands.isNotEmpty) {
      final view = _viewMatrix?.call() ?? Matrix4.identity();
      final viewport = _viewport?.call() ?? size;
      bandsPainter = TreeBandsPainter(
        plan: plan,
        view: view,
        viewport: viewport,
        sideways: bandStyle.sideways,
        dark: bandStyle.dark,
        nepali: bandStyle.nepali,
        isSelf: bandStyle.isSelf,
        focusName: bandStyle.focusName,
        labelStyle: bandStyle.labelStyle,
        forPicture: bandStyle.forPicture,
        numberedBands: bandStyle.numberedBands,
        drawBands: true,
        drawLabels: false,
      );
      context.canvas
        ..save()
        ..translate(offset.dx, offset.dy);
      bandsPainter.paint(context.canvas, size);
      context.canvas.restore();
    }
    final cutouts = <Rect>[];
    if (bandsPainter != null) {
      cutouts.addAll(bandsPainter.labelRects(size));
    }
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as _SlotData;
      if (data.part != TreePart.card) {
        cutouts.add((data.offset & child.size).inflate(4));
      } else {
        final face = plan.cells[data.id]?.face ?? 0;
        if (face > 0) {
          final wordsTop = data.offset.dy + face + 2;
          final cardBottom = data.offset.dy + child.size.height;
          if (wordsTop < cardBottom) {
            cutouts.add(Rect.fromLTRB(
              data.offset.dx + 4,
              wordsTop,
              data.offset.dx + child.size.width - 4,
              cardBottom + 3,
            ));
          }
        }
      }
      child = data.nextSibling;
    }
    context.canvas
      ..save()
      ..translate(offset.dx, offset.dy);
    if (cutouts.isNotEmpty) {
      final visible = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size);
      for (final rect in cutouts) {
        visible.addRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(14)));
      }
      context.canvas.clipPath(visible);
    }
    final lit = _lit;
    paintTreeLines(
      context.canvas,
      lit == null ? plan.lines : plan.lines.where((line) => !lit(line)),
      color: lit == null ? _line : _line.withValues(alpha: .25),
      width: lineWidth,
      plan: plan,
      rings: lit == null
          ? plan.rings
          : plan.rings.where((r) => !_ringLit(r, lit, plan)),
      ringGround: _ringGround,
      ringStroke: lit == null ? _ringStroke : _ringStroke.withValues(alpha: .25),
    );
    if (lit != null) {
      paintTreeLines(
        context.canvas,
        plan.lines.where(lit),
        color: _accent,
        width: lineWidth * 1.8,
        plan: plan,
        rings: plan.rings.where((r) => _ringLit(r, lit, plan)),
        ringGround: _ringGround,
        ringStroke: _accent,
      );
    }
    context.canvas.restore();
    // Draw short connecting stems from each person to their folded/more pills
    // so it is clear whose family a "+N people" pill belongs to.
    final stemPaint = Paint()
      ..color = lit == null ? _line : _line.withValues(alpha: .25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = lineWidth
      ..strokeCap = StrokeCap.round;
    final belowById = <String, List<Rect>>{};
    final aboveById = <String, List<Rect>>{};
    child = firstChild;
    while (child != null) {
      final data = child.parentData! as _SlotData;
      if (data.part == TreePart.below) {
        belowById.putIfAbsent(data.id, () => []).add(data.offset & child.size);
      } else if (data.part == TreePart.above) {
        aboveById.putIfAbsent(data.id, () => []).add(data.offset & child.size);
      }
      child = data.nextSibling;
    }
    context.canvas
      ..save()
      ..translate(offset.dx, offset.dy);
    const pillInset = 5.0; // Matches visual 38px pill inside 48px tap target.
    for (final entry in belowById.entries) {
      final card = plan.cards[entry.key];
      if (card == null) continue;
      final actual = plan.cells[entry.key]?.card ?? card.height;
      final rects = entry.value..sort((a, b) => a.top.compareTo(b.top));
      var fromY = math.min(card.bottom, card.top + actual + 6);
      for (final rect in rects) {
        final toY = rect.top + pillInset;
        if (toY > fromY) {
          context.canvas.drawLine(
            Offset(card.center.dx, fromY),
            Offset(card.center.dx, toY),
            stemPaint,
          );
        }
        fromY = rect.bottom - pillInset;
      }
    }
    for (final entry in aboveById.entries) {
      final card = plan.cards[entry.key];
      if (card == null) continue;
      final rects = entry.value..sort((a, b) => b.top.compareTo(a.top));
      var toY = card.top - 2;
      for (final rect in rects) {
        final fromY = rect.bottom - pillInset;
        if (toY > fromY) {
          context.canvas.drawLine(
            Offset(card.center.dx, fromY),
            Offset(card.center.dx, toY),
            stemPaint,
          );
        }
        toY = rect.top + pillInset;
      }
    }
    context.canvas.restore();
    if (bandStyle != null && plan.bands.isNotEmpty) {
      context.canvas
        ..save()
        ..translate(offset.dx, offset.dy);
      TreeBandsPainter(
        plan: plan,
        view: _viewMatrix?.call() ?? Matrix4.identity(),
        viewport: _viewport?.call() ?? size,
        sideways: bandStyle.sideways,
        dark: bandStyle.dark,
        nepali: bandStyle.nepali,
        isSelf: bandStyle.isSelf,
        focusName: bandStyle.focusName,
        labelStyle: bandStyle.labelStyle,
        forPicture: bandStyle.forPicture,
        numberedBands: bandStyle.numberedBands,
        drawBands: false,
        drawLabels: true,
      ).paint(context.canvas, size);
      context.canvas.restore();
    }
    defaultPaint(context, offset);
  }

  static bool _ringLit(
      TreeCoupleRing r, bool Function(TreeLine line) lit, TreePlan plan) =>
      plan.lines.any((l) =>
          l.kind == TreeLineKind.couple &&
          l.from.length == 1 &&
          l.from.single == r.a &&
          l.to == r.b &&
          lit(l));

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// Lines with soft corners; dotted where not confirmed yet.
/// When [plan] is given, horizontal couple lines extend inward to touch the
/// round face circles and gold [rings] are drawn on top of couple midpoints.
void paintTreeLines(
  Canvas canvas,
  Iterable<TreeLine> lines, {
  required Color color,
  required double width,
  TreePlan? plan,
  Iterable<TreeCoupleRing> rings = const [],
  Color ringGround = const Color(0xFFFFFFFF),
  Color? ringStroke,
  double ringRadius = 6.0,
}) {
  final solid = Path(), dots = Path();
  for (var line in lines) {
    if (plan != null) {
      if (line.kind == TreeLineKind.couple &&
          line.points.length == 2 &&
          (line.points[0].dy - line.points[1].dy).abs() < .5) {
        line = _touchFaces(line, plan);
      } else if (line.kind == TreeLineKind.descent &&
          line.points.length >= 2 &&
          _leavesSideways(line, plan)) {
        line = touchFacesSideways(line, plan);
      } else if (line.kind == TreeLineKind.descent &&
          line.from.length == 1 &&
          line.points.length >= 2) {
        line = _touchBottomWords(line, plan);
      }
    }
    final path = _rounded(line.points);
    if (line.waiting) {
      for (final part in path.computeMetrics()) {
        for (var at = 0.0; at < part.length; at += 8) {
          dots.addPath(part.extractPath(at, math.min(at + 3, part.length)), Offset.zero);
        }
      }
    } else {
      solid.addPath(path, Offset.zero);
    }
  }
  final pen = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  canvas
    ..drawPath(solid, pen)
    ..drawPath(dots, pen);
  if (rings.isNotEmpty) {
    final fill = Paint()
      ..color = ringGround
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = ringStroke ?? color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    for (final ring in rings) {
      canvas
        ..drawCircle(ring.center, ringRadius, fill)
        ..drawCircle(ring.center, ringRadius, stroke);
    }
  }
}

/// Extends an adjacent horizontal couple line inward from the slot edges to
/// the edges of the round faces centered inside those slots. Endpoints sitting
/// on a split couple ring are left untouched.
TreeLine _touchFaces(TreeLine line, TreePlan plan) {
  final a = plan.cards[line.from.single];
  final b = plan.cards[line.to];
  final fa = plan.cells[line.from.single]?.face ?? 0;
  final fb = plan.cells[line.to]?.face ?? 0;
  if (a == null || b == null || fa <= 0 || fb <= 0) return line;
  final p0 = line.points[0], p1 = line.points[1];
  final right = p1.dx >= p0.dx;
  final padA = (a.width - fa) / 2;
  final padB = (b.width - fb) / 2;
  final p0OnEdge = (p0.dx - a.left).abs() < 1 || (p0.dx - a.right).abs() < 1;
  final p1OnEdge = (p1.dx - b.left).abs() < 1 || (p1.dx - b.right).abs() < 1;
  return TreeLine(
    line.kind,
    line.from,
    line.to,
    [
      p0OnEdge ? Offset(right ? p0.dx - padA : p0.dx + padA, p0.dy) : p0,
      p1OnEdge ? Offset(right ? p1.dx + padB : p1.dx - padB, p1.dy) : p1,
    ],
    waiting: line.waiting,
  );
}

bool _onSide(Offset at, Offset next, Rect? card) =>
    card != null &&
    (at.dy - next.dy).abs() < .5 &&
    ((at.dx - card.left).abs() < 1 || (at.dx - card.right).abs() < 1);

Rect? _parentCard(TreeLine line, TreePlan plan) =>
    line.from.length == 1 ? plan.cards[line.from.single] : null;

bool _leavesSideways(TreeLine line, TreePlan plan) =>
    _onSide(line.points.first, line.points[1], _parentCard(line, plan)) ||
    _onSide(line.points.last, line.points[line.points.length - 2],
        plan.cards[line.to]);

/// In the sideways tree a line to a child runs from the middle of one round
/// face to the middle of the next, not from card edge to card edge, which left
/// it hanging in the air beside the words. An end on a couple ring stays.
@visibleForTesting
TreeLine touchFacesSideways(TreeLine line, TreePlan plan) {
  Offset? face(Offset at, Offset next, String id) {
    final card = plan.cards[id];
    final size = plan.cells[id]?.face ?? 0;
    if (size <= 0 || !_onSide(at, next, card)) return null;
    final onLeft = (at.dx - card!.left).abs() < 1;
    return Offset(card.center.dx + (onLeft ? -size : size) / 2,
        card.top + size / 2);
  }

  final points = line.points;
  final first = line.from.length == 1
      ? face(points.first, points[1], line.from.single)
      : null;
  final last = face(points.last, points[points.length - 2], line.to);
  if (first == null && last == null) return line;
  final start = first ?? points.first, end = last ?? points.last;
  final List<Offset> path;
  if (points.length >= 4) {
    path = [
      start,
      Offset(points[1].dx, start.dy),
      ...points.sublist(2, points.length - 2),
      Offset(points[points.length - 2].dx, end.dy),
      end,
    ];
  } else {
    // It ran straight across; the faces may now stand at two heights.
    final middle = (points.first.dx + points.last.dx) / 2;
    path = [start, Offset(middle, start.dy), Offset(middle, end.dy), end];
  }
  // No piece without length: a corner needs two directions.
  final clean = <Offset>[path.first];
  for (final at in path.skip(1)) {
    if ((at - clean.last).distance > .5) clean.add(at);
  }
  return TreeLine(line.kind, line.from, line.to, clean, waiting: line.waiting);
}

@visibleForTesting
TreeLine touchBottomWordsForTest(TreeLine line, TreePlan plan) =>
    _touchBottomWords(line, plan);

/// Extends a single-parent vertical descent line up from the row's bottom edge
/// to right below that person's own words when a taller neighbour (such as an
/// "In memory" or "You" badge) stretched the row height.
TreeLine _touchBottomWords(TreeLine line, TreePlan plan) {
  final from = plan.cards[line.from.single];
  final actual = plan.cells[line.from.single]?.card ?? 0;
  if (from == null || actual <= 0 || actual >= from.height - 1) return line;
  final p0 = line.points.first;
  final p1 = line.points[1];
  // Only top-to-bottom descent lines leaving the bottom center of a card.
  if ((p0.dy - from.bottom).abs() > 1 || (p0.dx - p1.dx).abs() > 1) {
    return line;
  }
  final wordsBottom = math.min(from.bottom, from.top + actual + 6);
  if (wordsBottom >= p0.dy) return line;
  return TreeLine(
    line.kind,
    line.from,
    line.to,
    [Offset(p0.dx, wordsBottom), ...line.points.skip(1)],
    waiting: line.waiting,
  );
}

Path _rounded(List<Offset> points) {
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  for (var i = 1; i < points.length - 1; i++) {
    final at = points[i];
    final before = points[i - 1] - at, after = points[i + 1] - at;
    final round =
        math.min(10.0, math.min(before.distance, after.distance) / 2);
    final from = at + before / before.distance * round;
    final to = at + after / after.distance * round;
    path
      ..lineTo(from.dx, from.dy)
      ..quadraticBezierTo(at.dx, at.dy, to.dx, to.dy);
  }
  return path..lineTo(points.last.dx, points.last.dy);
}

/// Whether both ends of [line] are on the way being shown.
bool treeLineLit(
        TreeLine line, Set<String>? way, Map<String, TreePerson> people) =>
    way != null &&
    !line.waiting &&
    way.contains(people[line.to]?.personId) &&
    line.from.any((id) => way.contains(people[id]?.personId));

/// A soft fade and a small arrow on a side of the screen, only while somebody's
/// card is beyond it. Taps and drags go through.
class TreeEdges extends StatelessWidget {
  const TreeEdges({super.key, required this.view, required this.plan});

  final TransformationController view;

  /// The drawing as it stands, null before it has a size.
  final TreePlan? Function() plan;

  static const _fade = 36.0;

  @override
  Widget build(BuildContext context) => IgnorePointer(
          child: ExcludeSemantics(
              child: LayoutBuilder(
        builder: (context, box) => ValueListenableBuilder<Matrix4>(
          valueListenable: view,
          builder: (context, now, _) {
            final cards = plan()?.cards.values;
            if (cards == null || cards.isEmpty) return const SizedBox.expand();
            final scale = now.getMaxScaleOnAxis();
            final move = now.getTranslation().x;
            final left = cards.map((card) => card.left).reduce(math.min);
            final right = cards.map((card) => card.right).reduce(math.max);
            return Stack(fit: StackFit.expand, children: [
              if (move + left * scale < -1) _side(context, onLeft: true),
              if (move + right * scale > box.maxWidth + 1)
                _side(context, onLeft: false),
            ]);
          },
        ),
      )));

  Widget _side(BuildContext context, {required bool onLeft}) {
    final colors = context.colors;
    return Positioned(
      key: ValueKey(onLeft ? 'tree-more-left' : 'tree-more-right'),
      top: 0,
      bottom: 0,
      left: onLeft ? 0 : null,
      right: onLeft ? null : 0,
      width: _fade,
      child: DecoratedBox(
        decoration: BoxDecoration(
            gradient: LinearGradient(
                begin: onLeft ? Alignment.centerLeft : Alignment.centerRight,
                end: onLeft ? Alignment.centerRight : Alignment.centerLeft,
                colors: [
              colors.background,
              colors.background.withValues(alpha: 0),
            ])),
      ),
    );
  }
}

/// A round face with the name and short relation word under it, no box.
class TreePerson extends StatelessWidget {
  const TreePerson({
    super.key,
    required this.name,
    required this.avatar,
    required this.semanticsLabel,
    required this.tapKey,
    required this.onTap,
    this.lines = const [],
    this.you,
    this.memory,
    this.focus = false,
    this.waiting = false,
    this.stacked = true,
    this.personId = '',
    this.branch,
    this.faceSize = 60,
    this.isAddPlace = false,
  });

  final String personId;

  /// The family branch, only when the server names one.
  final String? branch;

  final String name;

  /// The face itself, a photo or initials, [faceSize] wide.
  final Widget avatar;

  /// Relation and status, already in the chosen language.
  final List<String> lines;

  /// The word "You" on the reader's own card, "In memory" where recorded.
  final String? you, memory;
  final bool focus;

  /// Not in the tree yet: soft face without a shadow.
  final bool waiting;

  /// Kept for compatibility with earlier callers; round faces are always stacked.
  final bool stacked;

  /// Dotted circle with a plus for an empty closest-family spot.
  final bool isAddPlace;

  final double faceSize;
  final String semanticsLabel;
  final Key tapKey;
  final VoidCallback onTap;

  static const face = 60.0, nameSize = 14.5;

  TreePerson asStacked() => this;

  /// The words of a pill under the name, and of the quiet lines.
  static const _pillWords =
          TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w600),
      _lineWords = TextStyle(fontSize: 13);

  /// One width for all the cards of a drawing: wide enough, with large letters,
  /// for every name on two lines and every other word whole. [pill] is the
  /// word of a button above or below a card.
  static double cardWidthFor(
      BuildContext context, Iterable<TreePerson> cards, String pill) {
    final scaler = MediaQuery.textScalerOf(context);
    if (!treeLargeWords(scaler)) return treeCardWidth;
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    final seen = <(String, TextStyle), double>{};
    var need = _wide(pill, base.merge(_pillWords), scaler) + 14;
    void word(String text, TextStyle style, [double beside = 0]) {
      for (final one in _words(text)) {
        need = math.max(need,
            (seen[(one, style)] ??= _wide(one, style, scaler)) + beside);
      }
    }

    for (final card in cards) {
      if (need >= treeCardWidthMost) break;
      final name = base.merge(card._nameStyle(context));
      if (card.isAddPlace) {
        word(card.name, name);
      } else {
        need = math.max(need, _twoLines(card.name, name, scaler, seen));
      }
      for (final line in card.lines) {
        word(line, base.merge(_lineWords));
      }
      for (final under in [card.you, card.memory]) {
        if (under != null) word(under, base.merge(_pillWords), 20);
      }
    }
    return (need + 2).ceilToDouble().clamp(treeCardWidth, treeCardWidthMost);
  }

  TextStyle _nameStyle(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return TextStyle(
      fontSize: nameSize,
      height: context.usesNepali ? 1.3 : 1.15,
      fontWeight: isAddPlace
          ? FontWeight.w500
          : (focus || you != null ? FontWeight.w700 : FontWeight.w600),
      color: isAddPlace
          ? (dark ? const Color(0xFFD9B56B) : const Color(0xFF8A6420))
          : (waiting ? colors.muted : colors.text),
    );
  }

  /// Round faces always keep their name cleanly underneath.
  bool needsStack(BuildContext context) => true;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final nameStyle = _nameStyle(context);
    final isYou = you != null;
    final scaler = MediaQuery.textScalerOf(context);
    final base = DefaultTextStyle.of(context).style;
    // [room] is the card's width, known only where the letters are large.
    Widget wordsIn(double room) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          name,
          textAlign: TextAlign.center,
          // The layout measures the card, so a long name stands whole and no
          // two people meet. With very large words two lines stay, or a family
          // would no longer fit on the screen it opens on.
          maxLines: isAddPlace ? null : (treeLargeWords(scaler) ? 2 : 4),
          overflow: isAddPlace ? TextOverflow.visible : TextOverflow.ellipsis,
          style: nameStyle,
          textScaler: treeWholeWords(name, base.merge(nameStyle), scaler, room),
        ),
        for (final line in lines)
          Text(
            line.replaceAll('/', '/\u200B'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: context.usesNepali ? 1.25 : 1.2,
              color: colors.muted,
            ),
            textScaler:
                treeWholeWords(line, base.merge(_lineWords), scaler, room),
          ),
        if (isYou)
          _pill(you!, colors.accent, colors.background,
              treeWholeWords(you!, base.merge(_pillWords), scaler, room - 20)),
        if (memory != null)
          _pill(memory!, colors.field, colors.muted,
              treeWholeWords(memory!, base.merge(_pillWords), scaler, room - 20)),
      ],
    );
    final words = treeLargeWords(scaler)
        ? LayoutBuilder(builder: (_, box) => wordsIn(box.maxWidth))
        : wordsIn(double.infinity);

    final Widget faceWidget;
    if (isAddPlace) {
      faceWidget = SizedBox(
        width: faceSize,
        height: faceSize,
        child: CustomPaint(
          painter: _DottedCirclePainter(
            fill: dark ? const Color(0xFF241C16) : const Color(0xFFFFFBF5),
            stroke: dark ? const Color(0xFFD9B56B) : const Color(0xFFC39A4A),
          ),
          child: Center(
            child: AppIcon(
              AppGlyph.plus,
              size: faceSize * 0.4,
              color: dark ? const Color(0xFFD9B56B) : const Color(0xFF9A7429),
            ),
          ),
        ),
      );
    } else if (isYou) {
      // Red ring with a crisp gap around "You" — nested circles avoid Border.all.
      faceWidget = DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colors.accent,
          boxShadow: [
            BoxShadow(
              color: colors.shadow.withValues(alpha: dark ? .35 : .14),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(2.5),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.background,
            ),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: SizedBox(
                width: math.max(40, faceSize - 11),
                height: math.max(40, faceSize - 11),
                child: FittedBox(child: avatar),
              ),
            ),
          ),
        ),
      );
    } else {
      faceWidget = DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            if (!waiting)
              BoxShadow(
                color: colors.shadow.withValues(alpha: dark ? .32 : .14),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
          ],
        ),
        child: SizedBox(
          width: faceSize,
          height: faceSize,
          child: FittedBox(child: avatar),
        ),
      );
    }

    return Semantics(
      button: true,
      label: semanticsLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: tapKey,
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                faceWidget,
                const SizedBox(height: 4),
                words,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pill(String word, Color ground, Color ink, TextScaler? scaler) =>
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: ground, borderRadius: BorderRadius.circular(10)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
            child: Text(word,
                textAlign: TextAlign.center,
                textScaler: scaler,
                style: _pillWords.copyWith(color: ink)),
          ),
        ),
      );
}

class _DottedCirclePainter extends CustomPainter {
  const _DottedCirclePainter({required this.fill, required this.stroke});

  final Color fill, stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 1;
    canvas.drawCircle(center, radius, Paint()..color = fill);
    final path = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    final dashes = Path();
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 7.5) {
        dashes.addPath(
            metric.extractPath(d, math.min(d + 4, metric.length)), Offset.zero);
      }
    }
    canvas.drawPath(
      dashes,
      Paint()
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_DottedCirclePainter old) =>
      old.fill != fill || old.stroke != stroke;
}

/// Paints soft rounded generation bands and readable gold labels behind the tree.
/// Bands are painted directly on the canvas so even 10,000-person trees stay fast.
class TreeBandsPainter extends CustomPainter {
  TreeBandsPainter({
    required this.plan,
    required this.view,
    required this.viewport,
    required this.sideways,
    required this.dark,
    required this.nepali,
    required this.isSelf,
    required this.focusName,
    this.labelStyle,
    this.forPicture = false,
    this.numberedBands = false,
    this.drawBands = true,
    this.drawLabels = true,
  });

  final TreePlan plan;
  final Matrix4 view;
  final Size viewport;
  final bool sideways,
      dark,
      nepali,
      isSelf,
      forPicture,
      numberedBands,
      drawBands,
      drawLabels;
  final String focusName;
  final TextStyle? labelStyle;

  String _textForBand(int index, TreeBand band) => numberedBands
      ? neutralGenerationBandLabel(index + 1, nepali: nepali)
      : generationBandLabel(
          band.delta,
          nepali: nepali,
          isSelf: isSelf,
          focusName: focusName,
        );

  /// Finds x-intervals on `[yTop, yBottom]` crossed by any tree line segment.
  List<(double, double)> _crossedX(double yTop, double yBottom, double padX) {
    final blocked = <(double, double)>[];
    for (final line in plan.lines) {
      final pts = line.points;
      for (var i = 0; i < pts.length - 1; i++) {
        final a = pts[i];
        final b = pts[i + 1];
        final segTop = math.min(a.dy, b.dy);
        final segBot = math.max(a.dy, b.dy);
        if (segBot < yTop || segTop > yBottom) continue;
        final segLeft = math.min(a.dx, b.dx) - padX;
        final segRight = math.max(a.dx, b.dx) + padX;
        blocked.add((segLeft, segRight));
      }
    }
    if (blocked.isEmpty) return blocked;
    blocked.sort((a, b) => a.$1.compareTo(b.$1));
    final merged = <(double, double)>[blocked.first];
    for (final cur in blocked.skip(1)) {
      final prev = merged.last;
      if (cur.$1 <= prev.$2) {
        merged[merged.length - 1] = (prev.$1, math.max(prev.$2, cur.$2));
      } else {
        merged.add(cur);
      }
    }
    return merged;
  }

  /// Picks an x origin for a label inside `[minX, maxX]` that avoids crossing
  /// any line segment when possible (preferring right-aligned, then left-aligned,
  /// then the widest clear gap). Falls back to right-aligned (which gets a solid
  /// band-colour patch and line cutout).
  double _placeLabelX({
    required double minX,
    required double maxX,
    required double width,
    required double yTop,
    required double yBottom,
  }) {
    final maxLeft = math.max(minX, maxX - width);
    final blocked = _crossedX(yTop, yBottom, 6.0);
    bool isClear(double x) {
      final right = x + width;
      for (final (bL, bR) in blocked) {
        if (x < bR && right > bL) return false;
      }
      return true;
    }

    if (isClear(maxLeft)) return maxLeft;
    if (isClear(minX)) return minX;

    var cursor = minX;
    double? bestX;
    var bestGap = -1.0;
    for (final (bL, bR) in blocked) {
      if (bL > cursor) {
        final gapEnd = math.min(bL, maxX);
        final gap = gapEnd - cursor;
        if (gap >= width && gap > bestGap) {
          bestGap = gap;
          // Prefer closer to the right side of the clear gap.
          bestX = gapEnd - width;
        }
      }
      cursor = math.max(cursor, bR);
    }
    if (cursor < maxX) {
      final gap = maxX - cursor;
      if (gap >= width && gap > bestGap) {
        bestX = maxX - width;
      }
    }
    return bestX ?? maxLeft;
  }

  TextPainter _layoutLabel(String text, Color ink, double fontSize) {
    final base = labelStyle ?? AppTheme.editorial;
    return TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
      text: TextSpan(
        text: text,
        style: base.copyWith(
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: ink,
          height: 1.2,
        ),
      ),
    )..layout();
  }

  double _labelFontSize(double scale, TreeBand band) {
    if (forPicture) return 13.0;
    // Larger with the phone's letters, as the room left for it is.
    final least = 13.0 * plan.labelScale;
    final desired = (least / scale).clamp(least, 56.0);
    if (sideways) return desired;
    final bandCap = math.max(least, (band.end - band.start) * 0.4);
    return math.min(desired, bandCap);
  }

  double _viewScale() {
    if (forPicture) return 1.0;
    final s = view.storage;
    return math.sqrt(s[0] * s[0] + s[1] * s[1]).clamp(0.01, 4.0);
  }

  /// Exact padded rects where band labels sit, so lines can be clipped around them.
  List<Rect> labelRects(Size size) {
    if (plan.bands.isEmpty) return const [];
    final scale = _viewScale();
    final seen = forPicture
        ? (Offset.zero & size)
        : MatrixUtils.inverseTransformRect(view, Offset.zero & viewport);
    const pad = 10.0;
    final out = <Rect>[];
    for (var i = 0; i < plan.bands.length; i++) {
      final band = plan.bands[i];
      final tones = generationBandColors(band.delta, dark: dark);
      final labelText = _textForBand(i, band);
      final painter =
          _layoutLabel(labelText, Color(tones.label), _labelFontSize(scale, band));
      if (sideways) {
        final top = math.min(pad, seen.top + pad);
        final bottom = math.max(size.height - pad, seen.bottom - pad);
        final rect = Rect.fromLTRB(band.start, top, band.end, bottom);
        final labelTop = (seen.top + 8).clamp(rect.top + 4, rect.bottom - 24);
        final x = math.max(rect.left + 8, rect.right - 8 - painter.width);
        out.add(Rect.fromLTWH(
            x - 6, labelTop - 2, painter.width + 12, painter.height + 4));
      } else {
        final left = math.min(pad, seen.left + pad);
        final right = math.max(size.width - pad, seen.right - pad);
        final rect = Rect.fromLTRB(left, band.start, right, band.end);
        final labelTop = rect.top + 7;
        final visibleRight = forPicture
            ? rect.right - 14
            : math.min(rect.right - 14, seen.right - 14);
        final visibleLeft =
            forPicture ? rect.left + 14 : math.max(rect.left + 14, seen.left + 14);
        final x = _placeLabelX(
          minX: visibleLeft,
          maxX: math.max(visibleLeft + painter.width, visibleRight),
          width: painter.width,
          yTop: labelTop - 2,
          yBottom: labelTop + painter.height + 2,
        );
        out.add(Rect.fromLTWH(
            x - 6, labelTop - 2, painter.width + 12, painter.height + 4));
      }
      painter.dispose();
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (plan.bands.isEmpty) return;
    final scale = _viewScale();
    final seen = forPicture
        ? (Offset.zero & size)
        : MatrixUtils.inverseTransformRect(view, Offset.zero & viewport);
    const pad = 10.0;
    final radius = Radius.circular(sideways ? 20 : 24);
    for (var i = 0; i < plan.bands.length; i++) {
      final band = plan.bands[i];
      final labelFontSize = _labelFontSize(scale, band);
      final tones = generationBandColors(band.delta, dark: dark);
      final bg = Color(tones.bg);
      final labelColor = Color(tones.label);
      final labelText = _textForBand(i, band);
      if (sideways) {
        final top = math.min(pad, seen.top + pad);
        final bottom = math.max(size.height - pad, seen.bottom - pad);
        final rect = Rect.fromLTRB(band.start, top, band.end, bottom);
        if (drawBands) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, radius),
            Paint()..color = bg,
          );
        }
        if (drawLabels) {
          final painter = _layoutLabel(labelText, labelColor, labelFontSize);
          final labelTop = (seen.top + 8).clamp(rect.top + 4, rect.bottom - 24);
          final x = math.max(rect.left + 8, rect.right - 8 - painter.width);
          _paintLabelAt(canvas, painter, bg, x: x, top: labelTop);
          painter.dispose();
        }
      } else {
        final left = math.min(pad, seen.left + pad);
        final right = math.max(size.width - pad, seen.right - pad);
        final rect = Rect.fromLTRB(left, band.start, right, band.end);
        if (drawBands) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, radius),
            Paint()..color = bg,
          );
        }
        if (drawLabels) {
          final painter = _layoutLabel(labelText, labelColor, labelFontSize);
          final labelTop = rect.top + 7;
          final visibleRight = forPicture
              ? rect.right - 14
              : math.min(rect.right - 14, seen.right - 14);
          final visibleLeft = forPicture
              ? rect.left + 14
              : math.max(rect.left + 14, seen.left + 14);
          final x = _placeLabelX(
            minX: visibleLeft,
            maxX: math.max(visibleLeft + painter.width, visibleRight),
            width: painter.width,
            yTop: labelTop - 2,
            yBottom: labelTop + painter.height + 2,
          );
          _paintLabelAt(canvas, painter, bg, x: x, top: labelTop);
          painter.dispose();
        }
      }
    }
  }

  void _paintLabelAt(
    Canvas canvas,
    TextPainter painter,
    Color bg, {
    required double x,
    required double top,
  }) {
    // Solid patch of the band colour so no line ever crosses behind the letters.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x - 6, top - 2, painter.width + 12, painter.height + 4),
        const Radius.circular(6),
      ),
      Paint()..color = bg,
    );
    painter.paint(canvas, Offset(x, top));
  }

  @override
  bool shouldRepaint(TreeBandsPainter old) =>
      old.plan != plan ||
      old.view != view ||
      old.viewport != viewport ||
      old.sideways != sideways ||
      old.dark != dark ||
      old.nepali != nepali ||
      old.isSelf != isSelf ||
      old.focusName != focusName ||
      old.labelStyle != labelStyle ||
      old.forPicture != forPicture ||
      old.numberedBands != numberedBands ||
      old.drawBands != drawBands ||
      old.drawLabels != drawLabels;
}
