import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';

const _askedKey = 'notification_invite_shown';

Future<bool> _alreadyAsked() async =>
    await SharedPreferencesAsync().getBool(_askedKey) ?? false;

Future<void> _rememberAsked() =>
    SharedPreferencesAsync().setBool(_askedKey, true);

/// Asks once per phone, in the family's own words, before Android asks.
/// A failure or an earlier answer means nothing is shown.
Future<void> offerNotificationsOnce(
  BuildContext context, {
  required GenealogyApiService api,
  required Future<bool> Function() onEnable,
  Future<bool> Function() alreadyAsked = _alreadyAsked,
  Future<void> Function() rememberAsked = _rememberAsked,
}) async {
  final generation = api.pushSessionGeneration;
  try {
    if (await alreadyAsked()) return;
    final current = await api.currentPushRegistration();
    if (current is! Map || current['registration'] != null) return;
    if (!context.mounted || generation != api.pushSessionGeneration) return;
    await rememberAsked();
  } catch (_) {
    return;
  }
  if (!context.mounted || generation != api.pushSessionGeneration) return;
  final accepted = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _NotificationInvite(),
  );
  if (accepted != true || generation != api.pushSessionGeneration) return;
  var enabled = false;
  try {
    enabled = await onEnable();
  } catch (_) {
    enabled = false;
  }
  if (!context.mounted || enabled) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(context.launchText(
        ne: 'सूचना खुलेन। सूचना सेटिङबाट फेरि प्रयास गर्नुहोस्।',
        en: 'Reminders are not on. Try again in notification settings.')),
  ));
}

class _NotificationInvite extends StatelessWidget {
  const _NotificationInvite();

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppIcon(AppGlyph.bell,
                size: 44, color: context.colors.accent),
            const SizedBox(height: 14),
            Text(
              copy(
                  ne: 'परिवारको कुनै दिन नछुटाउनुहोस्',
                  en: 'Never miss a family day'),
              textAlign: TextAlign.center,
              style: text.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              copy(
                  ne: 'परिवारका कार्यक्रम र सन्देश आउँदा हामी खबर गर्छौं। राति ९ देखि बिहान ७ बजेसम्म कार्यक्रमका सूचना आउँदैनन्।',
                  en: 'We will tell you about family events and messages. Event reminders stay quiet from 9 at night to 7 in the morning.'),
              textAlign: TextAlign.center,
              style: text.bodyLarge,
            ),
            const SizedBox(height: 22),
            FilledButton(
              key: const Key('notification-invite-accept'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(copy(ne: 'सूचना खोल्नुहोस्', en: 'Turn on reminders')),
            ),
            TextButton(
              key: const Key('notification-invite-later'),
              onPressed: () => Navigator.pop(context, false),
              child: Text(copy(ne: 'अहिले होइन', en: 'Not now')),
            ),
          ],
        ),
      ),
    );
  }
}
