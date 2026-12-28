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

void main() {
  setUpAll(loadFonts);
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
      await tester.pump(const Duration(milliseconds: 100));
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
    await tester.pump(const Duration(milliseconds: 420));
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
            await tester.pump(const Duration(milliseconds: 100));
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
            if (i > 0) await tester.pump(const Duration(milliseconds: 100));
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
