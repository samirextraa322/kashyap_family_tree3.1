import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/services/friendly_error.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

void main() {
  test('never shows technical or server text, in either language', () {
    final errors = <Object>[
      const SocketException('Failed host lookup: private.example'),
      TimeoutException('private'),
      for (final status in [400, 401, 403, 404, 409, 413, 415, 422, 429, 500, 503])
        ApiRequestException(status, 'private diagnostic'),
      Exception('private request failed (503)'),
      StateError('private session changed'),
    ];
    for (final error in errors) {
      final en = friendlyError(error, nepali: false);
      final ne = friendlyError(error, nepali: true);
      expect(en, isNot(contains('private')));
      expect(en, isNot(contains('Exception')));
      expect(RegExp('[A-Za-z]').hasMatch(ne), isFalse, reason: ne);
      expect(en.trim(), isNotEmpty);
    }
  });

  test('reads the status from older messages', () {
    expect(friendlyError(Exception('x (503)'), nepali: false),
        friendlyError(const ApiRequestException(500, ''), nepali: false));
  });
}
