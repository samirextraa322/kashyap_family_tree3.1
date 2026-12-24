// One made-up family uses the app's own API client, and then its screens,
// against a running server. Skipped unless scripts/real-journey.sh starts it.
@Timeout(Duration(minutes: 12))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'account_steps.dart';
import 'support.dart';
import 'tree_steps.dart';
import 'view_steps.dart';

void main() {
  test('a whole family, with the app\'s own client', () async {
    HttpOverrides.global = null;
    await accountSteps();
    await treeSteps();
    await viewSteps();
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, skip: apiUrl.isEmpty ? 'run scripts/real-journey.sh' : false);
}
