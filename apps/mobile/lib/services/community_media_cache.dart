import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'friendly_error.dart';
import 'genealogy_api_service.dart';

/// Community post photo bytes, held in memory only for the signed-in account.
/// Never written to disk or logged, and dropped on sign-out or account change.
class CommunityPostMediaCache {
  CommunityPostMediaCache._(this._api) {
    _api.sessionChanges.addListener(_clear);
  }

  static final _caches = Expando<CommunityPostMediaCache>();

  static CommunityPostMediaCache of(GenealogyApiService api) =>
      _caches[api] ??= CommunityPostMediaCache._(api);

  static const maxEntries = 60;
  static const maxDownloads = 3;

  final GenealogyApiService _api;
  final _photos = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List?>>{};
  final _waiting = Queue<Completer<void>>();
  int _active = 0;
  int _epoch = 0;
  String? _owner;

  String _key(String postId, String assetId, String variant) =>
      '$postId $assetId $variant';

  Uint8List? peek(String postId, String assetId, {String variant = 'display'}) {
    _followAccount();
    final key = _key(postId, assetId, variant);
    final bytes = _photos.remove(key);
    if (bytes != null) {
      _photos[key] = bytes;
    }
    return bytes;
  }

  Future<Uint8List?> load(
    String postId,
    String assetId, {
    String variant = 'display',
  }) {
    final ready = peek(postId, assetId, variant: variant);
    final owner = _owner;
    if (ready != null || owner == null) {
      return Future.value(ready);
    }
    final key = _key(postId, assetId, variant);
    return _pending[key] ??=
        _download(key, postId, assetId, variant, owner, _epoch);
  }

  Future<Uint8List?> _download(
    String key,
    String postId,
    String assetId,
    String variant,
    String owner,
    int epoch,
  ) async {
    final diskKey = 'community:$postId:$assetId:$variant';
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
      final response = await _api.communityMedia(
        '/posts/${Uri.encodeComponent(postId)}/media/${Uri.encodeComponent(assetId)}?variant=${Uri.encodeQueryComponent(variant)}',
        owner,
      );
      if (epoch != _epoch || response.statusCode != 200) {
        return null;
      }
      final Uint8List bytes = response.bodyBytes;
      _photos[key] = bytes;
      if (_photos.length > maxEntries) {
        _photos.remove(_photos.keys.first);
      }
      if (variant == 'thumbnail') {
        unawaited(_api.photoDiskCache
            .put(diskKey, bytes, subject: postId));
      }
      return bytes;
    } catch (error) {
      final status = failureStatus(error);
      if (status == 403 || status == 404) {
        _photos.remove(key);
        unawaited(_api.photoDiskCache.forget(postId));
      }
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
