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

  /// A page notes this when it opens and hands it back to [keep]. One that
  /// asks the server again notes it before asking and takes it over only once
  /// that answer is on the page.
  int get epoch => _epoch;

  T? read<T>(String key) {
    final page = _pages[key];
    if (page == null || now().difference(page.$1) > freshFor) return null;
    final value = page.$2;
    return value is T ? value as T : null;
  }

  /// Nothing is kept from before the last [changed] or [forget].
  void keep(String key, Object value, int epoch) {
    if (epoch == _epoch) _pages[key] = (now(), value);
  }

  /// Something was changed: the pages are read anew next time, and a page still
  /// open cannot put back what it showed before.
  void changed() => forget();

  /// Also at sign out, another account or family, or a refusal.
  void forget() {
    _epoch++;
    _pages.clear();
  }
}
