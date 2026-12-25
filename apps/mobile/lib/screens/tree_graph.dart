import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import 'tree_layout.dart';

/// Every card is as wide, whatever is on it.
const treeCardWidth = 166.0;

/// The thin gold of the lines.
Color treeGold(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFB3935A)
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

/// Measures the cards, asks [layoutTree] where they stand, and draws the lines
/// behind them from the same numbers: a line cannot miss its card.
class TreeCanvas extends MultiChildRenderObjectWidget {
  const TreeCanvas(
      {super.key,
      required this.root,
      required this.line,
      required List<TreeSlot> slots})
      : super(children: slots);

  final TreeSpot root;
  final Color line;

  @override
  RenderTreeCanvas createRenderObject(BuildContext context) =>
      RenderTreeCanvas(root, line);

  @override
  void updateRenderObject(
          BuildContext context, RenderTreeCanvas renderObject) =>
      renderObject
        ..root = root
        ..line = line;
}

class RenderTreeCanvas extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SlotData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SlotData> {
  RenderTreeCanvas(this._root, this._line);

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

  /// Between a card and its button.
  static const _space = 8.0;

  TreePlan? _plan;
  TreePlan get plan => _plan!;
  Path _solid = Path(), _dots = Path();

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
              ? const BoxConstraints.tightFor(width: treeCardWidth)
              : const BoxConstraints(maxWidth: treeCardWidth),
          parentUsesSize: true);
      final own = heights.putIfAbsent(data.id, () => [0, 0, 0]);
      own[data.part.index] +=
          child.size.height + (data.part == TreePart.card ? 0 : _space);
      child = data.nextSibling;
    }
    final plan = _plan = layoutTree(
        _root,
        {
          for (final MapEntry(key: id, value: [above, card, below])
              in heights.entries)
            id: TreeCell(card, above: above, below: below),
        },
        width: treeCardWidth);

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
    _solid = Path();
    _dots = Path();
    for (final line in plan.lines) {
      final path = _rounded(line.points);
      if (line.waiting) {
        for (final part in path.computeMetrics()) {
          for (var at = 0.0; at < part.length; at += 8) {
            _dots.addPath(part.extractPath(at, at + 2.5), Offset.zero);
          }
        }
      } else {
        _solid.addPath(path, Offset.zero);
      }
    }
    size = constraints.constrain(plan.size);
  }

  static Path _rounded(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final at = points[i];
      final before = points[i - 1] - at, after = points[i + 1] - at;
      final round = math.min(
          10.0, math.min(before.distance, after.distance) / 2);
      final from = at + before / before.distance * round;
      final to = at + after / after.distance * round;
      path
        ..lineTo(from.dx, from.dy)
        ..quadraticBezierTo(at.dx, at.dy, to.dx, to.dy);
    }
    return path..lineTo(points.last.dx, points.last.dy);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final pen = Paint()
      ..color = _line
      ..style = PaintingStyle.stroke
      ..strokeWidth = lineWidth;
    context.canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..drawPath(_solid, pen)
      ..drawPath(_dots, pen..strokeCap = StrokeCap.round)
      ..restore();
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// A soft card with a face, the name and short lines beside it.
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
  });

  final String name;

  /// The face itself, a photo or initials, [face] wide.
  final Widget avatar;

  /// Relation and status, already in the chosen language.
  final List<String> lines;

  /// The word "You" on the reader's own card, "In memory" where recorded.
  final String? you, memory;
  final bool focus;

  /// Not in the tree yet: a flat card without a shadow.
  final bool waiting;
  final String semanticsLabel;
  final Key tapKey;
  final VoidCallback onTap;

  static const face = 48.0, nameSize = 17.0;
  static const _side = 10.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final nameStyle = TextStyle(
        fontSize: nameSize,
        height: context.usesNepali ? 1.35 : 1.25,
        fontWeight: focus ? FontWeight.w700 : FontWeight.w600,
        color: colors.text);
    final stacked = !_fitsBeside(context, nameStyle);
    final align = stacked ? TextAlign.center : TextAlign.start;
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          stacked ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(name,
            textAlign: align,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: nameStyle),
        for (final line in lines)
          Text(line.replaceAll('/', '/\u200B'),
              textAlign: align,
              style: TextStyle(
                  fontSize: 15, height: 1.3, color: colors.muted)),
        if (you != null)
          _pill(you!, dark ? colors.background : colors.surface, colors.accent),
        if (memory != null) _pill(memory!, colors.field, colors.muted),
      ],
    );
    final radius = BorderRadius.circular(22);
    return Semantics(
      button: true,
      label: semanticsLabel,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          color: waiting
              ? colors.field
              : you != null
                  ? (dark ? const Color(0xFF4A222B) : const Color(0xFFFAE6E9))
                  : colors.stone,
          boxShadow: [
            if (!waiting)
              BoxShadow(
                  color: colors.shadow.withValues(alpha: dark ? .35 : .09),
                  blurRadius: 12,
                  offset: const Offset(0, 3)),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: tapKey,
            borderRadius: radius,
            onTap: onTap,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: _side, vertical: 12),
              child: stacked
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [avatar, const SizedBox(height: 6), words])
                  : Row(children: [
                      avatar,
                      const SizedBox(width: _side),
                      Expanded(child: words),
                    ]),
            ),
          ),
        ),
      ),
    );
  }

  /// Large words, or one very long name, go under the face instead of being
  /// broken in the middle.
  bool _fitsBeside(BuildContext context, TextStyle style) {
    const room = treeCardWidth - face - 3 * _side;
    final painter = TextPainter(
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        text: TextSpan(
            style: DefaultTextStyle.of(context).style.merge(style),
            text: name.trim().replaceAll(RegExp(r'\s+'), '\n')))
      ..layout();
    final fits = painter.width <= room &&
        MediaQuery.textScalerOf(context).scale(10) <= 12;
    painter.dispose();
    return fits;
  }

  Widget _pill(String word, Color ground, Color ink) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: ground, borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
            child: Text(word,
                style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                    color: ink)),
          ),
        ),
      );
}
