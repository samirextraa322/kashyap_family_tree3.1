import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'genealogy_api_service.dart';

/// Relatives' thumbnails, held in memory only for the signed-in account: never
/// written to disk or logged, and dropped on sign-out or account change.
class PersonPhotoCache {
  PersonPhotoCache._(this._api) {
    _api.sessionChanges.addListener(_clear);
    _api.localDataCleared.addListener(_clear);
  }

  static final _caches = Expando<PersonPhotoCache>();

  /// One cache for each API connection.
  static PersonPhotoCache of(GenealogyApiService api) =>
      _caches[api] ??= PersonPhotoCache._(api);

  /// Enough for a tree of 200 people; the oldest is dropped first.
  static const maxEntries = 240;
  static const maxDownloads = 4;

  final GenealogyApiService _api;
  final _photos = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List?>>{};
  final _waiting = Queue<Completer<void>>();
  int _active = 0;
  int _epoch = 0;
  String? _owner;

  String _key(String personId, String version, String? familyId) =>
      familyId == null ? '$personId $version' : '$familyId $personId $version';

  /// The photo if it is already here, without asking the server.
  Uint8List? peek(String personId, String version, {String? familyId}) {
    _followAccount();
    final key = _key(personId, version, familyId);
    final bytes = _photos.remove(key);
    if (bytes != null) {
      _photos[key] = bytes; // Now the newest.
    }
    return bytes;
  }

  /// Everyone asking for the same photo shares one download. Checks the
  /// account-bound thumbnail disk cache first. Null on any failure, so the
  /// caller keeps the initials.
  Future<Uint8List?> load(String personId, String version, {String? familyId}) {
    final ready = peek(personId, version, familyId: familyId);
    final owner = _owner;
    if (ready != null || owner == null) {
      return Future.value(ready);
    }
    final key = _key(personId, version, familyId);
    return _pending[key] ??= _download(key, personId, version, owner, _epoch);
  }

  Future<Uint8List?> _download(
      String key, String personId, String version, String owner, int epoch) async {
    final dKey = 'person:$personId:$version';
    // Check persistent thumbnail cache before hitting the network.
    try {
      final cached = await _api.photoDiskCache.get(dKey);
      if (epoch == _epoch && cached != null && cached.isNotEmpty) {
        _photos[key] = cached;
        if (_photos.length > maxEntries) {
          _photos.remove(_photos.keys.first);
        }
        return cached;
      }
    } catch (_) {
      // Fall through to network.
    }
    if (_active < maxDownloads) {
      _active++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future; // The finished download hands its place over.
    }
    try {
      if (epoch != _epoch) {
        return null;
      }
      final response = await _api.downloadPersonPhoto(personId, owner);
      if (epoch != _epoch) {
        return null;
      }
      if (response.statusCode == 403 || response.statusCode == 404) {
        _photos.remove(key);
        unawaited(_api.photoDiskCache.forget(personId));
        return null;
      }
      if (response.statusCode != 200) {
        return null;
      }
      _photos[key] = response.bodyBytes;
      if (_photos.length > maxEntries) {
        _photos.remove(_photos.keys.first);
      }
      unawaited(
          _api.photoDiskCache.put(dKey, response.bodyBytes, subject: personId));
      return response.bodyBytes;
    } catch (_) {
      return null; // A photo is never required.
    } finally {
      if (_waiting.isEmpty) {
        _active--;
      } else {
        _waiting.removeFirst().complete();
      }
      if (epoch == _epoch) {
        unawaited(_pending.remove(key));
      }
    }
  }

  void _followAccount() {
    final account = _api.chatAccountId;
    if (account != _owner) {
      _clear();
      _owner = account;
    }
  }

  void _clear() {
    _epoch++;
    _photos.clear();
    _pending.clear();
  }
}
