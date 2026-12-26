import 'package:flutter/material.dart';

/// Fades the edge of a sideways row while there is more to slide to, so a chip
/// cut in half reads as "there is more", not as a fault.
class SidewaysFade extends StatefulWidget {
  const SidewaysFade({super.key, required this.child});

  /// A scroll view that runs sideways.
  final Widget child;

  @override
  State<SidewaysFade> createState() => SidewaysFadeState();
}

class SidewaysFadeState extends State<SidewaysFade> {
  /// Whether something is hidden before the left edge, or after the right.
  bool before = false, after = false;

  bool _read(ScrollMetrics metrics) {
    if (metrics.axis != Axis.horizontal) return false;
    final left = metrics.extentBefore > 1, right = metrics.extentAfter > 1;
    if (left != before || right != after) {
      setState(() {
        before = left;
        after = right;
      });
    }
    return false;
  }

  // Only the strength counts: what is solid stays, what is clear fades out.
  static const _solid = Color(0xFF000000), _clear = Color(0x00000000);

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
          onNotification: (notice) => _read(notice.metrics),
          child: NotificationListener<ScrollUpdateNotification>(
              onNotification: (notice) => _read(notice.metrics),
              child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) {
                    final edge =
                        (40 / bounds.width).clamp(0.0, 0.5).toDouble();
                    return LinearGradient(colors: [
                      before ? _clear : _solid,
                      _solid,
                      _solid,
                      after ? _clear : _solid,
                    ], stops: [
                      0,
                      edge,
                      1 - edge,
                      1
                    ]).createShader(bounds);
                  },
                  child: widget.child)));
}
