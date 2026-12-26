import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';

/// Character counter using the active language's digits ("१०/१५०" in Nepali).
Widget? localizedCounter(
  BuildContext context, {
  required int currentLength,
  required bool isFocused,
  required int? maxLength,
}) {
  if (maxLength == null) return null;
  final nepali = context.usesNepali;
  return Text(
    '${localDigits('$currentLength', nepali: nepali)}/${localDigits('$maxLength', nepali: nepali)}',
    style: Theme.of(context).textTheme.bodySmall,
  );
}
