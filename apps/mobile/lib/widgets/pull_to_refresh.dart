import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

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
    this.showSemanticsAction = true,
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  /// What the screen reader says; "Refresh" when not given.
  final String? label;

  /// Set false when the page already provides a visible refresh button.
  final bool showSemanticsAction;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        RefreshIndicator(onRefresh: onRefresh, child: child),
        if (showSemanticsAction)
          // Kept clear of the first heading at the top, and touches fall through.
          PositionedDirectional(
            bottom: 0,
            start: 0,
            width: 48,
            height: 48,
            child: Semantics(
              key: const ValueKey('refresh-action'),
              sortKey: const OrdinalSortKey(15),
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
