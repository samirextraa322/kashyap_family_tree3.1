import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/services/friendly_error.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

/// Walks up from apps/mobile to the repository root so we scan the real server source.
Directory _repoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/services/api/src/modules/distant-join').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  fail('Could not locate services/api/src/modules/distant-join from ${Directory.current.path}');
}

Set<String> _collectServerErrorCodes(Directory root) {
  final files = [
    File('${root.path}/services/api/src/modules/distant-join/distant-join.service.ts'),
    File('${root.path}/services/api/src/modules/distant-join/distant-join.policy.ts'),
    File('${root.path}/services/api/src/modules/distant-join/distant-join.controller.ts'),
    File('${root.path}/services/api/src/database/repositories/qr-trial.ts'),
  ];
  final codePattern = RegExp(r"""errorCode:\s*['"]([A-Z0-9_]+)['"]""");
  final codes = <String>{
    // Codes thrown by sibling modules when distant-join delegates to them:
    'WAITS_FOR_EARLIER_RELATIVE',
    'ADDITION_ALREADY_WAITING',
    'TOO_MANY_OPEN_ADDITIONS',
    'ADDITION_DOES_NOT_FIT',
  };
  for (final file in files) {
    expect(file.existsSync(), isTrue, reason: 'Missing server file: ${file.path}');
    final content = file.readAsStringSync();
    for (final match in codePattern.allMatches(content)) {
      codes.add(match.group(1)!);
    }
  }
  return codes;
}

void main() {
  test('every distant-join server error code has plain English and Nepali words', () {
    final root = _repoRoot();
    final codes = _collectServerErrorCodes(root);
    expect(codes, containsAll([
      'SIBLING_NEEDS_PARENT',
      'WAITS_FOR_EARLIER_RELATIVE',
      'NO_ADMIN_AVAILABLE',
      'ALREADY_UNPLACED',
      'UNPLACED_LIMIT_REACHED',
      'MIT_FRIEND_LIMIT_REACHED',
      'MINOR_NOT_ALLOWED',
      'ADULT_AGE_NOT_KNOWN',
      'NO_SECOND_CONFIRMATION_PERSON',
      'ADMIN_CHAT_WAITING_ONLY',
      'CHAT_BLOCKED',
      'QR_TRIAL',
    ]));

    final genericFallbacksEn = <String>{
      friendlyError(const ApiRequestException(400, 'Unknown', errorCode: '__UNKNOWN_CODE__'), nepali: false),
      friendlyError(const ApiRequestException(403, 'Unknown', errorCode: '__UNKNOWN_CODE__'), nepali: false),
      friendlyError(const ApiRequestException(404, 'Unknown', errorCode: '__UNKNOWN_CODE__'), nepali: false),
      friendlyError(const ApiRequestException(409, 'Unknown', errorCode: '__UNKNOWN_CODE__'), nepali: false),
    };
    final genericFallbacksNe = <String>{
      friendlyError(const ApiRequestException(400, 'Unknown', errorCode: '__UNKNOWN_CODE__'), nepali: true),
      friendlyError(const ApiRequestException(403, 'Unknown', errorCode: '__UNKNOWN_CODE__'), nepali: true),
      friendlyError(const ApiRequestException(404, 'Unknown', errorCode: '__UNKNOWN_CODE__'), nepali: true),
      friendlyError(const ApiRequestException(409, 'Unknown', errorCode: '__UNKNOWN_CODE__'), nepali: true),
    };

    final devanagari = RegExp(r'[\u0900-\u097F]');
    final asciiLetters = RegExp(r'[A-Za-z]');

    final missing = <String>[];
    for (final code in codes.toList()..sort()) {
      final err = ApiRequestException(
        409,
        'RAW_SERVER_TEXT_$code',
        errorCode: code,
      );
      final en = friendlyError(err, nepali: false);
      final ne = friendlyError(err, nepali: true);

      if (genericFallbacksEn.contains(en)) missing.add('$code (EN fell back to generic)');
      if (genericFallbacksNe.contains(ne)) missing.add('$code (NE fell back to generic)');
      if (en.contains(code) || en.contains('RAW_SERVER_TEXT')) missing.add('$code (EN leaked raw text: $en)');
      if (ne.contains(code) || ne.contains('RAW_SERVER_TEXT')) missing.add('$code (NE leaked raw text: $ne)');
      if (!asciiLetters.hasMatch(en) || devanagari.hasMatch(en)) missing.add('$code (EN language mismatch: $en)');
      if (!devanagari.hasMatch(ne) || asciiLetters.hasMatch(ne)) missing.add('$code (NE contains non-Nepali letters: $ne)');
    }

    expect(missing, isEmpty, reason: 'Unmapped or invalid error codes:\n${missing.join('\n')}');
  });

  test('single-admin message matches plain wording in both languages', () {
    const err = ApiRequestException(
      409,
      'raw',
      errorCode: 'NO_SECOND_CONFIRMATION_PERSON',
    );
    expect(
      friendlyError(err, nepali: false),
      'Somebody else must also confirm. Invite a second admin or a closer relative first.',
    );
    expect(
      friendlyError(err, nepali: true),
      contains('अरू कसैले पनि पुष्टि गर्नुपर्छ'),
    );
  });
}
