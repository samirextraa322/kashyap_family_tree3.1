import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import 'look/app_icon.dart';

/// Platform channel that opens the phone's own dialler with ACTION_DIAL.
/// Never dials automatically and requires no CALL_PHONE permission.
const _dialerChannel = MethodChannel('kashyap/dialer');

/// Strips formatting characters and validates a phone number for `tel:`.
/// Returns null if the number is missing or contains unexpected characters.
String? sanitizeDialNumber(String? raw) {
  if (raw == null) return null;
  final stripped = raw.replaceAll(RegExp(r'[\s\-().]'), '');
  if (RegExp(r'^\+?[0-9]{3,20}$').hasMatch(stripped)) {
    return stripped;
  }
  return null;
}

/// Optional override for tests so widgets can verify dial requests without a device.
typedef DialNumberLauncher = Future<bool> Function(String sanitizedNumber);

Future<bool> _defaultLaunchDialer(String sanitizedNumber) async {
  try {
    final ok =
        await _dialerChannel.invokeMethod<bool>('dial', {'number': sanitizedNumber});
    return ok == true;
  } catch (_) {
    // Never log the phone number.
    return false;
  }
}

/// Shows a "Call" button only when a valid visible phone number is supplied.
/// When [phone] is null or invalid, renders nothing and gives no hint a number exists.
class CallPersonButton extends StatelessWidget {
  const CallPersonButton({
    super.key,
    required this.phone,
    this.launcher,
  });

  final String? phone;
  final DialNumberLauncher? launcher;

  @override
  Widget build(BuildContext context) {
    final number = sanitizeDialNumber(phone);
    if (number == null) return const SizedBox.shrink();
    final copy = context.launchText;
    return OutlinedButton.icon(
      key: const Key('person-action-call'),
      onPressed: () async {
        final launch = launcher ?? _defaultLaunchDialer;
        final opened = await launch(number);
        if (!opened && context.mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  copy(
                    ne: 'फोन एप खुल्न सकेन।',
                    en: 'Could not open the phone app.',
                  ),
                ),
              ),
            );
        }
      },
      icon: const AppIcon(AppGlyph.phone),
      label: Text(copy(ne: 'फोन गर्नुहोस्', en: 'Call')),
    );
  }
}
