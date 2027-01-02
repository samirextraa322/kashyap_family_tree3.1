import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'app_icon.dart';

/// A photo in an arch with thin gold lines around it, echoing a carved Nepali
/// window. For places and things; a person's photo is round ([RoundFrame]).
class ArchFrame extends StatelessWidget {
  const ArchFrame(
      {super.key,
      required this.child,
      this.width = 132,
      this.height = 168,
      this.lineColor = AppTheme.gold});

  /// Gold, except where the moment is a quiet one.
  final Color lineColor;

  final Widget child;
  final double width, height;
  static const _gap = 8.0;

  /// Two lines around a large picture; one is enough around a small one.
  int get _lines => width < 100 ? 1 : 2;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _ArchLines(lineColor, _lines),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              _gap * _lines, _gap * _lines, _gap * _lines, 0),
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(top: Radius.circular(width / 2)),
            child: SizedBox(
                width: width,
                height: height,
                child: FittedBox(fit: BoxFit.cover, child: child)),
          ),
        ),
      );
}

/// A person's photo, or the initials in its place: a circle with thin gold
/// lines around it. One per screen; lists use the plain round avatar.
class RoundFrame extends StatelessWidget {
  const RoundFrame(
      {super.key,
      required this.child,
      this.size = 140,
      this.lineColor = AppTheme.gold});

  /// Gold, except where the moment is a quiet one.
  final Color lineColor;

  /// A round avatar; it is sized and clipped to the circle.
  final Widget child;
  final double size;
  static const _gap = 7.0;

  /// Two lines around a large picture; one is enough around a small one.
  int get _lines => size < 100 ? 1 : 2;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _RoundLines(lineColor, _lines),
        child: Padding(
          padding: EdgeInsets.all(_gap * _lines),
          child: ClipOval(
              child: SizedBox.square(
                  dimension: size,
                  child: FittedBox(fit: BoxFit.cover, child: child))),
        ),
      );
}

class _RoundLines extends CustomPainter {
  const _RoundLines(this.color, this.lines);

  final Color color;
  final int lines;

  @override
  void paint(Canvas canvas, Size size) {
    for (var line = 0; line < lines; line++) {
      canvas.drawCircle(
          size.center(Offset.zero),
          size.shortestSide / 2 - RoundFrame._gap * line - 1,
          Paint()
            ..color = color.withValues(alpha: line < lines - 1 ? .45 : .9)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4);
    }
  }

  @override
  bool shouldRepaint(_RoundLines oldDelegate) =>
      oldDelegate.color != color || oldDelegate.lines != lines;
}

class _ArchLines extends CustomPainter {
  const _ArchLines(this.color, this.lines);

  final Color color;
  final int lines;

  @override
  void paint(Canvas canvas, Size size) {
    for (var line = 0; line < lines; line++) {
      final inset = ArchFrame._gap * line + 1;
      final radius = size.width / 2 - inset;
      if (radius <= 0) return;
      canvas.drawPath(
          Path()
            ..moveTo(inset, size.height)
            ..lineTo(inset, inset + radius)
            ..arcToPoint(Offset(size.width - inset, inset + radius),
                radius: Radius.circular(radius))
            ..lineTo(size.width - inset, size.height),
          Paint()
            ..color = color.withValues(alpha: line < lines - 1 ? .45 : .9)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4);
    }
  }

  @override
  bool shouldRepaint(_ArchLines oldDelegate) => oldDelegate.color != color || oldDelegate.lines != lines;
}

/// The same window with nobody in it yet, for a page without anything on it.
class EmptyArch extends StatelessWidget {
  const EmptyArch({super.key, required this.icon});

  final AppGlyph icon;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          painter: const _ArchLines(AppTheme.gold, 1),
          child: SizedBox(
            width: 88,
            height: 112,
            child: AppIcon(icon, size: 32, color: context.colors.muted),
          ),
        ),
      );
}
