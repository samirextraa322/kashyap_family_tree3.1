import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../widgets/app_dialog.dart';

const _channel = MethodChannel('kashyap/guard');

/// Keeps the open page out of screenshots, recordings and the recent apps list.
Future<void> hideScreen(bool on) async {
  try {
    await _channel.invokeMethod<void>('hideScreen', on);
  } on PlatformException {
    // The page still works.
  } on MissingPluginException {
    // Not on this kind of phone.
  }
}

/// Asks for the phone's own lock before something that whoever holds the phone
/// must not do for somebody else. A phone without a lock is told so and may go
/// on: the server then still waits and tells the family.
Future<bool> unlockPhone(BuildContext context) async {
  final copy = context.launchText;
  var answer = 'none';
  try {
    answer = await _channel.invokeMethod<String>('unlock', {
          'title': copy(ne: 'यो तपाईं नै हुनुहुन्छ?', en: 'Is this you?'),
          'text': copy(
              ne: 'फोनको आफ्नो लक खोल्नुहोस्।', en: 'Unlock with your phone’s own lock.'),
        }) ??
        'none';
  } on PlatformException {
    answer = 'no';
  } on MissingPluginException {
    answer = 'none';
  }
  if (answer != 'none' || !context.mounted) return answer == 'yes';
  return await showDialog<bool>(
          context: context,
          builder: (dialog) => AppDialog(
                  scrollable: true,
                  title: Text(copy(
                      ne: 'यो फोनमा लक छैन', en: 'This phone has no lock')),
                  content: Text(copy(
                      ne: 'यो फोन जसको हातमा पर्छ, उसैले तपाईंको खाता चलाउन सक्छ। फोनको सेटिङमा गएर लक राख्नु राम्रो हुन्छ।',
                      en: 'Whoever holds this phone can use your account. It is better to set a lock in the phone’s settings.')),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialog, false),
                        child: Text(copy(ne: 'पछाडि', en: 'Back'))),
                    FilledButton(
                        key: const Key('no-lock-go-on'),
                        onPressed: () => Navigator.pop(dialog, true),
                        child: Text(copy(ne: 'अघि बढ्नुहोस्', en: 'Go on'))),
                  ])) ??
      false;
}
