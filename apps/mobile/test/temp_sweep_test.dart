import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

void main() {
  test('Signing out removes shared pages and reel copies from the phone', () async {
    final temp = Directory.systemTemp.createTempSync('sweep');
    addTearDown(() => temp.deleteSync(recursive: true));
    final book = File('${temp.path}/shared_cards/book/family-book-fictional.pdf')..createSync(recursive: true);
    final reel = File('${temp.path}/reel-123.mp4')..createSync();
    final other = File('${temp.path}/keep.txt')..createSync();
    await IOOverrides.runZoned(() async {
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((_) async => jsonResponse({'success': true})),
      );
      await api.logout();
      api.dispose();
    }, getSystemTempDirectory: () => temp);
    expect(book.existsSync(), isFalse);
    expect(reel.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });
}
