import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/event_share_card.dart';

import 'support/gallery_api.dart';

/// How many opaque pixels of [image] are exactly each of [colors].
Future<List<int>> _count(
    WidgetTester tester, ui.Image image, List<Color> colors) async {
  final data = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
  final wanted = [for (final c in colors) c.toARGB32() & 0xFFFFFF];
  final found = List.filled(colors.length, 0);
  for (var i = 0; i < data.lengthInBytes; i += 4) {
    if (data.getUint8(i + 3) != 255) continue;
    final rgb = data.getUint32(i) >> 8;
    final at = wanted.indexOf(rgb);
    if (at >= 0) found[at]++;
  }
  return found;
}

void main() {
  testWidgets('the invitation card is light in a dark app', (tester) async {
    final key = GlobalKey();
    await tester.binding.setSurfaceSize(const Size(360, 450));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Material(
        child: RepaintBoundary(
          key: key,
          child: const EventShareCard(
              title: 'Fictional Gathering',
              dateLine: 'Sat, 2 Jan 2027',
              brandName: 'Nepali Bansawali'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    final image = (await tester.runAsync(() => boundary.toImage()))!;
    final [white, darkPage, darkText] = await _count(tester, image,
        [Colors.white, AppColors.dark.background, AppColors.dark.text]);
    expect(white, greaterThan(360 * 450 ~/ 2));
    expect(darkPage, 0);
    expect(darkText, 0);
    // The woven border is not dimmed either.
    final [marigold] = await _count(tester, image, [AppTheme.marigold]);
    expect(marigold, greaterThan(0));
    image.dispose();
  });

  testWidgets('the tree picture is light in a dark app', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final fixture = GalleryFixture(nepali: false);
    final api = GalleryApi(fixture: fixture, signedIn: true);
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: ReadOnlyTreeScreen(
          rootPersonId: GalleryFixture.mePersonId, apiService: api),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tree-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tree-share')));
    // The tree is redrawn light, photographed, then the sheet opens.
    for (var i = 0; i < 4; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
    }
    await tester.pumpAndSettle();

    final picture = tester.widget<RawImage>(find.byType(RawImage).last);
    final [lightText, darkText, darkPage] = await _count(
        tester, picture.image!, [
      AppColors.light.text,
      AppColors.dark.text,
      AppColors.dark.background
    ]);
    expect(lightText, greaterThan(0), reason: 'names in dark ink');
    expect(darkText, 0);
    expect(darkPage, 0);
    // The screen itself is dark again.
    expect(
        tester
            .widgetList<ColoredBox>(find.byType(ColoredBox))
            .where((box) => box.color == AppColors.dark.background),
        isNotEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
