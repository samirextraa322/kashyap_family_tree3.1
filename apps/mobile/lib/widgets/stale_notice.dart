import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/refresh_coordinator.dart';
import '../theme/app_theme.dart';

/// One calm line while a screen shows the last-seen copy. It asks again when
/// the app comes back and on a staggered backoff, so several open screens
/// never flood the server when the signal returns.
class StaleNotice extends StatefulWidget {
  const StaleNotice({
    super.key,
    required this.savedAt,
    required this.onRetry,
    this.retryKey,
  });

  final DateTime savedAt;
  final Future<void> Function() onRetry;

  /// Optional identifier used by [RefreshCoordinator] to avoid duplicate or
  /// simultaneous retries across screens.
  final String? retryKey;

  static const every = Duration(seconds: 20);

  @override
  State<StaleNotice> createState() => _StaleNoticeState();
}

class _StaleNoticeState extends State<StaleNotice> with WidgetsBindingObserver {
  Timer? _timer;
  bool _asking = false;

  String get _coordKey =>
      widget.retryKey ?? 'stale:${widget.key ?? hashCode}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RefreshCoordinator.instance.register(_coordKey);
    _scheduleNext();
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (!mounted) return;
    final delay = RefreshCoordinator.instance
        .nextDelay(_coordKey, base: StaleNotice.every);
    _timer = Timer(delay, () async {
      await _ask();
      if (mounted) _scheduleNext();
    });
  }

  Future<void> _ask({bool force = false}) async {
    if (_asking || !mounted) return;
    _asking = true;
    try {
      await RefreshCoordinator.instance.run(
        _coordKey,
        () => widget.onRetry(),
        force: force,
      );
    } catch (_) {
      // The screen keeps its saved copy and schedules a backed-off retry.
    } finally {
      _asking = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final delay = RefreshCoordinator.instance.resumeDelay(_coordKey);
      _timer?.cancel();
      if (delay == Duration.zero) {
        unawaited(_ask(force: true).whenComplete(_scheduleNext));
      } else {
        _timer = Timer(delay, () {
          if (mounted) {
            unawaited(_ask(force: true).whenComplete(_scheduleNext));
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    RefreshCoordinator.instance.unregister(_coordKey);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nepali = context.usesNepali;
    final at = widget.savedAt.toLocal();
    final time = friendlyClock(at, nepali: nepali);
    final when = DateUtils.isSameDay(at, DateTime.now())
        ? time
        : '${friendlyDayMonth(at, nepali: nepali)}, $time';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
          context.launchText(
              ne: '$when मा सुरक्षित गरिएको विवरण देखाइँदैछ। फेरि प्रयास हुँदैछ।',
              en: 'Showing what was saved at $when. Trying again.'),
          key: const ValueKey('stale-notice'),
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: context.colors.muted)),
    );
  }
}
