import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'genealogy_api_service.dart';

/// Event photo bytes (thumbnail and display) for the signed-in account. This
/// cache holds them in memory; small thumbnails are also kept by
/// [PhotoDiskCache]. Never logged, and dropped on sign-out or account change.
class EventPhotoCache {
  EventPhotoCache._(this._api, this._kind, this._fetch) {
    _api.sessionChanges.addListener(_clear);
    _api.localDataCleared.addListener(_clear);
  }

  static final _caches = Expando<EventPhotoCache>();

  /// One cache for each API connection.
  static EventPhotoCache of(GenealogyApiService api) =>
      _caches[api] ??= EventPhotoCache._(api, 'event', api.downloadEventPhoto);

  static final _articleCaches = Expando<EventPhotoCache>();

  /// The same for the pictures of published articles: the article's id, and
  /// its version, so a changed picture is fetched again.
  static EventPhotoCache articles(GenealogyApiService api) =>
      _articleCaches[api] ??=
          EventPhotoCache._(api, 'article', api.downloadArticlePicture);

  static const maxEntries = 120;
  static const maxDownloads = 4;

  final GenealogyApiService _api;
  final String _kind;
  final Future<http.Response> Function(
      String eventId, String photoId, String owner,
      {required String variant}) _fetch;
  final _photos = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List?>>{};
  final _waiting = Queue<Completer<void>>();
  int _active = 0;
  int _epoch = 0;
  String? _owner;

  String _key(String eventId, String photoId, String variant) =>
      '$eventId $photoId $variant';

  /// The cached bytes if already loaded for the current session.
  Uint8List? peek(String eventId, String photoId, String variant) {
    _followAccount();
    final key = _key(eventId, photoId, variant);
    final bytes = _photos.remove(key);
    if (bytes != null) {
      _photos[key] = bytes;
    }
    return bytes;
  }

  /// Shares one download per `(eventId, photoId, variant)`. Returns null on
  /// failure so callers show a quiet placeholder.
  Future<Uint8List?> load(String eventId, String photoId, String variant) {
    final ready = peek(eventId, photoId, variant);
    final owner = _owner;
    if (ready != null || owner == null) {
      return Future.value(ready);
    }
    final key = _key(eventId, photoId, variant);
    return _pending[key] ??= _download(key, eventId, photoId, variant, owner, _epoch);
  }

  /// Drops cached thumbnail and display bytes for a removed photo.
  void removePhoto(String eventId, String photoId) {
    _photos.remove(_key(eventId, photoId, 'thumbnail'));
    _photos.remove(_key(eventId, photoId, 'display'));
    _pending.remove(_key(eventId, photoId, 'thumbnail'));
    _pending.remove(_key(eventId, photoId, 'display'));
    unawaited(_api.photoDiskCache.remove('$_kind:$eventId:$photoId:thumbnail'));
  }

  Future<Uint8List?> _download(
    String key,
    String eventId,
    String photoId,
    String variant,
    String owner,
    int epoch,
  ) async {
    final diskKey = '$_kind:$eventId:$photoId:$variant';
    if (variant == 'thumbnail') {
      try {
        final cached = await _api.photoDiskCache.get(diskKey);
        if (epoch == _epoch && cached != null && cached.isNotEmpty) {
          _photos[key] = cached;
          if (_photos.length > maxEntries) {
            _photos.remove(_photos.keys.first);
          }
          return cached;
        }
      } catch (_) {}
    }
    if (_active < maxDownloads) {
      _active++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    try {
      if (epoch != _epoch) {
        return null;
      }
      final response = await _fetch(
        eventId,
        photoId,
        owner,
        variant: variant,
      );
      if (epoch != _epoch) {
        return null;
      }
      if (response.statusCode == 403 || response.statusCode == 404) {
        removePhoto(eventId, photoId);
        return null;
      }
      if (response.statusCode != 200) {
        return null;
      }
      _photos[key] = response.bodyBytes;
      if (_photos.length > maxEntries) {
        _photos.remove(_photos.keys.first);
      }
      if (variant == 'thumbnail') {
        unawaited(_api.photoDiskCache
            .put(diskKey, response.bodyBytes, subject: eventId));
      }
      return response.bodyBytes;
    } catch (_) {
      return null;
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
