import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the last-seen copy is kept: the same protected storage as the sign-in
/// and the chat outbox.
abstract class LastSeenStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureLastSeenStore implements LastSeenStore {
  static const _key = 'kashyap_last_seen_v1';
  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// Keeps nothing on the phone; used when a caller supplies its own transport.
class MemoryLastSeenStore implements LastSeenStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> clear() async => value = null;
}

/// One saved answer and when the server sent it.
class Saved {
  const Saved(this.value, this.at);
  final dynamic value;
  final DateTime at;
}

/// What this viewer last saw, bound to one account and one server.
///
/// Only for drawing a screen while the server is slow or out of reach; nothing
/// here grants or decides anything. Every failure is swallowed: a phone that
/// cannot keep a copy still works online.
class LastSeenCache {
  LastSeenCache(
      {required this.store,
      required this.server,
      required this.owner,
      DateTime Function()? now})
      : now = now ?? DateTime.now;

  static const maxBytes = 2 * 1024 * 1024;
  static const maxAge = Duration(days: 14);

  final LastSeenStore store;
  final String server;
  final String? Function() owner;
  final DateTime Function() now;

  Map<String, Map<String, dynamic>>? _entries;
  String? _loadedOwner;
  int _generation = 0;
  Future<void> _tail = Future<void>.value();

  Future<T?> _locked<T>(Future<T?> Function(String owner, int generation) work) {
    final account = owner();
    final generation = _generation;
    if (account == null || account.isEmpty) return Future<T?>.value(null);
    final pending = _tail.then((_) async {
      try {
        if (generation != _generation || owner() != account) return null;
        await _load(account);
        if (generation != _generation || owner() != account) return null;
        return await work(account, generation);
      } catch (_) {
        return null;
      }
    });
    _tail = pending.then<void>((_) {});
    return pending;
  }

  Future<void> _load(String account) async {
    if (_entries != null && _loadedOwner == account) return;
    final entries = <String, Map<String, dynamic>>{};
    final raw = await store.read();
    if (raw != null) {
      try {
        final data = jsonDecode(raw);
        if (data is! Map ||
            data['version'] != 1 ||
            data['server'] != server ||
            data['owner'] != account) {
          throw const FormatException('Not this copy');
        }
        for (final entry in (data['entries'] as Map).entries) {
          final row = entry.value as Map;
          final at = row['at'] as int;
          if (!_fresh(at)) continue;
          entries[entry.key as String] = {'at': at, 'value': row['value']};
        }
      } catch (_) {
        // Damaged, old format or somebody else's: gone.
        entries.clear();
        await store.clear();
      }
    }
    _entries = entries;
    _loadedOwner = account;
  }

  bool _fresh(int at) {
    final age = now().millisecondsSinceEpoch - at;
    return age <= maxAge.inMilliseconds &&
        age >= -const Duration(days: 1).inMilliseconds;
  }

  Future<void> _save(String account, int generation) async {
    if (generation != _generation || owner() != account) return;
    final entries = _entries!;
    String encode() => jsonEncode({
          'version': 1,
          'server': server,
          'owner': account,
          'entries': entries
        });
    var text = encode();
    while (utf8.encode(text).length > maxBytes && entries.isNotEmpty) {
      final oldest = entries.entries.reduce(
          (a, b) => (a.value['at'] as int) <= (b.value['at'] as int) ? a : b);
      entries.remove(oldest.key);
      text = encode();
    }
    await store.write(text);
  }

  Future<Saved?> get(String key) => _locked((account, generation) async {
        final row = _entries![key];
        if (row == null) return null;
        if (!_fresh(row['at'] as int)) {
          _entries!.remove(key);
          await _save(account, generation);
          return null;
        }
        return Saved(jsonDecode(jsonEncode(row['value'])),
            DateTime.fromMillisecondsSinceEpoch(row['at'] as int));
      });

  Future<void> put(String key, Object? value) =>
      _locked<void>((account, generation) async {
        final text = jsonEncode(value);
        // One answer too big to keep also drops its older copy.
        if (utf8.encode(text).length > maxBytes ~/ 2) {
          _entries!.remove(key);
        } else {
          _entries![key] = {
            'at': now().millisecondsSinceEpoch,
            'value': jsonDecode(text)
          };
        }
        await _save(account, generation);
      });

  Future<void> remove(String key) => _locked<void>((account, generation) async {
        if (_entries!.remove(key) != null) await _save(account, generation);
      });

  /// A person or event the server no longer shows this viewer: every copy that
  /// is about it, or lists it, goes at once.
  Future<void> forget(String id) => _locked<void>((account, generation) async {
        bool about(Object? row) =>
            row is Map &&
            (row['id'] == id ||
                row['personId'] == id ||
                row['eventId'] == id ||
                (row['person'] is Map && row['person']['id'] == id));
        Object? prune(Object? value) {
          if (value is List) {
            return [
              for (final item in value)
                if (!about(item)) prune(item)
            ];
          }
          if (value is Map) {
            return {
              for (final entry in value.entries)
                entry.key: about(entry.value) ? null : prune(entry.value)
            };
          }
          return value;
        }

        _entries!.removeWhere(
            (key, row) => key.contains(id) || about(row['value']));
        for (final row in _entries!.values) {
          row['value'] = prune(row['value']);
        }
        await _save(account, generation);
      });

  /// Sign out, another account, or a refused session.
  Future<void> clear() {
    _generation++;
    _entries = null;
    _loadedOwner = null;
    final pending = _tail.then((_) async {
      try {
        await store.clear();
      } catch (_) {
        // The next read refuses another account's copy anyway.
      }
    });
    _tail = pending;
    return pending;
  }
}

/// Sign-in data and contact details never go into the copy.
final _neverKept = RegExp(
    r'phone|email|mobile|token|otp|password|secret|session|contact',
    caseSensitive: false);

Object? _scrub(Object? value) {
  if (value is List) return [for (final item in value) _scrub(item)];
  if (value is Map) {
    return {
      for (final entry in value.entries)
        if (!_neverKept.hasMatch('${entry.key}'))
          entry.key: _scrub(entry.value)
    };
  }
  return value;
}

Map<String, Object?> _only(Object? value, List<String> keys) => {
      if (value is Map)
        for (final key in keys)
          if (value.containsKey(key)) key: value[key]
    };

final _person = RegExp(r'^/genealogy/people/([^/?]+)$');
final _tree = RegExp(r'^/genealogy/people/([^/?]+)/tree(\?|$)');
final _event = RegExp(r'^/calendar/events/([^/?]+)$');
const _homeFeedPaths = {
  '/community/posts?limit=10',
  '/genealogy/link-requests',
  '/genealogy/link-requests?relations=all',
  '/notifications/broadcasts',
  '/cultural/content/published',
};

/// Which answers are worth keeping, and what of each. Null means keep nothing;
/// messages, photos, codes and everything unlisted fall here.
Object? lastSeenCopy(String path, Object? body) {
  if (path == '/profile/me') {
    if (body is! Map) return null;
    return {
      ..._only(body, ['id', 'personId', 'avatarAssetId']),
      'onboarding':
          _only(body['onboarding'], ['required', 'completed', 'familyStatus']),
      'personalProfile': _only(body['personalProfile'], ['fullName']),
      'person': _only(
          body['person'], ['primaryNameNepali', 'primaryNameEnglish']),
    };
  }
  if (path == '/auth/mfa/status') {
    // Only "no extra check needed", so the app can open without waiting.
    return body is Map && body['required'] == false
        ? {'required': false}
        : null;
  }
  if (path == '/calendar/events' ||
      path == '/life/birthdays/upcoming?days=30' ||
      _homeFeedPaths.contains(path) ||
      _person.hasMatch(path) ||
      _tree.hasMatch(path) ||
      _event.hasMatch(path)) {
    return _scrub(body);
  }
  return null;
}

/// True for answers [lastSeenCopy] handles.
bool keepsLastSeen(String path) =>
    const {
      '/profile/me',
      '/auth/mfa/status',
      '/calendar/events',
      '/life/birthdays/upcoming?days=30',
    }.contains(path) ||
    _homeFeedPaths.contains(path) ||
    _person.hasMatch(path) ||
    _tree.hasMatch(path) ||
    _event.hasMatch(path);

/// The person or event a refused path is about.
String? lastSeenSubject(String path) =>
    (_person.firstMatch(path) ??
            _tree.firstMatch(path) ??
            _event.firstMatch(path) ??
            RegExp(r'^/calendar/events/([^/?]+)/rsvp$').firstMatch(path))
        ?.group(1);
