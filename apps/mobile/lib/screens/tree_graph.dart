import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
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
      required List<TreeSlot> slots,
      this.sideways = false,
      this.accent = const Color(0x00000000),
      this.lit})
      : super(children: slots);

  final TreeSpot root;
  final Color line, accent;

  /// Left to right instead of top to bottom.
  final bool sideways;

  /// The lines of the way being shown; the rest are faded. Null for none.
  final bool Function(TreeLine line)? lit;

  @override
  RenderTreeCanvas createRenderObject(BuildContext context) =>
      RenderTreeCanvas(root, line, sideways, accent, lit);

  @override
  void updateRenderObject(
          BuildContext context, RenderTreeCanvas renderObject) =>
      renderObject
        ..root = root
        ..line = line
        ..way(sideways, accent, lit);
}

class RenderTreeCanvas extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SlotData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SlotData> {
  RenderTreeCanvas(
      this._root, this._line, this._sideways, this._accent, this._lit);

  bool _sideways;
  Color _accent;
  bool Function(TreeLine line)? _lit;
  void way(
      bool sideways, Color accent, bool Function(TreeLine line)? lit) {
    _sideways = sideways;
    _accent = accent;
    _lit = lit;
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

  /// Between a card and its button.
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
              ? const BoxConstraints.tightFor(width: treeCardWidth)
              : const BoxConstraints(maxWidth: treeCardWidth),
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
    size = constraints.constrain(plan.size);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final cutouts = <Rect>[];
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as _SlotData;
      if (data.part != TreePart.card) {
        cutouts.add((data.offset & child.size).inflate(4));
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
    paintTreeLines(context.canvas,
        lit == null ? plan.lines : plan.lines.where((line) => !lit(line)),
        color: lit == null ? _line : _line.withValues(alpha: .25),
        width: lineWidth);
    if (lit != null) {
      paintTreeLines(context.canvas, plan.lines.where(lit),
          color: _accent, width: lineWidth * 1.8);
    }
    context.canvas.restore();
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// Lines with soft corners; dotted where not confirmed yet.
void paintTreeLines(Canvas canvas, Iterable<TreeLine> lines,
    {required Color color, required double width}) {
  final solid = Path(), dots = Path();
  for (final line in lines) {
    final path = _rounded(line.points);
    if (line.waiting) {
      for (final part in path.computeMetrics()) {
        for (var at = 0.0; at < part.length; at += 8) {
          dots.addPath(part.extractPath(at, at + 2.5), Offset.zero);
        }
      }
    } else {
      solid.addPath(path, Offset.zero);
    }
  }
  final pen = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;
  canvas
    ..drawPath(solid, pen)
    ..drawPath(dots, pen..strokeCap = StrokeCap.round);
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
        child: Align(
          alignment: onLeft ? Alignment.centerLeft : Alignment.centerRight,
          child: Container(
            width: 26,
            height: 36,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(13),
                boxShadow: [
                  BoxShadow(
                      color: colors.shadow.withValues(alpha: .2),
                      blurRadius: 8,
                      offset: const Offset(0, 2))
                ]),
            child: AppIcon(onLeft ? AppGlyph.back : AppGlyph.next,
                size: 18, color: colors.text),
          ),
        ),
      ),
    );
  }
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
    this.stacked = false,
    this.personId = '',
    this.branch,
  });

  final String personId;

  /// The family branch, only when the server names one.
  final String? branch;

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

  /// Face over name because a card beside this one needs it, so that the
  /// cards of one row look alike.
  final bool stacked;
  final String semanticsLabel;
  final Key tapKey;
  final VoidCallback onTap;

  static const face = 48.0, nameSize = 17.0;
  static const _side = 10.0;

  TreePerson asStacked() => TreePerson(
        key: key,
        name: name,
        avatar: avatar,
        semanticsLabel: semanticsLabel,
        tapKey: tapKey,
        onTap: onTap,
        lines: lines,
        you: you,
        memory: memory,
        focus: focus,
        waiting: waiting,
        stacked: true,
        personId: personId,
        branch: branch,
      );

  TextStyle _nameStyle(BuildContext context) => TextStyle(
      fontSize: nameSize,
      height: context.usesNepali ? 1.35 : 1.25,
      fontWeight: focus ? FontWeight.w700 : FontWeight.w600,
      color: context.colors.text);

  /// Whether this card's own name has to go under the face.
  bool needsStack(BuildContext context) =>
      !_fitsBeside(context, _nameStyle(context));

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final stacked = this.stacked || needsStack(context);
    final nameStyle = _nameStyle(context);
    final align = stacked ? TextAlign.center : TextAlign.start;
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          stacked ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(name,
            textAlign: align,
            // The card grows with a long name and the layout measures it, so
            // no two cards meet. With very large words two lines stay, or a
            // family would no longer fit on the screen it opens on.
            maxLines:
                MediaQuery.textScalerOf(context).scale(10) > 13 ? 2 : 4,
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
