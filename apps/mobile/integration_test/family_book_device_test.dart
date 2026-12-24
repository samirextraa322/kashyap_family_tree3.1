import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/family_book_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/session_store.dart';

import 'm4_live_api_device_test.dart'
    show api, childId, completeFirstProfile, phone, press, until;

/// Fictional data only: makes a family book from the real API on a real phone
/// and opens Android's share sheet with the PDF.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Makes and shares the family book', (tester) async {
    await SecureSessionStore().clear();
    final service = GenealogyApiService();
    addTearDown(service.dispose);
    await tester.pumpWidget(KashyapApp(apiService: service));
    await until(tester, find.byKey(const Key('sign-in-phone')));
    await tester.enterText(find.byKey(const Key('sign-in-phone')), phone);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await until(tester, find.byKey(const Key('sign-in-code')));
    final otp =
        await api('/auth/test-otp?phoneNumber=${Uri.encodeComponent(phone)}');
    await tester.enterText(
        find.byKey(const Key('sign-in-code')), otp['otp'] as String);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await completeFirstProfile(tester, service, 'Fictional reader');

    Navigator.of(tester.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(
            builder: (_) =>
                FamilyBookScreen(apiService: service, focusId: childId)));
    await until(tester, find.byKey(const ValueKey('book-preview')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    debugPrint('[TOUR] book-preview');
    await Future<void>.delayed(const Duration(seconds: 2));

    final started = DateTime.now();
    await press(tester, find.byKey(const ValueKey('book-share')));
    // Dart's own temporary folder may be cache or code_cache; both are siblings.
    final books = Directory(
        '${Directory.systemTemp.parent.path}/cache/shared_cards/book');
    File? book;
    final deadline = started.add(const Duration(seconds: 60));
    while (book == null && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 200));
      if (!books.existsSync()) continue;
      for (final file in books.listSync().whereType<File>()) {
        final bytes = file.readAsBytesSync();
        // Finished only once the closing marker is written.
        if (bytes.length > 1000 &&
            String.fromCharCodes(bytes.skip(bytes.length - 6)) == '%%EOF\n') {
          expect(String.fromCharCodes(bytes.take(8)), '%PDF-1.4');
          book = file;
        }
      }
    }
    expect(book, isNotNull, reason: 'No finished PDF in the app cache');
    debugPrint('[BOOK] ${book!.lengthSync()} bytes in '
        '${DateTime.now().difference(started).inMilliseconds} ms');
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const ValueKey('book-failed')), findsNothing);
    debugPrint('[TOUR] book-share');
    await Future<void>.delayed(const Duration(seconds: 3));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
