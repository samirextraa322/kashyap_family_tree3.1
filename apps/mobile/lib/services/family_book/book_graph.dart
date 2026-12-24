import '../../models/person.dart';
import '../../models/tree_node.dart';

/// One person in the book: only what the tree already shows this member.
class BookPerson {
  BookPerson(
      {required this.id,
      required this.nameNe,
      required this.nameEn,
      required this.deceased,
      this.male = false,
      this.generation});

  final String id;
  final String nameNe, nameEn;
  final bool deceased, male;

  /// The server's generation number, when it has one.
  final int? generation;

  /// Linked in the order the tree gave them.
  final List<String> spouseIds = [], childIds = [], parentIds = [];

  /// The tree says there are children that the book did not load.
  bool moreNotLoaded = false;

  /// The server's own label for a person this member may not see.
  bool get hidden => nameNe == 'गोप्य सदस्य' || nameEn == 'Private Member';

  /// The name in the book's language, or the other one when it is missing.
  String name(bool nepali) {
    bool known(String v) =>
        v.trim().isNotEmpty && v != 'Unknown' && v != 'अज्ञात';
    final first = nepali ? nameNe : nameEn;
    final second = nepali ? nameEn : nameNe;
    if (known(first)) return first.trim();
    if (known(second)) return second.trim();
    return nepali ? 'अज्ञात' : 'Unknown';
  }
}

/// The people of one book, merged from one or more tree answers. A person who
/// appears twice is one entry, so repeats and loops cannot grow the book.
class BookGraph {
  BookGraph({required this.rootId, this.maxPeople = 600});

  String rootId;
  final int maxPeople;
  final Map<String, BookPerson> people = {};

  /// True when someone had to be left out.
  bool truncated = false;

  BookPerson? _add(TreeNode node) {
    final known = people[node.id];
    if (known != null) return known;
    if (people.length >= maxPeople) {
      truncated = true;
      return null;
    }
    return people[node.id] = BookPerson(
        id: node.id,
        nameNe: node.nameNepali,
        nameEn: node.nameEnglish ?? '',
        deceased: node.livingStatus == LivingStatus.deceased,
        male: node.gender == Gender.male,
        generation: node.generation);
  }

  static void _link(List<String> list, String id) {
    if (!list.contains(id)) list.add(id);
  }

  /// Adds [node], its spouses and everyone below it. Ancestors are not read:
  /// a book runs from one person downwards.
  void merge(TreeNode node) {
    final queue = <TreeNode>[node];
    for (var i = 0; i < queue.length; i++) {
      final current = queue[i];
      final person = _add(current);
      if (person == null) continue;
      for (final spouse in current.spouses) {
        if (spouse.id == person.id) continue;
        final other = _add(spouse);
        if (other == null) continue;
        _link(person.spouseIds, other.id);
        _link(other.spouseIds, person.id);
      }
      for (final child in current.children) {
        if (child.id == person.id) continue;
        final other = _add(child);
        if (other == null) continue;
        _link(person.childIds, other.id);
        _link(other.parentIds, person.id);
        queue.add(child);
      }
    }
  }

  /// Generation of everyone reachable from the root, the root being 0. A spouse
  /// sits beside their partner. Each person gets one place, found first.
  Map<String, int> depths() {
    final out = <String, int>{};
    if (!people.containsKey(rootId)) return out;
    final queue = <String>[rootId];
    out[rootId] = 0;
    for (var i = 0; i < queue.length; i++) {
      for (final child in people[queue[i]]!.childIds) {
        if (out.containsKey(child)) continue;
        out[child] = out[queue[i]]! + 1;
        queue.add(child);
      }
    }
    for (final id in queue) {
      for (final spouse in people[id]!.spouseIds) {
        out.putIfAbsent(spouse, () => out[id]!);
      }
    }
    return out;
  }

  /// The ids in reading order: the root, then each generation in the order its
  /// parents list them.
  List<String> order() {
    if (!people.containsKey(rootId)) return const [];
    final seen = <String>{rootId};
    final queue = <String>[rootId];
    for (var i = 0; i < queue.length; i++) {
      for (final child in people[queue[i]]!.childIds) {
        if (seen.add(child)) queue.add(child);
      }
    }
    return queue;
  }
}
