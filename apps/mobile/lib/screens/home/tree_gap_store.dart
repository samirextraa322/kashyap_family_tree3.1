import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Stores "Not now" dismissals for tree gap prompts so a dismissed gap stays
/// hidden for 30 days.
abstract class TreeGapDismissalStore {
  Future<Map<String, int>> readDismissals();
  Future<void> writeDismissals(Map<String, int> dismissals);
}

/// On-device preference store for tree gap dismissals.
class PrefsTreeGapDismissalStore implements TreeGapDismissalStore {
  static const _key = 'home_tree_gap_dismissals_v1';

  @override
  Future<Map<String, int>> readDismissals() async {
    try {
      final raw = await SharedPreferencesAsync().getString(_key);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String && entry.value is int)
            entry.key as String: entry.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> writeDismissals(Map<String, int> dismissals) async {
    try {
      await SharedPreferencesAsync().setString(_key, jsonEncode(dismissals));
    } catch (_) {
      // Failing to persist a dismissal never breaks Home.
    }
  }
}

/// In-memory store for tests and previews.
class MemoryTreeGapDismissalStore implements TreeGapDismissalStore {
  Map<String, int> dismissals = {};

  @override
  Future<Map<String, int>> readDismissals() async => Map.of(dismissals);

  @override
  Future<void> writeDismissals(Map<String, int> dismissals) async {
    this.dismissals = Map.of(dismissals);
  }
}
