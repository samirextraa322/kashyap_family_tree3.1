import '../models/person.dart';

/// How a person stands to the signed-in member, in plain steps that a verified
/// link proves. Never a guess and never a kinship term.
enum RelationToMe {
  self,
  parent,
  child,
  spouse,
  parentsParent,
  childsChild,
  parentsChild
}

/// [mine] is the member's own record as last seen; without it only the links on
/// [person] itself are used. Null when nothing proves a relation.
RelationToMe? relationToMe(PersonDetail person, String? myPersonId,
    {PersonDetail? mine}) {
  if (myPersonId == null) return null;
  if (person.id == myPersonId) return RelationToMe.self;
  final parents = {for (final p in person.parents) p.targetPersonId};
  final children = {for (final c in person.children) c.targetPersonId};
  final spouses = {for (final s in person.spouses) s.targetPersonId};
  if (children.contains(myPersonId)) return RelationToMe.parent;
  if (parents.contains(myPersonId)) return RelationToMe.child;
  if (spouses.contains(myPersonId)) return RelationToMe.spouse;
  if (person.siblings.any((s) => s.targetPersonId == myPersonId)) {
    return RelationToMe.parentsChild;
  }
  if (mine == null || mine.id != myPersonId) return null;
  final myParents = {for (final p in mine.parents) p.targetPersonId};
  final myChildren = {for (final c in mine.children) c.targetPersonId};
  if (myParents.contains(person.id)) return RelationToMe.parent;
  if (myChildren.contains(person.id)) return RelationToMe.child;
  if (mine.spouses.any((s) => s.targetPersonId == person.id)) {
    return RelationToMe.spouse;
  }
  if (mine.siblings.any((s) => s.targetPersonId == person.id)) {
    return RelationToMe.parentsChild;
  }
  if (children.intersection(myParents).isNotEmpty) {
    return RelationToMe.parentsParent;
  }
  if (parents.intersection(myChildren).isNotEmpty) {
    return RelationToMe.childsChild;
  }
  if (parents.intersection(myParents).isNotEmpty) {
    return RelationToMe.parentsChild;
  }
  return null;
}

/// Father or mother (or grandfather, grandmother) as recorded; null when the
/// gender is not known, so the neutral word stays.
String? parentWord(Gender? gender, {required bool nepali, bool grand = false}) =>
    switch (gender) {
      Gender.male => grand
          ? (nepali ? 'हजुरबुबा' : 'Grandfather')
          : (nepali ? 'बुबा' : 'Father'),
      Gender.female => grand
          ? (nepali ? 'हजुरआमा' : 'Grandmother')
          : (nepali ? 'आमा' : 'Mother'),
      _ => null,
    };

/// What to call one parent in Nepali: father or mother only as recorded.
String parentWordNepali(Gender? gender) => switch (gender) {
      Gender.male => 'बुबा',
      Gender.female => 'आमा',
      _ => 'आमाबुबा मध्ये एक',
    };

/// [gender] is that of the person being described.
String relationToMeLabel(RelationToMe relation,
        {required bool nepali, Gender? gender}) =>
    switch (relation) {
      RelationToMe.self => nepali ? 'तपाईं' : 'You',
      RelationToMe.parent => nepali
          ? 'तपाईंको ${parentWordNepali(gender)}'
          : 'Your ${parentWord(gender, nepali: false)?.toLowerCase() ?? 'parent'}',
      RelationToMe.child => nepali ? 'तपाईंको सन्तान' : 'Your child',
      RelationToMe.spouse => nepali ? 'तपाईंको जीवनसाथी' : 'Your spouse',
      RelationToMe.parentsParent => switch (
            parentWord(gender, nepali: nepali, grand: true)) {
          final word? =>
            nepali ? 'तपाईंको $word' : 'Your ${word.toLowerCase()}',
          null =>
            nepali ? 'तपाईंको आमाबुबाका आमाबुबा मध्ये एक' : 'Your parent’s parent',
        },
      RelationToMe.childsChild =>
        nepali ? 'तपाईंको सन्तानको सन्तान' : 'Your child’s child',
      RelationToMe.parentsChild =>
        nepali ? 'तपाईंका आमाबुबाको सन्तान' : 'Your parent’s child',
    };

/// The short word under a face on Home; null where a sentence is needed.
String? closeRoleLabel(RelationToMe? relation,
        {required bool nepali, Gender? gender}) =>
    switch (relation) {
      RelationToMe.parent => parentWord(gender, nepali: nepali) ??
          (nepali ? parentWordNepali(gender) : 'Parent'),
      RelationToMe.child => nepali ? 'सन्तान' : 'Child',
      RelationToMe.spouse => nepali ? 'जीवनसाथी' : 'Spouse',
      RelationToMe.parentsChild =>
        nepali ? 'दाजुभाइ वा दिदीबहिनी' : 'Brother or sister',
      _ => null,
    };
