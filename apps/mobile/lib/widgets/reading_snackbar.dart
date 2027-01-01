import 'package:flutter/material.dart';

/// Extracts visible character length from simple SnackBar content widgets so
/// longer messages stay on screen longer for slow readers.
int snackBarTextLength(Widget content) {
  if (content is Text) {
    final data = content.data;
    if (data != null) return data.trim().length;
    return content.textSpan?.toPlainText().trim().length ?? 0;
  }
  if (content is RichText) {
    return content.text.toPlainText().trim().length;
  }
  if (content is SingleChildRenderObjectWidget && content.child != null) {
    return snackBarTextLength(content.child!);
  }
  if (content is MultiChildRenderObjectWidget) {
    var total = 0;
    for (final child in content.children) {
      total += snackBarTextLength(child);
    }
    return total;
  }
  return 0;
}

/// Computes a reader-friendly display duration for a [SnackBar].
///
/// Short messages stay at least 6 seconds (longer than Flutter's 4 s default).
/// Longer messages gain 1 second per ~20 characters over 40, capped at 14 s.
/// Messages with an action stay at least 8 s when TalkBack is off.
Duration readingSnackBarDuration(
  SnackBar snackBar, {
  required bool accessibleNavigation,
}) {
  final chars = snackBarTextLength(snackBar.content);
  final extraSeconds = chars <= 40 ? 0 : ((chars - 40) / 20).ceil();
  var seconds = (6 + extraSeconds).clamp(6, 14);
  if (snackBar.action != null && !accessibleNavigation && seconds < 8) {
    seconds = 8;
  }
  final computed = Duration(seconds: seconds);
  return snackBar.duration > computed ? snackBar.duration : computed;
}

/// Adjusts a [SnackBar] for slow readers and TalkBack users.
///
/// When [accessibleNavigation] is enabled and the bar has an action, it stays
/// open until the user presses the action or closes it.
SnackBar adjustSnackBarForReaders(
  SnackBar snackBar, {
  required bool accessibleNavigation,
}) {
  final keepOpen = accessibleNavigation && snackBar.action != null;
  final duration = readingSnackBarDuration(
    snackBar,
    accessibleNavigation: accessibleNavigation,
  );
  return SnackBar(
    key: snackBar.key,
    content: snackBar.content,
    backgroundColor: snackBar.backgroundColor,
    elevation: snackBar.elevation,
    margin: snackBar.margin,
    padding: snackBar.padding,
    width: snackBar.width,
    shape: snackBar.shape,
    hitTestBehavior: snackBar.hitTestBehavior,
    behavior: snackBar.behavior,
    action: snackBar.action,
    actionOverflowThreshold: snackBar.actionOverflowThreshold,
    showCloseIcon: keepOpen ? (snackBar.showCloseIcon ?? true) : snackBar.showCloseIcon,
    closeIconColor: snackBar.closeIconColor,
    duration: duration,
    persist: keepOpen ? true : snackBar.persist,
    animation: snackBar.animation,
    onVisible: snackBar.onVisible,
    dismissDirection: snackBar.dismissDirection,
    clipBehavior: snackBar.clipBehavior,
  );
}

/// Wraps an app subtree so every `ScaffoldMessenger.of(context).showSnackBar`
/// call automatically uses [adjustSnackBarForReaders] without editing each
/// call site by hand.
class SlowReaderScaffoldMessenger extends ScaffoldMessenger {
  const SlowReaderScaffoldMessenger({super.key, required super.child});

  @override
  ScaffoldMessengerState createState() => _SlowReaderScaffoldMessengerState();
}

class _SlowReaderScaffoldMessengerState extends ScaffoldMessengerState {
  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    final adjusted = adjustSnackBarForReaders(
      snackBar,
      accessibleNavigation: MediaQuery.accessibleNavigationOf(context),
    );
    return super.showSnackBar(
      adjusted,
      snackBarAnimationStyle: snackBarAnimationStyle,
    );
  }
}
