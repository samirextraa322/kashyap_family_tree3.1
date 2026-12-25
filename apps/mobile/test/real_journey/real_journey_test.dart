// One made-up family uses the app's own API client, and then its screens,
// against a running server. Skipped unless scripts/real-journey.sh starts it.
@Timeout(Duration(minutes: 12))
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'account_steps.dart';
import 'screen_steps.dart';
import 'social_steps.dart';
import 'support.dart';
import 'tree_steps.dart';
import 'view_steps.dart';

void main() {
  // Set up before any screen test binds its own HTTP stand-in.
  test('a whole family, with the app\'s own client', () async {
    HttpOverrides.global = null;
    // Other files may have signed in from this same address already.
    await control('/limits-over');
    await accountSteps();
    await treeSteps();
    await viewSteps();
    await eventSteps();
    await chatSteps();
    await communitySteps();
    await homeSteps();
    await leavingSteps();
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, skip: apiUrl.isEmpty ? 'run scripts/real-journey.sh' : false);

  for (final look in [
    (const Locale('en'), const Size(390, 800), 1.0, false),
    (const Locale('ne'), const Size(320, 640), 2.0, true),
  ]) {
    testWidgets('the real screens, ${look.$1.languageCode}', (tester) async {
      HttpOverrides.global = null;
      final before = problems.length;
      await screenSteps(tester,
          locale: look.$1, size: look.$2, scale: look.$3, dark: look.$4);
      expect(problems.sublist(before), isEmpty,
          reason: problems.sublist(before).join('\n'));
    }, skip: apiUrl.isEmpty);
  }
}
