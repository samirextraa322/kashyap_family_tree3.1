import '../models/person.dart';
import 'genealogy_api_service.dart';
import 'relation_to_me.dart';

/// Parents, spouses, children and siblings of [personId], each person once.
Future<List<PersonSummary>> loadCloseFamily(
    GenealogyApiService api, String personId) async {
  return closeFamilyOf(await api.getPerson(personId));
}

List<PersonSummary> closeFamilyOf(PersonDetail person) {
  final family = [
    ...person.parents.map((p) => p.person),
    ...person.spouses.map((p) => p.person),
    ...person.children.map((p) => p.person),
    ...person.siblings.map((p) => p.person),
  ].whereType<PersonSummary>();
  return {for (final p in family) p.id: p}.values.toList();
}

/// What each of them is to [person]: parent, spouse, child or sibling.
Map<String, RelationToMe> closeFamilyRoles(PersonDetail person) => {
      for (final sibling in person.siblings)
        sibling.targetPersonId: RelationToMe.parentsChild,
      for (final child in person.children)
        child.targetPersonId: RelationToMe.child,
      for (final spouse in person.spouses)
        spouse.targetPersonId: RelationToMe.spouse,
      for (final parent in person.parents)
        parent.targetPersonId: RelationToMe.parent,
    };
