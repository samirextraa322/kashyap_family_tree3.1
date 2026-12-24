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
