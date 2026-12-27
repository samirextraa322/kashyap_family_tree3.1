import 'package:shared_preferences/shared_preferences.dart';

/// How many generations up and down the tree opens with, kept on this phone.
/// It is about how much is drawn at once; who may be seen is the server's rule.
class TreeDepth {
  static const lowest = 1;
  static const usual = 2;
  static const highest = 4;
  static const _key = 'kashyap_tree_generations';

  static Future<int> read() async {
    try {
      final saved = await SharedPreferencesAsync().getInt(_key);
      return saved == null ? usual : saved.clamp(lowest, highest);
    } catch (_) {
      return usual;
    }
  }

  static Future<void> write(int generations) async {
    try {
      await SharedPreferencesAsync().setInt(_key, generations);
    } catch (_) {
      // The choice still holds until the tree is closed.
    }
  }
}

/// Which layout the tree opens in: top to bottom (View A, normal) or sideways
/// (View B, second choice). No circle view.
enum TreeLayoutChoice { topToBottom, sideways }

class TreeViewPrefs {
  static const _layoutKey = 'kashyap_tree_layout_choice';
  static const _minimapKey = 'kashyap_tree_minimap_open';

  static Future<TreeLayoutChoice> readLayout() async {
    try {
      final saved = await SharedPreferencesAsync().getString(_layoutKey);
      return saved == 'sideways'
          ? TreeLayoutChoice.sideways
          : TreeLayoutChoice.topToBottom;
    } catch (_) {
      return TreeLayoutChoice.topToBottom;
    }
  }

  static Future<void> writeLayout(TreeLayoutChoice choice) async {
    try {
      await SharedPreferencesAsync().setString(
        _layoutKey,
        choice == TreeLayoutChoice.sideways ? 'sideways' : 'top_to_bottom',
      );
    } catch (_) {
      // Kept for this visit.
    }
  }

  static Future<bool> readMinimapOpen() async {
    try {
      return await SharedPreferencesAsync().getBool(_minimapKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> writeMinimapOpen(bool open) async {
    try {
      await SharedPreferencesAsync().setBool(_minimapKey, open);
    } catch (_) {
      // Kept for this visit.
    }
  }
}
