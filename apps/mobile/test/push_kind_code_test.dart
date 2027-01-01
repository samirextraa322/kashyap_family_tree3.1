import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';

void main() {
  test('PUSH-88 every server code has its legacy meaning in the app', () {
    final source = File('../../services/api/src/modules/notifications/push-kinds.ts').readAsStringSync();
    final texts = File('../../services/api/src/modules/notifications/push-text.ts').readAsStringSync();
    final entries = RegExp(r"^  ([A-Z_]+): '([a-z_]+)',", multiLine: true).allMatches(source).toList();
    expect(entries.length, greaterThan(30));
    for (final entry in entries) {
      final prefix = entry[1]!;
      final code = entry[2]!;
      if (prefix == 'DEFAULT') {
        expect(pushKindOf('New message', code: code), PushKind.other);
        continue;
      }
      final text = RegExp("\\['$prefix', '([^']+)'\\]").firstMatch(texts)![1]!;
      expect(pushKindOf('Changed words', code: code), pushKindOf(text), reason: '$prefix / $code');
      expect(pushKindOf('Changed words', code: code), isNot(PushKind.other), reason: code);
    }
  });
  test('PUSH-88 old payload without code uses words', () {
    expect(pushKindOf('New message'), PushKind.chat);
  });
  test('PUSH-88 known code wins over changed or conflicting words', () {
    expect(pushKindOf('Changed words', code: 'event_reminder'), PushKind.eventReminder);
    expect(pushKindOf('New message', code: 'event_reminder'), PushKind.eventReminder);
    expect(pushKindOf(null, code: 'event_reminder'), PushKind.eventReminder);
  });
  test('PUSH-88 unknown code falls back to known words', () {
    expect(pushKindOf('New message', code: 'future_kind'), PushKind.chat);
  });
  test('PUSH-88 unknown code and words use the inbox kind', () {
    expect(pushKindOf('Changed words', code: 'future_kind'), PushKind.other);
  });
  test('PUSH-88 non-string code safely falls back', () {
    for (final code in <Object?>[null, 7, true, ['chat'], {'kind': 'chat'}]) {
      expect(pushKindOf('New message', code: code), PushKind.chat);
      expect(pushKindOf('Changed words', code: code), PushKind.other);
    }
  });
  test('PUSH-88 all three Firebase entry points pass the code', () {
    final source = File('lib/services/firebase_push_source.dart').readAsStringSync();
    expect("pushKindOf(message.notification?.body, code: message.data['kind'])".allMatches(source).length, 3);
  });
}
