import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';

/// One calm line while a screen shows the last-seen copy. It asks again when
/// the app comes back and every little while, which covers a returned signal.
class StaleNotice extends StatefulWidget {
  const StaleNotice({super.key, required this.savedAt, required this.onRetry});

  final DateTime savedAt;
  final Future<void> Function() onRetry;

  static const every = Duration(seconds: 20);

  @override
  State<StaleNotice> createState() => _StaleNoticeState();
}

class _StaleNoticeState extends State<StaleNotice> with WidgetsBindingObserver {
  Timer? _timer;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(StaleNotice.every, (_) => _ask());
  }

  Future<void> _ask() async {
    if (_asking || !mounted) return;
    _asking = true;
    try {
      await widget.onRetry();
    } finally {
      _asking = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _ask();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = MaterialLocalizations.of(context);
    final at = widget.savedAt.toLocal();
    final time = words.formatTimeOfDay(TimeOfDay.fromDateTime(at));
    final when = DateUtils.isSameDay(at, DateTime.now())
        ? time
        : '${words.formatShortMonthDay(at)}, $time';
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
