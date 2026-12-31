import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_logo.dart';
import 'package:kashyap_mobile/widgets/look/header_metrics.dart';
import 'package:kashyap_mobile/widgets/look/opening.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';
import 'package:kashyap_mobile/widgets/look/quiet_loading.dart';

import 'support/pictures.dart' show loadFonts;
import 'native_session_test.dart' show MemorySessionStore;
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;

const _pictures = String.fromEnvironment('OPENING_PICTURES');
final _curtain = find.byKey(const Key('opening-curtain'));

class _Store implements OpeningStore {
  String? date;
  bool broken = false;
  int writes = 0;
  @override
  Future<String?> readDate() async {
    if (broken) throw StateError('unavailable');
    return date;
  }

  @override
  Future<void> writeDate(String date) async {
    if (broken) throw StateError('unavailable');
    writes++;
    this.date = date;
  }
}

class _Page extends StatefulWidget {
  const _Page({required this.created, required this.built, this.home = false});
  final VoidCallback created, built;
  final bool home;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    widget.created();
  }

  @override
  Widget build(BuildContext context) {
    widget.built();
    return Scaffold(
        body: Column(children: [
      if (widget.home) const PageHeader(child: AppLogo.brand()),
      const Expanded(child: Center(child: Text('Real page'))),
    ]));
  }
}

Widget _app(
    {required OpeningSession session,
    GlobalKey<OpeningCurtainState>? key,
    VoidCallback? created,
    VoidCallback? built,
    bool home = false,
    bool dark = false,
    String language = 'en',
    double textScale = 1,
    GlobalKey? capture,
    GlobalKey<NavigatorState>? navigator}) {
  final curtainKey = key ?? GlobalKey<OpeningCurtainState>();
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: dark ? AppTheme.dark : AppTheme.light,
    locale: Locale(language),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    navigatorKey: navigator,
    navigatorObservers: [
      OpeningNavigationObserver(() => curtainKey.currentState?.dismiss())
    ],
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child:
            OpeningCurtain(key: curtainKey, session: session, child: child!)),
    home: _Page(created: created ?? () {}, built: built ?? () {}, home: home),
  );
  return capture == null ? app : RepaintBoundary(key: capture, child: app);
}

OpeningPainter _painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((w) => w.painter)
    .whereType<OpeningPainter>()
    .single;

Future<void> _frames(WidgetTester tester, int ms) async {
  for (var elapsed = 0; elapsed < ms; elapsed += 16) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Widget _startup(ValueNotifier<bool> ready, OpeningKind kind,
        {VoidCallback? retry}) =>
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) =>
          OpeningCurtain(session: OpeningSession(kind: kind), child: child!),
      home: ValueListenableBuilder<bool>(
          valueListenable: ready,
          builder: (context, ready, _) => ready
              ? _Page(created: () {}, built: () {}, home: true)
              : StartPage(onRetry: retry)),
    );

void main() {
  setUpAll(loadFonts);
  testWidgets('opening stage paint cost and recording budget', (tester) async {
    for (final kind in OpeningKind.values) {
      for (final dark in [false, true]) {
        for (final nepali in [false, true]) {
          final clock = AnimationController(vsync: tester);
          final painter = OpeningPainter(
              time: clock,
              kind: kind,
              dark: dark,
              nepali: nepali,
              landing: () => const Rect.fromLTWH(20, 42, 36, 36),
              headerBottom: () => 166);
          for (final stage in [
            0.0,
            .1,
            .3,
            .42,
            .6,
            .8,
            .94,
            1.1,
            1.3,
            1.5,
            1.7
          ]) {
            clock.value = stage / 1.8;
            final canvas = _BudgetCanvas();
            painter.paint(canvas, const Size(390, 844));
            canvas.check();
            expect(canvas.layers, 0);
            expect(canvas.blurs, 0);
            expect(canvas.draws, lessThanOrEqualTo(160));
            var total = 0, worst = 0;
            for (var i = 0; i < 30; i++) {
              final recorder = ui.PictureRecorder();
              final real = Canvas(recorder);
              final watch = Stopwatch()..start();
              painter.paint(real, const Size(390, 844));
              watch.stop();
              total += watch.elapsedMicroseconds;
              if (watch.elapsedMicroseconds > worst) {
                worst = watch.elapsedMicroseconds;
              }
              recorder.endRecording().dispose();
            }
            debugPrint('PAINT ${kind.name} dark=$dark ne=$nepali t=$stage '
                'draws=${canvas.draws} avg=${(total / 30).toStringAsFixed(1)}us worst=${worst}us');
          }
          painter.dispose();
          clock.dispose();
        }
      }
    }
  });
  for (final enabled in [false, true]) {
    testWidgets(
        'KashyapApp opt-in=$enabled and session replacement never replays',
        (tester) async {
      final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          client: MockClient((_) async => http.Response('{}', 404,
              headers: {'content-type': 'application/json'})));
      addTearDown(api.dispose);
      final app = enabled
          ? KashyapApp(
              apiService: api,
              initialThemeMode: ThemeMode.light,
              loadSavedLanguage: () async => 'en',
              openingPicture: true,
              openingSession: OpeningSession(kind: OpeningKind.lamps))
          : KashyapApp(
              apiService: api,
              initialThemeMode: ThemeMode.light,
              loadSavedLanguage: () async => 'en');
      await tester.pumpWidget(app);
      expect(_curtain, enabled ? findsOneWidget : findsNothing);
      if (enabled) {
        expect(_painter(tester).kind, OpeningKind.lamps);
        await tester.tap(_curtain);
      }
      await tester.pumpAndSettle();
      api.onSessionExpired!();
      await tester.pumpAndSettle();
      expect(_curtain, findsNothing);
    });
  }

  testWidgets('cold 1000ms frame preserves every lamp stage', (tester) async {
    await tester.pumpWidget(
        _app(session: OpeningSession(kind: OpeningKind.lamps), home: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    expect(_painter(tester).time.value * 1.8, closeTo(.016 + 1 / 30, .000001));
    for (final stage in [
      .42,
      .59,
      .61,
      .66,
      .70,
      .72,
      .74,
      .76,
      .79,
      .80,
      .82,
      .83,
      .85,
      .87,
      .88,
      1.24,
      1.5
    ]) {
      while (_painter(tester).time.value * 1.8 < stage) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_painter(tester).time.value * 1.8, lessThan(stage + .017));
    }
    await tester.pumpAndSettle();
  });
  testWidgets('picture starts on the first frames with no hold and caps stalls',
      (tester) async {
    await tester
        .pumpWidget(_app(session: OpeningSession(kind: OpeningKind.lamps)));
    await tester.pump();
    // Already moving on the very first animation tick (no 2-quick-frame hold).
    final first = _painter(tester).time.value * 1.8;
    expect(first, greaterThan(0));
    expect(first, lessThanOrEqualTo(.05));
    // A 1000ms stall advances animation time by at most 1/30s (< 50ms).
    await tester.pump(const Duration(milliseconds: 1000));
    expect(
        _painter(tester).time.value * 1.8 - first, closeTo(1 / 30, .000001));
    expect(_painter(tester).time.value * 1.8 - first, lessThanOrEqualTo(.05));
    await tester.pumpAndSettle();
  });
  testWidgets('slow 100ms frames still begin immediately and cap each step',
      (tester) async {
    await tester
        .pumpWidget(_app(session: OpeningSession(kind: OpeningKind.line)));
    await tester.pump();
    var prev = _painter(tester).time.value * 1.8;
    expect(prev, greaterThan(0));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      final now = _painter(tester).time.value * 1.8;
      expect(now, greaterThan(prev));
      expect(now - prev, closeTo(1 / 30, .000001));
      expect(now - prev, lessThanOrEqualTo(.05));
      prev = now;
    }
    await tester.pumpAndSettle();
  });

  for (final kind in OpeningKind.values) {
    testWidgets('$kind holds opaque and still on StartPage, lands on late Home',
        (tester) async {
      final ready = ValueNotifier(false);
      addTearDown(ready.dispose);
      await tester.pumpWidget(_startup(ready, kind));
      await _frames(tester, 2200);
      final painter = _painter(tester);
      expect(painter.time.value * 1.8,
          closeTo((kind == OpeningKind.lamps ? .94 : .96), .00001));
      expect(painter.time.value * 1.8,
          lessThan(kind == OpeningKind.lamps ? 1.08 : 1.02));
      expect(painter.landing!(), isNull);
      final held = painter.time.value;
      await _frames(tester, 300);
      expect(painter.time.value, held);
      ready.value = true;
      await tester.pump();
      expect(
          painter.landing!(), tester.getRect(find.byType(OpeningHomeTarget)));
      // Building Home is a long frame: the picture stands still until two
      // quick frames came in a row, then goes on by one frame, never a jump.
      await tester.pump(const Duration(milliseconds: 300));
      expect(painter.time.value, held);
      await _frames(tester, 64);
      expect(painter.time.value, greaterThan(held));
      expect((painter.time.value - held) * 1.8, lessThan(.07));
      expect(find.byType(StartPage), findsNothing);
      await _frames(tester, 1100);
      expect(_curtain, findsNothing);
    });
  }
  testWidgets('Home of a saved session never jumps more than 50ms in one frame',
      (tester) async {
    final ready = ValueNotifier(false);
    addTearDown(ready.dispose);
    await tester.pumpWidget(_startup(ready, OpeningKind.lamps));
    await _frames(tester, 160);
    final painter = _painter(tester);
    final before = painter.time.value * 1.8;
    expect(before, greaterThan(0));
    ready.value = true;
    await tester.pump(const Duration(milliseconds: 16));
    final mid = painter.time.value * 1.8;
    expect(mid - before, lessThanOrEqualTo(.05));
    // Simulate a 500ms frame while Home builds.
    await tester.pump(const Duration(milliseconds: 500));
    expect(painter.time.value * 1.8 - mid, lessThanOrEqualTo(.05));
    await _frames(tester, 2200);
    expect(_curtain, findsNothing);
  });

  testWidgets('A slow sign-in check starts moving at once and holds at still moment',
      (tester) async {
    final ready = ValueNotifier(false);
    addTearDown(ready.dispose);
    await tester.pumpWidget(_startup(ready, OpeningKind.line));
    await _frames(tester, 32);
    expect(_painter(tester).time.value, greaterThan(0));
    await _frames(tester, 1100);
    expect(_painter(tester).time.value * 1.8,
        closeTo(OpeningPainter.holdTime(OpeningKind.line), .0001));
    ready.value = true;
    await _frames(tester, 1200);
    expect(_curtain, findsNothing);
  });

  testWidgets(
      'first movement starts immediately for both animations and background matches Android launch screen',
      (tester) async {
    for (final kind in OpeningKind.values) {
      await tester.pumpWidget(_app(session: OpeningSession(kind: kind)));
      var elapsedMs = 0;
      await tester.pump();
      while (_painter(tester).time.value == 0 && elapsedMs < 1000) {
        await tester.pump(const Duration(milliseconds: 16));
        elapsedMs += 16;
      }
      final tFirst = _painter(tester).time.value * 1.8;
      expect(tFirst, greaterThan(0));
      expect(tFirst, lessThanOrEqualTo(.05));
      // ignore: avoid_print
      print('OPENING_FIRST_MOVEMENT_${kind.name.toUpperCase()}_MS=$elapsedMs '
          't=${tFirst.toStringAsFixed(3)}');
      await tester.pumpAndSettle();
    }

    // Light phone + dark app: frame 0 uses Android light launch screen colour
    // (#FBF7F3) and smoothly blends to dark (#151110) with no jump.
    final clock = AnimationController(vsync: tester);
    final painter = OpeningPainter(
      time: clock,
      kind: OpeningKind.line,
      dark: true,
      launchDark: false,
      nepali: false,
    );
    Color firstRectColor(double t) {
      clock.value = t / 1.8;
      final canvas = _ColorCanvas();
      painter.paint(canvas, const Size(390, 844));
      return canvas.firstRect!;
    }

    expect(firstRectColor(0.0).toARGB32(), 0xFFFBF7F3);
    final mid = firstRectColor(0.14);
    expect(mid.toARGB32(), isNot(0xFFFBF7F3));
    expect(mid.toARGB32(), isNot(0xFF151110));
    expect(firstRectColor(0.30).toARGB32(), 0xFF151110);
    painter.dispose();
    clock.dispose();

    // Matching light/light and dark/dark match Android values/colors.xml exactly.
    for (final (dark, expected) in [
      (false, 0xFFFBF7F3),
      (true, 0xFF151110),
    ]) {
      final c = AnimationController(vsync: tester);
      final p = OpeningPainter(
        time: c,
        kind: OpeningKind.lamps,
        dark: dark,
        nepali: false,
      );
      final canvas = _ColorCanvas();
      p.paint(canvas, const Size(390, 844));
      expect(canvas.firstRect!.toARGB32(), expected);
      p.dispose();
      c.dispose();
    }
  });

  testWidgets('StartPage status dissolves curtain and retry remains reachable',
      (tester) async {
    final ready = ValueNotifier(false);
    addTearDown(ready.dispose);
    var retries = 0;
    await tester
        .pumpWidget(_startup(ready, OpeningKind.lamps, retry: () => retries++));
    await _frames(tester, 3900);
    expect(_curtain, findsOneWidget);
    await _frames(tester, 400);
    expect(_curtain, findsNothing);
    expect(find.byKey(const Key('start-page-status')), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    await tester.tap(find.byKey(const Key('start-page-retry')));
    expect(retries, 1);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('ready Home never holds', (tester) async {
    await tester.pumpWidget(
        _app(session: OpeningSession(kind: OpeningKind.lamps), home: true));
    await _frames(tester, 2000);
    expect(_curtain, findsNothing);
  });
  testWidgets('wall clock deadline removes curtain despite stalled frames',
      (tester) async {
    await tester
        .pumpWidget(_app(session: OpeningSession(kind: OpeningKind.lamps)));
    await tester.pump(const Duration(milliseconds: 5999));
    expect(_curtain, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(_curtain, findsNothing);
  });

  test('local day chooses lamps, line, then lamps; stores only at ignition',
      () async {
    final store = _Store();
    var now = DateTime(2026, 12, 28, 8);
    Future<OpeningSession> read() =>
        OpeningSession.read(store: store, clock: () => now);
    final first = await read();
    expect(first.kind, OpeningKind.lamps);
    expect(store.date, isNull);
    first.lampsStarted();
    await Future<void>.delayed(Duration.zero);
    expect(store.date, '2026-12-28');
    first.lampsStarted();
    expect(store.writes, 1);
    expect((await read()).kind, OpeningKind.line);
    now = DateTime(2026, 12, 29);
    expect((await read()).kind, OpeningKind.lamps);
  });
  test('broken and timed out stores choose One line', () async {
    final store = _Store()..broken = true;
    expect((await OpeningSession.read(store: store)).kind, OpeningKind.line);
    expect(
        (await OpeningSession.read(
                store: _SlowStore(), timeout: const Duration(milliseconds: 1)))
            .kind,
        OpeningKind.line);
    final session = OpeningSession(kind: OpeningKind.lamps, store: store);
    session.lampsStarted();
    await Future<void>.delayed(Duration.zero);
  });

  testWidgets(
      'page builds on first frame; ticks, completion and resume preserve it; plays once',
      (tester) async {
    var made = 0, builds = 0;
    await tester.pumpWidget(_app(
        session: OpeningSession(kind: OpeningKind.line),
        created: () => made++,
        built: () => builds++));
    expect(made, 1);
    expect(builds, 1);
    expect(find.text('Real page'), findsOneWidget);
    expect(_curtain, findsOneWidget);
    await tester.pump();
    for (var i = 0; i < 18; i++) {
      await _frames(tester, 100);
    }
    await tester.pump();
    expect(_curtain, findsNothing);
    expect(made, 1);
    expect(builds, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_curtain, findsNothing);
    expect(made, 1);
  });
  testWidgets('tap ends immediately, before ignition does not consume the day',
      (tester) async {
    final store = _Store();
    await tester.pumpWidget(
        _app(session: OpeningSession(kind: OpeningKind.lamps, store: store)));
    await tester.tap(_curtain);
    await tester.pump();
    expect(_curtain, findsNothing);
    expect(store.writes, 0);
  });
  testWidgets('date is saved when the lamps start, not on construction',
      (tester) async {
    final store = _Store();
    await tester.pumpWidget(_app(
        session: OpeningSession(
            kind: OpeningKind.lamps,
            store: store,
            clock: () => DateTime(2026, 12, 28))));
    expect(store.writes, 0);
    await tester.pump();
    await _frames(tester, 480);
    expect(store.writes, 1);
    await tester.pumpAndSettle();
  });
  testWidgets('animations off: no curtain, no consumed day, real page ready',
      (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final store = _Store();
    await tester.pumpWidget(
        _app(session: OpeningSession(kind: OpeningKind.lamps, store: store)));
    expect(_curtain, findsNothing);
    expect(find.text('Real page'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(store.writes, 0);
  });
  testWidgets('background during playback dismisses; resume never restarts',
      (tester) async {
    await tester
        .pumpWidget(_app(session: OpeningSession(kind: OpeningKind.line)));
    await tester.pump(const Duration(milliseconds: 200));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_curtain, findsNothing);
  });
  testWidgets('notification navigation immediately dismisses the curtain',
      (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
        _app(session: OpeningSession(kind: OpeningKind.lamps), navigator: nav));
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Notification')))));
    await tester.pump();
    expect(_curtain, findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Notification'), findsOneWidget);
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(_curtain, findsNothing);
  });
  testWidgets(
      'Home landing uses the real HeaderMetrics logo and safe area; other pages have no target',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 24);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        _app(session: OpeningSession(kind: OpeningKind.line), home: true));
    final rect = _painter(tester).landing!()!;
    final logo = find.byType(OpeningHomeTarget);
    expect(rect, tester.getRect(logo));
    expect(rect.top, 42);
    expect(rect.left, 20);
    expect(_painter(tester).headerBottom!(),
        tester.getRect(find.byType(PageHeader)).bottom);
    expect(rect.size, const Size.square(HeaderMetrics.brandLogo));
    await tester.pumpWidget(const SizedBox());
    await tester
        .pumpWidget(_app(session: OpeningSession(kind: OpeningKind.line)));
    expect(_painter(tester).landing!(), isNull);
    await tester.pumpAndSettle();
  });
  testWidgets(
      '320px, landscape, tablet and 2x text: both animations in both languages',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final size in [
      const Size(320, 568),
      const Size(844, 390),
      const Size(1024, 1366)
    ]) {
      tester.view.physicalSize = size;
      for (final kind in OpeningKind.values) {
        for (final language in ['ne', 'en']) {
          await tester.pumpWidget(_app(
              session: OpeningSession(kind: kind),
              home: true,
              textScale: 2,
              language: language));
          await tester.pump();
          for (var i = 0; i < 18; i++) {
            await _frames(tester, 100);
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      }
    }
  });
  testWidgets('curtain is hidden from screen readers', (tester) async {
    final semantics = tester.ensureSemantics();

    await tester
        .pumpWidget(_app(session: OpeningSession(kind: OpeningKind.line)));
    expect(find.ancestor(of: _curtain, matching: find.byType(ExcludeSemantics)),
        findsWidgets);
    expect(find.bySemanticsLabel('Real page'), findsOneWidget);
    semantics.dispose();
    await tester.pumpAndSettle();
  });
  testWidgets(
      'pictures every 0.1 seconds: both animations, themes and languages',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.runAsync(() => Directory(_pictures).create(recursive: true));
    for (final kind in OpeningKind.values) {
      for (final dark in [false, true]) {
        for (final lang in ['ne', 'en']) {
          final capture = GlobalKey();
          await tester.pumpWidget(_app(
              session: OpeningSession(kind: kind),
              home: true,
              dark: dark,
              language: lang,
              capture: capture));
          await tester.runAsync(() => precacheImage(
              const AssetImage(AppLogo.asset),
              tester.element(find.text('Real page'))));
          await tester.pump();
          for (var i = 0; i <= 18; i++) {
            if (i > 0) await _frames(tester, 100);
            await tester.runAsync(() async {
              final image = await (capture.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
              final data =
                  await image.toByteData(format: ui.ImageByteFormat.png);
              await File(
                      '$_pictures/${kind.name}-${dark ? 'dark' : 'light'}-$lang-${i.toString().padLeft(2, '0')}.png')
                  .writeAsBytes(data!.buffer.asUint8List());
              image.dispose();
            });
          }
          await tester.pumpWidget(const SizedBox());
        }
      }
    }
  }, skip: _pictures.isEmpty);
}

class _SlowStore implements OpeningStore {
  @override
  Future<String?> readDate() => Completer<String?>().future;
  @override
  Future<void> writeDate(String date) async {}
}

class _ColorCanvas extends TestRecordingCanvas {
  Color? firstRect;
  @override
  void drawRect(Rect rect, Paint paint) {
    firstRect ??= paint.color;
    super.drawRect(rect, paint);
  }
}

class _BudgetCanvas extends TestRecordingCanvas {
  int draws = 0, layers = 0, blurs = 0;
  @override
  void saveLayer(Rect? bounds, Paint paint) {
    layers++;
    super.saveLayer(bounds, paint);
  }

  void check() {
    for (final recorded in invocations) {
      final invocation = recorded.invocation;
      if (invocation.memberName.toString().contains('draw')) {
        draws++;
        for (final argument in invocation.positionalArguments) {
          if (argument is Paint &&
              (argument.maskFilter != null || argument.imageFilter != null)) {
            blurs++;
          }
        }
      }
    }
  }
}
