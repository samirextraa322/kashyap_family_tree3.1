import '../models/person.dart';
import 'genealogy_api_service.dart';

/// Parents, spouses and children of [personId], each person once.
Future<List<PersonSummary>> loadCloseFamily(
    GenealogyApiService api, String personId) async {
  return closeFamilyOf(await api.getPerson(personId));
}

List<PersonSummary> closeFamilyOf(PersonDetail person) {
  final family = [
    ...person.parents.map((p) => p.person),
    ...person.spouses.map((p) => p.person),
    ...person.children.map((p) => p.person),
  ].whereType<PersonSummary>();
  return {for (final p in family) p.id: p}.values.toList();
}
