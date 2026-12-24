import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';

/// Pull down to load again, with no button in the top bar. A screen reader
/// cannot make that gesture, so it gets an unseen "Refresh" action of its own.
///
/// The list inside needs [AlwaysScrollableScrollPhysics], or a short page
/// cannot be pulled.
class PullToRefresh extends StatelessWidget {
  const PullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.label,
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  /// What the screen reader says; "Refresh" when not given.
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        RefreshIndicator(onRefresh: onRefresh, child: child),
        // Touches fall through: there is nothing here to hit.
        PositionedDirectional(
          top: 0,
          start: 0,
          width: 48,
          height: 48,
          child: Semantics(
            key: const ValueKey('refresh-action'),
            container: true,
            button: true,
            label: label ??
                context.launchText(ne: 'फेरि लोड गर्नुहोस्', en: 'Refresh'),
            onTap: onRefresh,
            child: const SizedBox.expand(),
          ),
        ),
      ],
    );
  }
}
