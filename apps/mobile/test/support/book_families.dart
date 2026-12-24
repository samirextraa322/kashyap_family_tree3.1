import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

/// Fictional families, answered the way the server's tree endpoint answers.
class BookFamily {
  final Map<String, ({String ne, String en, bool deceased, bool male})> people =
      {};
  final Map<String, List<String>> children = {}, parents = {}, spouses = {};

  void person(String id, String ne, String en,
      {bool deceased = false, bool male = true}) {
    people[id] = (ne: ne, en: en, deceased: deceased, male: male);
  }

  void marry(String a, String b) {
    (spouses[a] ??= []).add(b);
    (spouses[b] ??= []).add(a);
  }

  void born(String parent, String child) {
    (children[parent] ??= []).add(child);
    (parents[child] ??= []).add(parent);
  }

  TreeNode tree(String id, int up, int down,
      [Set<String>? seen, Set<String> coParents = const {}]) {
    final visited = seen ?? <String>{};
    visited.add(id);
    final p = people[id]!;
    final kids = <TreeNode>[
      if (down > 0)
        for (final c in children[id] ?? const <String>[])
          if (!visited.contains(c)) tree(c, 0, down - 1, visited)
    ];
    final folk = parents[id] ?? const <String>[];
    final above = <TreeNode>[
      if (up > 0)
        for (final a in folk)
          if (!visited.contains(a))
            tree(a, up - 1, 0, visited, folk.toSet())
    ];
    final partners = <TreeNode>[
      if (down > 0 || up > 0)
        for (final s in spouses[id] ?? const <String>[])
          if (!coParents.contains(s) && visited.add(s)) _leaf(s)
    ];
    return TreeNode(
        id: id,
        nameNepali: p.ne,
        nameEnglish: p.en,
        gender: p.male ? Gender.male : Gender.female,
        livingStatus:
            p.deceased ? LivingStatus.deceased : LivingStatus.living,
        children: kids,
        ancestors: above,
        spouses: partners,
        hasMoreAncestors: folk.isNotEmpty && up == 0,
        hasMoreDescendants:
            (children[id]?.isNotEmpty ?? false) && down == 0);
  }

  TreeNode _leaf(String id) {
    final p = people[id]!;
    return TreeNode(
        id: id,
        nameNepali: p.ne,
        nameEnglish: p.en,
        gender: p.male ? Gender.male : Gender.female,
        livingStatus:
            p.deceased ? LivingStatus.deceased : LivingStatus.living);
  }
}

class BookApi extends GenealogyApiService {
  BookApi(this.family);

  final BookFamily family;
  final List<(String, int, int)> asked = [];

  /// The most people one answer may hold, like the server's 500.
  int answerLimit = 500;
  int busyTimes = 0;
  int? failWith;

  int _size(TreeNode n) =>
      1 +
      n.spouses.length +
      n.children.fold<int>(0, (s, c) => s + _size(c)) +
      n.ancestors.fold<int>(0, (s, c) => s + _size(c));

  @override
  Future<TreeNode> getTree(String id,
      {int ancestors = 2, int descendants = 2}) async {
    asked.add((id, ancestors, descendants));
    if (failWith != null) throw TreeLoadFailed(failWith!);
    if (busyTimes > 0) {
      busyTimes--;
      throw const TreeLoadFailed(429);
    }
    final node = family.tree(id, ancestors, descendants);
    if (_size(node) > answerLimit) throw const TreeLoadFailed(400);
    return node;
  }

  @override
  Future<PersonDetail> getPerson(String id) async => PersonDetail(
      id: id,
      primaryNameNepali: family.people[id]!.ne,
      gender: Gender.male,
      livingStatus: LivingStatus.living,
      branchId: 'b1');

  @override
  Future<dynamic> requestJson(String path,
          {String method = 'GET',
          Map<String, dynamic>? data,
          String? boundAccountId}) async =>
      [
        {
          'id': 'b1',
          'nameNepali': 'काल्पनिक पोखरेली शाखा',
          'nameEnglish': 'Fictional Pokhara Branch'
        }
      ];
}

/// Six people over three generations.
BookFamily smallFamily() => BookFamily()
  ..person('g', 'विष्णुप्रसाद अधिकारी', 'Bishnu Prasad Adhikari',
      deceased: true)
  ..person('gw', 'देवीमाया अधिकारी', 'Devi Maya Adhikari',
      deceased: true, male: false)
  ..person('f', 'हरिबहादुर अधिकारी', 'Hari Bahadur Adhikari')
  ..person('fw', 'सीता कुमारी अधिकारी', 'Sita Kumari Adhikari', male: false)
  ..person('m', 'माया अधिकारी', 'Maya Adhikari', male: false)
  ..person('r', 'रोहन अधिकारी', 'Rohan Adhikari')
  ..marry('g', 'gw')
  ..marry('f', 'fw')
  ..born('g', 'f')
  ..born('gw', 'f')
  ..born('f', 'm')
  ..born('f', 'r');

const _ne = [
  'राम', 'श्याम', 'हरि', 'कृष्ण', 'गोपाल', 'नारायण', 'लक्ष्मी', 'सरस्वती', //
  'पार्वती', 'गीता', 'अनिल', 'निशा', 'दीपक', 'सुनिता', 'प्रकाश', 'कमला',
];
const _en = [
  'Ram', 'Shyam', 'Hari', 'Krishna', 'Gopal', 'Narayan', 'Laxmi', 'Saraswati', //
  'Parbati', 'Gita', 'Anil', 'Nisha', 'Deepak', 'Sunita', 'Prakash', 'Kamala',
];
const _midNe = ['', 'प्रसाद', 'बहादुर', 'कुमार', '', 'राज'];
const _midEn = ['', 'Prasad', 'Bahadur', 'Kumar', '', 'Raj'];

/// About 150 people over six generations, with a few very long names.
BookFamily largeFamily({int size = 150}) {
  final family = BookFamily();
  var next = 0;
  String add({bool deceased = false, String? ne, String? en}) {
    final id = 'p${next++}';
    final i = next * 7 % _ne.length, m = next % _midNe.length;
    String join(List<String> first, List<String> middle) =>
        [first[i], middle[m], first == _ne ? 'अधिकारी' : 'Adhikari']
            .where((part) => part.isNotEmpty)
            .join(' ');
    family.person(id, ne ?? join(_ne, _midNe), en ?? join(_en, _midEn),
        deceased: deceased);
    return id;
  }

  var generation = [add(deceased: true)];
  family.marry(generation.first, add(deceased: true));
  var depth = 0;
  var named = false;
  while (family.people.length < size) {
    final following = <String>[];
    for (var i = 0; i < generation.length; i++) {
      if (family.people.length >= size) break;
      final parent = generation[i];
      if (depth > 1 && i % 3 == 2) continue;
      final count = depth == 0 ? 4 : 2 + i % 3;
      for (var c = 0; c < count && family.people.length < size; c++) {
        final long = !named && family.people.length >= 20;
        named = named || long;
        final child = add(
            deceased: depth < 2,
            ne: long
                ? 'श्री श्री सुब्बा ज्ञानेन्द्रप्रताप विक्रमबहादुर अधिकारी काश्यप उपाध्याय'
                : null,
            en: long
                ? 'Subba Gyanendra Pratap Bikram Bahadur Adhikari Kashyap Upadhyaya'
                : null);
        family.born(parent, child);
        following.add(child);
        if (depth < 4 && c < 2 && family.people.length < size) {
          family.marry(child, add(deceased: depth < 1));
        }
      }
    }
    if (following.isEmpty) break;
    generation = following;
    depth++;
  }
  return family;
}
