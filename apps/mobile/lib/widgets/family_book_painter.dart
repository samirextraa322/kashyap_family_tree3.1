import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../services/family_book/book_layout.dart';
import '../theme/app_theme.dart';
import 'look/dhaka.dart';

/// 200 dots per inch on A4.
const bookPixelWidth = 1654, bookPixelHeight = 2339;

/// Always the light colours: the book is made to be printed.
TextStyle bookTextStyle(BookStyle style) {
  TextStyle of(double size,
          [FontWeight weight = FontWeight.w400,
          Color? color]) =>
      TextStyle(
          fontFamily: 'Mukta',
          fontFamilyFallback: const ['NotoSansDevanagari'],
          fontSize: size,
          fontWeight: weight,
          color: color ?? AppColors.light.text,
          height: 1.35,
          decoration: TextDecoration.none);
  return switch (style) {
    BookStyle.coverKicker => of(15, FontWeight.w600, AppColors.light.marigoldInk),
    BookStyle.coverTitle => of(44, FontWeight.w700, AppTheme.sindoor),
    BookStyle.coverFamily => of(24, FontWeight.w700),
    BookStyle.coverNote => of(15, FontWeight.w500),
    BookStyle.pageTitle => of(26, FontWeight.w700, AppTheme.sindoor),
    BookStyle.section => of(20, FontWeight.w700, AppTheme.sindoor),
    BookStyle.familyName => of(16, FontWeight.w700),
    BookStyle.body => of(12.5, FontWeight.w500),
    BookStyle.meta => of(10, FontWeight.w400, AppColors.light.muted),
    BookStyle.label => of(11, FontWeight.w700, AppTheme.sindoor),
    BookStyle.statNumber => of(30, FontWeight.w700, AppTheme.sindoor),
    BookStyle.indexLetter => of(14, FontWeight.w700, AppTheme.sindoor),
    BookStyle.indexName => of(11.5),
    BookStyle.footer => of(9.5, FontWeight.w400, AppColors.light.muted),
  };
}

TextPainter _textPainter(
        String text, BookStyle style, double width, BookAlign align) =>
    TextPainter(
        text: TextSpan(text: text, style: bookTextStyle(style)),
        textDirection: TextDirection.ltr,
        textAlign: switch (align) {
          BookAlign.left => TextAlign.left,
          BookAlign.center => TextAlign.center,
          BookAlign.right => TextAlign.right,
        })
      ..layout(minWidth: width, maxWidth: width);

/// The measure the page layout uses: the same text engine that draws.
double measureBookText(String text, BookStyle style, double width) {
  final painter = _textPainter(text, style, width, BookAlign.left);
  final height = painter.height;
  painter.dispose();
  return height;
}

/// Draws one page in A4 points.
void paintBookPage(Canvas canvas, BookPage page) {
  canvas.drawRect(const Rect.fromLTWH(0, 0, bookPageWidth, bookPageHeight),
      Paint()..color = Colors.white);
  for (final element in page.elements) {
    switch (element) {
      case BookText():
        final painter = _textPainter(
            element.text, element.style, element.width, element.align);
        painter.paint(canvas, Offset(element.x, element.y));
        painter.dispose();
      case BookShape():
        _paintShape(canvas, element);
    }
  }
}

void _ribbon(Canvas canvas, Rect rect) {
  canvas.save();
  canvas.translate(rect.left, rect.top);
  const DhakaPainter().paint(canvas, rect.size);
  canvas.restore();
}

void _paintShape(Canvas canvas, BookShape shape) {
  final rect = Rect.fromLTWH(shape.x, shape.y, shape.width, shape.height);
  Paint line(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;
  Paint fill(Color color) => Paint()..color = color;
  switch (shape.kind) {
    case BookShapeKind.card:
      final card = RRect.fromRectAndRadius(rect, const Radius.circular(12));
      canvas.drawRRect(card, line(AppColors.light.branch, .8));
    case BookShapeKind.tint:
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(14)),
          fill(AppColors.light.softPeach));
    case BookShapeKind.rule:
      canvas.drawLine(
          rect.topLeft, rect.topRight, line(AppColors.light.outline, .8));
    case BookShapeKind.goldRule:
      canvas.drawLine(rect.topLeft, rect.topRight, line(AppTheme.gold, 1));
    case BookShapeKind.dots:
      final paint = fill(AppColors.light.branch);
      for (var x = rect.left; x <= rect.right; x += 5) {
        canvas.drawCircle(Offset(x, rect.top), .6, paint);
      }
    case BookShapeKind.dot:
      canvas.drawCircle(rect.center, rect.width / 2, fill(AppTheme.marigold));
    case BookShapeKind.diamond:
      final c = rect.center, h = rect.height / 2;
      canvas.drawLine(Offset(rect.left, c.dy), Offset(c.dx - h - 6, c.dy),
          line(AppTheme.gold, 1));
      canvas.drawLine(Offset(c.dx + h + 6, c.dy), Offset(rect.right, c.dy),
          line(AppTheme.gold, 1));
      Path diamond(double r) => Path()
        ..moveTo(c.dx, c.dy - r)
        ..lineTo(c.dx + r, c.dy)
        ..lineTo(c.dx, c.dy + r)
        ..lineTo(c.dx - r, c.dy)
        ..close();
      canvas.drawPath(diamond(h), fill(AppTheme.sindoor));
      canvas.drawPath(diamond(h * .4), fill(AppTheme.marigold));
    case BookShapeKind.arch:
      // The pointed temple-window arch of the app's photos, as two fine lines.
      Path arch(Rect r) {
        final shoulder = r.top + r.width * .42;
        return Path()
          ..moveTo(r.left, r.bottom)
          ..lineTo(r.left, shoulder)
          ..cubicTo(r.left, r.top + r.width * .16, r.left + r.width * .3,
              r.top + r.width * .1, r.center.dx, r.top)
          ..cubicTo(r.right - r.width * .3, r.top + r.width * .1, r.right,
              r.top + r.width * .16, r.right, shoulder)
          ..lineTo(r.right, r.bottom)
          ..close();
      }
      canvas.drawPath(arch(rect), line(AppTheme.gold, 1.6));
      canvas.drawPath(arch(rect.deflate(7)), line(AppColors.light.branch, .7));
    case BookShapeKind.tree:
      _paintTree(canvas, rect);
    case BookShapeKind.ribbon:
      _ribbon(canvas, rect);
    case BookShapeKind.sideRibbon:
      canvas.save();
      canvas.translate(rect.right, rect.top);
      canvas.rotate(math.pi / 2);
      _ribbon(canvas, Rect.fromLTWH(0, 0, rect.height, rect.width));
      canvas.restore();
  }
}

/// A family tree as a woven motif: one root, a few branches, diamond leaves.
void _paintTree(Canvas canvas, Rect rect) {
  Offset at(double x, double y) =>
      Offset(rect.left + rect.width * x, rect.top + rect.height * y);
  final branch = Paint()
    ..color = AppTheme.gold
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  void limb(Offset from, Offset to, double width) => canvas.drawPath(
      Path()
        ..moveTo(from.dx, from.dy)
        ..cubicTo(from.dx, (from.dy + to.dy) / 2, to.dx,
            (from.dy + to.dy) / 2, to.dx, to.dy),
      branch..strokeWidth = width);
  void leaf(Offset c, double r, Color color) => canvas.drawPath(
      Path()
        ..moveTo(c.dx, c.dy - r)
        ..lineTo(c.dx + r, c.dy)
        ..lineTo(c.dx, c.dy + r)
        ..lineTo(c.dx - r, c.dy)
        ..close(),
      Paint()..color = color);

  final root = at(.5, 1), fork = at(.5, .66);
  canvas.drawLine(root, fork, branch..strokeWidth = 3);
  for (final side in const [-1.0, 1.0]) {
    final knot = at(.5 + side * .24, .42);
    limb(fork, knot, 2);
    for (final (x, y) in const [(.45, .2), (.25, .06), (.08, .24)]) {
      final tip = at(.5 + side * x, y);
      limb(knot, tip, 1);
      leaf(tip, 7, AppTheme.dhakaGreen);
    }
    leaf(knot, 8, AppTheme.marigold);
  }
  limb(fork, at(.5, .1), 1.5);
  leaf(at(.5, .08), 9, AppTheme.sindoor);
  leaf(fork, 8, AppTheme.sindoor);
  canvas.drawLine(at(.3, 1), at(.7, 1), branch..strokeWidth = 1);
}

/// One page as raw RGBA pixels, for the PDF.
Future<Uint8List> renderBookPage(BookPage page,
    {int width = bookPixelWidth, int height = bookPixelHeight}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(width / bookPageWidth, height / bookPageHeight);
  paintBookPage(canvas, page);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

/// A page on the screen, drawn the same way as in the file.
class BookPagePreview extends StatelessWidget {
  const BookPagePreview(this.page, {super.key});

  final BookPage page;

  @override
  Widget build(BuildContext context) => FittedBox(
        child: SizedBox(
          width: bookPageWidth,
          height: bookPageHeight,
          child: CustomPaint(painter: _PreviewPainter(page)),
        ),
      );
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.page);

  final BookPage page;

  @override
  void paint(Canvas canvas, Size size) => paintBookPage(canvas, page);

  @override
  bool shouldRepaint(_PreviewPainter oldDelegate) => oldDelegate.page != page;
}
