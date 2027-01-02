/// What a page showed, so that going back to it shows the same at once while
/// it asks the server again. Memory only: nothing here is ever written to the
/// phone, and it all goes with the account, the family or a refusal.
class PageMemory {
  PageMemory({DateTime Function()? now}) : now = now ?? DateTime.now;

  /// Older than this is not shown again before the server has answered.
  static const freshFor = Duration(minutes: 10);

  final DateTime Function() now;
  final _pages = <String, (DateTime, Object)>{};
  int _epoch = 0;

  /// A page notes this when it opens and hands it back to [keep].
  int get epoch => _epoch;

  T? read<T>(String key) {
    final page = _pages[key];
    if (page == null || now().difference(page.$1) > freshFor) return null;
    final value = page.$2;
    return value is T ? value as T : null;
  }

  /// Nothing is kept from a page opened before the last [forget].
  void keep(String key, Object value, int epoch) {
    if (epoch == _epoch) _pages[key] = (now(), value);
  }

  /// Something was changed: the pages are read anew next time.
  void changed() => _pages.clear();

  /// Sign out, another account or family, or a refusal.
  void forget() {
    _epoch++;
    _pages.clear();
  }
}
