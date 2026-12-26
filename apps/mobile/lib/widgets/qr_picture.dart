import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

/// A QR code, always dark on white with its quiet margin, in light and dark
/// alike: cameras read it that way.
class QrPicture extends StatelessWidget {
  const QrPicture({super.key, required this.data, required this.label});

  final String data;

  /// What a screen reader says. Never the data itself.
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
      image: true,
      label: label,
      child: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: ColoredBox(
                          color: Colors.white,
                          child: CustomPaint(
                              painter: QrPainter(data),
                              size: Size.infinite)))))));
}

class QrPainter extends CustomPainter {
  QrPainter(this.data);
  final String data;

  /// White modules round the code, as the standard asks.
  static const margin = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(QrCode(
        payload: QrPayload.fromString(data),
        errorCorrectLevel: QrErrorCorrectLevel.medium));
    final count = image.moduleCount;
    final cell = size.shortestSide / (count + 2 * margin);
    final ink = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (var row = 0; row < count; row++) {
      for (var column = 0; column < count; column++) {
        if (!image.isDark(row, column)) continue;
        canvas.drawRect(
            Rect.fromLTWH((column + margin) * cell, (row + margin) * cell,
                cell + .5, cell + .5),
            ink);
      }
    }
  }

  @override
  bool shouldRepaint(QrPainter old) => old.data != data;
}
