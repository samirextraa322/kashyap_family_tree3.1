import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// The app's [AlertDialog]. Flutter shrinks a dialog's padding as the phone's
/// letters grow, down to a third at size 2.0, and the words then touch the edge
/// of the card. Here they stay [_edge] away from it, and with large letters the
/// card also uses more of the screen's width. At normal size nothing changes.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    this.title,
    this.content,
    this.actions,
    this.scrollable = false,
    this.contentPadding,
    this.insetPadding,
  });

  final Widget? title, content;
  final List<Widget>? actions;
  final bool scrollable;
  final EdgeInsets? contentPadding;
  final EdgeInsets? insetPadding;

  static const _edge = 20.0;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    // The same sum Flutter makes, so that asking for more undoes it.
    final shrink = lerpDouble(1, 1 / 3, scale.clamp(1.0, 2.0) - 1)!;
    double keep(double v) =>
        math.max(v * shrink, math.min(v, _edge)) / shrink;
    final inside = contentPadding ??
        const EdgeInsets.fromLTRB(24, 16, 24, 24);
    return AlertDialog(
      title: title,
      content: content,
      actions: actions,
      scrollable: scrollable,
      titlePadding: title == null
          ? null
          : EdgeInsets.fromLTRB(
              keep(24), keep(24), keep(24), content == null ? 20 : 0),
      contentPadding: content == null
          ? null
          : EdgeInsets.fromLTRB(
              keep(inside.left),
              title == null ? keep(inside.top) : inside.top,
              keep(inside.right),
              inside.bottom),
      insetPadding: insetPadding ??
          (scale > 1.3
              ? const EdgeInsets.symmetric(horizontal: 20, vertical: 24)
              : null),
    );
  }
}
