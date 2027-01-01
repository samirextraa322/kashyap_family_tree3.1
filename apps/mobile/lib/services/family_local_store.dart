import 'dart:convert';
import 'dart:typed_data';

import 'article_writing.dart';
import 'chat_outbox.dart';
import 'event_rsvp_outbox.dart';
import 'family_sending.dart';
import 'last_seen.dart';
import 'photo_disk_cache.dart';
import 'unsent_words.dart';

/// One writer for all family partitions of an existing protected record.
/// The legacy record remains byte-compatible until a second partition is used.
class FamilyLocalStore {
  FamilyLocalStore(
      {required this.read, required this.write, required this.clear});
  final Future<String?> Function() read;
  final Future<void> Function(String) write;
  final Future<void> Function() clear;
  Future<void> _tail = Future.value();
  int _generation = 0;

  Future<T> _locked<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<Map<String, String>> _load() async {
    final raw = await read();
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw);
      if (data is Map &&
          data['familyPartitions'] == 1 &&
          data['slots'] is Map) {
        return Map<String, String>.from(data['slots'] as Map);
      }
    } catch (_) {/* Legacy validation belongs to its existing consumer. */}
    return {'': raw};
  }

  Future<void> _save(Map<String, String> slots) async {
    if (slots.isEmpty) {
      await clear();
    } else if (slots.length == 1 && slots.containsKey('')) {
      await write(slots['']!);
    } else {
      await write(jsonEncode({'familyPartitions': 1, 'slots': slots}));
    }
  }

  FamilyTextStore partition(String slot, {required bool Function() valid}) =>
      FamilyTextStore._(this, slot, _generation, valid);

  Future<void> remove(String slot) => _locked(() async {
        final slots = await _load();
        slots.remove(slot);
        await _save(slots);
      });

  Future<void> clearAll() {
    _generation++;
    return _locked(clear);
  }
}

/// Implements the existing identical small-record interfaces without changing
/// any draft/queue serialization. A retained instance keeps its original scope.
class FamilyTextStore
    implements
        LastSeenStore,
        ArticleDraftStore,
        FamilyDraftStore,
        UnsentWordsStore,
        ChatOutboxStore,
        EventRsvpOutboxStore {
  FamilyTextStore._(this._parent, this._slot, this._generation, this._valid);
  final FamilyLocalStore _parent;
  final String _slot;
  final int _generation;
  final bool Function() _valid;
  bool get _current => _generation == _parent._generation && _valid();
  @override
  Future<String?> read() => _parent._locked(() async {
        if (!_current) return null;
        final slots = await _parent._load();
        return _current ? slots[_slot] : null;
      });
  @override
  Future<void> write(String value) => _parent._locked(() async {
        if (!_current) return;
        final slots = await _parent._load();
        if (!_current) return;
        slots[_slot] = value;
        await _parent._save(slots);
      });
  @override
  Future<void> clear() => _parent._locked(() async {
        if (!_current) return;
        final slots = await _parent._load();
        if (!_current) return;
        slots.remove(_slot);
        await _parent._save(slots);
      });
}

/// Prefixes both the manifest and thumbnail names. Clearing one family reads
/// only its manifest and never clears the shared byte store.
class FamilyPhotoStore implements PhotoDiskStore {
  FamilyPhotoStore(this.store, this.slot, this.valid);
  final PhotoDiskStore store;
  final String slot;
  final bool Function() valid;
  String _name(String name) =>
      slot.isEmpty ? name : '${base64Url.encode(utf8.encode(slot))}_$name';
  @override
  Future<Uint8List?> read(String name) async =>
      valid() ? store.read(_name(name)) : null;
  @override
  Future<void> write(String name, Uint8List bytes) async {
    if (valid()) await store.write(_name(name), bytes);
    if (!valid()) await store.delete(_name(name));
  }

  @override
  Future<void> delete(String name) => store.delete(_name(name));
  @override
  Future<void> clear() async {
    final raw = await store.read(_name('manifest.json'));
    if (raw != null) {
      try {
        final manifest = jsonDecode(utf8.decode(raw)) as Map;
        for (final row in (manifest['entries'] as Map).values) {
          if (row is Map && row['f'] is String) {
            await store.delete(_name(row['f'] as String));
          }
        }
      } catch (_) {
        /* Damaged manifests do not authorize deleting other slots. */
      }
    }
    await store.delete(_name('manifest.json'));
  }
}
