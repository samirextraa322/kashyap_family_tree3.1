import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

/// `--dart-define=NEW_LOOK_DIR=…` writes the main tabs for the owner to look
/// at. Without it the pages are still drawn, so a broken one fails here.
const _dir = String.fromEnvironment('NEW_LOOK_DIR');
const _only = String.fromEnvironment('NEW_LOOK_TABS');

const _sizes = [
  (name: '', width: 390.0, height: 844.0, scale: 1.0),
  (name: '-13x', width: 390.0, height: 844.0, scale: 1.3),
  (name: '-320', width: 320.0, height: 640.0, scale: 1.0),
];

Future<void> _decode(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate().toList()) {
      await precacheImage((element.widget as Image).image, element,
          onError: (_, __) {});
    }
  });
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester, String name) async {
  if (_dir.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).first);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_dir).create(recursive: true);
    await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(loadFonts);

  for (final tab in AppTab.values) {
    if (_only.isNotEmpty && !_only.split(',').contains(tab.name)) continue;
    for (final look in looks) {
      for (final size in _sizes) {
        testWidgets('${tab.name} ${look.name}${size.name}', (tester) async {
          debugDisableShadows = false;
          try {
            tester.view.padding = const FakeViewPadding(top: 32, bottom: 16);
            tester.view.viewPadding =
                const FakeViewPadding(top: 32, bottom: 16);
            addTearDown(tester.view.resetPadding);
            addTearDown(tester.view.resetViewPadding);
            final api = GalleryApi(
                fixture: GalleryFixture(nepali: look.language == 'ne'),
                signedIn: true);
            addTearDown(api.dispose);
            await pumpSmall(tester, PersonSearchScreen(apiService: api),
                language: look.language,
                dark: look.dark,
                width: size.width,
                height: size.height,
                scale: size.scale);
            await tester.pumpAndSettle();
            if (tab != AppTab.home) {
              await tester.tap(find.byKey(ValueKey('tab-${tab.name}')));
              await tester.pumpAndSettle();
            }
            await _decode(tester);
            await _save(tester, '${tab.name}-${look.name}${size.name}');
            // The rest of the page, a screen further down.
            final page = find.byWidgetPredicate((widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down);
            if (tab != AppTab.tree &&
                page.evaluate().isNotEmpty &&
                size.name.isEmpty) {
              final position =
                  tester.state<ScrollableState>(page.first).position;
              position.jumpTo(
                  (size.height - 220).clamp(0, position.maxScrollExtent));
              await tester.pumpAndSettle();
              await _decode(tester);
              await _save(tester, '${tab.name}-${look.name}-lower');
            }
            // The write button going down the news, and what it offers.
            if (tab == AppTab.community) {
              final position =
                  tester.state<ScrollableState>(page.first).position;
              position.jumpTo(0);
              await tester.pumpAndSettle();
              await tester.drag(page.first, const Offset(0, -260));
              await tester.pumpAndSettle();
              await _decode(tester);
              await _save(tester, '${tab.name}-${look.name}${size.name}-scrolled');
              // It slid away going down and comes back going up.
              await tester.drag(page.first, const Offset(0, 120));
              await tester.pumpAndSettle();
              await tester.tap(find.byKey(const ValueKey('community-write')));
              await tester.pumpAndSettle();
              await _save(tester, '${tab.name}-${look.name}${size.name}-sheet');
              Navigator.of(tester.element(find.byKey(
                      const ValueKey('community-write-post'))))
                  .pop();
              await tester.pumpAndSettle();
            }
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          } finally {
            debugDisableShadows = true;
          }
        });
      }
    }
  }
}
