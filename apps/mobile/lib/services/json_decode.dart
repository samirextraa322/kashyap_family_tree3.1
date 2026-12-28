import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Payloads larger than 20 KB are decoded off the UI isolate with [compute].
const int jsonComputeThresholdBytes = 20 * 1024;

dynamic _parseJsonTopLevel(String source) => jsonDecode(source);

/// Decodes [source] synchronously when small, or in a background isolate via
/// [compute] when its UTF-8 byte length exceeds [jsonComputeThresholdBytes].
Future<dynamic> decodeJsonMaybeCompute(String source) {
  if (source.isEmpty) return Future<dynamic>.value(null);
  // Each UTF-16 code unit encodes to at most 3 UTF-8 bytes; avoid encoding
  // obviously small strings.
  if (source.length * 3 > jsonComputeThresholdBytes &&
      utf8.encode(source).length > jsonComputeThresholdBytes) {
    return compute<String, dynamic>(_parseJsonTopLevel, source);
  }
  return Future<dynamic>.value(jsonDecode(source));
}
