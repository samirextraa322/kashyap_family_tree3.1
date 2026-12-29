import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class FamilyPlacesStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureFamilyPlacesStore implements FamilyPlacesStore {
  final _storage = const FlutterSecureStorage();
  static const _key = 'kashyap_family_places_v1';
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryFamilyPlacesStore implements FamilyPlacesStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> clear() async => value = null;
}

/// A live place from /families/mine. isActive is the legacy pin, NOT status.
class FamilyPlace {
  const FamilyPlace(this.familyId, this.personId,
      {this.pinned = false,
      this.nameNepali,
      this.nameEnglish,
      this.placeLabel,
      this.photoUrl, this.ownName, this.ownNameEnglish, this.ownNameNepali,
      this.placeRole, this.placeVersion, this.membershipRole, this.visiblePeopleCount});
  final String familyId;
  final String? personId;
  final bool pinned;
  final String? nameNepali, nameEnglish, placeLabel, photoUrl;
  final String? ownName, ownNameEnglish, ownNameNepali, placeRole, placeVersion, membershipRole;
  final int? visiblePeopleCount;
  String? own(bool nepali) => (nepali ? ownNameNepali : ownNameEnglish) ?? ownName;
  bool get canEditPicture => const {'OWNER', 'ADMIN'}.contains(placeRole ?? membershipRole);
  String? name(bool nepali) {
    final value =
        nepali ? nameNepali ?? nameEnglish : nameEnglish ?? nameNepali;
    return value == null || value.trim().isEmpty ? null : value;
  }
}

/// Selection is phone-local; it never changes the account's legacy person.
/// The directory and capability come from existing requests, never startup probes.
class FamilyPlaces extends ChangeNotifier {
  FamilyPlaces({required this.store, required this.server});
  final FamilyPlacesStore store;
  final String server;
  String? _accountId, _chosen, _legacy;
  List<FamilyPlace> _places = const [];
  Object? _directory;
  bool _supported = false, _scoped = false;
  int _epoch = 0;
  Future<void> _tail = Future.value();
  final Set<String> _ended = {};
  final Set<String> _invalidated = {};
  Iterable<String> get invalidatedFamilyIds => _invalidated;
  final Map<String, int> _revisions = {};
  int revisionOf(String? id) => _revisions[id] ?? 0;

  String? get accountId => _accountId;
  String? get chosenFamilyId => _chosen;
  String? get legacyFamilyId => _legacy;
  List<FamilyPlace> get places => List.unmodifiable(_places);
  bool get supported => _supported;
  bool get several => _supported && _places.length > 1;
  // Once several places were observed, even the last remaining one stays scoped.
  bool get usesScope => _supported && _scoped;
  int get epoch => _epoch;
  bool contains(String id) => _places.any((p) => p.familyId == id);
  bool ended(String id) => _ended.contains(id);
  Iterable<String> get endedFamilyIds => List.unmodifiable(_ended);
  String slot(String? id) =>
      id == null || id == _legacy ? '' : '$server|$_accountId|$id';

  void accountChanged(String? id) {
    if (id == _accountId) return;
    _accountId = id;
    _chosen = _legacy = null;
    _directory = null;
    _supported = _scoped = false;
    _places = const [];
    _ended.clear();
    _invalidated.clear();
    _revisions.clear();
    _epoch++;
    notifyListeners();
  }

  Future<void> capability(bool enabled) async {
    _supported = enabled;
    if (enabled && _directory != null) await acceptDirectory(_directory);
  }

  Future<void> acceptVersions(Object? rows) async {
    final directory = _directory;
    if (!_supported || rows is! List || directory is! Map || directory['families'] is! List) return;
    final versions = <String, String>{};
    for (final row in rows) {
      if (row is! Map || row['familyId'] is! String || row['placeVersion'] is! String) return;
      versions[row['familyId'] as String] = row['placeVersion'] as String;
    }
    await acceptDirectory({'families': [
      for (final row in directory['families'] as List)
        if (row is Map && versions.containsKey(row['familyId']))
          {...row, 'placeVersion': versions[row['familyId']]}
    ]});
  }

  Future<void> acceptDirectory(Object? data) async {
    _directory = data;
    if (!_supported ||
        _accountId == null ||
        data is! Map ||
        data['families'] is! List) {
      return;
    }
    final account = _accountId;
    final epoch = _epoch;
    final next = <FamilyPlace>[];
    for (final row in data['families'] as List) {
      if (row is! Map || row['familyId'] is! String) return;
      final id = row['familyId'] as String;
      if (next.any((p) => p.familyId == id)) return;
      next.add(FamilyPlace(id, row['personId'] as String?,
          pinned: row['isActive'] == true,
          nameNepali: row['nameNepali'] as String?,
          nameEnglish: row['nameEnglish'] as String?,
          placeLabel: row['placeLabel'] as String?,
          photoUrl: row['pictureUrl'] as String?,
          ownName: row['ownName'] as String?,
          ownNameEnglish: row['ownNameEnglish'] as String?,
          ownNameNepali: row['ownNameNepali'] as String?,
          placeRole: row['placeRole'] as String?,
          membershipRole: row['role'] as String?,
          visiblePeopleCount: row['visiblePeopleCount'] is int ? row['visiblePeopleCount'] as int : null,
          placeVersion: row['placeVersion'] as String?));
    }
    String? saved, savedLegacy;
    var savedScoped = false;
    Map savedVersions = const {};
    try {
      await _tail;
      final raw = await store.read();
      final values = raw == null ? null : jsonDecode(raw);
      if (values is Map) {
        final entry = values['$server|$account'];
        if (entry is String) saved = entry;
        if (entry is Map) {
          saved = entry['chosen'] as String?;
          savedLegacy = entry['legacy'] as String?;
          savedScoped = entry['scoped'] == true;
          if (entry['versions'] is Map) savedVersions = entry['versions'] as Map;
        }
      }
    } catch (_) {/* Selection persistence is best effort. */}
    if (account != _accountId || epoch != _epoch) return;
    _invalidated.clear();
    for (final place in next) {
      final previous = _places.where((p) => p.familyId == place.familyId).firstOrNull?.placeVersion ?? savedVersions[place.familyId];
      if (place.placeVersion != null && previous != null && previous != place.placeVersion) {
        _invalidated.add(place.familyId);
        _revisions[place.familyId] = revisionOf(place.familyId) + 1;
      }
    }
    final added = next.any((place) => !contains(place.familyId));
    var removed = false;
    for (final oldId in {..._places.map((p) => p.familyId), ...savedVersions.keys.whereType<String>()}) {
      if (!next.any((p) => p.familyId == oldId)) {
        if (_ended.add(oldId)) {
          _revisions[oldId] = revisionOf(oldId) + 1;
        }
        removed = true;
      }
    }
    _ended.removeAll(next.map((p) => p.familyId));
    _places = next;
    _legacy ??= savedLegacy ??
        next.where((p) => p.pinned).firstOrNull?.familyId ??
        (next.length == 1 ? next.single.familyId : null);
    if (_legacy != null && !contains(_legacy!)) {
      removed = _ended.add(_legacy!) || removed;
    }
    _scoped = _scoped || savedScoped || next.length > 1;
    final candidate = _chosen ?? saved;
    final selected = candidate != null && contains(candidate)
        ? candidate
        : next.firstOrNull?.familyId;
    final changed = selected != _chosen;
    _chosen = selected;
    if (changed || removed || added || _invalidated.isNotEmpty) _epoch++;
    notifyListeners();
    await _persist();
  }

  Future<void> choose(String id) async {
    if (!contains(id) || !_supported) {
      throw StateError('Family place unavailable');
    }
    if (_chosen == id) return;
    _chosen = id;
    _epoch++;
    notifyListeners();
    await _persist();
  }

  /// Generic scope refusal removes only the request's source, once. No replay.
  Future<void> end(String id) async {
    if (!_ended.add(id)) return;
    _revisions[id] = revisionOf(id) + 1;
    _places = _places.where((p) => p.familyId != id).toList();
    if (_chosen == id) _chosen = _places.firstOrNull?.familyId;
    _epoch++;
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() {
    final account = _accountId, chosen = _chosen, legacy = _legacy;
    final scoped = _scoped;
    final versions = {for (final place in _places) if (place.placeVersion != null) place.familyId: place.placeVersion};
    if (account == null) return Future.value();
    final work = _tail.then((_) async {
      try {
        final raw = await store.read();
        final values = raw == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(jsonDecode(raw) as Map);
        values['$server|$account'] = {
          'chosen': chosen,
          'legacy': legacy,
          'scoped': scoped,
          'versions': versions
        };
        await store.write(jsonEncode(values));
      } catch (_) {/* The server remains the authority. */}
    });
    return _tail = work;
  }

  Future<void> clear() async {
    accountChanged(null);
    await _tail;
    await store.clear();
  }
}
