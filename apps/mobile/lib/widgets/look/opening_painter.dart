import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'opening.dart' show OpeningKind;

// Geometry and timelines ported from the approved b.html and c.html draw(t).
// Only the HTML Home reconstruction is replaced by transparency and a live slot.
double _p(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
double _out(double x) => 1 - math.pow(1 - x, 3).toDouble();
double _io(double x) =>
    x < .5 ? 4 * x * x * x : 1 - math.pow(-2 * x + 2, 3) / 2;
double _mix(double a, double b, double u) => a + (b - a) * u;
// Source artwork RGB values are invariant; page, sky and word ink select explicit light/dark palettes.
Color _c(int hex) => Color(0xff000000 | hex);
Color _lerp(int a, int b, double u) => Color.lerp(_c(a), _c(b), u)!;
Offset _q(Offset a, Offset b, Offset c, double u) =>
    a * ((1 - u) * (1 - u)) + b * (2 * (1 - u) * u) + c * (u * u);

class _Lamp {
  const _Lamp(this.x, this.y, this.gen, this.on, this.src, this.sz, this.pass);
  final double x, y, on, sz, pass;
  final int gen, src;
  Offset get at => Offset(x, y);
}

const _lamps = [
  _Lamp(195, 636, 1, .42, -1, 1.24, 0),
  _Lamp(102, 656, 1, .59, 0, 1.02, .14),
  _Lamp(288, 654, 1, .61, 0, 1.02, .14),
  _Lamp(64, 576, 2, .74, 1, .80, .13),
  _Lamp(134, 558, 2, .70, 1, .84, .12),
  _Lamp(198, 548, 2, .66, 0, .86, .13),
  _Lamp(262, 558, 2, .72, 2, .84, .12),
  _Lamp(328, 576, 2, .76, 2, .80, .13),
  _Lamp(40, 492, 3, .87, 3, .56, .12),
  _Lamp(96, 478, 3, .83, 4, .60, .12),
  _Lamp(152, 468, 3, .80, 4, .62, .12),
  _Lamp(204, 462, 3, .79, 5, .64, .12),
  _Lamp(254, 468, 3, .82, 6, .62, .12),
  _Lamp(304, 478, 3, .85, 6, .60, .12),
  _Lamp(354, 492, 3, .88, 7, .56, .12),
];
Path _polygon(List<Offset> points) => Path()..addPolygon(points, true);

/// Cached unit geometry; animated paths (cord and passing wisps) alone change.
class OpeningPainter extends CustomPainter {
  OpeningPainter(
      {required this.time,
      required this.kind,
      required this.dark,
      required this.nepali,
      this.landing,
      this.headerBottom,
      this.safeArea = EdgeInsets.zero})
      : super(repaint: time) {
    // Dart static fields are lazy: force geometry before the first paint.
    for (final path in [
      _mid,
      _low,
      _va,
      _flame,
      _core,
      _bowl,
      _saucer,
      ..._ridges,
      _skyClip
    ]) {
      path.getBounds();
    }
    final chars = nepali ? ['व', 'श', 'ज'] : ['B', 'a', 'n', 's', 'a', 'j'];
    for (final ch in chars) {
      final text = TextPainter(
          text: TextSpan(
              text: ch,
              style: TextStyle(
                  fontFamily: 'Mukta',
                  fontWeight: FontWeight.w700,
                  fontSize: nepali ? 74 : 62,
                  color: dark ? _c(0xF5EEE8) : _c(0xA8182D))),
          textDirection: TextDirection.ltr)
        ..layout();
      _letters.add(text);
      final recorder = ui.PictureRecorder();
      final glyphCanvas = Canvas(recorder)..scale(2);
      text.paint(glyphCanvas, Offset.zero);
      final picture = recorder.endRecording();
      _glyphImages.add(picture.toImageSync(
          (text.width * 2).ceil(), (text.height * 2).ceil()));
      picture.dispose();
    }
  }
  // Last lamp ignites at .88; the first rising flame starts at .94. The word
  // finishes settling at .90, before its lift at 1.02.
  static double holdTime(OpeningKind kind) =>
      kind == OpeningKind.lamps ? .94 : .96;

  final Animation<double> time;
  final OpeningKind kind;
  final bool dark, nepali;
  final Rect? Function()? landing;
  final double? Function()? headerBottom;
  final EdgeInsets safeArea;
  final List<TextPainter> _letters = [];
  final List<ui.Image> _glyphImages = [];
  static final _mid = _polygon(const [
    Offset(0, 1),
    Offset(0, .734),
    Offset(.148, .631),
    Offset(.281, .730),
    Offset(.496, .525),
    Offset(.734, .709),
    Offset(.842, .631),
    Offset(1, .740),
    Offset(1, 1)
  ]);
  static final _low = _polygon(const [
    Offset(0, 1),
    Offset(0, .910),
    Offset(.162, .830),
    Offset(.484, .973),
    Offset(.844, .811),
    Offset(1, .893),
    Offset(1, 1)
  ]);
  static final _va = Path()
    ..moveTo(.586, .422)
    ..cubicTo(.380, .385, .277, .486, .277, .594)
    ..cubicTo(.277, .708, .382, .794, .586, .742)
    ..lineTo(.586, .654)
    ..cubicTo(.440, .692, .375, .648, .375, .592)
    ..cubicTo(.375, .530, .442, .485, .586, .514)
    ..close();
  static final _flame = Path()
    ..moveTo(0, -23)
    ..cubicTo(9, -12.42, 8.64, 0, 0, 2.2)
    ..cubicTo(-8.64, 0, -9, -12.42, 0, -23)
    ..close();
  static final _core = Path()
    ..moveTo(0, -14.26)
    ..cubicTo(4.32, -7.82, 4.14, 0, 0, 1)
    ..cubicTo(-4.14, 0, -4.32, -7.82, 0, -14.26)
    ..close();
  static final _bowl = Path()
    ..moveTo(-16.5, 0)
    ..quadraticBezierTo(-12.5, 11.5, 0, 11.5)
    ..quadraticBezierTo(12.5, 11.5, 16.5, 0)
    ..quadraticBezierTo(0, 3.8, -16.5, 0)
    ..close();
  static final _saucer = Path()
    ..moveTo(-10.5, 0)
    ..quadraticBezierTo(-7, 6, 0, 6)
    ..quadraticBezierTo(7, 6, 10.5, 0)
    ..close();
  static final _ridges = [
    _polygon(const [
      Offset(-10, 884),
      Offset(-10, 492),
      Offset(48, 464),
      Offset(104, 454),
      Offset(164, 462),
      Offset(214, 448),
      Offset(274, 458),
      Offset(336, 472),
      Offset(400, 488),
      Offset(400, 884)
    ]),
    _polygon(const [
      Offset(-10, 884),
      Offset(-10, 572),
      Offset(68, 546),
      Offset(138, 544),
      Offset(206, 534),
      Offset(276, 546),
      Offset(344, 558),
      Offset(400, 574),
      Offset(400, 884)
    ]),
    _polygon(const [
      Offset(-10, 884),
      Offset(-10, 642),
      Offset(82, 626),
      Offset(195, 620),
      Offset(312, 628),
      Offset(400, 644),
      Offset(400, 884)
    ]),
  ];
  static final _skyClip = _polygon(const [
    Offset(-2, -2),
    Offset(392, -2),
    Offset(392, 46),
    Offset(390, 46),
    Offset(366, 44),
    Offset(342, 29),
    Offset(320, 24),
    Offset(298, 32),
    Offset(270, 33),
    Offset(254, 48),
    Offset(240, 63),
    Offset(228, 58),
    Offset(214, 48),
    Offset(200, 32),
    Offset(188, 36),
    Offset(174, 54),
    Offset(158, 66),
    Offset(140, 84),
    Offset(118, 90),
    Offset(90, 81),
    Offset(64, 90),
    Offset(40, 97),
    Offset(20, 91),
    Offset(0, 88)
  ]);
  void _fill(Canvas c, Path path, Color color, [double a = 1]) {
    if (a > .002) {
      c.drawPath(
          path, Paint()..color = color.withValues(alpha: a.clamp(0.0, 1.0)));
    }
  }

  void _dot(Canvas c, Offset at, double r, Color color, [double a = 1]) {
    if (a > .002 && r > 0) {
      c.drawCircle(
          at, r, Paint()..color = color.withValues(alpha: a.clamp(0.0, 1.0)));
    }
  }

  void _halo(
      Canvas c, Offset at, double r, List<Color> colors, List<double> stops) {
    if (r <= 0) return;
    c.drawCircle(
        at,
        r,
        Paint()
          ..shader = RadialGradient(colors: colors, stops: stops)
              .createShader(Rect.fromCircle(center: at, radius: r)));
  }

  void _icon(Canvas c, Rect rect, double alpha,
      {bool bar = true,
      bool dot = true,
      double bodyAlpha = 1,
      bool ground = true}) {
    if (alpha <= .002) return;
    c.save();
    c.translate(rect.left, rect.top);
    c.scale(rect.width, rect.height);
    c.clipRRect(RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 1, 1), const Radius.circular(44 / 150)));
    if (ground) {
      c.drawRect(
          const Rect.fromLTWH(0, 0, 1, 1),
          Paint()
            ..shader = LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    stops: const [0, .55, 1],
                    colors: [_c(0xC82C45), _c(0xB3223A), _c(0x7F1E2F)]
                        .map((v) => v.withValues(alpha: alpha))
                        .toList())
                .createShader(const Rect.fromLTWH(0, 0, 1, 1)));
      _fill(c, _mid, _c(0xBC4458), alpha);
      _fill(c, _low, _c(0x842031), alpha);
    }
    final white =
        _c(0xFFFFFF).withValues(alpha: (alpha * bodyAlpha).clamp(0.0, 1.0));
    _fill(c, _va, white, white.a);
    c.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(.580, .359, .0977, .498),
            const Radius.circular(.0488)),
        Paint()..color = white);
    if (bar) {
      c.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(.205, .309, .588, .0996),
              const Radius.circular(.0498)),
          Paint()..color = white);
    }
    if (dot) _dot(c, const Offset(.6291, .2005), .0659, _c(0xF7C65E), alpha);
    c.restore();
  }

  void _fire(Canvas c, Offset at, double sz, double tilt, double alpha,
      [double boost = 1]) {
    if (sz <= .01 || alpha <= .002) return;
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(tilt);
    c.scale(sz);
    _halo(c, const Offset(0, -9.66), 30 * boost, [
      _c(0xF8CE6C).withValues(alpha: .46 * alpha),
      _c(0xE87D3A).withValues(alpha: .18 * alpha),
      _c(0xE87D3A).withValues(alpha: 0)
    ], const [
      0,
      .45,
      1
    ]);
    _fill(c, _flame, _c(0xF6B84B), alpha);
    _fill(c, _core, _c(0xFFF4C8), alpha);
    c.restore();
  }

  void _vessel(Canvas c, _Lamp l, double drop, double lit, double a) {
    c.save();
    c.translate(l.x, l.y + drop);
    c.scale(l.sz);
    if (l.gen == 1) {
      c.drawOval(
          const Rect.fromLTWH(-16, 6.5, 32, 8),
          Paint()
            ..color = _c(dark ? 0x0C060C : 0x361820)
                .withValues(alpha: a * (dark ? .42 : .34)));
      c.drawPath(
          _bowl,
          Paint()
            ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  _lerp(dark ? 0x6D3C36 : 0xA8574E, 0xD17448, lit)
                      .withValues(alpha: a),
                  _lerp(dark ? 0x351B1C : 0x6A3034, 0x7C3528, lit)
                      .withValues(alpha: a)
                ]).createShader(const Rect.fromLTWH(-17, -2, 34, 13)));
    } else {
      _fill(c, _saucer, _lerp(dark ? 0x4C282B : 0x8E4946, 0xC87046, lit), a);
    }
    final rx = l.gen == 1 ? 13.5 : 8.5, ry = l.gen == 1 ? 3.2 : 2.2;
    c.drawOval(
        Rect.fromLTRB(-rx, -ry, rx, ry),
        Paint()
          ..color = _lerp(
                  l.gen == 1
                      ? (dark ? 0x49221F : 0x6F3438)
                      : (dark ? 0x3B1D21 : 0x663038),
                  0xF6C65B,
                  lit * (l.gen == 1 ? .72 : .65))
              .withValues(alpha: a));
    c.drawLine(
        Offset(0, l.gen == 1 ? .5 : .2),
        Offset(0, l.gen == 1 ? -5.5 : -4.2),
        Paint()
          ..color = _lerp(l.gen == 1 ? 0x3E2024 : 0x4A2228, 0xFFE5A0, lit)
              .withValues(alpha: a)
          ..strokeWidth = l.gen == 1 ? 2 : 1.6
          ..strokeCap = StrokeCap.round);
    c.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value * 1.8;
    final scale = math.min(size.width / 390, size.height / 844);
    final origin =
        Offset((size.width - 390 * scale) / 2, (size.height - 844 * scale) / 2);
    final bounds = Rect.fromLTWH(-origin.dx / scale, -origin.dy / scale,
        size.width / scale, size.height / scale);
    final icon = Rect.fromCenter(
        center: const Offset(195, 422),
        width: 150 / scale,
        height: 150 / scale);
    // Resolve on every paint: Home may only mount while the picture is held.
    final real = landing?.call();
    final target = real == null
        ? null
        : Rect.fromLTWH(
            (real.left - origin.dx) / scale,
            (real.top - origin.dy) / scale,
            real.width / scale,
            real.height / scale);
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale);
    final bg = _c(dark ? 0x161110 : 0xFBF7F2);
    final base = 1 -
        _p(t, kind == OpeningKind.lamps ? 1.08 : 1.02,
            kind == OpeningKind.lamps ? 1.32 : 1.24);
    final headerPixels = headerBottom?.call();
    final header =
        headerPixels == null ? 166.0 : (headerPixels - origin.dy) / scale;
    final reveal = kind == OpeningKind.lamps && target != null
        ? _out(_p(t, 1.02, 1.38))
        : 0.0;
    if (reveal > 0) {
      canvas.drawRect(
          bounds,
          Paint()
            ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  bg.withValues(alpha: base * (1 - reveal)),
                  bg.withValues(alpha: base)
                ],
                stops: const [
                  0,
                  1
                ]).createShader(Rect.fromLTWH(0, 0, 390, header)));
    } else {
      canvas.drawRect(bounds, Paint()..color = bg.withValues(alpha: base));
    }
    if (kind == OpeningKind.lamps) {
      _light(canvas, t, bounds, icon, target, bg, header);
    } else {
      _line(canvas, t, bounds, icon, target, header);
    }
    canvas.restore();
  }

  void _light(Canvas c, double t, Rect bounds, Rect icon, Rect? target,
      Color bg, double header) {
    final spread = _io(_p(t, .03, .42)), dawn = _io(_p(t, .96, 1.40));
    final skyFade = 1 - _io(_p(t, 1.18, 1.42));
    final shift = _io(_p(t, .06, .46));
    final origins = [0xC82C45, 0xC82C45, 0xB3223A, 0x7F1E2F, 0x7F1E2F];
    final dusk = dark
        ? [0x1E1626, 0x3B2135, 0x6E3138, 0x3F212B, 0x20141C]
        : [0x6E3A54, 0x9B4354, 0xCE6145, 0xA94943, 0x6B3340];
    final morning = [
      _c(dark ? 0x2B1F27 : 0xF2D8CB),
      _c(dark ? 0x22181D : 0xF7E7DB),
      _c(dark ? 0x22181D : 0xF7E7DB),
      bg,
      bg
    ];
    final colors = List.generate(
        5,
        (i) => Color.lerp(_lerp(origins[i], dusk[i], shift), morning[i], dawn)!
            .withValues(alpha: skyFade));
    final rise = _out(_p(t, .16, .44)) * (1 - _io(_p(t, 1.06, 1.40)));
    final drop = (1 - rise) * 115;
    if (skyFade > .002) {
      c.save();
      c.clipRRect(RRect.fromRectAndRadius(Rect.lerp(icon, bounds, spread)!,
          Radius.circular(_mix(44 * icon.width / 150, 0, spread))));
      c.drawRect(
          bounds,
          Paint()
            ..shader = LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: target == null
                        ? colors
                        : [
                            colors[0].withValues(
                                alpha: skyFade * (1 - _out(_p(t, 1.02, 1.38)))),
                            Color.lerp(colors[0], colors[1],
                                (header / 844 / .30).clamp(0.0, 1.0))!,
                            ...colors.skip(1),
                          ],
                    stops: target == null
                        ? const [0, .30, .56, .76, 1]
                        : [
                            0,
                            (header / 844).clamp(.001, .299),
                            .30,
                            .56,
                            .76,
                            1
                          ])
                .createShader(const Rect.fromLTWH(0, 0, 390, 844)));
      final hor =
          math.sin(_p(t, .16, 1.32) * math.pi) * (dark ? .28 : .42) * skyFade;
      _halo(c, const Offset(195, 498), 310, [
        _c(0xF8C072).withValues(alpha: hor),
        _c(0xDA6844).withValues(alpha: hor * .52),
        _c(0xCE6145).withValues(alpha: 0)
      ], const [
        0,
        .55,
        1
      ]);
      final inner = 1 - _out(_p(t, .05, .26));
      c.save();
      c.translate(195, 422);
      final sc = _mix(1, .94, _p(t, .05, .26));
      c.scale(sc);
      c.translate(-195, -422);
      // Details alone ride the expanding red ground.
      if (inner > .002) {
        c.save();
        c.translate(icon.left, icon.top);
        c.scale(icon.width);
        _fill(c, _mid, _c(0xBC4458), inner);
        _fill(c, _low, _c(0x842031), inner);
        c.restore();
        _icon(c, icon, inner, ground: false, dot: false);
      }
      c.restore();
      final stars = _io(_p(t, .28, .56)) *
          (1 - _io(_p(t, .92, 1.20))) *
          (dark ? .52 : .34) *
          skyFade;
      const positions = [
        Offset(46, 118),
        Offset(118, 84),
        Offset(184, 152),
        Offset(272, 76),
        Offset(336, 126),
        Offset(74, 234),
        Offset(312, 218),
        Offset(154, 264),
        Offset(244, 198)
      ];
      for (final (i, at) in positions.indexed) {
        _dot(c, at, i % 3 == 0 ? 1.4 : 1, _c(0xFFF4E0), stars);
      }
      c.save();
      c.translate(0, drop);
      for (var i = 0; i < 3; i++) {
        _fill(
            c,
            _ridges[i],
            _c((dark
                ? [0x3B2231, 0x2A1825, 0x1D1119]
                : [0x7E4453, 0x643241, 0x4E2634])[i]),
            skyFade * rise * [.92, .96, 1][i]);
      }
      c.restore();
      for (final l in _lamps) {
        _vessel(c, l, drop, _out(_p(t, l.on, l.on + .16)), rise * skyFade);
      }
      c.restore();
    }
    final dot =
        Offset(icon.left + icon.width * .6291, icon.top + icon.height * .2005);
    final lead = _io(_p(t, .04, .42));
    if (t < .435) {
      final at =
          _q(dot, const Offset(242, 492), const Offset(195, 629.5), lead);
      if (t > .06) {
        for (var k = 1; k <= 5; k++) {
          _dot(
              c,
              _q(dot, const Offset(242, 492), const Offset(195, 629.5),
                  (lead - k * .042).clamp(0.0, 1.0)),
              math.max(1.4, 6.2 - k * .9),
              _c(0xF7C65E),
              (1 - k / 6) * .34);
        }
      }
      if (lead < .38) {
        _halo(c, at, 26, [
          _c(0xF7C65E).withValues(alpha: .34),
          _c(0xF7C65E).withValues(alpha: 0)
        ], const [
          0,
          1
        ]);
        _dot(c, at, _mix(icon.width * .0659, 8.8, lead / .38), _c(0xF7C65E));
      } else {
        final m = (lead - .38) / .62;
        _fire(c, at + Offset(0, _mix(4, 5.5, m)), _mix(.88, 1.24, m),
            math.sin(t * 2.8) * .07, 1);
      }
    }
    if (t >= .44 && t <= 1) {
      for (final l in _lamps) {
        if (l.src < 0) continue;
        final src = _lamps[l.src], sp = _p(t, l.on - l.pass, l.on);
        if (sp <= .002 || sp >= 1) continue;
        final u = _io(sp),
            a = Offset(src.x, src.y - 10 * src.sz),
            b = Offset((src.x + l.x) / 2,
                math.min(src.y, l.y) - (l.gen == src.gen ? 28 : 22)),
            end = Offset(l.x, l.y - 5.5 * l.sz);
        final path = Path();
        for (var k = 0; k <= 8; k++) {
          final at = _q(a, b, end, math.max(0, u - .36 * k / 8));
          if (k == 0) {
            path.moveTo(at.dx, at.dy);
          } else {
            path.lineTo(at.dx, at.dy);
          }
        }
        c.drawPath(
            path,
            Paint()
              ..color =
                  _c(0xF6C65B).withValues(alpha: .55 * math.sin(sp * math.pi))
              ..style = PaintingStyle.stroke
              ..strokeWidth = _mix(2, 3.6, src.sz * .6)
              ..strokeCap = StrokeCap.round);
        _fire(
            c,
            _q(a, b, end, u) + const Offset(0, 4),
            _mix(.46, .72, (src.sz + l.sz) * .35),
            l.x >= src.x ? .25 : -.25,
            .96,
            .85);
      }
    }
    final sunY = _mix(84, 44, _io(_p(t, 1.04, 1.48)));
    final sunA = _out(_p(t, 1.02, 1.32)) * (1 - _io(_p(t, 1.46, 1.72)));
    if (sunA > .002) {
      c.save();
      c.clipPath(_skyClip);
      final r = _mix(11, 29, _out(_p(t, 1.02, 1.42))), at = Offset(236, sunY);
      _halo(c, at, r * 2.7, [
        _c(0xFFF4CA).withValues(alpha: .88 * sunA),
        _c(0xF6C65B).withValues(alpha: .56 * sunA),
        _c(0xF09A60).withValues(alpha: .20 * sunA),
        _c(0xF09A60).withValues(alpha: 0)
      ], const [
        0,
        .32,
        .68,
        1
      ]);
      _dot(c, at, r * .72, _c(0xFFE89E), sunA);
      _dot(c, at, r * .44, _c(0xFFF7DA), sunA);
      c.restore();
    }
    final gather = 1 - _io(_p(t, 1.24, 1.46));
    for (final (i, l) in _lamps.indexed) {
      if (t < l.on || gather <= .002) continue;
      final start = .94 + (3 - l.gen) * .035 + (i % 3) * .015,
          u = _io(_p(t, start, start + .34));
      final at = _q(
          Offset(l.x, l.y - 2),
          Offset(l.x + (l.x < 236 ? -24 : 24), _mix(l.y, 56, .56) - 24),
          const Offset(236, 52),
          u);
      _fire(c, at, l.sz * _out(_p(t, l.on, l.on + .16)) * _mix(1, .42, u),
          math.sin(t * 2.8 + i * 1.3) * .07 * (1 - u), gather, _mix(1, .72, u));
    }
    if (target != null) {
      final u = _io(_p(t, 1.22, 1.56));
      if (u > .002 && t < 1.60) {
        final at = _q(
            Offset(226, sunY - 10), const Offset(122, 40), target.topLeft, u);
        final s = _mix(20, target.width, _out(_p(t, 1.22, 1.50)));
        _icon(c, at & Size.square(s),
            _out(_p(t, 1.22, 1.36)) * (1 - _p(t, 1.56, 1.60)));
      }
    }
  }

  double _cord(double x, double y, double sag, double t) {
    final u = (x / 390).clamp(0.0, 1.0);
    return y +
        sag * 4 * u * (1 - u) +
        math.sin(u * math.pi * 2 - t * 3.2) * math.sin(u * math.pi) * sag * .14;
  }

  void _line(
      Canvas c, double t, Rect bounds, Rect icon, Rect? target, double header) {
    final glow = math.sin(_p(t, .08, 1.32) * math.pi) * (dark ? .22 : .56);
    c.drawRect(
        bounds,
        Paint()
          ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                _c(dark ? 0x48262C : 0xF6DFCD).withValues(alpha: glow),
                _c(dark ? 0x221716 : 0xFBF2E8)
                    .withValues(alpha: glow * (dark ? .4 : .55)),
                _c(0xFBF7F2).withValues(alpha: 0)
              ],
              stops: const [
                0,
                .55,
                1
              ]).createShader(bounds));
    final shootP = _p(t, .08, .44);
    final shoot = shootP == 1 ? 1.0 : 1 - math.pow(2, -10 * shootP).toDouble();
    final lift = _io(_p(t, 1.02, 1.38));
    final x0 = icon.left + .205 * icon.width;
    final y0 = icon.top + (.309 + .0996 / 2) * icon.height;
    final left = _mix(x0, bounds.left - 4, shoot),
        right = _mix(x0 + .588 * icon.width, bounds.right + 4, shoot);
    final sag =
        14 * math.pow(math.sin(_p(t, .14, .88) * math.pi), 2).toDouble();
    final headerEdge = target == null ? 156.0 : header;
    final y = _mix(y0, headerEdge, lift);
    final thick =
        _mix(.0996 * icon.width, nepali ? 6.4 : 4.2, _out(_p(t, .08, .40)));
    final alpha = 1 - _io(_p(t, 1.36, 1.56));
    final colorShift = _out(_p(t, .08, .36));
    final fade = 1 - _out(_p(t, .06, .28)),
        sc = _mix(1, .90, _out(_p(t, .06, .28)));
    _icon(
        c,
        Rect.fromCenter(
            center: icon.center,
            width: icon.width * sc,
            height: icon.height * sc),
        fade,
        bar: false,
        dot: false,
        bodyAlpha: 1 - _p(t, .04, .14));
    Path cord(double dy) {
      final p = Path();
      for (var i = 0; i <= 48; i++) {
        final x = _mix(left, right, i / 48), cy = _cord(x, y, sag, t) + dy;
        if (i == 0) {
          p.moveTo(x, cy);
        } else {
          p.lineTo(x, cy);
        }
      }
      return p;
    }

    if (sag > .5) {
      c.drawPath(
          cord(7),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = thick + 3
            ..color = _c(dark ? 0 : 0xA8182D)
                .withValues(alpha: (sag / 14) * (dark ? .30 : .09) * alpha));
    }
    c.drawPath(
        cord(0),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = thick
          ..shader = LinearGradient(
                  colors: [0xA8182D, 0xBE2836, 0xD9863B, 0xBE2836, 0xA8182D]
                      .map((v) => Color.lerp(_c(0xFFFFFF), _c(v), colorShift)!
                          .withValues(alpha: alpha))
                      .toList(),
                  stops: const [0, .28, .5, .72, 1])
              .createShader(const Rect.fromLTWH(0, 0, 390, 1)));
    final beads = _out(_p(t, .32, .54)) * (1 - _out(_p(t, .96, 1.22))) * .9;
    for (final x in [42.0, 348.0]) {
      _dot(c, Offset(x, _cord(x, y, sag, t)), 3.8, _c(0xF6C65B), beads);
    }
    final widths = nepali
        ? [74 * .545, 74 * .702, 74 * .706]
        : _letters.map((v) => v.width).toList();
    final total = widths.reduce((a, b) => a + b);
    var cursor = (390 - total) / 2;
    final wordLift = _io(_p(t, 1.02, 1.36)),
        wordFade = 1 - _out(_p(t, 1.18, 1.36));
    final dot0 =
        Offset(icon.left + .6291 * icon.width, icon.top + .2005 * icon.height);
    for (var i = 0; i < _letters.length; i++) {
      final text = _letters[i], w = widths[i], gx = cursor + w / 2;
      cursor += w;
      final t0 = nepali ? [.08, .22, .32][i] : .16 + i * .05;
      final drop = _p(t, t0, t0 + (nepali ? .44 : .36));
      if (drop <= .001 || wordFade <= .002) continue;
      final local = math.max(0, t - t0), settle = 1 - _out(_p(t, .72, .90));
      final swing = (i % 2 == 0 ? 1 : -.82) *
          (i == 0 && nepali ? .04 : .15) *
          math.exp(-local * 5.8) *
          math.cos(local * 7.8) *
          settle;
      final ax = _mix(icon.left + icon.width * .496, gx,
          nepali && i == 0 ? _io(_p(t, .08, .30)) : 1);
      final ay = _cord(ax, y, sag, t);
      final slope =
          math.atan2(_cord(ax + 4, y, sag, t) - _cord(ax - 4, y, sag, t), 8) *
              .42 *
              settle;
      final enter = nepali && i == 0
          ? _out(_p(t, .06, .20))
          : _out((drop * 1.9).clamp(0.0, 1.0));
      final sy = nepali && i == 0
          ? 1.0
          : _mix(.84, 1, _out((drop * 1.3).clamp(0.0, 1.0)));
      c.save();
      c.translate(ax, ay);
      c.rotate(_mix(swing + slope, 0, wordLift));
      c.scale(1, _mix(sy, 1, wordLift));
      if (!nepali && i > 0 && i < 5 && wordLift < .7) {
        c.drawLine(
            const Offset(0, 2),
            const Offset(0, 17),
            Paint()
              ..strokeWidth = 2
              ..strokeCap = StrokeCap.round
              ..color = _c(0xD9863B).withValues(
                  alpha: (1 - wordLift / .7) * .75 * enter * wordFade));
      }
      final opacity = enter * wordFade;
      // Cached glyph masks keep layout and offscreen layers out of the tick.
      _paintLetter(
          c,
          i,
          Offset(
              -text.width / 2,
              (nepali ? 74 * .605 : 62 * .77) -
                  text.computeDistanceToActualBaseline(
                      TextBaseline.alphabetic)),
          opacity);
      if (nepali && i == 0) {
        final u = _io(_p(t, .06, .30));
        _dot(
            c,
            Offset(
                _mix(dot0.dx - ax, w * .245, u), _mix(dot0.dy - ay, -14.5, u)),
            _mix(icon.width * .0659, 6.2, u),
            _c(0xF7C65E),
            wordFade);
      }
      c.restore();
    }
    // The source dot stays visible through the early Nepali glyph handoff.
    if (nepali && t <= .08) _dot(c, dot0, icon.width * .0659, _c(0xF7C65E));
    if (!nepali) {
      final u = _io(_p(t, .08, .42));
      final gp = _p(t, 1.02, 1.44);
      final glide = gp < .5
          ? 8 * math.pow(gp, 4).toDouble()
          : 1 - math.pow(-2 * gp + 2, 4).toDouble() / 2;
      final mx = (390 - total) / 2 + 16, my = _cord(mx, y, sag, t) - 22;
      final end = target?.center ?? Offset(mx, my);
      _dot(
          c,
          Offset(_mix(_mix(dot0.dx, mx, u), end.dx, glide),
              _mix(_mix(dot0.dy, my, u), end.dy, glide)),
          _mix(icon.width * .0659, 6.2, u) * (1 - _p(t, 1.30, 1.46) * .45),
          _c(0xF7C65E),
          1 - _p(t, 1.32, 1.48));
    }
    if (target != null && t < 1.54) {
      final u = _out(_p(t, 1.18, 1.50)), s = target.width * _mix(.55, 1, u);
      _icon(c, Rect.fromCenter(center: target.center, width: s, height: s),
          u * (1 - _p(t, 1.50, 1.54)));
    }
  }

  void _paintLetter(Canvas c, int i, Offset at, double opacity) {
    if (opacity <= .002) return;
    final image = _glyphImages[i];
    c.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        at & Size(image.width / 2, image.height / 2),
        Paint()..color = _c(0xFFFFFF).withValues(alpha: opacity));
  }

  @override
  bool shouldRepaint(OpeningPainter old) =>
      old.time != time ||
      old.kind != kind ||
      old.dark != dark ||
      old.nepali != nepali ||
      old.landing != landing ||
      old.headerBottom != headerBottom ||
      old.safeArea != safeArea;
  void dispose() {
    for (final p in _letters) {
      p.dispose();
    }
    for (final image in _glyphImages) {
      image.dispose();
    }
  }
}
