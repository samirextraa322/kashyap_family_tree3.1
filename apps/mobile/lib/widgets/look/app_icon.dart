import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The app's own icons: slim rounded lines with a light tint inside.
enum AppGlyph { home, event, tree, people, user, chat, bell, pin, clock, share, heart, bowl, gather, search, target, plus, check, back, more, diyo, close, next, lock, settings, edit, addPerson, phone, mail, photo, send, family, follow, post, requests, camera, shield, eventAdd, book, devices, block, password, download, help, signOut, document, flag, bin, link, qr, personOff, idCard, clip, eye, undo, battery, info, done, warning, waiting, expand, collapse, eyeOff, refresh, history, eventOff, copy, paste, forward, up, down, addCircle, removeCircle, ring, ringChosen, record, bellOff, clockOff, addPhoto, photoOff, cameraOff, personSearch, peopleOff, offline, key, video, mic, play, pause, reply, globe, child, signIn, linkOff, scan, inbox, megaphone, route, list, map, moreAcross, minus, sunset, cake, mobile, flask, calendar }

/// Draws an [AppGlyph]. Colour and size follow the [IconTheme] like [Icon].
/// Decorative: put the words beside it, or a tooltip on the button around it.
class AppIcon extends StatelessWidget {
  const AppIcon(this.glyph, {super.key, this.size, this.color, this.filled = false, this.stroke, this.semanticLabel});

  final AppGlyph glyph;
  final double? size;
  final Color? color;
  final bool filled;

  /// Spoken only where the drawing is the one thing that says it.
  final String? semanticLabel;

  /// Line width on the 24 by 24 drawing; a larger icon asks for a thinner one
  /// to keep the same line on the screen as a smaller one.
  final double? stroke;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 24;
    final drawing = ExcludeSemantics(
      // A field gives its icon a fixed box; the drawing keeps its own size.
      child: Align(
        widthFactor: 1,
        heightFactor: 1,
        child: SizedBox.square(
          dimension: side,
          child: CustomPaint(
            painter: _GlyphPainter(glyph,
                color ?? theme.color ?? const Color(0xFF201A1E), filled, stroke),
          ),
        ),
      ),
    );
    return semanticLabel == null
        ? drawing
        : Semantics(label: semanticLabel, child: drawing);
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color, this.filled, this.width);

  final double? width;

  final AppGlyph glyph;
  final Color color;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final (shape, lines) = _paths[glyph]!;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      // Never thinner than 1.3 on the screen, or a small "i" or "?" is lost.
      ..strokeWidth = width ?? (glyph == AppGlyph.more || glyph == AppGlyph.moreAcross
              ? 2.6
              : math.max(1.7, 1.3 * 24 / size.width))
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (shape != null) {
      // A tint inside a small drawing turns it into a grey blob.
      if (filled || size.width >= 20) {
        canvas.drawPath(
            shape,
            Paint()
              ..color = color.withValues(alpha: color.a * (filled ? .9 : .12)));
      }
      canvas.drawPath(shape, stroke);
    }
    if (lines != null) canvas.drawPath(lines, stroke);
  }

  @override
  bool shouldRepaint(_GlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.color != color ||
      oldDelegate.filled != filled ||
      oldDelegate.width != width;
}

/// A cog with eight soft teeth.
Path _cog() {
  final path = Path();
  const steps = 8;
  for (var i = 0; i < steps; i++) {
    final at = i * 2 * math.pi / steps;
    Offset on(double radius, double turn) => Offset(
        12 + radius * math.cos(at + turn), 12 + radius * math.sin(at + turn));
    final corners = [on(6.6, -.27), on(8.7, -.17), on(8.7, .17), on(6.6, .27)];
    for (final (j, corner) in corners.indexed) {
      i == 0 && j == 0
          ? path.moveTo(corner.dx, corner.dy)
          : path.lineTo(corner.dx, corner.dy);
    }
  }
  return path..close();
}

RRect _box(double left, double top, double right, double bottom) =>
    RRect.fromLTRBR(left, top, right, bottom, const Radius.circular(2.5));

/// Outline shape (tinted) and extra lines, in a 24 by 24 box.
final Map<AppGlyph, (Path?, Path?)> _paths = {
  // A date to choose: a plain calendar, as large as the one it replaced.
  AppGlyph.calendar: (
    Path()..addRRect(_box(3, 4, 21, 22)),
    Path()
      ..moveTo(7.5, 2)
      ..lineTo(7.5, 6)
      ..moveTo(16.5, 2)
      ..lineTo(16.5, 6)
      ..moveTo(3, 9.5)
      ..lineTo(21, 9.5),
  ),
  // An open book.
  AppGlyph.book: (
    Path()
      ..moveTo(12, 6.5)
      ..cubicTo(9.8, 4.8, 6.8, 4.5, 3.5, 5.2)
      ..lineTo(3.5, 18.4)
      ..cubicTo(6.8, 17.7, 9.8, 18, 12, 19.7)
      ..cubicTo(14.2, 18, 17.2, 17.7, 20.5, 18.4)
      ..lineTo(20.5, 5.2)
      ..cubicTo(17.2, 4.5, 14.2, 4.8, 12, 6.5)
      ..close(),
    Path()
      ..moveTo(12, 6.5)
      ..lineTo(12, 19.5),
  ),
  // A phone standing in front of a screen.
  AppGlyph.devices: (
    Path()..addRRect(_box(14, 9.5, 20.5, 20)),
    Path()
      ..moveTo(18.5, 6.8)
      ..lineTo(18.5, 6.5)
      ..quadraticBezierTo(18.5, 4.5, 16.5, 4.5)
      ..lineTo(5.5, 4.5)
      ..quadraticBezierTo(3.5, 4.5, 3.5, 6.5)
      ..lineTo(3.5, 13.5)
      ..quadraticBezierTo(3.5, 15.5, 5.5, 15.5)
      ..lineTo(11, 15.5)
      ..moveTo(6.5, 19.5)
      ..lineTo(11, 19.5)
      ..moveTo(17.25, 17)
      ..lineTo(17.26, 17),
  ),
  // A person, and beside them the sign for no.
  AppGlyph.block: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(9.5, 8), radius: 3.5))
      ..moveTo(3, 19.5)
      ..cubicTo(3, 16, 5.8, 14, 9.5, 14)
      ..cubicTo(10.4, 14, 11.2, 14.1, 11.9, 14.4)
      ..lineTo(11.4, 19.5)
      ..close(),
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(17, 16.5), radius: 4.3))
      ..moveTo(14, 13.5)
      ..lineTo(20, 19.5),
  ),
  // A box with three hidden letters.
  AppGlyph.password: (
    Path()..addRRect(_box(3, 7, 21, 17)),
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(7.5, 12), radius: .7))
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: .7))
      ..addOval(Rect.fromCircle(center: const Offset(16.5, 12), radius: .7)),
  ),
  // An arrow down into a tray.
  AppGlyph.download: (
    null,
    Path()
      ..moveTo(12, 4)
      ..lineTo(12, 14.5)
      ..moveTo(7.8, 10.5)
      ..lineTo(12, 14.7)
      ..lineTo(16.2, 10.5)
      ..moveTo(4.5, 15.5)
      ..lineTo(4.5, 17.5)
      ..quadraticBezierTo(4.5, 20, 7, 20)
      ..lineTo(17, 20)
      ..quadraticBezierTo(19.5, 20, 19.5, 17.5)
      ..lineTo(19.5, 15.5),
  ),
  AppGlyph.help: (
    Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 9.2)),
    Path()
      ..moveTo(9.5, 9.6)
      ..cubicTo(9.5, 6.4, 14.5, 6.4, 14.5, 9.6)
      ..cubicTo(14.5, 11.6, 12, 11.6, 12, 13.8)
      ..moveTo(12, 16.8)
      ..lineTo(12.01, 16.8),
  ),
  // A door, and an arrow going out of it.
  AppGlyph.signOut: (
    null,
    Path()
      ..moveTo(10.5, 4.5)
      ..lineTo(7, 4.5)
      ..quadraticBezierTo(4.5, 4.5, 4.5, 7)
      ..lineTo(4.5, 17)
      ..quadraticBezierTo(4.5, 19.5, 7, 19.5)
      ..lineTo(10.5, 19.5)
      ..moveTo(9.5, 12)
      ..lineTo(20, 12)
      ..moveTo(16.3, 8.3)
      ..lineTo(20, 12)
      ..lineTo(16.3, 15.7),
  ),
  // A sheet with a folded corner.
  AppGlyph.document: (
    Path()
      ..moveTo(7.5, 3.5)
      ..lineTo(14, 3.5)
      ..lineTo(19, 8.5)
      ..lineTo(19, 18)
      ..quadraticBezierTo(19, 20.5, 16.5, 20.5)
      ..lineTo(7.5, 20.5)
      ..quadraticBezierTo(5, 20.5, 5, 18)
      ..lineTo(5, 6)
      ..quadraticBezierTo(5, 3.5, 7.5, 3.5)
      ..close(),
    Path()
      ..moveTo(14, 3.8)
      ..lineTo(14, 8.5)
      ..lineTo(18.8, 8.5)
      ..moveTo(8.5, 13)
      ..lineTo(15.5, 13)
      ..moveTo(8.5, 16.5)
      ..lineTo(13, 16.5),
  ),
  AppGlyph.flag: (
    Path()
      ..moveTo(6, 4.8)
      ..cubicTo(9, 3.3, 11, 5, 13.2, 5.8)
      ..cubicTo(15.2, 6.5, 17, 6, 18.8, 5.2)
      ..lineTo(18.8, 13.4)
      ..cubicTo(17, 14.2, 15.2, 14.7, 13.2, 14)
      ..cubicTo(11, 13.2, 9, 11.5, 6, 13)
      ..close(),
    Path()
      ..moveTo(6, 4.8)
      ..lineTo(6, 20.5),
  ),
  AppGlyph.bin: (
    Path()
      ..moveTo(6.3, 7)
      ..lineTo(17.7, 7)
      ..lineTo(16.8, 18.3)
      ..quadraticBezierTo(16.6, 20.5, 14.5, 20.5)
      ..lineTo(9.5, 20.5)
      ..quadraticBezierTo(7.4, 20.5, 7.2, 18.3)
      ..close(),
    Path()
      ..moveTo(4.5, 7)
      ..lineTo(19.5, 7)
      ..moveTo(9.3, 7)
      ..lineTo(9.3, 3.8)
      ..lineTo(14.7, 3.8)
      ..lineTo(14.7, 7)
      ..moveTo(10, 10.8)
      ..lineTo(10, 16.6)
      ..moveTo(14, 10.8)
      ..lineTo(14, 16.6),
  ),
  // Two links of a chain.
  AppGlyph.link: (
    null,
    Path()
      ..moveTo(10, 14)
      ..cubicTo(11.5, 16, 14, 16, 15.6, 14.4)
      ..lineTo(18.8, 11.2)
      ..cubicTo(20.5, 9.5, 20.5, 6.8, 18.8, 5.2)
      ..cubicTo(17.2, 3.5, 14.5, 3.5, 12.8, 5.2)
      ..lineTo(11.5, 6.5)
      ..moveTo(14, 10)
      ..cubicTo(12.5, 8, 10, 8, 8.4, 9.6)
      ..lineTo(5.2, 12.8)
      ..cubicTo(3.5, 14.5, 3.5, 17.2, 5.2, 18.8)
      ..cubicTo(6.8, 20.5, 9.5, 20.5, 11.2, 18.8)
      ..lineTo(12.5, 17.5),
  ),
  // The three corner squares of a QR code.
  AppGlyph.qr: (
    Path()
      ..addRRect(_box(4, 4, 10, 10))
      ..addRRect(_box(14, 4, 20, 10))
      ..addRRect(_box(4, 14, 10, 20)),
    Path()
      ..moveTo(7, 7)
      ..lineTo(7.01, 7)
      ..moveTo(17, 7)
      ..lineTo(17.01, 7)
      ..moveTo(7, 17)
      ..lineTo(7.01, 17)
      ..moveTo(14, 14)
      ..lineTo(16.5, 14)
      ..lineTo(16.5, 16.5)
      ..moveTo(20, 14)
      ..lineTo(20, 16)
      ..moveTo(14, 19.5)
      ..lineTo(14, 20)
      ..moveTo(17.5, 20)
      ..lineTo(20, 20)
      ..lineTo(20, 19),
  ),
  // A person, crossed out beside the shoulder: not this one.
  AppGlyph.personOff: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(9.5, 8), radius: 3.5))
      ..moveTo(3, 19.5)
      ..cubicTo(3, 16, 5.8, 14, 9.5, 14)
      ..cubicTo(13.2, 14, 16, 16, 16, 19.5)
      ..close(),
    Path()
      ..moveTo(15.5, 6)
      ..lineTo(21, 11.5)
      ..moveTo(21, 6)
      ..lineTo(15.5, 11.5),
  ),
  // A card with a face on it: who somebody is.
  AppGlyph.idCard: (
    Path()..addRRect(_box(3, 5, 21, 19)),
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(8.5, 10), radius: 2))
      ..moveTo(5.8, 15.8)
      ..cubicTo(6.6, 13.5, 10.4, 13.5, 11.2, 15.8)
      ..moveTo(14, 10)
      ..lineTo(18, 10)
      ..moveTo(14, 14)
      ..lineTo(18, 14),
  ),
  // A paper clip.
  AppGlyph.clip: (
    null,
    Path()
      ..moveTo(18, 7.5)
      ..lineTo(18, 15)
      ..cubicTo(18, 22.5, 6.5, 22.5, 6.5, 15)
      ..lineTo(6.5, 7)
      ..cubicTo(6.5, 2, 14, 2, 14, 7)
      ..lineTo(14, 14.5)
      ..cubicTo(14, 17.3, 10.5, 17.3, 10.5, 14.5)
      ..lineTo(10.5, 7.5),
  ),
  AppGlyph.eye: (
    Path()
      ..moveTo(2.8, 12)
      ..cubicTo(7, 4.5, 17, 4.5, 21.2, 12)
      ..cubicTo(17, 19.5, 7, 19.5, 2.8, 12)
      ..close(),
    Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 3)),
  ),
  // A phone's battery, standing.
  AppGlyph.battery: (
    Path()..addRRect(_box(6.5, 5.5, 17.5, 20.5)),
    Path()
      ..moveTo(10, 3.5)
      ..lineTo(14, 3.5)
      ..moveTo(9.5, 16.5)
      ..lineTo(14.5, 16.5)
      ..moveTo(9.5, 13)
      ..lineTo(14.5, 13),
  ),
  // An arrow turning back.
  AppGlyph.undo: (
    null,
    Path()
      ..moveTo(8.5, 4.5)
      ..lineTo(4.5, 8.8)
      ..lineTo(8.5, 13)
      ..moveTo(4.8, 8.8)
      ..lineTo(14, 8.8)
      ..cubicTo(21.5, 8.8, 21.5, 19.5, 14, 19.5)
      ..lineTo(9, 19.5),
  ),
  // A sheet on a clipboard.
  AppGlyph.requests: (
    Path()..addRRect(_box(5, 5, 19, 20.5)),
    Path()
      ..moveTo(9, 5)
      ..lineTo(9, 3.5)
      ..lineTo(15, 3.5)
      ..lineTo(15, 5)
      ..moveTo(8.5, 10)
      ..lineTo(15.5, 10)
      ..moveTo(8.5, 13.5)
      ..lineTo(15.5, 13.5)
      ..moveTo(8.5, 17)
      ..lineTo(12.5, 17),
  ),
  AppGlyph.camera: (
    Path()
      ..moveTo(3.5, 9.5)
      ..quadraticBezierTo(3.5, 7, 6, 7)
      ..lineTo(8, 7)
      ..lineTo(9.5, 4.5)
      ..lineTo(14.5, 4.5)
      ..lineTo(16, 7)
      ..lineTo(18, 7)
      ..quadraticBezierTo(20.5, 7, 20.5, 9.5)
      ..lineTo(20.5, 17)
      ..quadraticBezierTo(20.5, 19.5, 18, 19.5)
      ..lineTo(6, 19.5)
      ..quadraticBezierTo(3.5, 19.5, 3.5, 17)
      ..close(),
    Path()..addOval(Rect.fromCircle(center: const Offset(12, 13), radius: 3.5)),
  ),
  AppGlyph.shield: (
    Path()
      ..moveTo(12, 3.5)
      ..lineTo(19, 6)
      ..lineTo(19, 11.5)
      ..cubicTo(19, 16, 16, 19, 12, 20.5)
      ..cubicTo(8, 19, 5, 16, 5, 11.5)
      ..lineTo(5, 6)
      ..close(),
    Path()
      ..moveTo(8.8, 12)
      ..lineTo(11.2, 14.4)
      ..lineTo(15.4, 10),
  ),
  // An oil lamp: a shallow clay bowl and one flame.
  AppGlyph.diyo: (
    Path()
      ..moveTo(3, 14)
      ..quadraticBezierTo(12, 16, 21, 14)
      ..cubicTo(19.6, 18.4, 16, 20.5, 12, 20.5)
      ..cubicTo(8, 20.5, 4.4, 18.4, 3, 14)
      ..close(),
    Path()
      ..moveTo(12, 3.5)
      ..cubicTo(15, 7, 14.8, 11, 12, 11.5)
      ..cubicTo(9.2, 11, 9, 7, 12, 3.5)
      ..moveTo(12, 11.5)
      ..lineTo(12, 14.6),
  ),
  AppGlyph.home: (
    Path()
      ..moveTo(4, 11.2)
      ..lineTo(12, 4.5)
      ..lineTo(20, 11.2)
      ..lineTo(20, 18)
      ..arcToPoint(const Offset(17.5, 20.5), radius: const Radius.circular(2.5), largeArc: false, clockwise: true)
      ..lineTo(6.5, 20.5)
      ..arcToPoint(const Offset(4, 18), radius: const Radius.circular(2.5), largeArc: false, clockwise: true)
      ..close(),
    Path()
      ..moveTo(9.7, 20.3)
      ..lineTo(9.7, 15.7)
      ..arcToPoint(const Offset(14.3, 15.7), radius: const Radius.circular(2.3), largeArc: false, clockwise: true)
      ..lineTo(14.3, 20.3),
  ),
  AppGlyph.event: (
    Path()
      ..moveTo(4, 8)
      ..arcToPoint(const Offset(6.5, 5.5), radius: const Radius.circular(2.5), largeArc: false, clockwise: true)
      ..lineTo(17.5, 5.5)
      ..arcToPoint(const Offset(20, 8), radius: const Radius.circular(2.5), largeArc: false, clockwise: true)
      ..lineTo(20, 17.5)
      ..arcToPoint(const Offset(17.5, 20), radius: const Radius.circular(2.5), largeArc: false, clockwise: true)
      ..lineTo(6.5, 20)
      ..arcToPoint(const Offset(4, 17.5), radius: const Radius.circular(2.5), largeArc: false, clockwise: true)
      ..close(),
    Path()
      ..moveTo(8.3, 3.5)
      ..lineTo(8.3, 7.5)
      ..moveTo(15.7, 3.5)
      ..lineTo(15.7, 7.5)
      ..moveTo(8.5, 14)
      ..lineTo(10.9, 16.3)
      ..lineTo(15.5, 11.7),
  ),
  // The calendar of [AppGlyph.event] with a plus on its page.
  AppGlyph.eventAdd: (
    Path()..addRRect(_box(4, 5.5, 20, 20)),
    Path()
      ..moveTo(8.3, 3.5)
      ..lineTo(8.3, 7.5)
      ..moveTo(15.7, 3.5)
      ..lineTo(15.7, 7.5)
      ..moveTo(12, 10.3)
      ..lineTo(12, 16.7)
      ..moveTo(8.8, 13.5)
      ..lineTo(15.2, 13.5),
  ),
  AppGlyph.tree: (
    Path()
      ..moveTo(12, 3.5)
      ..arcToPoint(const Offset(12, 9.5), radius: const Radius.circular(3), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(12, 3.5), radius: const Radius.circular(3), largeArc: false, clockwise: true)
      ..close()
      ..moveTo(5.7, 14.5)
      ..arcToPoint(const Offset(5.7, 20.5), radius: const Radius.circular(3), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(5.7, 14.5), radius: const Radius.circular(3), largeArc: false, clockwise: true)
      ..close()
      ..moveTo(18.3, 14.5)
      ..arcToPoint(const Offset(18.3, 20.5), radius: const Radius.circular(3), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(18.3, 14.5), radius: const Radius.circular(3), largeArc: false, clockwise: true)
      ..close(),
    Path()
      ..moveTo(12, 9.5)
      ..cubicTo(12, 13, 5.7, 11, 5.7, 14.5)
      ..moveTo(12, 9.5)
      ..cubicTo(12, 13, 18.3, 11, 18.3, 14.5),
  ),
  AppGlyph.people: (
    Path()
      ..moveTo(8.5, 5)
      ..arcToPoint(const Offset(8.5, 11.4), radius: const Radius.circular(3.2), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(8.5, 5), radius: const Radius.circular(3.2), largeArc: false, clockwise: true)
      ..close()
      ..moveTo(2.8, 19)
      ..cubicTo(2.8, 16, 5.3, 14, 8.5, 14)
      ..cubicTo(11.7, 14, 14.2, 16, 14.2, 19)
      ..close(),
    Path()
      ..moveTo(15.5, 5.4)
      ..arcToPoint(const Offset(15.5, 11.1), radius: const Radius.circular(3), largeArc: false, clockwise: true)
      ..moveTo(17.3, 14.3)
      ..cubicTo(19.6, 14.9, 21.2, 16.6, 21.2, 19),
  ),
  AppGlyph.user: (
    Path()
      ..moveTo(12, 4)
      ..arcToPoint(const Offset(12, 12), radius: const Radius.circular(4), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(12, 4), radius: const Radius.circular(4), largeArc: false, clockwise: true)
      ..close()
      ..moveTo(4.5, 20)
      ..cubicTo(4.5, 16.4, 7.8, 14.5, 12, 14.5)
      ..cubicTo(16.2, 14.5, 19.5, 16.4, 19.5, 20)
      ..close(),
    null,
  ),
  AppGlyph.chat: (
    Path()
      ..moveTo(12, 4.5)
      ..cubicTo(16.7, 4.5, 20.5, 7.6, 20.5, 11.5)
      ..cubicTo(20.5, 15.4, 16.7, 18.5, 12, 18.5)
      ..cubicTo(11, 18.5, 10, 18.4, 9.1, 18.1)
      ..lineTo(5, 20)
      ..lineTo(5.8, 16.6)
      ..cubicTo(4.3, 15.3, 3.5, 13.5, 3.5, 11.5)
      ..cubicTo(3.5, 7.6, 7.3, 4.5, 12, 4.5)
      ..close(),
    Path()
      ..moveTo(8.6, 11.5)
      ..lineTo(8.61, 11.5)
      ..moveTo(12, 11.5)
      ..lineTo(12.01, 11.5)
      ..moveTo(15.4, 11.5)
      ..lineTo(15.41, 11.5),
  ),
  AppGlyph.bell: (
    Path()
      ..moveTo(6, 10.5)
      ..arcToPoint(const Offset(18, 10.5), radius: const Radius.circular(6), largeArc: false, clockwise: true)
      ..cubicTo(18, 14.5, 19.8, 15.5, 19.8, 17)
      ..lineTo(4.2, 17)
      ..cubicTo(4.2, 15.5, 6, 14.5, 6, 10.5)
      ..close(),
    Path()
      ..moveTo(10, 20.2)
      ..cubicTo(11.2, 21, 12.8, 21, 14, 20.2),
  ),
  AppGlyph.pin: (
    Path()
      ..moveTo(12, 3.5)
      ..arcToPoint(const Offset(18.5, 10), radius: const Radius.circular(6.5), largeArc: false, clockwise: true)
      ..cubicTo(18.5, 14.5, 12, 20.5, 12, 20.5)
      ..cubicTo(12, 20.5, 5.5, 14.5, 5.5, 10)
      ..arcToPoint(const Offset(12, 3.5), radius: const Radius.circular(6.5), largeArc: false, clockwise: true)
      ..close(),
    Path()
      ..moveTo(12, 8)
      ..arcToPoint(const Offset(12, 12), radius: const Radius.circular(2), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(12, 8), radius: const Radius.circular(2), largeArc: false, clockwise: true)
      ..close(),
  ),
  AppGlyph.clock: (
    Path()
      ..moveTo(12, 4)
      ..arcToPoint(const Offset(12, 20), radius: const Radius.circular(8), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(12, 4), radius: const Radius.circular(8), largeArc: false, clockwise: true)
      ..close(),
    Path()
      ..moveTo(12, 8)
      ..lineTo(12, 12.3)
      ..lineTo(14.8, 14),
  ),
  AppGlyph.share: (
    Path()
      ..moveTo(6, 9.5)
      ..arcToPoint(const Offset(6, 14.9), radius: const Radius.circular(2.7), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(6, 9.5), radius: const Radius.circular(2.7), largeArc: false, clockwise: true)
      ..close()
      ..moveTo(17.5, 3.8)
      ..arcToPoint(const Offset(17.5, 9.2), radius: const Radius.circular(2.7), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(17.5, 3.8), radius: const Radius.circular(2.7), largeArc: false, clockwise: true)
      ..close()
      ..moveTo(17.5, 14.8)
      ..arcToPoint(const Offset(17.5, 20.2), radius: const Radius.circular(2.7), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(17.5, 14.8), radius: const Radius.circular(2.7), largeArc: false, clockwise: true)
      ..close(),
    Path()
      ..moveTo(8.5, 11)
      ..lineTo(15.1, 7.7)
      ..moveTo(8.5, 13.5)
      ..lineTo(15.1, 16.7),
  ),
  AppGlyph.heart: (
    Path()
      ..moveTo(12, 20)
      ..cubicTo(12, 20, 4, 15.2, 4, 9.5)
      ..arcToPoint(const Offset(12, 7.3), radius: const Radius.circular(4.3), largeArc: false, clockwise: true)
      ..arcToPoint(const Offset(20, 9.5), radius: const Radius.circular(4.3), largeArc: false, clockwise: true)
      ..cubicTo(20, 15.2, 12, 20, 12, 20)
      ..close(),
    null,
  ),
  AppGlyph.bowl: (
    Path()
      ..moveTo(3.5, 11.5)
      ..lineTo(20.5, 11.5)
      ..cubicTo(20.5, 16.2, 17, 19.5, 12, 19.5)
      ..cubicTo(7, 19.5, 3.5, 16.2, 3.5, 11.5)
      ..close(),
    Path()
      ..moveTo(8, 8.2)
      ..cubicTo(7, 7, 9, 6.2, 8, 4.8)
      ..moveTo(12, 8.2)
      ..cubicTo(11, 7, 13, 6.2, 12, 4.8)
      ..moveTo(16, 8.2)
      ..cubicTo(15, 7, 17, 6.2, 16, 4.8),
  ),
  AppGlyph.gather: (
    Path()
      ..moveTo(4, 20)
      ..lineTo(4, 11.5)
      ..lineTo(12, 5)
      ..lineTo(20, 11.5)
      ..lineTo(20, 20)
      ..close(),
    Path()
      ..moveTo(2.5, 20)
      ..lineTo(21.5, 20)
      ..moveTo(9, 20)
      ..lineTo(9, 15.5)
      ..arcToPoint(const Offset(15, 15.5), radius: const Radius.circular(3), largeArc: false, clockwise: true)
      ..lineTo(15, 20),
  ),
  AppGlyph.search: (
    Path()
      ..moveTo(11, 4.5)
      ..arcToPoint(const Offset(11, 17.5), radius: const Radius.circular(6.5), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(11, 4.5), radius: const Radius.circular(6.5), largeArc: false, clockwise: true)
      ..close(),
    Path()
      ..moveTo(16, 16)
      ..lineTo(20, 20),
  ),
  AppGlyph.target: (
    Path()
      ..moveTo(12, 5.5)
      ..arcToPoint(const Offset(12, 18.5), radius: const Radius.circular(6.5), largeArc: true, clockwise: true)
      ..arcToPoint(const Offset(12, 5.5), radius: const Radius.circular(6.5), largeArc: false, clockwise: true)
      ..close(),
    Path()
      ..moveTo(12, 2.8)
      ..lineTo(12, 5.8)
      ..moveTo(12, 18.2)
      ..lineTo(12, 21.2)
      ..moveTo(2.8, 12)
      ..lineTo(5.8, 12)
      ..moveTo(18.2, 12)
      ..lineTo(21.2, 12),
  ),
  AppGlyph.plus: (
    null,
    Path()
      ..moveTo(12, 5.5)
      ..lineTo(12, 18.5)
      ..moveTo(5.5, 12)
      ..lineTo(18.5, 12),
  ),
  AppGlyph.check: (
    null,
    Path()
      ..moveTo(5.5, 12.5)
      ..lineTo(9.8, 16.7)
      ..lineTo(18.5, 7.7),
  ),
  AppGlyph.back: (
    null,
    Path()
      ..moveTo(14.5, 5.5)
      ..lineTo(8, 12)
      ..lineTo(14.5, 18.5),
  ),
  AppGlyph.more: (
    null,
    Path()
      ..moveTo(12, 6)
      ..lineTo(12.01, 6)
      ..moveTo(12, 12)
      ..lineTo(12.01, 12)
      ..moveTo(12, 18)
      ..lineTo(12.01, 18),
  ),
  AppGlyph.close: (
    null,
    Path()
      ..moveTo(6.5, 6.5)
      ..lineTo(17.5, 17.5)
      ..moveTo(17.5, 6.5)
      ..lineTo(6.5, 17.5),
  ),
  AppGlyph.next: (
    null,
    Path()
      ..moveTo(9.5, 6)
      ..lineTo(15.5, 12)
      ..lineTo(9.5, 18),
  ),
  AppGlyph.lock: (
    Path()..addRRect(_box(5, 10.5, 19, 20)),
    Path()
      ..moveTo(8, 10.3)
      ..lineTo(8, 8)
      ..arcToPoint(const Offset(16, 8), radius: const Radius.circular(4), largeArc: false, clockwise: true)
      ..lineTo(16, 10.3)
      ..moveTo(12, 14.4)
      ..lineTo(12, 16.2),
  ),
  AppGlyph.settings: (
    _cog(),
    Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 2.7)),
  ),
  AppGlyph.edit: (
    Path()
      ..moveTo(4.5, 19.5)
      ..lineTo(5.4, 15.4)
      ..lineTo(15.4, 5.4)
      ..arcToPoint(const Offset(18.6, 8.6), radius: const Radius.circular(2.3), largeArc: false, clockwise: true)
      ..lineTo(8.6, 18.6)
      ..close(),
    Path()
      ..moveTo(13.4, 7.4)
      ..lineTo(16.6, 10.6),
  ),
  AppGlyph.addPerson: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(9.5, 8.3), radius: 3.6))
      ..moveTo(3, 19.5)
      ..cubicTo(3, 16.2, 5.8, 14.5, 9.5, 14.5)
      ..cubicTo(13.2, 14.5, 16, 16.2, 16, 19.5)
      ..close(),
    Path()
      ..moveTo(18.5, 7.5)
      ..lineTo(18.5, 13)
      ..moveTo(15.75, 10.25)
      ..lineTo(21.25, 10.25),
  ),
  AppGlyph.phone: (
    Path()
      ..moveTo(6.6, 4.5)
      ..lineTo(8.8, 4.5)
      ..lineTo(10.4, 8.6)
      ..lineTo(8.5, 10.2)
      ..cubicTo(9.5, 12.5, 11.5, 14.5, 13.8, 15.5)
      ..lineTo(15.4, 13.6)
      ..lineTo(19.5, 15.2)
      ..lineTo(19.5, 17.4)
      ..cubicTo(19.5, 18.7, 18.5, 19.6, 17.2, 19.5)
      ..cubicTo(10.3, 19, 5, 13.7, 4.5, 6.8)
      ..cubicTo(4.4, 5.5, 5.3, 4.5, 6.6, 4.5)
      ..close(),
    null,
  ),
  AppGlyph.mail: (
    Path()..addRRect(_box(3.5, 6, 20.5, 18.5)),
    Path()
      ..moveTo(4.4, 7.6)
      ..lineTo(12, 13.2)
      ..lineTo(19.6, 7.6),
  ),
  AppGlyph.photo: (
    Path()..addRRect(_box(3.5, 5, 20.5, 19)),
    Path()
      ..moveTo(4.2, 17)
      ..lineTo(9.3, 11.8)
      ..lineTo(13.4, 15.9)
      ..lineTo(15.6, 13.8)
      ..lineTo(19.8, 17.6)
      ..addOval(Rect.fromCircle(center: const Offset(15.6, 9.2), radius: 1.3)),
  ),
  AppGlyph.send: (
    Path()
      ..moveTo(4.5, 5)
      ..lineTo(20.5, 12)
      ..lineTo(4.5, 19)
      ..lineTo(6.7, 12)
      ..close(),
    Path()
      ..moveTo(6.7, 12)
      ..lineTo(12.5, 12),
  ),
  // Two grown-ups with a child between them.
  AppGlyph.family: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(6.5, 6.8), radius: 2.8))
      ..addOval(Rect.fromCircle(center: const Offset(17.5, 6.8), radius: 2.8))
      ..addOval(Rect.fromCircle(center: const Offset(12, 13.2), radius: 2.1))
      ..moveTo(7.8, 20.5)
      ..cubicTo(7.8, 18.6, 9.6, 17.6, 12, 17.6)
      ..cubicTo(14.4, 17.6, 16.2, 18.6, 16.2, 20.5)
      ..close(),
    Path()
      ..moveTo(2.5, 17.5)
      ..cubicTo(2.5, 14.2, 4.2, 12.4, 7.4, 12.6)
      ..moveTo(21.5, 17.5)
      ..cubicTo(21.5, 14.2, 19.8, 12.4, 16.6, 12.6),
  ),
  // One person, chosen.
  AppGlyph.follow: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(9.5, 8.3), radius: 3.6))
      ..moveTo(3, 19.5)
      ..cubicTo(3, 16.2, 5.8, 14.5, 9.5, 14.5)
      ..cubicTo(13.2, 14.5, 16, 16.2, 16, 19.5)
      ..close(),
    Path()
      ..moveTo(15.9, 10.4)
      ..lineTo(17.9, 12.4)
      ..lineTo(21.6, 8.3),
  ),
  // A written page.
  AppGlyph.post: (
    Path()..addRRect(_box(5, 4, 19, 20)),
    Path()
      ..moveTo(8.5, 8.7)
      ..lineTo(15.5, 8.7)
      ..moveTo(8.5, 12.2)
      ..lineTo(15.5, 12.2)
      ..moveTo(8.5, 15.7)
      ..lineTo(12.5, 15.7),
  ),
  AppGlyph.info: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 9.2)),
    Path()
      ..moveTo(12, 11)
      ..lineTo(12, 16.5)
      ..moveTo(12, 7.8)
      ..lineTo(12.01, 7.8),
  ),
  AppGlyph.done: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 9.2)),
    Path()
      ..moveTo(8.2, 12.3)
      ..lineTo(10.9, 15)
      ..lineTo(15.8, 9.6),
  ),
  AppGlyph.warning: (
    Path()
      ..moveTo(12, 4.5)
      ..lineTo(20.8, 19.5)
      ..lineTo(3.2, 19.5)
      ..close(),
    Path()
      ..moveTo(12, 10)
      ..lineTo(12, 14)
      ..moveTo(12, 16.8)
      ..lineTo(12.01, 16.8),
  ),
  // Sand in a glass: waiting for somebody.
  AppGlyph.waiting: (
    Path()
      ..moveTo(7, 3.8)
      ..lineTo(17, 3.8)
      ..cubicTo(17, 8, 14.5, 10, 12, 12)
      ..cubicTo(9.5, 10, 7, 8, 7, 3.8)
      ..close()
      ..moveTo(12, 12)
      ..cubicTo(14.5, 14, 17, 16, 17, 20.2)
      ..lineTo(7, 20.2)
      ..cubicTo(7, 16, 9.5, 14, 12, 12)
      ..close(),
    Path()
      ..moveTo(5.5, 3.8)
      ..lineTo(18.5, 3.8)
      ..moveTo(5.5, 20.2)
      ..lineTo(18.5, 20.2),
  ),
  AppGlyph.expand: (
    null,
    Path()
      ..moveTo(6, 9.5)
      ..lineTo(12, 15.5)
      ..lineTo(18, 9.5),
  ),
  AppGlyph.collapse: (
    null,
    Path()
      ..moveTo(6, 14.5)
      ..lineTo(12, 8.5)
      ..lineTo(18, 14.5),
  ),
  AppGlyph.eyeOff: (
    Path()
      ..moveTo(2.8, 12)
      ..cubicTo(7, 4.5, 17, 4.5, 21.2, 12)
      ..cubicTo(17, 19.5, 7, 19.5, 2.8, 12)
      ..close(),
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 3))
      ..moveTo(4.5, 4)
      ..lineTo(19.5, 20),
  ),
  AppGlyph.refresh: (
    null,
    Path()
      ..moveTo(18.9, 8.5)
      ..cubicTo(17.6, 6, 15, 4.5, 12, 4.5)
      ..cubicTo(7.9, 4.5, 4.5, 7.9, 4.5, 12)
      ..cubicTo(4.5, 16.1, 7.9, 19.5, 12, 19.5)
      ..cubicTo(15.5, 19.5, 18.4, 17.1, 19.3, 14)
      ..moveTo(19.4, 4.2)
      ..lineTo(19, 8.8)
      ..lineTo(14.5, 8.4),
  ),
  // A clock turned back: what happened before.
  AppGlyph.history: (
    null,
    Path()
      ..moveTo(4.8, 9.5)
      ..cubicTo(6, 6.5, 8.8, 4.5, 12, 4.5)
      ..cubicTo(16.1, 4.5, 19.5, 7.9, 19.5, 12)
      ..cubicTo(19.5, 16.1, 16.1, 19.5, 12, 19.5)
      ..cubicTo(8.5, 19.5, 5.6, 17.1, 4.7, 14)
      ..moveTo(4.3, 5)
      ..lineTo(4.7, 9.8)
      ..lineTo(9.3, 9.3)
      ..moveTo(12, 8.5)
      ..lineTo(12, 12.3)
      ..lineTo(14.6, 13.8),
  ),
  AppGlyph.eventOff: (
    Path()
      ..addRRect(_box(4, 5.5, 20, 20)),
    Path()
      ..moveTo(8.3, 3.5)
      ..lineTo(8.3, 7.5)
      ..moveTo(15.7, 3.5)
      ..lineTo(15.7, 7.5)
      ..moveTo(9.5, 11.5)
      ..lineTo(14.5, 16.5)
      ..moveTo(14.5, 11.5)
      ..lineTo(9.5, 16.5),
  ),
  AppGlyph.copy: (
    Path()
      ..addRRect(_box(8.5, 8.5, 20, 20)),
    Path()
      ..moveTo(15.5, 5)
      ..cubicTo(15.3, 4.3, 14.6, 4, 14, 4)
      ..lineTo(6, 4)
      ..quadraticBezierTo(4, 4, 4, 6)
      ..lineTo(4, 14)
      ..cubicTo(4, 14.7, 4.4, 15.3, 5, 15.5),
  ),
  AppGlyph.paste: (
    Path()
      ..addRRect(_box(5, 5, 19, 20.5)),
    Path()
      ..moveTo(9, 5)
      ..lineTo(9, 3.5)
      ..lineTo(15, 3.5)
      ..lineTo(15, 5)
      ..moveTo(12, 9)
      ..lineTo(12, 16)
      ..moveTo(9, 13.2)
      ..lineTo(12, 16.2)
      ..lineTo(15, 13.2),
  ),
  AppGlyph.forward: (
    null,
    Path()
      ..moveTo(4.5, 12)
      ..lineTo(19, 12)
      ..moveTo(13, 6)
      ..lineTo(19, 12)
      ..lineTo(13, 18),
  ),
  AppGlyph.up: (
    null,
    Path()
      ..moveTo(12, 19.5)
      ..lineTo(12, 5)
      ..moveTo(6, 11)
      ..lineTo(12, 5)
      ..lineTo(18, 11),
  ),
  AppGlyph.down: (
    null,
    Path()
      ..moveTo(12, 4.5)
      ..lineTo(12, 19)
      ..moveTo(6, 13)
      ..lineTo(12, 19)
      ..lineTo(18, 13),
  ),
  AppGlyph.addCircle: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 8.5)),
    Path()
      ..moveTo(12, 8)
      ..lineTo(12, 16)
      ..moveTo(8, 12)
      ..lineTo(16, 12),
  ),
  AppGlyph.removeCircle: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 8.5)),
    Path()
      ..moveTo(8, 12)
      ..lineTo(16, 12),
  ),
  // An empty choice.
  AppGlyph.ring: (
    null,
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 9.5)),
  ),
  // The choice made.
  AppGlyph.ringChosen: (
    null,
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 9.5))
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: .8))
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 2.2))
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 3.4)),
  ),
  // A solid dot.
  AppGlyph.record: (
    null,
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: .8))
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 2.2))
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 3.6))
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 5)),
  ),
  AppGlyph.bellOff: (
    Path()
      ..moveTo(6, 10.5)
      ..cubicTo(6, 7.2, 8.7, 4.5, 12, 4.5)
      ..cubicTo(15.3, 4.5, 18, 7.2, 18, 10.5)
      ..cubicTo(18, 14.5, 19.8, 15.5, 19.8, 17)
      ..lineTo(4.2, 17)
      ..cubicTo(4.2, 15.5, 6, 14.5, 6, 10.5)
      ..close(),
    Path()
      ..moveTo(10, 20.2)
      ..cubicTo(11.2, 21, 12.8, 21, 14, 20.2)
      ..moveTo(4, 4)
      ..lineTo(20, 20),
  ),
  AppGlyph.clockOff: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 8)),
    Path()
      ..moveTo(12, 8)
      ..lineTo(12, 12.3)
      ..lineTo(14.8, 14)
      ..moveTo(4, 4)
      ..lineTo(20, 20),
  ),
  AppGlyph.addPhoto: (
    Path()
      ..moveTo(12.5, 5)
      ..lineTo(6, 5)
      ..quadraticBezierTo(3.5, 5, 3.5, 7.5)
      ..lineTo(3.5, 16.5)
      ..quadraticBezierTo(3.5, 19, 6, 19)
      ..lineTo(18, 19)
      ..quadraticBezierTo(20.5, 19, 20.5, 16.5)
      ..lineTo(20.5, 11.5),
    Path()
      ..moveTo(4.2, 17)
      ..lineTo(9.3, 11.8)
      ..lineTo(13.4, 15.9)
      ..lineTo(15.6, 13.8)
      ..lineTo(19.8, 17.6)
      ..moveTo(17.8, 3)
      ..lineTo(17.8, 9)
      ..moveTo(14.8, 6)
      ..lineTo(20.8, 6),
  ),
  // A picture that cannot be shown.
  AppGlyph.photoOff: (
    Path()
      ..addRRect(_box(3.5, 5, 20.5, 19)),
    Path()
      ..moveTo(4.2, 17)
      ..lineTo(9.3, 11.8)
      ..lineTo(13.4, 15.9)
      ..moveTo(4, 3.5)
      ..lineTo(20, 20.5),
  ),
  AppGlyph.cameraOff: (
    Path()
      ..moveTo(3.5, 9.5)
      ..quadraticBezierTo(3.5, 7, 6, 7)
      ..lineTo(8, 7)
      ..lineTo(9.5, 4.5)
      ..lineTo(14.5, 4.5)
      ..lineTo(16, 7)
      ..lineTo(18, 7)
      ..quadraticBezierTo(20.5, 7, 20.5, 9.5)
      ..lineTo(20.5, 17)
      ..quadraticBezierTo(20.5, 19.5, 18, 19.5)
      ..lineTo(6, 19.5)
      ..quadraticBezierTo(3.5, 19.5, 3.5, 17)
      ..close(),
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 13), radius: 3.5))
      ..moveTo(4, 3.5)
      ..lineTo(20, 20.5),
  ),
  AppGlyph.personSearch: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(9.5, 8), radius: 3.5)),
    Path()
      ..moveTo(3, 19.5)
      ..cubicTo(3, 16, 5.8, 14, 9.5, 14)
      ..cubicTo(10.4, 14, 11.2, 14.1, 11.9, 14.4)
      ..addOval(Rect.fromCircle(center: const Offset(16, 15.5), radius: 3.3))
      ..moveTo(18.4, 17.9)
      ..lineTo(21, 20.5),
  ),
  AppGlyph.peopleOff: (
    Path()
      ..moveTo(8.5, 5)
      ..cubicTo(10.3, 5, 11.7, 6.4, 11.7, 8.2)
      ..cubicTo(11.7, 10, 10.3, 11.4, 8.5, 11.4)
      ..cubicTo(6.7, 11.4, 5.3, 10, 5.3, 8.2)
      ..cubicTo(5.3, 6.4, 6.7, 5, 8.5, 5)
      ..close()
      ..moveTo(2.8, 19)
      ..cubicTo(2.8, 16, 5.3, 14, 8.5, 14)
      ..cubicTo(11.7, 14, 14.2, 16, 14.2, 19)
      ..close(),
    Path()
      ..moveTo(15.8, 6.5)
      ..lineTo(21.3, 12)
      ..moveTo(21.3, 6.5)
      ..lineTo(15.8, 12),
  ),
  // A cloud struck through: no connection.
  AppGlyph.offline: (
    Path()
      ..moveTo(7, 18.5)
      ..cubicTo(4.8, 18.5, 3, 16.8, 3, 14.6)
      ..cubicTo(3, 12.6, 4.5, 11, 6.4, 10.8)
      ..cubicTo(6.8, 7.8, 9.2, 5.8, 12, 5.8)
      ..cubicTo(14.8, 5.8, 17.2, 7.8, 17.6, 10.8)
      ..cubicTo(19.5, 11, 21, 12.6, 21, 14.6)
      ..cubicTo(21, 16.8, 19.2, 18.5, 17, 18.5)
      ..close(),
    Path()
      ..moveTo(4, 4)
      ..lineTo(20, 20),
  ),
  AppGlyph.key: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(8, 12), radius: 4.2)),
    Path()
      ..moveTo(12.2, 12)
      ..lineTo(21, 12)
      ..moveTo(18, 12)
      ..lineTo(18, 15.5)
      ..moveTo(21, 12)
      ..lineTo(21, 14.5)
      ..moveTo(7, 12)
      ..lineTo(7.01, 12),
  ),
  AppGlyph.video: (
    Path()
      ..addRRect(_box(3, 6.5, 15, 17.5)),
    Path()
      ..moveTo(15, 10.5)
      ..lineTo(21, 7.5)
      ..lineTo(21, 16.5)
      ..lineTo(15, 13.5),
  ),
  AppGlyph.mic: (
    Path()
      ..moveTo(12, 3.5)
      ..cubicTo(13.8, 3.5, 15, 4.8, 15, 6.5)
      ..lineTo(15, 11.5)
      ..cubicTo(15, 13.2, 13.8, 14.5, 12, 14.5)
      ..cubicTo(10.2, 14.5, 9, 13.2, 9, 11.5)
      ..lineTo(9, 6.5)
      ..cubicTo(9, 4.8, 10.2, 3.5, 12, 3.5)
      ..close(),
    Path()
      ..moveTo(5.8, 11.5)
      ..cubicTo(5.8, 15, 8.4, 17.7, 12, 17.7)
      ..cubicTo(15.6, 17.7, 18.2, 15, 18.2, 11.5)
      ..moveTo(12, 17.7)
      ..lineTo(12, 20.5)
      ..moveTo(9, 20.5)
      ..lineTo(15, 20.5),
  ),
  AppGlyph.play: (
    Path()
      ..moveTo(8, 5)
      ..lineTo(19, 12)
      ..lineTo(8, 19)
      ..close(),
    null,
  ),
  AppGlyph.pause: (
    Path()
      ..addRRect(_box(6.5, 5, 10, 19))
      ..addRRect(_box(14, 5, 17.5, 19)),
    null,
  ),
  AppGlyph.reply: (
    null,
    Path()
      ..moveTo(9.5, 5.5)
      ..lineTo(4, 11)
      ..lineTo(9.5, 16.5)
      ..moveTo(4.5, 11)
      ..lineTo(13, 11)
      ..cubicTo(17.5, 11, 20, 14, 20, 19),
  ),
  AppGlyph.globe: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 8.5)),
    Path()
      ..moveTo(3.5, 12)
      ..lineTo(20.5, 12)
      ..moveTo(12, 3.5)
      ..cubicTo(9.5, 6, 8.5, 9, 8.5, 12)
      ..cubicTo(8.5, 15, 9.5, 18, 12, 20.5)
      ..cubicTo(14.5, 18, 15.5, 15, 15.5, 12)
      ..cubicTo(15.5, 9, 14.5, 6, 12, 3.5),
  ),
  AppGlyph.child: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12.5), radius: 8)),
    Path()
      ..moveTo(12, 4.5)
      ..cubicTo(11.5, 2.5, 14.5, 2, 14.5, 3.8)
      ..moveTo(9, 11.5)
      ..lineTo(9.01, 11.5)
      ..moveTo(15, 11.5)
      ..lineTo(15.01, 11.5)
      ..moveTo(9.5, 15.5)
      ..quadraticBezierTo(12, 17.8, 14.5, 15.5),
  ),
  AppGlyph.signIn: (
    null,
    Path()
      ..moveTo(13.5, 4.5)
      ..lineTo(17, 4.5)
      ..quadraticBezierTo(19.5, 4.5, 19.5, 7)
      ..lineTo(19.5, 17)
      ..quadraticBezierTo(19.5, 19.5, 17, 19.5)
      ..lineTo(13.5, 19.5)
      ..moveTo(4, 12)
      ..lineTo(14.5, 12)
      ..moveTo(10.8, 8.3)
      ..lineTo(14.5, 12)
      ..lineTo(10.8, 15.7),
  ),
  AppGlyph.linkOff: (
    null,
    Path()
      ..moveTo(11.5, 6.5)
      ..lineTo(12.8, 5.2)
      ..cubicTo(14.5, 3.5, 17.2, 3.5, 18.8, 5.2)
      ..cubicTo(20.5, 6.8, 20.5, 9.5, 18.8, 11.2)
      ..lineTo(17.5, 12.5)
      ..moveTo(12.5, 17.5)
      ..lineTo(11.2, 18.8)
      ..cubicTo(9.5, 20.5, 6.8, 20.5, 5.2, 18.8)
      ..cubicTo(3.5, 17.2, 3.5, 14.5, 5.2, 12.8)
      ..lineTo(6.5, 11.5)
      ..moveTo(4, 4)
      ..lineTo(20, 20),
  ),
  AppGlyph.scan: (
    null,
    Path()
      ..moveTo(4, 8.5)
      ..lineTo(4, 6)
      ..quadraticBezierTo(4, 4, 6, 4)
      ..lineTo(8.5, 4)
      ..moveTo(15.5, 4)
      ..lineTo(18, 4)
      ..quadraticBezierTo(20, 4, 20, 6)
      ..lineTo(20, 8.5)
      ..moveTo(20, 15.5)
      ..lineTo(20, 18)
      ..quadraticBezierTo(20, 20, 18, 20)
      ..lineTo(15.5, 20)
      ..moveTo(8.5, 20)
      ..lineTo(6, 20)
      ..quadraticBezierTo(4, 20, 4, 18)
      ..lineTo(4, 15.5)
      ..moveTo(7, 12)
      ..lineTo(17, 12),
  ),
  AppGlyph.inbox: (
    Path()
      ..moveTo(4, 13.5)
      ..lineTo(6.5, 5)
      ..lineTo(17.5, 5)
      ..lineTo(20, 13.5)
      ..lineTo(20, 17)
      ..quadraticBezierTo(20, 19.5, 17.5, 19.5)
      ..lineTo(6.5, 19.5)
      ..quadraticBezierTo(4, 19.5, 4, 17)
      ..close(),
    Path()
      ..moveTo(4, 13.5)
      ..lineTo(8.5, 13.5)
      ..cubicTo(8.5, 15.5, 10, 16.5, 12, 16.5)
      ..cubicTo(14, 16.5, 15.5, 15.5, 15.5, 13.5)
      ..lineTo(20, 13.5),
  ),
  AppGlyph.megaphone: (
    Path()
      ..moveTo(4, 9.5)
      ..lineTo(9, 9.5)
      ..lineTo(18, 5)
      ..lineTo(18, 18)
      ..lineTo(9, 13.5)
      ..lineTo(4, 13.5)
      ..close(),
    Path()
      ..moveTo(7, 13.8)
      ..lineTo(8.5, 19.5)
      ..lineTo(11, 19.5)
      ..lineTo(10, 14)
      ..moveTo(20.5, 9.5)
      ..lineTo(20.5, 13.5),
  ),
  AppGlyph.route: (
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(6.5, 17.5), radius: 2.5))
      ..addOval(Rect.fromCircle(center: const Offset(17.5, 6.5), radius: 2.5)),
    Path()
      ..moveTo(9, 17.5)
      ..lineTo(15, 17.5)
      ..cubicTo(18.5, 17.5, 18.5, 12, 15, 12)
      ..lineTo(9, 12)
      ..cubicTo(5.5, 12, 5.5, 6.5, 9, 6.5)
      ..lineTo(15, 6.5),
  ),
  AppGlyph.list: (
    null,
    Path()
      ..moveTo(9, 6.5)
      ..lineTo(20, 6.5)
      ..moveTo(9, 12)
      ..lineTo(20, 12)
      ..moveTo(9, 17.5)
      ..lineTo(20, 17.5)
      ..moveTo(4.5, 6.5)
      ..lineTo(4.51, 6.5)
      ..moveTo(4.5, 12)
      ..lineTo(4.51, 12)
      ..moveTo(4.5, 17.5)
      ..lineTo(4.51, 17.5),
  ),
  AppGlyph.map: (
    Path()
      ..moveTo(3.5, 6.5)
      ..lineTo(9, 4.5)
      ..lineTo(15, 6.5)
      ..lineTo(20.5, 4.5)
      ..lineTo(20.5, 17.5)
      ..lineTo(15, 19.5)
      ..lineTo(9, 17.5)
      ..lineTo(3.5, 19.5)
      ..close(),
    Path()
      ..moveTo(9, 4.5)
      ..lineTo(9, 17.5)
      ..moveTo(15, 6.5)
      ..lineTo(15, 19.5),
  ),
  AppGlyph.moreAcross: (
    null,
    Path()
      ..moveTo(6, 12)
      ..lineTo(6.01, 12)
      ..moveTo(12, 12)
      ..lineTo(12.01, 12)
      ..moveTo(18, 12)
      ..lineTo(18.01, 12),
  ),
  AppGlyph.minus: (
    null,
    Path()
      ..moveTo(5.5, 12)
      ..lineTo(18.5, 12),
  ),
  // The sun going down.
  AppGlyph.sunset: (
    Path()
      ..moveTo(7, 17)
      ..cubicTo(7, 14.2, 9.2, 12, 12, 12)
      ..cubicTo(14.8, 12, 17, 14.2, 17, 17)
      ..close(),
    Path()
      ..moveTo(3, 17)
      ..lineTo(21, 17)
      ..moveTo(6, 20.5)
      ..lineTo(18, 20.5)
      ..moveTo(12, 5)
      ..lineTo(12, 8)
      ..moveTo(5.2, 9.5)
      ..lineTo(7.2, 11.5)
      ..moveTo(18.8, 9.5)
      ..lineTo(16.8, 11.5),
  ),
  AppGlyph.cake: (
    Path()
      ..moveTo(4.5, 12.5)
      ..quadraticBezierTo(4.5, 11, 6, 11)
      ..lineTo(18, 11)
      ..quadraticBezierTo(19.5, 11, 19.5, 12.5)
      ..lineTo(19.5, 20)
      ..lineTo(4.5, 20)
      ..close(),
    Path()
      ..moveTo(4.5, 15)
      ..cubicTo(7, 17, 9.5, 14, 12, 15.5)
      ..cubicTo(14.5, 17, 17, 14, 19.5, 15)
      ..moveTo(12, 11)
      ..lineTo(12, 7.5)
      ..moveTo(12, 4)
      ..lineTo(12.01, 4.8),
  ),
  AppGlyph.mobile: (
    Path()
      ..addRRect(_box(7, 3.5, 17, 20.5)),
    Path()
      ..moveTo(10.8, 17.5)
      ..lineTo(13.2, 17.5),
  ),
  AppGlyph.flask: (
    Path()
      ..moveTo(10, 4)
      ..lineTo(10, 9.5)
      ..lineTo(5, 18)
      ..quadraticBezierTo(4, 20.5, 6.5, 20.5)
      ..lineTo(17.5, 20.5)
      ..quadraticBezierTo(20, 20.5, 19, 18)
      ..lineTo(14, 9.5)
      ..lineTo(14, 4),
    Path()
      ..moveTo(8.5, 4)
      ..lineTo(15.5, 4)
      ..moveTo(7.5, 14.5)
      ..lineTo(16.5, 14.5),
  ),
};
