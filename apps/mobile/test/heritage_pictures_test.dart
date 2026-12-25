import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

const _pictures = [
  'header_morning.webp',
  'header_evening.webp',
  'village.webp',
  'temple_cut.webp',
];

void main() {
  test('the four pictures of the main tabs ship, under 700 KB together', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    var total = 0;
    for (final name in _pictures) {
      expect(pubspec, contains('- assets/heritage/$name'));
      final bytes = File('assets/heritage/$name').readAsBytesSync();
      expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WEBP', reason: name);
      total += bytes.length;
    }
    expect(total, lessThan(700 * 1024));
  });

  test('the temple has a clean edge, no haze around it', () async {
    final codec = await ui.instantiateImageCodec(
        File('assets/heritage/temple_cut.webp').readAsBytesSync());
    final image = (await codec.getNextFrame()).image;
    final data = (await image.toByteData())!.buffer.asUint8List();
    var half = 0;
    for (var i = 3; i < data.length; i += 4) {
      if (data[i] >= 20 && data[i] < 200) half++;
    }
    // Haze is a wide field of half-seen pixels; an edge is a thin line.
    expect(half / (data.length / 4), lessThan(.03));
    image.dispose();
  });

  test('no sample portrait ever ships in the app', () {
    final shipped = Directory('assets')
        .listSync(recursive: true)
        .map((entry) => entry.uri.pathSegments.last)
        .where((name) => name.startsWith('p-') || name.startsWith('p_'));
    expect(shipped, isEmpty);
  });
}
