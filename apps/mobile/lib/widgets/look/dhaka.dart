import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// A fine woven border in the spirit of Dhaka cloth. Decorative and calm: use
/// it as a thin strip on the five main tabs, never behind text.
class DhakaRibbon extends StatelessWidget {
  const DhakaRibbon({super.key, this.height = 10});

  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: RepaintBoundary(
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: CustomPaint(
                painter: DhakaPainter(
                    dim: Theme.of(context).brightness == Brightness.dark)),
          ),
        ),
      );
}

/// The ribbon itself, for pages drawn outside the widget tree.
class DhakaPainter extends CustomPainter {
  const DhakaPainter({this.dim = false});

  /// A light veil so the cloth does not glare on a dark page.
  final bool dim;

  /// One whole diamond from top to bottom.
  static const _repeat = 16;
  static const _threads = <Color>[
    AppTheme.marigold,
    Color(0xFFF6EFE6),
    AppTheme.sindoor,
    AppTheme.dhakaIndigo,
    AppTheme.dhakaGreen,
  ];

  /// The thread at a stitch of the stepped diamond.
  static int _threadAt(int x, int y) {
    final u = ((x % _repeat) - 7.5).abs() + .5;
    final v = ((y % _repeat) - 7.5).abs() + .5;
    final distance = (u + v).toInt();
    if (distance <= 2) return 0;
    if (distance <= 4) return 1;
    if (distance <= 6) return 2;
    if (distance <= 8) return (u.toInt() + v.toInt()).isOdd ? 3 : 2;
    if (distance <= 10) return 4;
    if (distance <= 12) return u.toInt().isOdd ? 1 : 3;
    return distance >= 15 ? 0 : 2;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final stitch = size.height / _repeat;
    final columns = (size.width / stitch).ceil();
    final paint = Paint()..isAntiAlias = false;
    canvas.drawRect(Offset.zero & size, paint..color = _threads[2]);
    for (var y = 0; y < _repeat; y++) {
      var start = 0;
      for (var x = 1; x <= columns; x++) {
        final thread = _threadAt(start, y);
        if (x < columns && _threadAt(x, y) == thread) continue;
        if (thread != 2) {
          canvas.drawRect(
              Rect.fromLTWH(start * stitch, y * stitch, (x - start) * stitch,
                  stitch),
              paint..color = _threads[thread]);
        }
        start = x;
      }
    }
    if (dim) {
      canvas.drawRect(
          Offset.zero & size, Paint()..color = const Color(0x40151110));
    }
  }

  @override
  bool shouldRepaint(DhakaPainter oldDelegate) => oldDelegate.dim != dim;
}
