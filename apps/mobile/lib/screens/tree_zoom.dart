import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import 'tree_graph.dart';
import 'tree_layout.dart';
import 'tree_spatial_grid.dart';

/// Above this many places only the cards near the screen are built.
const treeLargeAbove = 400;

/// What is drawn at somebody's place, by how close the tree is held.
enum TreeLevel {
  /// The cards with name and relation.
  near,

  /// Round pictures with first names.
  middle,

  /// Soft shapes: names would be too small to read.
  far;

  static TreeLevel at(double scale) => scale >= .6
      ? near
      : scale >= .38
          ? middle
          : far;
}

/// The size of the names under the round pictures follows the zoom in steps,
/// so they are not laid out anew for every movement.
double treeZoomStep(double scale) =>
    math.pow(1.15, (math.log(scale) / math.log(1.15)).floor()).toDouble();

/// One drawing, ready to be shown a part at a time.
class TreeDrawn {
  TreeDrawn({
    required this.plan,
    required this.people,
    required this.order,
    this.above = const {},
    this.below = const {},
    this.cardWidth = treeCardWidth,
  }) : grid = TreeGrid(plan);

  final TreePlan plan;
  final TreeGrid grid;
  final double cardWidth;
  final Map<String, TreePerson> people;

  /// Where each place comes for a screen reader.
  final Map<String, int> order;
  final Map<String, List<Widget>> above, below;

  // Keep name normalization and hashing out of subsequent pan/zoom paints.
  // Owned by this drawing, so replaced families do not accumulate in a cache.
  final _dotColors = <(String, Brightness), (Color, Color)>{};

  (Color, Color) _colorsFor(String id, Brightness brightness) =>
      _dotColors.putIfAbsent((id, brightness), () {
        final person = people[id]!;
        return HeritageAvatar.colorsFor(person.name,
            deceased: person.memory != null, brightness: brightness);
      });
}

/// The part of the tree near the screen. Cards, round pictures or soft shapes;
/// lines are painted, and only those that can be seen.
class TreeWindow extends StatefulWidget {
  const TreeWindow({
    super.key,
    required this.drawn,
    required this.view,
    required this.viewport,
    required this.level,
    required this.onFar,
    this.lit,
    this.sideways = false,
    this.isSelf = true,
    this.focusName = '',
    this.forPicture = false,
  });

  final TreeDrawn drawn;
  final TransformationController view;

  /// The size of the screen part the tree is seen through.
  final Size Function() viewport;
  final TreeLevel level;

  /// A far shape was tapped; the place nearest to the finger.
  final ValueChanged<String> onFar;

  /// The people on the way being shown; everybody else is faded.
  final Set<String>? lit;
  final bool sideways, isSelf, forPicture;
  final String focusName;

  @override
  State<TreeWindow> createState() => _TreeWindowState();
}

class _TreeWindowState extends State<TreeWindow> {
  /// What has been built for, a little more than the screen.
  Rect _built = Rect.zero;
  double _step = 1;

  @override
  void initState() {
    super.initState();
    widget.view.addListener(_moved);
    _take();
  }

  @override
  void didUpdateWidget(TreeWindow old) {
    super.didUpdateWidget(old);
    if (old.view != widget.view) {
      old.view.removeListener(_moved);
      widget.view.addListener(_moved);
    }
    _take();
  }

  @override
  void dispose() {
    widget.view.removeListener(_moved);
    super.dispose();
  }

  Rect get _seen {
    final size = widget.viewport();
    return MatrixUtils.inverseTransformRect(
        widget.view.value, Offset.zero & size);
  }

  void _take() {
    final seen = _seen;
    _built = seen.inflate(seen.shortestSide * .4);
    _step = treeZoomStep(widget.view.value.getMaxScaleOnAxis());
  }

  void _moved() {
    final seen = _seen;
    final step = treeZoomStep(widget.view.value.getMaxScaleOnAxis());
    if (step == _step &&
        _built.contains(seen.topLeft) &&
        _built.contains(seen.bottomRight) &&
        _built.width < seen.width * 3) {
      return;
    }
    setState(_take);
  }

  @override
  Widget build(BuildContext context) {
    final drawn = widget.drawn, plan = drawn.plan;
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final line = treeGold(context);
    final ringStroke = treeRingGold(context);
    final lit = widget.lit;
    final bands = TreeBandsPainter(
      plan: plan,
      view: widget.view.value,
      viewport: widget.viewport(),
      sideways: widget.sideways,
      dark: dark,
      nepali: context.usesNepali,
      isSelf: widget.isSelf,
      focusName: widget.focusName,
      labelStyle: Theme.of(context).textTheme.bodySmall,
      forPicture: widget.forPicture,
      drawBands: true,
      drawLabels: false,
    );
    final bandLabels = TreeBandsPainter(
      plan: plan,
      view: widget.view.value,
      viewport: widget.viewport(),
      sideways: widget.sideways,
      dark: dark,
      nepali: context.usesNepali,
      isSelf: widget.isSelf,
      focusName: widget.focusName,
      labelStyle: Theme.of(context).textTheme.bodySmall,
      forPicture: widget.forPicture,
      drawBands: false,
      drawLabels: true,
    );
    final lines = TreeLinesPainter(
        drawn: drawn,
        area: _built,
        color: line,
        ringGround: colors.background,
        ringStroke: ringStroke,
        ringRadius: widget.level == TreeLevel.near ? 6.0 : 3.6 / _step,
        width: widget.level == TreeLevel.near ? 2 : 1.5 / _step,
        lit: lit,
        accent: colors.accent,
        join: widget.level != TreeLevel.near);
    if (widget.level == TreeLevel.far) {
      return GestureDetector(
        key: const ValueKey('tree-far'),
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) {
          final id = drawn.grid
              .cardAt(details.localPosition, reach: 32 / _step);
          if (id != null && !drawn.people[id]!.isAddPlace) widget.onFar(id);
        },
        child: CustomPaint(
          size: plan.size,
          painter: TreeBandsPainter(
            plan: plan,
            view: widget.view.value,
            viewport: widget.viewport(),
            sideways: widget.sideways,
            dark: dark,
            nepali: context.usesNepali,
            isSelf: widget.isSelf,
            focusName: widget.focusName,
            labelStyle: Theme.of(context).textTheme.bodySmall,
            forPicture: widget.forPicture,
          ),
          foregroundPainter: TreeFarPainter(
              drawn: drawn,
              area: _built,
              scale: _step,
              lit: lit,
              soft: colors.stone,
              ink: colors.text,
              accent: colors.accent,
              ground: colors.surface,
              brightness: dark ? Brightness.dark : Brightness.light,
              scaler: MediaQuery.textScalerOf(context)),
        ),
      );
    }
    final near = widget.level == TreeLevel.near;
    final ids = drawn.grid.cardsIn(_built)
      ..sort((a, b) => drawn.order[a]!.compareTo(drawn.order[b]!));
    return SizedBox(
      width: plan.size.width,
      height: plan.size.height,
      child: Stack(clipBehavior: Clip.none, children: [
        if (plan.bands.isNotEmpty)
          Positioned.fill(
              child: CustomPaint(painter: bands)),
        Positioned.fill(
            child: CustomPaint(key: const ValueKey('tree-lines'), painter: lines)),
        if (plan.bands.isNotEmpty)
          Positioned.fill(
              child: IgnorePointer(child: CustomPaint(painter: bandLabels))),
        for (final id in ids)
          if (near || !drawn.people[id]!.isAddPlace)
          Positioned.fromRect(
            key: ValueKey((widget.level, id)),
            rect: plan.cards[id]!,
            child: RepaintBoundary(
              child: Semantics(
                sortKey: OrdinalSortKey(drawn.order[id]!.toDouble()),
                child: Opacity(
                  opacity: lit == null || lit.contains(drawn.people[id]!.personId)
                      ? 1
                      : .28,
                  child: near
                      ? _card(drawn.people[id]!)
                      : TreeFace(person: drawn.people[id]!, scale: _step),
                ),
              ),
            ),
          ),
        if (near)
          for (final id in ids) ..._chips(id),
      ]),
    );
  }

  /// A card in a place measured beforehand gives way a little rather than
  /// meeting the next one.
  Widget _card(TreePerson person) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(width: widget.drawn.cardWidth, child: person),
      );

  Iterable<Widget> _chips(String id) sync* {
    final card = widget.drawn.plan.cards[id]!;
    Widget at(double top, Widget chip) => Positioned(
          left: card.left - 4,
          width: card.width + 8,
          top: top,
          height: 48,
          child: Center(child: chip),
        );
    final above = widget.drawn.above[id] ?? const [];
    for (var i = 0; i < above.length; i++) {
      yield at(card.top - 60 * (above.length - i), above[i]);
    }
    final below = widget.drawn.below[id] ?? const [];
    for (var i = 0; i < below.length; i++) {
      yield at(card.bottom + 12 + 60 * i, below[i]);
    }
  }
}

/// A round picture with the first name, large enough to read at [scale].
class TreeFace extends StatelessWidget {
  const TreeFace({super.key, required this.person, required this.scale});

  final TreePerson person;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final first = person.name.trim().split(RegExp(r'\s+')).first;
    // Thirteen on the screen, whatever the zoom; the system's larger words
    // are followed as far as the place allows.
    final words = math.min(MediaQuery.textScalerOf(context).scale(13), 17.0);
    return Semantics(
      button: true,
      label: person.semanticsLabel,
      onTap: person.onTap,
      excludeSemantics: true,
      child: LayoutBuilder(builder: (context, box) {
        final name = words / scale * 1.25;
        // Keep circle and first name strictly inside the card slot so middle
        // zoom never overflows into neighbouring generation bands.
        final double across = math.max<double>(36, box.maxHeight - name);
        const top = 0.0;
        return Stack(clipBehavior: Clip.none, children: [
          Positioned(
            left: (box.maxWidth - across) / 2,
            top: top,
            width: across,
            height: across,
            child: GestureDetector(
              key: ValueKey('tree-face-${person.personId}'),
              behavior: HitTestBehavior.opaque,
              onTap: person.onTap,
              child: FittedBox(
                child: DecoratedBox(
                  // A soft ring of colour marks me and the one in the middle.
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: person.focus || person.you != null
                          ? colors.accent
                          : colors.background),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: person.avatar,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: top + across,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: person.onTap,
              child: Center(
                child: ColoredBox(
                  color: colors.background,
                  child: Text(first,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                          fontSize: words / scale,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color:
                              person.waiting ? colors.muted : colors.text)),
                ),
              ),
            ),
          ),
        ]);
      }),
    );
  }
}

/// The lines near the screen. A waiting person's line is dotted.
class TreeLinesPainter extends CustomPainter {
  TreeLinesPainter({
    required this.drawn,
    required this.area,
    required this.color,
    required this.width,
    required this.accent,
    this.ringGround = const Color(0xFFFFFFFF),
    this.ringStroke,
    this.ringRadius = 6.0,
    this.lit,
    this.join = false,
  });

  final TreeDrawn drawn;
  final Rect area;
  final Color color, accent, ringGround;
  final Color? ringStroke;
  final double width, ringRadius;

  /// Carries each line to the middle of the card: round pictures and dots are
  /// smaller than the card the line was laid out to.
  final bool join;
  final Set<String>? lit;

  @override
  void paint(Canvas canvas, Size size) {
    final plain = <TreeLine>[], way = <TreeLine>[];
    for (final i in drawn.grid.linesIn(area)) {
      var line = drawn.plan.lines[i];
      if (join) line = _joined(line);
      (treeLineLit(line, lit, drawn.people) ? way : plain).add(line);
    }
    final rings = drawn.plan.rings.where((r) => area.contains(r.center));
    paintTreeLines(
      canvas,
      plain,
      color: lit == null ? color : color.withValues(alpha: .25),
      width: width,
      plan: join ? null : drawn.plan,
      rings: lit == null ? rings : const [],
      ringGround: ringGround,
      ringStroke: ringStroke ?? color,
      ringRadius: ringRadius,
    );
    paintTreeLines(
      canvas,
      way,
      color: accent,
      width: width * 1.8,
      plan: join ? null : drawn.plan,
      ringGround: ringGround,
      ringStroke: accent,
      ringRadius: ringRadius,
    );
    if (!join && (drawn.above.isNotEmpty || drawn.below.isNotEmpty)) {
      final stem = Paint()
        ..color = lit == null ? color : color.withValues(alpha: .25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round;
      for (final id in drawn.grid.cardsIn(area)) {
        final card = drawn.plan.cards[id];
        if (card == null) continue;
        final actual = drawn.plan.cells[id]?.card ?? card.height;
        final below = drawn.below[id];
        if (below != null && below.isNotEmpty) {
          var fromY = math.min(card.bottom, card.top + actual + 6);
          for (var i = 0; i < below.length; i++) {
            final toY = card.bottom + 12 + 60 * i + 5;
            if (toY > fromY) {
              canvas.drawLine(
                Offset(card.center.dx, fromY),
                Offset(card.center.dx, toY),
                stem,
              );
            }
            fromY = card.bottom + 12 + 60 * i + 43;
          }
        }
        final above = drawn.above[id];
        if (above != null && above.isNotEmpty) {
          var toY = card.top - 2;
          for (var i = above.length - 1; i >= 0; i--) {
            final top = card.top - 60 * (above.length - i);
            final fromY = top + 43;
            if (toY > fromY) {
              canvas.drawLine(
                Offset(card.center.dx, fromY),
                Offset(card.center.dx, toY),
                stem,
              );
            }
            toY = top + 5;
          }
        }
      }
    }
  }

  TreeLine _joined(TreeLine line) {
    final cards = drawn.plan.cards;
    final from = cards[line.from.first]!, to = cards[line.to]!;
    // From a couple or split couple segment, keep endpoints on the ring.
    final alone = line.from.length == 1;
    final startOnEdge = alone && _onEdge(line.points.first, from);
    final endOnEdge = _onEdge(line.points.last, to);
    return TreeLine(
        line.kind,
        line.from,
        line.to,
        [
          if (startOnEdge) _inwards(line.points.first, from),
          ...line.points,
          if (endOnEdge) _inwards(line.points.last, to),
        ],
        waiting: line.waiting);
  }

  static bool _onEdge(Offset p, Rect card) =>
      card.inflate(1).contains(p) && !card.deflate(1).contains(p);

  /// Straight in from the card's edge as far as its middle.
  static Offset _inwards(Offset edge, Rect card) =>
      (edge.dy - card.top).abs() < .5 || (edge.dy - card.bottom).abs() < .5
          ? Offset(edge.dx, card.center.dy)
          : Offset(card.center.dx, edge.dy);

  @override
  bool shouldRepaint(TreeLinesPainter oldDelegate) =>
      oldDelegate.drawn != drawn ||
      oldDelegate.area != area ||
      oldDelegate.color != color ||
      oldDelegate.width != width ||
      !setEquals(oldDelegate.lit, lit);
}

/// People as soft shapes, and a name with a number over each branch the server
/// has really named.
class TreeFarPainter extends CustomPainter {
  TreeFarPainter({
    required this.drawn,
    required this.area,
    required this.scale,
    required this.soft,
    required this.ink,
    required this.accent,
    required this.ground,
    required this.scaler,
    this.brightness = Brightness.light,
    this.lit,
  });

  final TreeDrawn drawn;
  final Rect area;
  final double scale;
  final Color soft, ink, accent, ground;
  final TextScaler scaler;
  final Brightness brightness;
  final Set<String>? lit;

  /// Soft person tint from [HeritageAvatar.colorsFor] (warm stone for deceased).
  @visibleForTesting
  Color dotColorForTest(TreePerson person) =>
      HeritageAvatar.colorsFor(
        person.name,
        deceased: person.memory != null,
        brightness: brightness,
      ).$1;

  double _dotRadius(Rect rect) => math.min(rect.width, rect.height) * .42;

  TextPainter _measureWords(String words) => TextPainter(
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
        text: TextSpan(
            text: words,
            style: AppTheme.editorial.copyWith(
                fontSize: math.min(scaler.scale(14), 20) / scale,
                fontWeight: FontWeight.w700,
                color: ink)),
      )..layout();

  Rect? _placeYouBox(String id, Rect card, TextPainter text) {
    final radius = _dotRadius(card);
    final pad = 6 / scale;
    final boxW = text.width + 16 / scale;
    final boxH = text.height + 4 / scale;
    final halfW = boxW / 2;
    final halfH = boxH / 2;
    final candidates = <Offset>[
      Offset(card.center.dx, card.center.dy - radius - halfH - pad),
      Offset(card.center.dx + radius + halfW + pad, card.center.dy),
      Offset(card.center.dx - radius - halfW - pad, card.center.dy),
      Offset(card.center.dx, card.center.dy + radius + halfH + pad),
    ];
    for (final center in candidates) {
      final box = Rect.fromCenter(center: center, width: boxW, height: boxH);
      final blocked = drawn.grid.cardsIn(box).any((otherId) {
        if (otherId == id) return false;
        final other = drawn.people[otherId];
        if (other == null || other.isAddPlace) return false;
        return box.overlaps(drawn.plan.cards[otherId]!);
      });
      if (!blocked) return box;
    }
    // A dense family may leave no free spot. The person's semantics remain
    // available; do not cover another relative just to repeat the You label.
    return null;
  }

  /// Exposed for layout tests verifying the "You" pill avoids other dots.
  @visibleForTesting
  Rect? youLabelRectForTest(String id) {
    final person = drawn.people[id];
    final card = drawn.plan.cards[id];
    if (person == null || card == null || person.you == null) return null;
    final text = _measureWords(person.you!);
    final box = _placeYouBox(id, card, text);
    text.dispose();
    return box;
  }

  Map<String, (Rect, int)> get branches {
    final all = <String, (Rect, int)>{};
    for (final MapEntry(key: id, value: person) in drawn.people.entries) {
      final branch = person.branch;
      if (branch == null) continue;
      final card = drawn.plan.cards[id]!;
      final old = all[branch];
      all[branch] = old == null
          ? (card, 1)
          : (old.$1.expandToInclude(card), old.$2 + 1);
    }
    return all;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final named = branches;
    for (final (rect, _) in named.values) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect.inflate(12), const Radius.circular(40)),
          Paint()..color = soft.withValues(alpha: .55));
    }
    final card = Paint();
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2 / scale;
    for (final id in drawn.grid.cardsIn(area)) {
      final person = drawn.people[id]!;
      if (person.isAddPlace) continue;
      final rect = drawn.plan.cards[id]!;
      final radius = _dotRadius(rect);
      final on = lit?.contains(person.personId) ?? false;
      final (bg, fg) = drawn._colorsFor(id, brightness);
      if (person.focus || person.you != null || on) {
        card.color = accent;
        canvas.drawCircle(rect.center, radius, card);
      } else {
        card.color = lit == null ? bg : bg.withValues(alpha: .35);
        ring.color = fg.withValues(alpha: lit == null ? .35 : .14);
        canvas
          ..drawCircle(rect.center, radius, card)
          ..drawCircle(rect.center, radius, ring);
      }
    }
    for (final MapEntry(key: name, value: (rect, count)) in named.entries) {
      _words(canvas, '$name · $count', rect.center);
    }
    for (final MapEntry(key: id, value: person) in drawn.people.entries) {
      if (person.you != null) {
        final rect = drawn.plan.cards[id]!;
        final text = _measureWords(person.you!);
        final box = _placeYouBox(id, rect, text);
        if (box != null) _paintBox(canvas, text, box);
        text.dispose();
      }
    }
  }

  void _words(Canvas canvas, String words, Offset middle) {
    final text = _measureWords(words);
    final box = Rect.fromCenter(
        center: middle,
        width: text.width + 16 / scale,
        height: text.height + 4 / scale);
    _paintBox(canvas, text, box);
    text.dispose();
  }

  void _paintBox(Canvas canvas, TextPainter text, Rect box) {
    canvas.drawRRect(
        RRect.fromRectAndRadius(box, Radius.circular(10 / scale)),
        Paint()..color = ground);
    text.paint(canvas, box.topLeft + Offset(8 / scale, 2 / scale));
  }

  /// A screen reader hears who is near the screen. The whole family is in the
  /// list view.
  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) => [
        for (final id in drawn.grid.cardsIn(area).take(100))
          if (!drawn.people[id]!.isAddPlace)
          CustomPainterSemantics(
            rect: drawn.plan.cards[id]!,
            properties: SemanticsProperties(
              label: drawn.people[id]!.semanticsLabel,
              button: true,
              textDirection: TextDirection.ltr,
              onTap: drawn.people[id]!.onTap,
            ),
          ),
      ];

  @override
  bool shouldRepaint(TreeFarPainter oldDelegate) =>
      oldDelegate.drawn != drawn ||
      oldDelegate.area != area ||
      oldDelegate.scale != scale ||
      oldDelegate.ink != ink ||
      oldDelegate.brightness != brightness ||
      !setEquals(oldDelegate.lit, lit);

  @override
  bool shouldRebuildSemantics(TreeFarPainter oldDelegate) =>
      shouldRepaint(oldDelegate);
}

/// A small picture of the whole tree in a corner, with the part on the screen
/// marked. Touching or dragging in it goes there.
class TreeOverview extends StatelessWidget {
  const TreeOverview({
    super.key,
    required this.view,
    required this.plan,
    required this.open,
    required this.onOpen,
    required this.onGo,
  });

  final TransformationController view;
  final TreePlan? Function() plan;
  final bool open;
  final ValueChanged<bool> onOpen;

  /// Puts this point of the tree in the middle of the screen.
  final ValueChanged<Offset> onGo;

  static const _box = Size(108, 84);

  /// Only for a family that is larger than the screen; in a small one the
  /// picture would only cover a name.
  static bool wanted(TreePlan plan, Size screen, double scale) =>
      plan.cards.length >= 20 &&
      (plan.size.width * scale > screen.width + 1 ||
          plan.size.height * scale > screen.height + 1);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => ValueListenableBuilder<Matrix4>(
          valueListenable: view,
          builder: (context, now, _) {
            final drawn = plan();
            if (drawn == null ||
                !wanted(drawn, box.biggest, now.getMaxScaleOnAxis()) ||
                box.maxHeight < 240) {
              return const SizedBox.shrink();
            }
            return Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: open
                    ? _map(context, drawn, box.biggest, now)
                    : _button(context, key: const ValueKey('tree-map-show')),
              ),
            );
          },
        ),
      );

  Widget _button(BuildContext context, {required Key key}) {
    final copy = context.launchText;
    return IconButton(
      key: key,
      tooltip: open
          ? copy(ne: 'सानो नक्सा लुकाउनुहोस्', en: 'Hide the small map')
          : copy(ne: 'सानो नक्सा देखाउनुहोस्', en: 'Show the small map'),
      style: IconButton.styleFrom(
          backgroundColor: context.colors.surface,
          foregroundColor: context.colors.text),
      onPressed: () => onOpen(!open),
      icon: open
          ? const AppIcon(AppGlyph.close, size: 18)
          : const AppIcon(AppGlyph.map, size: 20),
    );
  }

  Widget _map(
      BuildContext context, TreePlan drawn, Size screen, Matrix4 now) {
    final colors = context.colors;
    // A very wide family is stretched in height so it can still be seen.
    final x = _box.width / drawn.size.width;
    final y = _box.height / drawn.size.height;
    void go(Offset at) => onGo(Offset(at.dx / x, at.dy / y));
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _button(context, key: const ValueKey('tree-map-hide')),
        Semantics(
          label: context.launchText(
              ne: 'पूरा वंशवृक्षको सानो नक्सा', en: 'Small map of the whole tree'),
          child: GestureDetector(
            key: const ValueKey('tree-map'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => go(details.localPosition),
            onPanUpdate: (details) => go(details.localPosition),
            child: DecoratedBox(
              decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: .94),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                        color: colors.shadow.withValues(alpha: .2),
                        blurRadius: 10,
                        offset: const Offset(0, 2))
                  ]),
              child: SizedBox.fromSize(
                size: _box,
                child: Stack(children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                          painter: _MapPeople(drawn, x, y, colors.muted)),
                    ),
                  ),
                  Positioned.fromRect(
                    rect: _part(
                        MatrixUtils.inverseTransformRect(now, Offset.zero & screen),
                        x,
                        y),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                          color: colors.accent.withValues(alpha: .18),
                          borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static Rect _part(Rect seen, double x, double y) {
    final left = (seen.left * x).clamp(0.0, _box.width - 4);
    final top = (seen.top * y).clamp(0.0, _box.height - 4);
    return Rect.fromLTRB(
        left,
        top,
        (seen.right * x).clamp(left + 4, _box.width),
        (seen.bottom * y).clamp(top + 4, _box.height));
  }
}

class _MapPeople extends CustomPainter {
  _MapPeople(this.plan, this.x, this.y, this.color);

  final TreePlan plan;
  final double x, y;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final card in plan.cards.values) {
      canvas.drawRect(
          Rect.fromLTWH(card.left * x, card.top * y,
              math.max(1.5, card.width * x), math.max(1.5, card.height * y)),
          paint);
    }
  }

  @override
  bool shouldRepaint(_MapPeople old) => old.plan != plan || old.color != color;
}
