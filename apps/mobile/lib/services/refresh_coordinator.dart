import 'dart:async';

/// Spreads out retries and signal-return refreshes so several open screens
/// never hit the server at the same instant, and never send two overlapping
/// requests for the same screen key.
class RefreshCoordinator {
  RefreshCoordinator._();

  static final RefreshCoordinator instance = RefreshCoordinator._();

  /// Minimum wait between automatic retries of the same key.
  static const Duration baseCooldown = Duration(seconds: 2);

  /// Spacing between distinct screens waking up together on app resume or
  /// signal return.
  static const Duration staggerStep = Duration(milliseconds: 250);

  /// Backoff cap when the server remains unreachable.
  static const Duration maxBackoff = Duration(seconds: 60);

  final Map<String, Future<void>> _inFlight = {};
  final Map<String, DateTime> _lastRun = {};
  final Map<String, int> _failures = {};
  final List<String> _registered = [];

  int register(String key) {
    final existing = _registered.indexOf(key);
    if (existing >= 0) return existing;
    _registered.add(key);
    return _registered.length - 1;
  }

  void unregister(String key) {
    _registered.remove(key);
  }

  /// Delay before this screen's automatic retry after [failures] misses.
  Duration nextDelay(String key, {Duration base = const Duration(seconds: 20)}) {
    final slot = register(key);
    final failures = _failures[key] ?? 0;
    final multiplier = failures <= 0 ? 1 : (1 << failures.clamp(0, 3));
    final rawMs = (base.inMilliseconds * multiplier)
        .clamp(base.inMilliseconds, maxBackoff.inMilliseconds);
    return Duration(milliseconds: rawMs + (slot * staggerStep.inMilliseconds));
  }

  /// Delay before this screen refreshes on resume/signal return: first screen
  /// runs immediately; subsequent screens are spread out by [staggerStep].
  Duration resumeDelay(String key) {
    final slot = register(key);
    return Duration(milliseconds: slot * staggerStep.inMilliseconds);
  }

  /// Runs [work] at most once concurrently for [key]. If [force] is false and
  /// the key ran within [cooldown], it is skipped.
  Future<void> run(
    String key,
    Future<void> Function() work, {
    bool force = false,
    Duration cooldown = baseCooldown,
    DateTime Function()? now,
  }) {
    final active = _inFlight[key];
    if (active != null) return active;
    final clock = now ?? DateTime.now;
    final current = clock();
    final last = _lastRun[key];
    if (!force && last != null && current.difference(last) < cooldown) {
      return Future<void>.value();
    }
    _lastRun[key] = current;
    final future = work().then((_) {
      _failures.remove(key);
    }, onError: (Object error, StackTrace stack) {
      _failures[key] = (_failures[key] ?? 0) + 1;
      throw error;
    }).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }

  /// Marks a failure when the caller handled the exception internally.
  void noteResult(String key, {required bool ok}) {
    if (ok) {
      _failures.remove(key);
    } else {
      _failures[key] = (_failures[key] ?? 0) + 1;
    }
  }

  /// Drops all coordination state (used on sign-out and in tests).
  void reset() {
    _inFlight.clear();
    _lastRun.clear();
    _failures.clear();
    _registered.clear();
  }
}
