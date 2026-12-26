import 'dart:io';

/// Removes copies of family pages the app made while showing or sharing them
/// (share cards, the family book, reel videos). Called on every sign-out.
/// On Android the temporary folder is the app's private cache.
Future<void> sweepTemporaryCopies() async {
  try {
    final temp = Directory.systemTemp;
    final cards = Directory('${temp.path}/shared_cards');
    if (cards.existsSync()) cards.deleteSync(recursive: true);
    for (final entry in temp.listSync()) {
      final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (entry is File && name.startsWith('reel-') && name.endsWith('.mp4')) {
        entry.deleteSync();
      }
    }
  } catch (_) {
    // No such folder (web), or a file is in use: the next sign-out tries again.
  }
}
