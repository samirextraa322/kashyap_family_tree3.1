import 'package:flutter/widgets.dart';

/// Tells whether the app was away long enough for its news to be old.
class AwayTime {
  static const long = Duration(minutes: 5);
  DateTime? _left;

  /// True once, when the app comes back after [long] or more.
  bool backAfterLong(AppLifecycleState state, DateTime now) {
    if (state != AppLifecycleState.resumed) {
      if (state != AppLifecycleState.inactive) _left ??= now;
      return false;
    }
    final left = _left;
    _left = null;
    return left != null && now.difference(left) >= long;
  }
}
