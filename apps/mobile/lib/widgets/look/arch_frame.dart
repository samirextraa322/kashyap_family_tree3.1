import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// A photo in an arch with thin gold lines around it, echoing a carved Nepali
/// window. For a birthday or an event, one per screen.
class ArchFrame extends StatelessWidget {
  const ArchFrame(
      {super.key, required this.child, this.width = 132, this.height = 168});

  /// Usually a [HeritageAvatar] with `arch: true`; it is clipped to the arch.
  final Widget child;
  final double width, height;
  static const _gap = 9.0;
  static const _lines = 2;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: const _ArchLines(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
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

class _ArchLines extends CustomPainter {
  const _ArchLines();

  @override
  void paint(Canvas canvas, Size size) {
    for (var line = 0; line < ArchFrame._lines; line++) {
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
            ..color = AppTheme.gold.withValues(alpha: line == 0 ? .45 : .9)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4);
    }
  }

  @override
  bool shouldRepaint(_ArchLines oldDelegate) => false;
}
