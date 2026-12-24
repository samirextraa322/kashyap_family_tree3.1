import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/family_dates.dart';

/// For pages that say "Today" or "Tomorrow": tells them when a new day starts
/// in Nepal, both while the page stays open and on coming back to the app.
mixin NepalDayWatcher<T extends StatefulWidget> on State<T> {
  late DateTime _nepalDay;
  late final AppLifecycleListener _lifecycle;
  Timer? _midnight;

  /// The clock the page uses; tests replace it.
  DateTime nepalNow() => DateTime.now();

  /// Called once for each new day, before the page is drawn again.
  void onNewNepalDay(DateTime previous) {}

  @override
  void initState() {
    super.initState();
    _nepalDay = nepalTodayDate(nepalNow());
    _lifecycle = AppLifecycleListener(onResume: _checkDay);
    _waitForMidnight();
  }

  void _waitForMidnight() {
    _midnight?.cancel();
    // Midnight in Nepal is 18:15 UTC on the day before.
    final next = _nepalDay.add(const Duration(days: 1, minutes: -345));
    var wait = next.difference(nepalNow().toUtc());
    if (wait.isNegative) wait = Duration.zero;
    _midnight = Timer(wait + const Duration(seconds: 1), _checkDay);
  }

  void _checkDay() {
    if (!mounted) return;
    final today = nepalTodayDate(nepalNow());
    final previous = _nepalDay;
    if (today != previous) {
      _nepalDay = today;
      onNewNepalDay(previous);
      setState(() {});
    }
    _waitForMidnight();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }
}
