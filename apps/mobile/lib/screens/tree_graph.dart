import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Face sizes: the person in focus, close family, everyone else.
const focusFace = 120.0;
const closeFace = 86.0;
const otherFace = 66.0;

/// One line of the tree, between two people the server returned as related.
class TreeLink {
  /// Parent above, child below. [row] is the couple row of the parent.
  const TreeLink.branch(this.from, this.to,
      {required GlobalKey this.row, this.own = false, this.waiting = false})
      : fromFace = 0,
        toFace = 0;

  const TreeLink.spouse(this.from, this.to,
      {required this.fromFace, required this.toFace, this.waiting = false})
      : row = null,
        own = false;

  final GlobalKey from, to;
  final GlobalKey? row;
  final double fromFace, toFace;

  /// On the focus person's own line: drawn in gold.
  final bool own;

  /// To somebody who is not in the tree yet: drawn in dots.
  final bool waiting;
}

/// Draws the lines behind the faces, from where the people were laid out.
class TreeLinesPainter extends CustomPainter {
  const TreeLinesPainter(this.links, this.areaKey,
      {this.branch = const Color(0xFFCDB583)});

  /// Every line is as thick: marriage and descent count the same.
  static const lineWidth = 2.0;

  final List<TreeLink> links;
  final GlobalKey areaKey;
  final Color branch;

  @override
  void paint(Canvas canvas, Size size) {
    final area = areaKey.currentContext?.findRenderObject();
    if (area is! RenderBox) return;
    Rect? rectOf(GlobalKey key) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return null;
      return box.localToGlobal(Offset.zero, ancestor: area) & box.size;
    }

    final other = Paint()
      ..color = branch
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = lineWidth;
    final own = Paint()
      ..color = AppTheme.gold
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = lineWidth;

    // Own lines last, so they stay on top where lines share a path.
    for (final link in [
      ...links.where((link) => !link.own),
      ...links.where((link) => link.own),
    ]) {
      final from = rectOf(link.from);
      final to = rectOf(link.to);
      if (from == null || to == null) continue;
      if (link.row == null) {
        final a = from.top + link.fromFace / 2;
        final b = to.top + link.toFace / 2;
        final y = a < b ? a : b;
        final start = Offset(from.center.dx, y), end = Offset(to.center.dx, y);
        if (link.waiting) {
          _dots(
              canvas,
              Path()
                ..moveTo(start.dx, start.dy)
                ..lineTo(end.dx, end.dy),
              other);
        } else {
          canvas.drawLine(start, end, other);
        }
        continue;
      }
      final turn = rectOf(link.row!)?.bottom ?? from.bottom;
      final middle = (turn + to.top) / 2;
      final path = Path()
        ..moveTo(from.center.dx, from.bottom)
        ..lineTo(from.center.dx, turn)
        ..cubicTo(from.center.dx, middle, to.center.dx, middle, to.center.dx,
            to.top);
      if (link.waiting) {
        _dots(canvas, path, other);
      } else {
        canvas.drawPath(path, link.own ? own : other);
      }
    }
  }

  static void _dots(Canvas canvas, Path path, Paint paint) {
    for (final part in path.computeMetrics()) {
      for (var at = 0.0; at < part.length; at += 8) {
        canvas.drawPath(part.extractPath(at, at + 2.5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(TreeLinesPainter oldDelegate) => true;
}

/// A face with the name and short lines under it.
class TreePerson extends StatelessWidget {
  const TreePerson({
    super.key,
    required this.name,
    required this.face,
    required this.avatar,
    required this.lines,
    required this.semanticsLabel,
    required this.tapKey,
    required this.onTap,
    this.focus = false,
  });

  final String name;
  final double face;
  final bool focus;

  /// The face itself, a photo or initials.
  final Widget avatar;

  /// Relation and status, already in the chosen language.
  final List<String> lines;
  final String semanticsLabel;
  final Key tapKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final grow =
        (MediaQuery.textScalerOf(context).scale(16) / 16).clamp(1.0, 1.6);
    final width = (focus ? 148.0 : 112.0) * grow;
    return Semantics(
      button: true,
      label: semanticsLabel,
      child: SizedBox(
        width: width,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: tapKey,
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _face(context),
                  const SizedBox(height: 6),
                  _text(context, name, 17, context.colors.text,
                      weight: focus ? FontWeight.w700 : FontWeight.w600,
                      maxLines: 3),
                  for (final line in lines)
                    _text(context, line, 15,
                        focus ? context.colors.accent : context.colors.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A ring in the page's colour keeps the lines off the face.
  Widget _face(BuildContext context) => Container(
        width: face,
        height: face,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            shape: BoxShape.circle, color: context.colors.background),
        child: avatar,
      );

  Widget _text(
          BuildContext context, String value, double size, Color color,
          {FontWeight weight = FontWeight.w400, int? maxLines}) =>
      // A backing in the page's colour keeps the words readable where a line
      // passes.
      ColoredBox(
        color: context.colors.background,
        child: Text(
          value,
          textAlign: TextAlign.center,
          maxLines: maxLines,
          overflow: maxLines == null ? null : TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: size, height: 1.3, fontWeight: weight, color: color),
        ),
      );
}
