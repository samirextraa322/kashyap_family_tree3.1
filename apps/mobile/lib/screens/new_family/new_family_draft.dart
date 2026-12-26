import 'dart:typed_data';

/// One of the four close relatives offered on the first-people screen.
enum DraftRelation { father, mother, spouse, child }

/// A single relative typed into the new-family setup flow before any server
/// record exists.
class DraftPerson {
  const DraftPerson({
    required this.relation,
    required this.name,
  });

  final DraftRelation relation;
  final String name;

  DraftPerson copyWith({
    DraftRelation? relation,
    String? name,
  }) =>
      DraftPerson(
        relation: relation ?? this.relation,
        name: name ?? this.name,
      );

  @override
  bool operator ==(Object other) =>
      other is DraftPerson &&
      other.relation == relation &&
      other.name == name;

  @override
  int get hashCode => Object.hash(relation, name);

  @override
  String toString() => 'DraftPerson(relation: $relation, name: $name)';
}

/// Plain in-memory draft holding everything entered in the new-family flow.
///
/// Every field is optional; nothing is required and no name, surname, or place
/// is ever invented.
class NewFamilyDraft {
  NewFamilyDraft({
    this.familyName,
    this.homePlace,
    this.photoBytes,
    List<DraftPerson> people = const [],
  }) : people = List.unmodifiable(people);

  /// Recommended upper bound so the family name fits cleanly on small phones.
  static const int maxFamilyNameLength = 60;

  /// Largest image size accepted before passing bytes on (10 MB).
  static const int maxPhotoBytes = 10 * 1024 * 1024;

  final String? familyName;
  final String? homePlace;
  final Uint8List? photoBytes;
  final List<DraftPerson> people;

  bool get isEmpty =>
      (familyName == null || familyName!.trim().isEmpty) &&
      (homePlace == null || homePlace!.trim().isEmpty) &&
      photoBytes == null &&
      people.isEmpty;

  /// Founder plus every relative added so far.
  int get memberCount => 1 + people.length;

  /// Returns the person saved for [relation], or null if that slot is empty.
  DraftPerson? personFor(DraftRelation relation) {
    for (final person in people) {
      if (person.relation == relation) return person;
    }
    return null;
  }

  /// Returns a copy of this draft with [relation] set to [name], or removed
  /// when [name] is null or blank.
  NewFamilyDraft withPerson(DraftRelation relation, String? name) {
    final trimmed = name?.trim() ?? '';
    final updated = people.where((p) => p.relation != relation).toList();
    if (trimmed.isNotEmpty) {
      updated.add(DraftPerson(relation: relation, name: trimmed));
    }
    return copyWith(people: updated);
  }

  NewFamilyDraft copyWith({
    String? familyName,
    bool clearFamilyName = false,
    String? homePlace,
    bool clearHomePlace = false,
    Uint8List? photoBytes,
    bool clearPhoto = false,
    List<DraftPerson>? people,
  }) =>
      NewFamilyDraft(
        familyName: clearFamilyName ? null : (familyName ?? this.familyName),
        homePlace: clearHomePlace ? null : (homePlace ?? this.homePlace),
        photoBytes: clearPhoto ? null : (photoBytes ?? this.photoBytes),
        people: people ?? this.people,
      );

  static bool _sameBytes(Uint8List? a, Uint8List? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _samePeople(List<DraftPerson> a, List<DraftPerson> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is NewFamilyDraft &&
      other.familyName == familyName &&
      other.homePlace == homePlace &&
      _sameBytes(other.photoBytes, photoBytes) &&
      _samePeople(other.people, people);

  @override
  int get hashCode => Object.hash(
        familyName,
        homePlace,
        photoBytes == null ? null : Object.hashAll(photoBytes!),
        Object.hashAll(people),
      );

  @override
  String toString() =>
      'NewFamilyDraft(familyName: $familyName, homePlace: $homePlace, '
      'photoBytes: ${photoBytes?.length}, people: $people)';
}
