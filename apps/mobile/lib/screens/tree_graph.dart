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
      {required GlobalKey this.row, this.own = false})
      : fromFace = 0,
        toFace = 0;

  const TreeLink.spouse(this.from, this.to,
      {required this.fromFace, required this.toFace})
      : row = null,
        own = false;

  final GlobalKey from, to;
  final GlobalKey? row;
  final double fromFace, toFace;

  /// On the focus person's own line: drawn thicker and in gold.
  final bool own;
}

/// Draws the lines behind the faces, from where the people were laid out.
class TreeLinesPainter extends CustomPainter {
  const TreeLinesPainter(this.links, this.areaKey,
      {this.branch = const Color(0xFFCDB583)});

  static const ownWidth = 4.0;
  static const otherWidth = 1.6;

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
      ..strokeWidth = otherWidth;
    final own = Paint()
      ..color = AppTheme.gold
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = ownWidth;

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
        canvas.drawLine(
            Offset(from.center.dx, y), Offset(to.center.dx, y), other);
        continue;
      }
      final turn = rectOf(link.row!)?.bottom ?? from.bottom;
      final middle = (turn + to.top) / 2;
      canvas.drawPath(
          Path()
            ..moveTo(from.center.dx, from.bottom)
            ..lineTo(from.center.dx, turn)
            ..cubicTo(from.center.dx, middle, to.center.dx, middle,
                to.center.dx, to.top),
          link.own ? own : other);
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
                  _text(context, name, 16, context.colors.text,
                      weight: focus ? FontWeight.w700 : FontWeight.w600,
                      maxLines: 3),
                  for (final line in lines)
                    _text(context, line, 14,
                        focus ? context.colors.accent : context.colors.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _face(BuildContext context) => Container(
        width: face,
        height: face,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: context.colors.background,
          border: Border.all(
              color: focus ? context.colors.accent : context.colors.background,
              width: 3),
          boxShadow: [
            BoxShadow(
              color: context.colors.shadow.withValues(alpha: .16),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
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
