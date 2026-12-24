import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/services/family_book/book_layout.dart';
import 'package:kashyap_mobile/services/family_book/book_loader.dart';
import 'package:kashyap_mobile/services/family_book/image_pdf.dart';
import 'package:kashyap_mobile/widgets/family_book_painter.dart';

import 'support/book_families.dart';

/// Sample books with the real fonts, to look at:
/// --dart-define=UI_SNAPSHOT_DIR=<folder>
const _dir = String.fromEnvironment('UI_SNAPSHOT_DIR');

void main() {
  testWidgets('sample books', (tester) async {
    await tester.runAsync(() async {
      await (FontLoader('Mukta')
            ..addFont(rootBundle.load('assets/fonts/Mukta-Regular.ttf'))
            ..addFont(rootBundle.load('assets/fonts/Mukta-Medium.ttf'))
            ..addFont(rootBundle.load('assets/fonts/Mukta-SemiBold.ttf'))
            ..addFont(rootBundle.load('assets/fonts/Mukta-Bold.ttf')))
          .load();
      await (FontLoader('NotoSansDevanagari')
            ..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari.ttf')))
          .load();
      await Directory(_dir).create(recursive: true);
      for (final (name, family, root) in [
        ('small', smallFamily(), 'g'),
        ('large', largeFamily(), 'p0')
      ]) {
        final graph =
            await BookLoader(BookApi(family), pause: Duration.zero).load(root);
        for (final nepali in [false, true]) {
          final code = nepali ? 'ne' : 'en';
          final layout = BookBuilder(
                  graph,
                  BookInfo(
                      nepali: nepali,
                      madeOn: nepali
                          ? '२०८३ पुस ९ (२४ डिसेम्बर २०२६)'
                          : '2083 Poush 9 BS (24 Dec 2026)',
                      branchName: nepali
                          ? 'काल्पनिक पोखरेली शाखा'
                          : 'Fictional Pokhara Branch'),
                  measureBookText)
              .build();
          final writer = ImagePdfWriter(File('$_dir/book-$name-$code.pdf'));
          final started = Stopwatch()..start();
          for (final page in layout.pages) {
            await writer.addPage(await renderBookPage(page), bookPixelWidth,
                bookPixelHeight);
          }
          writer.finish();
          debugPrint('$name-$code: ${layout.pages.length} pages, '
              '${writer.file.lengthSync() ~/ 1024} KB, '
              '${started.elapsedMilliseconds} ms');
          for (var i = 0; i < layout.pages.length; i++) {
            final pixels =
                await renderBookPage(layout.pages[i], width: 827, height: 1170);
            final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
            final descriptor = ui.ImageDescriptor.raw(buffer,
                width: 827, height: 1170, pixelFormat: ui.PixelFormat.rgba8888);
            final codec = await descriptor.instantiateCodec();
            final image = (await codec.getNextFrame()).image;
            final png =
                await image.toByteData(format: ui.ImageByteFormat.png);
            await File('$_dir/$name-$code-${i + 1}.png')
                .writeAsBytes(png!.buffer.asUint8List());
            image.dispose();
          }
        }
      }
    });
  }, skip: _dir.isEmpty, timeout: const Timeout(Duration(minutes: 8)));
}
