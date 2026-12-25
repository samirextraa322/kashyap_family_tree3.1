import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const launchLookChannel = MethodChannel('kashyap/appearance');

/// Tells Android which look was chosen in the app, so the screen it draws
/// before the app has started is the same one. Android 12 and later keep it.
Future<void> tellPhoneLook(String mode) async {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await launchLookChannel.invokeMethod<void>('setNightMode', mode);
  } catch (_) {
    // The opening screen then follows the phone, as before.
  }
}
