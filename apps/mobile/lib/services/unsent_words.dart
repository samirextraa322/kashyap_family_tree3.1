import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where words typed and not sent yet are kept on this phone.
abstract class UnsentWordsStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureUnsentWordsStore implements UnsentWordsStore {
  static const _key = 'kashyap_unsent_words';
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryUnsentWordsStore implements UnsentWordsStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> clear() async => value = null;
}

/// A post or comment being written, so leaving the page does not lose it. One
/// account only: it goes when somebody signs out, and another account never
/// reads it. A phone that cannot keep it still sends.
class UnsentWords {
  UnsentWords({required this.store, required this.server, required this.owner});

  final UnsentWordsStore store;
  final String server;
  final String? Function() owner;
  Future<void> _tail = Future<void>.value();

  /// The oldest go first beyond this many.
  static const _most = 20;

  Future<T?> _next<T>(
      Future<T?> Function(String account, Map<String, dynamic> kept) work) {
    final account = owner();
    if (account == null || account.isEmpty) return Future<T?>.value();
    final pending = _tail.then<T?>((_) async {
      try {
        if (owner() != account) return null;
        return await work(account, await _load(account));
      } catch (_) {
        return null;
      }
    });
    _tail = pending.then<void>((_) {});
    return pending;
  }

  /// Reading also removes what another account left here.
  Future<Map<String, dynamic>> _load(String account) async {
    final raw = await store.read();
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw) as Map;
      if (data['owner'] == account && data['server'] == server) {
        return Map<String, dynamic>.from(data['words'] as Map);
      }
    } catch (_) {
      // Damaged: removed below.
    }
    await store.clear();
    return {};
  }

  Future<Map<String, dynamic>?> read(String place) =>
      _next((_, kept) async => kept[place] is Map
          ? Map<String, dynamic>.from(kept[place] as Map)
          : null);

  /// Null removes it.
  Future<void> write(String place, Map<String, dynamic>? words) =>
      _next<void>((account, kept) async {
        kept.remove(place);
        if (words != null) kept[place] = words;
        while (kept.length > _most) {
          kept.remove(kept.keys.first);
        }
        if (kept.isEmpty) {
          await store.clear();
        } else {
          await store.write(jsonEncode(
              {'owner': account, 'server': server, 'words': kept}));
        }
      });

  Future<void> clear() => _tail = _tail.then((_) async {
        try {
          await store.clear();
        } catch (_) {
          // Another account cannot open it either way.
        }
      });
}
