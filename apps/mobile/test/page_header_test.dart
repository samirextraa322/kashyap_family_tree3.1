import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_logo.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';

import 'support/pictures.dart';

const _title = 'नमस्ते, गोविन्दप्रसाद';
const _line = '१० पुस २०८३ · शुक्रबार, २५ डिसेम्बर';

Future<void> _pump(WidgetTester tester,
    {required bool dark,
    double width = 412,
    double scale = 1,
    int buttons = 2,
    bool wordsShown = true}) async {
  tester.view.padding = const FakeViewPadding(top: 32);
  addTearDown(tester.view.resetPadding);
  await pumpSmall(
      tester,
      Scaffold(
          body: Column(children: [
        PageHeader(
            actions: [
              for (var i = 0; i < buttons; i++)
                IconButton(onPressed: () {}, icon: const Icon(Icons.circle)),
            ],
            child: Opacity(
                opacity: wordsShown ? 1 : 0,
                child: const PageTitle(_title, subtitle: _line))),
      ])),
      language: 'ne',
      dark: dark,
      width: width,
      height: 700,
      scale: scale);
  await tester.runAsync(() => precacheImage(
      tester.widget<Image>(find.byType(Image)).image,
      tester.element(find.byType(Image))));
  await tester.pumpAndSettle();
}

/// The lowest contrast between [ink] and any dot of the screen inside [area].
Future<double> _contrast(WidgetTester tester, Rect area, Color ink) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).first);
  var worst = 99.0;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final words = ink.computeLuminance();
    final shown = area.intersect(Offset.zero &
        Size(image.width.toDouble(), image.height.toDouble()));
    for (var y = shown.top.floor(); y < shown.bottom.floor(); y++) {
      for (var x = shown.left.floor(); x < shown.right.floor(); x++) {
        final at = (y * image.width + x) * 4;
        final ground = Color.fromARGB(255, bytes.getUint8(at),
                bytes.getUint8(at + 1), bytes.getUint8(at + 2))
            .computeLuminance();
        final high = words > ground ? words : ground;
        final low = words > ground ? ground : words;
        final ratio = (high + .05) / (low + .05);
        if (ratio < worst) worst = ratio;
      }
    }
    image.dispose();
  });
  return worst;
}

void main() {
  setUpAll(loadFonts);

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    final ink = (dark ? AppColors.dark : AppColors.light).text;

    testWidgets('$mode: ${dark ? 'the evening' : 'the morning'} mountains',
        (tester) async {
      await _pump(tester, dark: dark);
      final provider = tester.widget<Image>(find.byType(Image)).image;
      // Decoded at the size it is drawn, not the file's.
      expect(provider, isA<ResizeImage>());
      expect((provider as ResizeImage).width, lessThanOrEqualTo(412));
      expect((provider.imageProvider as AssetImage).assetName,
          dark ? PageHeader.evening : PageHeader.morning);
      final style = tester
          .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
              find.byType(AnnotatedRegion<SystemUiOverlayStyle>).last)
          .value;
      expect(style.statusBarIconBrightness,
          dark ? Brightness.light : Brightness.dark);
    });

    for (final (width, scale, buttons) in [
      (412.0, 1.0, 2),
      (412.0, 1.0, 0),
      (320.0, 1.0, 2),
      (320.0, 1.3, 2),
      (320.0, 2.0, 2),
    ]) {
      testWidgets(
          '$mode $width at ${scale}x, $buttons buttons: the words can be read',
          (tester) async {
        await _pump(tester,
            dark: dark,
            width: width,
            scale: scale,
            buttons: buttons,
            wordsShown: false);
        for (final words in [_title, _line]) {
          final area = tester.getRect(find.text(words, skipOffstage: false));
          expect(await _contrast(tester, area, ink), greaterThanOrEqualTo(4.5),
              reason: words);
        }
        // The clock and battery: at least as clear as an icon needs to be.
        expect(
            await _contrast(tester, Rect.fromLTWH(0, 0, width, 32),
                dark ? Colors.white : Colors.black),
            greaterThanOrEqualTo(3));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('it is 150 high with the status bar, and taller for large words',
      (tester) async {
    await _pump(tester, dark: false);
    expect(tester.getSize(find.byType(PageHeader)).height,
        closeTo(PageHeader.height, 8));
    await _pump(tester, dark: false, width: 320, scale: 2);
    expect(tester.getSize(find.byType(PageHeader)).height, greaterThan(150));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a header that has scrolled away leaves the status bar readable',
      (tester) async {
    tester.view.padding = const FakeViewPadding(top: 32);
    addTearDown(tester.view.resetPadding);
    await pumpSmall(
        tester,
        Scaffold(
            body: StatusShade(
                child: ListView(padding: EdgeInsets.zero, children: const [
          PageHeader(child: PageTitle('Events')),
          SizedBox(height: 1200),
        ]))),
        language: 'en',
        dark: false,
        height: 700,
        scale: 1);
    Color shade() => tester
        .widget<ColoredBox>(find.byKey(const ValueKey('status-shade')))
        .color;
    expect(shade().a, 0);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(shade().a, 1);
  });

  group('AppLogo in headers', () {
    for (final (lang, dark, word) in [
      ('en', false, 'Bansaj'),
      ('ne', false, 'वंशज'),
      ('en', true, 'Bansaj'),
      ('ne', true, 'वंशज'),
    ]) {
      testWidgets('Home brand mark ($lang dark=$dark) says $word once at 320px 2x',
          (tester) async {
        tester.view.padding = const FakeViewPadding(top: 32);
        addTearDown(tester.view.resetPadding);
        final semantics = tester.ensureSemantics();
        try {
          await pumpSmall(
              tester,
              const Scaffold(
                  body: Column(children: [
                PageHeader(
                    actions: [IconButton(onPressed: null, icon: Icon(Icons.circle))],
                    child: AppLogo.brand()),
              ])),
              language: lang,
              dark: dark,
              width: 320,
              height: 700,
              scale: 2);
          await tester.pumpAndSettle();
          expect(find.text(word), findsOneWidget);
          expect(
              tester
                  .getSize(find.descendant(
                      of: find.byType(AppLogo), matching: find.byType(Image)))
                  .width,
              36);
          expect(find.bySemanticsLabel(word), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      });
    }

    testWidgets('Tab logo is 40px decoration hidden from screen reader',
        (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await pumpSmall(
            tester,
            const Scaffold(
                body: Column(children: [
              PageHeader(
                  child: PageTitle('Events',
                      subtitle: 'Today', showLogo: true)),
            ])),
            language: 'en',
            dark: false,
            width: 320,
            height: 700,
            scale: 2);
        await tester.pumpAndSettle();
        final logo = find.byType(AppLogo);
        expect(logo, findsOneWidget);
        expect(tester.getSize(find.descendant(
            of: logo, matching: find.byType(Image))).width, 40);
        // The logo itself is excluded from semantics.
        final exclude = tester.widget<ExcludeSemantics>(find
            .descendant(of: logo, matching: find.byType(ExcludeSemantics))
            .first);
        expect(exclude.excluding, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('Inner page header with back button omits the logo',
        (tester) async {
      await pumpSmall(
          tester,
          const Scaffold(
              body: Column(children: [
            PageHeader(
                leading: HeaderBack(),
                child: PageTitle('Events')),
          ])),
          language: 'en',
          dark: false,
          width: 390,
          height: 700,
          scale: 1);
      await tester.pumpAndSettle();
      expect(find.byType(AppLogo), findsNothing);
    });
  });
}
