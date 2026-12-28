import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../localization/launch_copy.dart';
import 'opening_painter.dart';
import 'page_header.dart';

export 'opening_painter.dart' show OpeningPainter;

enum OpeningKind { lamps, line }

abstract interface class OpeningStore {
  Future<String?> readDate();
  Future<void> writeDate(String date);
}

class PreferencesOpeningStore implements OpeningStore {
  static const key = 'opening_local_date';
  @override
  Future<String?> readDate() => SharedPreferencesAsync().getString(key);
  @override
  Future<void> writeDate(String date) =>
      SharedPreferencesAsync().setString(key, date);
}

/// A cold-start decision. Only the local civil date is persisted.
class OpeningSession {
  OpeningSession(
      {required this.kind, OpeningStore? store, DateTime Function()? clock})
      : _store = store,
        _clock = clock ?? DateTime.now;
  final OpeningKind kind;
  final OpeningStore? _store;
  final DateTime Function() _clock;
  bool _recorded = false;

  static String date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  static Future<OpeningSession> read(
      {OpeningStore? store,
      DateTime Function()? clock,
      Duration timeout = const Duration(seconds: 2)}) async {
    final source = store ?? PreferencesOpeningStore();
    final now = clock ?? DateTime.now;
    try {
      final saved = await source.readDate().timeout(timeout);
      return OpeningSession(
          kind: saved == date(now()) ? OpeningKind.line : OpeningKind.lamps,
          store: source,
          clock: now);
    } catch (_) {
      return OpeningSession(kind: OpeningKind.line);
    }
  }

  /// Called at the first lamp's ignition, never merely because we chose lamps.
  void lampsStarted() {
    if (_recorded || kind != OpeningKind.lamps) return;
    _recorded = true;
    unawaited(_save());
  }

  Future<void> _save() async {
    try {
      await _store?.writeDate(date(_clock()));
    } catch (_) {
      // A broken local store must not affect opening the app.
    }
  }
}

/// Register the actual visible Home emblem, rather than guessing a header slot.
/// With no curtain this is just the original child.
class OpeningHomeTarget extends StatefulWidget {
  const OpeningHomeTarget({super.key, required this.child});
  final Widget child;
  @override
  State<OpeningHomeTarget> createState() => _OpeningHomeTargetState();
}

class _OpeningHomeTargetState extends State<OpeningHomeTarget> {
  OpeningCurtainState? _curtain;
  final _key = GlobalKey();
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _curtain = context.findAncestorStateOfType<OpeningCurtainState>();
    _curtain?._target = this;
  }

  @override
  void dispose() {
    if (_curtain?._target == this) _curtain?._target = null;
    super.dispose();
  }

  Rect? rect(RenderBox overlay) {
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return null;
    final box = _key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return overlay.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
  }

  double? headerBottom(RenderBox overlay) {
    double? bottom;
    context.visitAncestorElements((element) {
      if (element.widget is! PageHeader) return true;
      final box = element.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) {
        bottom = overlay
            .globalToLocal(box.localToGlobal(Offset(0, box.size.height)))
            .dy;
      }
      return false;
    });
    return bottom;
  }

  @override
  Widget build(BuildContext context) {
    final curtain = _curtain;
    return SizedBox(
        key: _key,
        child: curtain == null
            ? widget.child
            : AnimatedBuilder(
                animation: curtain._time,
                child: widget.child,
                builder: (context, child) {
                  final end = curtain.widget.session.kind == OpeningKind.lamps
                      ? 1.56
                      : 1.50;
                  final opacity = curtain._done
                      ? 1.0
                      : ((curtain._time.value * 1.8 - end) / .04)
                          .clamp(0.0, 1.0);
                  return Opacity(opacity: opacity, child: child);
                }));
  }
}

class OpeningCurtain extends StatefulWidget {
  const OpeningCurtain(
      {super.key,
      required this.child,
      required this.session,
      this.playing = true,
      this.onDone});
  final Widget child;
  final OpeningSession session;
  final bool playing;
  final VoidCallback? onDone;
  static const length = Duration(milliseconds: 1800);
  @override
  OpeningCurtainState createState() => OpeningCurtainState();
}

class OpeningCurtainState extends State<OpeningCurtain>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _time =
      AnimationController(vsync: this, duration: OpeningCurtain.length)
        ..addListener(_tick)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed) dismiss();
        });
  final _canvasKey = GlobalKey();
  _OpeningHomeTargetState? _target;
  bool _started = false, _done = false;
  OpeningPainter? _painter;
  void _tick() {
    if (_done) return;
    if (_time.value * 1.8 >= .42) widget.session.lampsStarted();
    // Flutter's interpolation can reach 1 before its simulation reports done.
    if (_time.value >= 1) dismiss();
  }

  void dismiss() {
    if (_done || !mounted) return;
    _time.stop();
    setState(() {
      _done = true;
      // Reveal the real header immediately, including on a tap.
      _time.value = 1;
    });
    widget.onDone?.call();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Never replay (or leave a frozen curtain) when returning to the app.
    if (state != AppLifecycleState.resumed) dismiss();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.playing || MediaQuery.disableAnimationsOf(context)) {
      _done = true;
      _time.stop();
      _time.value = 1;
      widget.onDone?.call();
    }
    if (_done) return;
    _painter?.dispose();
    _painter = OpeningPainter(
        time: _time,
        kind: widget.session.kind,
        dark: Theme.of(context).brightness == Brightness.dark,
        nepali: context.usesNepali,
        landing: _landing,
        headerBottom: _headerBottom,
        safeArea: MediaQuery.paddingOf(context));
    if (_started || _done) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_done) _time.forward();
    });
  }

  double? _headerBottom() {
    final box = _canvasKey.currentContext?.findRenderObject();
    return box is RenderBox ? _target?.headerBottom(box) : null;
  }

  Rect? _landing() {
    final box = _canvasKey.currentContext?.findRenderObject();
    return box is RenderBox ? _target?.rect(box) : null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _time.dispose();
    _painter?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        widget.child,
        if (!_done)
          Positioned.fill(
              child: ExcludeSemantics(
                  child: GestureDetector(
            key: const Key('opening-curtain'),
            behavior: HitTestBehavior.opaque,
            onTap: dismiss,
            child: RepaintBoundary(
                child: CustomPaint(
              key: _canvasKey,
              painter: _painter,
              child: AnimatedBuilder(
                  animation: _time,
                  builder: (context, _) {
                    // The raster asset is exact on frame zero, before the vector handoff.
                    final a = (1 - _time.value * 1.8 / .06).clamp(0.0, 1.0);
                    return a == 0
                        ? const SizedBox.expand()
                        : Center(
                            child: Opacity(
                                opacity: a,
                                child: ClipRRect(
                                    borderRadius: BorderRadius.circular(44),
                                    child: Image.asset(
                                        'assets/heritage/app_icon.png',
                                        width: 150,
                                        height: 150,
                                        excludeFromSemantics: true))));
                  }),
            )),
          ))),
      ]);
}

/// Installed only by the opt-in app startup path.
class OpeningNavigationObserver extends NavigatorObserver {
  OpeningNavigationObserver(this.dismiss);
  final VoidCallback dismiss;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) dismiss();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      dismiss();
}
