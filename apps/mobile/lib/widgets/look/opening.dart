import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/rendering.dart';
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

  factory OpeningSession.fromSavedDate(
    String? saved, {
    OpeningStore? store,
    DateTime Function()? clock,
  }) {
    final now = clock ?? DateTime.now;
    return OpeningSession(
      kind: saved == date(now()) ? OpeningKind.line : OpeningKind.lamps,
      store: store ?? PreferencesOpeningStore(),
      clock: now,
    );
  }

  static Future<OpeningSession> read(
      {OpeningStore? store,
      DateTime Function()? clock,
      Duration timeout = const Duration(seconds: 2)}) async {
    final source = store ?? PreferencesOpeningStore();
    final now = clock ?? DateTime.now;
    try {
      final saved = await source.readDate().timeout(timeout);
      return OpeningSession.fromSavedDate(saved, store: source, clock: now);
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

/// Registers a startup page and whether its connection controls need revealing.
class OpeningStartTarget extends StatefulWidget {
  const OpeningStartTarget(
      {super.key, required this.child, required this.showStatus});
  final Widget child;
  final bool showStatus;
  @override
  State<OpeningStartTarget> createState() => _OpeningStartTargetState();
}

class _OpeningStartTargetState extends State<OpeningStartTarget> {
  OpeningCurtainState? _curtain;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _curtain = context.findAncestorStateOfType<OpeningCurtainState>();
    _curtain?._startPage = this;
  }

  @override
  void dispose() {
    if (_curtain?._startPage == this) _curtain?._startPage = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _OpeningScope extends InheritedWidget {
  const _OpeningScope({required this.playing, required super.child});
  final bool playing;

  @override
  bool updateShouldNotify(_OpeningScope oldWidget) =>
      playing != oldWidget.playing;
}

class OpeningCurtain extends StatefulWidget {
  const OpeningCurtain(
      {super.key,
      required this.child,
      required this.session,
      this.playing = true,
      this.onDone,
      this.holdForHome,
      this.onCanApplyWork});

  /// True while an ancestor [OpeningCurtain] is actively playing.
  static bool isPlayingOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_OpeningScope>()?.playing ??
      false;
  final Widget child;
  final OpeningSession session;
  final bool playing;
  final VoidCallback? onDone;

  /// Optional reason to hold the still moment while Home's first view loads.
  /// Always bounded by [homeWaitLimit] after the very first frame in total.
  final bool Function()? holdForHome;

  /// Called with `false` while the picture is actively moving and `true` at
  /// the still moment or after the curtain finishes, so Home can avoid UI work
  /// while frames move.
  final ValueChanged<bool>? onCanApplyWork;

  static const length = Duration(milliseconds: 1800);
  static const homeWaitLimit = Duration(milliseconds: 2500);
  @override
  OpeningCurtainState createState() => OpeningCurtainState();
}

class OpeningCurtainState extends State<OpeningCurtain>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final _time =
      AnimationController(vsync: this, duration: OpeningCurtain.length)
        ..addListener(_tick);
  late final Ticker _frames = createTicker(_frame);
  Timer? _deadline;
  Duration? _lastFrame, _openingFirstFrame;
  bool _wasWaitingForHome = false;
  bool _holdingForHome = false;
  bool _canApplyNotified = true;
  bool? _launchDark;
  _OpeningStartTargetState? _startPage;
  double? _dissolveAt;
  late final _opacity = AnimationController(vsync: this, value: 1);

  void _setCanApply(bool allowed) {
    if (_canApplyNotified == allowed) return;
    _canApplyNotified = allowed;
    widget.onCanApplyWork?.call(allowed);
  }

  void _frame(Duration elapsed) {
    if (_done) return;
    _openingFirstFrame ??= elapsed;
    final firstTick = _lastFrame == null;
    final delta =
        firstTick ? const Duration(milliseconds: 16) : elapsed - _lastFrame!;
    _lastFrame = elapsed;
    if (_startPage?.widget.showStatus == true) {
      _dissolveAt ??= elapsed.inMicroseconds / 1e6;
    }
    if (_dissolveAt != null) {
      _setCanApply(true);
      final fade = 1 - (elapsed.inMicroseconds / 1e6 - _dissolveAt!) / .2;
      _opacity.value = fade.clamp(0.0, 1.0);
      if (fade <= 0) dismiss();
      return;
    }
    // The Home swap after holding on StartPage belongs to the still picture.
    // Do not charge that frame to the picture clock.
    if (_wasWaitingForHome && _startPage == null) {
      _wasWaitingForHome = false;
      return;
    }
    final step = delta.inMicroseconds.clamp(0, 1000000 / 30) / 1e6;
    var next = _time.value * 1.8 + step;
    final hold = OpeningPainter.holdTime(widget.session.kind);
    final withinHomeLimit =
        elapsed - _openingFirstFrame! < OpeningCurtain.homeWaitLimit;
    final homeWaiting =
        widget.holdForHome?.call() == true && withinHomeLimit;
    if (_startPage != null || homeWaiting) {
      if (next > hold) {
        next = hold;
        if (_startPage != null) _wasWaitingForHome = true;
        _holdingForHome = homeWaiting;
        // Still moment reached: safe to decode pictures and apply results.
        _setCanApply(true);
      }
    } else if (next >= hold) {
      _holdingForHome = false;
      // Passing the still moment without waiting: apply any buffered results.
      _setCanApply(true);
    }
    if (_holdingForHome && !homeWaiting && _startPage == null) {
      _holdingForHome = false;
    }
    final value = (next / 1.8).clamp(0.0, 1.0);
    if (value != _time.value) _time.value = value;
  }

  final _canvasKey = GlobalKey();
  _OpeningHomeTargetState? _target;
  bool _started = false, _done = false;
  OpeningPainter? _painter;
  ImageStream? _logoStream;
  late final _logoListener = ImageStreamListener((info, synchronous) {
    _painter?.logo?.dispose();
    _painter?.logo = info.image.clone();
    info.dispose();
    if (!synchronous && mounted) {
      final object = _canvasKey.currentContext?.findRenderObject();
      object?.markNeedsPaint();
    }
  });
  void _tick() {
    if (_done) return;
    if (_time.value * 1.8 >= .42) widget.session.lampsStarted();
    // The picture clock, rather than an interpolation simulation, owns completion.
    if (_time.value >= 1) dismiss();
  }

  void dismiss() {
    if (_done || !mounted) return;
    _time.stop();
    _frames.stop();
    _deadline?.cancel();
    _setCanApply(true);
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
  void didUpdateWidget(OpeningCurtain oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.playing) dismiss();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Never replay (or leave a frozen curtain) when returning to the app.
    if (state != AppLifecycleState.resumed) dismiss();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_done) return;
    if (!widget.playing || MediaQuery.disableAnimationsOf(context)) {
      _done = true;
      _time.stop();
      _frames.stop();
      _deadline?.cancel();
      _time.value = 1;
      _setCanApply(true);
      widget.onDone?.call();
    }
    if (_done) return;

    _launchDark ??=
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    _painter?.dispose();
    _painter = OpeningPainter(
        time: _time,
        opacity: _opacity,
        kind: widget.session.kind,
        dark: Theme.of(context).brightness == Brightness.dark,
        launchDark: _launchDark,
        nepali: context.usesNepali,
        landing: _landing,
        headerBottom: _headerBottom,
        safeArea: MediaQuery.paddingOf(context),
        devicePixelRatio: dpr);
    _logoStream?.removeListener(_logoListener);
    _logoStream = ResizeImage(
      const AssetImage('assets/heritage/app_icon.png'),
      width: (150 * dpr).ceil(),
    ).resolve(createLocalImageConfiguration(context));
    _logoStream!.addListener(_logoListener);
    if (_started || _done) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_done) {
        _setCanApply(false);
        _deadline = Timer(const Duration(seconds: 6), dismiss);
        _frames.start();
      }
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
    _deadline?.cancel();
    _frames.dispose();
    _opacity.dispose();
    _time.dispose();
    _logoStream?.removeListener(_logoListener);
    _painter?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        OpeningPagePaintGate(
            animation: Listenable.merge([_time, _opacity]),
            visible: () =>
                _done ||
                _opacity.value < 1 ||
                _time.value * 1.8 >
                    (widget.session.kind == OpeningKind.lamps && _target != null
                        ? 1.02
                        : widget.session.kind == OpeningKind.lamps
                            ? 1.08
                            : 1.02),
            child: _OpeningScope(playing: !_done, child: widget.child)),
        if (!_done)
          Positioned.fill(
              child: ExcludeSemantics(
                  child: GestureDetector(
            key: const Key('opening-curtain'),
            behavior: HitTestBehavior.opaque,
            onTap: dismiss,
            child: RepaintBoundary(
                child: CustomPaint(key: _canvasKey, painter: _painter)),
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

/// Suppresses only paint: layout, image resolution, hit testing, semantics and
/// the child's Element/State lifetime are exactly those of RenderProxyBox.
class OpeningPagePaintGate extends SingleChildRenderObjectWidget {
  const OpeningPagePaintGate(
      {super.key,
      required this.animation,
      required this.visible,
      required super.child});
  final Listenable animation;
  final bool Function() visible;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _OpeningPagePaintGate(animation, visible);
  @override
  void updateRenderObject(
      BuildContext context, covariant RenderProxyBox renderObject) {
    (renderObject as _OpeningPagePaintGate).update(animation, visible);
  }
}

class _OpeningPagePaintGate extends RenderProxyBox {
  _OpeningPagePaintGate(this._animation, this._visible);
  Listenable _animation;
  bool Function() _visible;
  bool _painted = false;
  void update(Listenable animation, bool Function() visible) {
    if (attached) _animation.removeListener(_changed);
    _animation = animation;
    _visible = visible;
    if (attached) _animation.addListener(_changed);
    _changed();
  }

  void _changed() {
    if (_visible() != _painted) markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animation.addListener(_changed);
  }

  @override
  void detach() {
    _animation.removeListener(_changed);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _painted = _visible();
    if (_painted) super.paint(context, offset);
  }
}
