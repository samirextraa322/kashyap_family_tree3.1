import 'dart:io';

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

  test('no sample portrait ever ships in the app', () {
    final shipped = Directory('assets')
        .listSync(recursive: true)
        .map((entry) => entry.uri.pathSegments.last)
        .where((name) => name.startsWith('p-') || name.startsWith('p_'));
    expect(shipped, isEmpty);
  });
}
