import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';

const _legacyAskedKey = 'notification_invite_shown';
const _declinesKey = 'notification_invite_declines';
const _nextAfterKey = 'notification_invite_next_after';
const _doneKey = 'notification_invite_done';

const notificationInviteCooldown = Duration(days: 14);

/// Saved state for whether reminders may be offered again.
class NotificationInviteState {
  const NotificationInviteState({
    this.declines = 0,
    this.nextAfterMs,
    this.done = false,
  });

  final int declines;
  final int? nextAfterMs;
  final bool done;

  bool canAskAt(DateTime now) =>
      !done &&
      declines < 2 &&
      (nextAfterMs == null || now.millisecondsSinceEpoch >= nextAfterMs!);
}

abstract class NotificationInviteStore {
  Future<NotificationInviteState> read(DateTime now);
  Future<void> write(NotificationInviteState state);
}

class PrefsNotificationInviteStore implements NotificationInviteStore {
  const PrefsNotificationInviteStore();

  @override
  Future<NotificationInviteState> read(DateTime now) async {
    final prefs = SharedPreferencesAsync();
    final declines = await prefs.getInt(_declinesKey);
    final done = await prefs.getBool(_doneKey) ?? false;
    final nextAfter = await prefs.getInt(_nextAfterKey);
    if (declines == null) {
      final legacyAsked = await prefs.getBool(_legacyAskedKey) ?? false;
      if (legacyAsked) {
        // Phones asked by the old version count as asked once, 14 days from now.
        final migrated = NotificationInviteState(
          declines: 1,
          nextAfterMs: now.add(notificationInviteCooldown).millisecondsSinceEpoch,
          done: false,
        );
        await write(migrated);
        return migrated;
      }
      return NotificationInviteState(done: done);
    }
    return NotificationInviteState(
      declines: declines,
      nextAfterMs: nextAfter,
      done: done,
    );
  }

  @override
  Future<void> write(NotificationInviteState state) async {
    final prefs = SharedPreferencesAsync();
    await prefs.setInt(_declinesKey, state.declines);
    await prefs.setBool(_doneKey, state.done);
    if (state.nextAfterMs != null) {
      await prefs.setInt(_nextAfterKey, state.nextAfterMs!);
    } else {
      await prefs.remove(_nextAfterKey);
    }
  }
}

/// Tracks whether the signed-in member has just done a useful act.
class NotificationInviteTracker extends ChangeNotifier {
  int? _pendingGeneration;

  bool hasPending(int generation) => _pendingGeneration == generation;

  void markAct(int generation) {
    if (_pendingGeneration == generation) return;
    _pendingGeneration = generation;
    notifyListeners();
  }

  void clear(int generation) {
    if (_pendingGeneration == generation) _pendingGeneration = null;
  }
}

final notificationInviteTracker = NotificationInviteTracker();

/// Call right after a useful act completes; the sheet waits until a main tab.
void markNotificationWorthyAct(GenealogyApiService api) {
  if (api.authToken == null) return;
  notificationInviteTracker.markAct(api.pushSessionGeneration);
}

bool _sheetOpen = false;

/// Only for tests that need a clean guard between runs.
@visibleForTesting
void resetNotificationInviteGuard() {
  _sheetOpen = false;
  notificationInviteTracker._pendingGeneration = null;
}

/// Offers reminders after a useful act when the person is back on a main tab.
Future<void> offerNotificationsAfterAct(
  BuildContext context, {
  required GenealogyApiService api,
  required Future<bool> Function() onEnable,
  NotificationInviteStore store = const PrefsNotificationInviteStore(),
  DateTime Function()? now,
}) async {
  final generation = api.pushSessionGeneration;
  if (_sheetOpen || !notificationInviteTracker.hasPending(generation)) return;
  if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
  final currentNow = (now ?? DateTime.now)();
  NotificationInviteState state;
  try {
    state = await store.read(currentNow);
    if (!state.canAskAt(currentNow)) {
      notificationInviteTracker.clear(generation);
      return;
    }
    final current = await api.currentPushRegistration();
    if (current is! Map) return;
    if (current['registration'] != null) {
      await store.write(NotificationInviteState(
        declines: state.declines,
        done: true,
      ));
      notificationInviteTracker.clear(generation);
      return;
    }
  } catch (_) {
    return;
  }
  if (!context.mounted ||
      generation != api.pushSessionGeneration ||
      _sheetOpen ||
      !(ModalRoute.isCurrentOf(context) ?? true)) {
    return;
  }
  notificationInviteTracker.clear(generation);
  _sheetOpen = true;
  bool? accepted;
  try {
    accepted = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _NotificationInvite(),
    );
  } finally {
    _sheetOpen = false;
  }
  if (accepted == true) {
    await store.write(NotificationInviteState(
      declines: state.declines,
      done: true,
    ));
    if (generation != api.pushSessionGeneration) return;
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
    return;
  }
  final nextDeclines = state.declines + 1;
  final afterNow = (now ?? DateTime.now)();
  await store.write(
    nextDeclines >= 2
        ? NotificationInviteState(declines: nextDeclines, done: true)
        : NotificationInviteState(
            declines: nextDeclines,
            nextAfterMs:
                afterNow.add(notificationInviteCooldown).millisecondsSinceEpoch,
            done: false,
          ),
  );
}

/// Asks once in the family's own words, before Android asks.
/// Kept for direct callers and tests; honours the same single-sheet guard.
Future<void> offerNotificationsOnce(
  BuildContext context, {
  required GenealogyApiService api,
  required Future<bool> Function() onEnable,
  Future<bool> Function()? alreadyAsked,
  Future<void> Function()? rememberAsked,
}) async {
  if (_sheetOpen) return;
  final generation = api.pushSessionGeneration;
  final store = const PrefsNotificationInviteStore();
  NotificationInviteState state = const NotificationInviteState();
  try {
    if (alreadyAsked != null) {
      if (await alreadyAsked()) return;
    } else {
      state = await store.read(DateTime.now());
      if (!state.canAskAt(DateTime.now())) return;
    }
    final current = await api.currentPushRegistration();
    if (current is! Map || current['registration'] != null) return;
    if (!context.mounted ||
        generation != api.pushSessionGeneration ||
        _sheetOpen) {
      return;
    }
    if (rememberAsked != null) await rememberAsked();
  } catch (_) {
    return;
  }
  if (!context.mounted ||
      generation != api.pushSessionGeneration ||
      _sheetOpen) {
    return;
  }
  _sheetOpen = true;
  bool? accepted;
  try {
    accepted = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _NotificationInvite(),
    );
  } finally {
    _sheetOpen = false;
  }
  if (rememberAsked == null) {
    final nextDeclines = accepted == true ? state.declines : state.declines + 1;
    await store.write(
      accepted == true || nextDeclines >= 2
          ? NotificationInviteState(declines: nextDeclines, done: true)
          : NotificationInviteState(
              declines: nextDeclines,
              nextAfterMs: DateTime.now()
                  .add(notificationInviteCooldown)
                  .millisecondsSinceEpoch,
            ),
    );
  }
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
