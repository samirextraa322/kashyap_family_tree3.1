import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/services/family_book/book_graph.dart';
import 'package:kashyap_mobile/services/family_book/book_layout.dart';
import 'package:kashyap_mobile/services/family_book/book_loader.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'support/book_families.dart';

/// A plain measure: about half the type size per character, wrapped.
double _measure(String text, BookStyle style, double width) {
  final size = switch (style) {
    BookStyle.coverTitle => 44.0,
    BookStyle.pageTitle || BookStyle.coverFamily => 26.0,
    BookStyle.meta || BookStyle.footer => 10.0,
    _ => 13.0,
  };
  final lines = math.max(1, (text.length * size * .55 / width).ceil());
  return lines * size * 1.35;
}

BookLayout _layout(BookGraph graph, {bool nepali = false}) => BookBuilder(
        graph,
        BookInfo(nepali: nepali, madeOn: '1 Jan 2000'),
        _measure)
    .build();

Future<BookGraph> _load(BookFamily family, String root,
        {int maxPeople = 600, int answerLimit = 500, int maxRequests = 60}) =>
    BookLoader(BookApi(family)..answerLimit = answerLimit,
            pause: Duration.zero,
            maxPeople: maxPeople,
            maxRequests: maxRequests)
        .load(root);

Iterable<BookText> _texts(BookPage page) => page.elements.whereType<BookText>();
String _words(BookPage page) => _texts(page).map((t) => t.text).join('\n');

/// Nothing outside the paper's margins, and no two pieces of text on top of
/// each other.
void _expectTidy(BookLayout layout) {
  for (var p = 0; p < layout.pages.length; p++) {
    final texts = _texts(layout.pages[p]).toList();
    for (final t in texts) {
      expect(t.x, greaterThanOrEqualTo(24), reason: 'page ${p + 1} ${t.text}');
      expect(t.x + t.width, lessThanOrEqualTo(bookPageWidth - 24));
      expect(t.y + t.height, lessThanOrEqualTo(bookPageHeight - 20),
          reason: 'page ${p + 1} ${t.text}');
    }
    for (var i = 0; i < texts.length; i++) {
      for (var j = i + 1; j < texts.length; j++) {
        final a = texts[i], b = texts[j];
        final overlap = a.x < b.x + b.width - .5 &&
            b.x < a.x + a.width - .5 &&
            a.y < b.y + b.height - .5 &&
            b.y < a.y + a.height - .5;
        expect(overlap, isFalse,
            reason: 'page ${p + 1}: "${a.text}" over "${b.text}"');
      }
    }
  }
}

void main() {
  test('generations, families and the index of a small family', () async {
    final layout = _layout(await _load(smallFamily(), 'g'));
    _expectTidy(layout);
    expect(layout.pages.length, 4); // cover, summary, families, index
    final body = _words(layout.pages[2]);
    expect(body, contains('Generation 1'));
    expect(body, contains('Generation 2'));
    expect(body, isNot(contains('Generation 3\n')));
    expect(body, contains('Children (2)'));
    expect(body, contains('Sita Kumari Adhikari'));
    expect(body, contains('Child of Bishnu Prasad Adhikari (page 3)'));
    // A child with their own family points to it.
    expect(body, contains('Family: page 3'));
    expect(_words(layout.pages[1]), contains('People'));
    final index = _words(layout.pages[3]);
    expect(index, contains('Maya Adhikari'));
    expect(index, contains('Devi Maya Adhikari'));
    expect(layout.personPage['m'], 3);
  });

  test('references point to the page where the family really is', () async {
    final graph = await _load(largeFamily(), 'p0');
    final layout = _layout(graph);
    _expectTidy(layout);
    expect(graph.people.length, 150);
    expect(layout.pages.length, greaterThan(6));
    var checked = 0;
    for (final person in graph.people.values) {
      if (person.childIds.isEmpty) continue;
      final page = layout.personPage[person.id]!;
      final headings = _texts(layout.pages[page - 1])
          .where((t) => t.style == BookStyle.familyName)
          .map((t) => t.text);
      expect(headings, contains(person.name(false)));
      checked++;
    }
    expect(checked, greaterThan(20));
    final refs = RegExp(r'page (\S+?)\)?$', multiLine: true);
    for (final page in layout.pages) {
      for (final match in refs.allMatches(_words(page))) {
        final number = int.parse(match[1]!);
        expect(number, inInclusiveRange(3, layout.pages.length));
      }
    }
    // Every name is in the index once, with the pages it is read on.
    final indexed = layout.pages
        .expand(_texts)
        .where((t) => t.style == BookStyle.indexName)
        .map((t) => t.text)
        .toList();
    for (final person in graph.people.values) {
      final at = indexed.indexOf(person.name(false));
      expect(at, isNonNegative);
      expect(indexed[at + 1].split(', '),
          contains('${layout.personPage[person.id]}'));
    }
  });

  test('long Nepali names wrap whole, and nothing overlaps', () async {
    final layout = _layout(await _load(largeFamily(), 'p0'), nepali: true);
    _expectTidy(layout);
    const long =
        'श्री श्री सुब्बा ज्ञानेन्द्रप्रताप विक्रमबहादुर अधिकारी काश्यप उपाध्याय';
    final found = layout.pages.expand(_texts).where((t) => t.text == long);
    expect(found, isNotEmpty);
    expect(found.any((t) => t.height > 20), isTrue);
    expect(_words(layout.pages[2]), contains('पुस्ता १'));
  });

  test('a loop or a marriage within the family ends, each once', () async {
    final family = smallFamily()
      ..born('r', 'g') // broken data: a loop
      ..marry('m', 'r');
    final graph = await _load(family, 'g');
    final layout = _layout(graph);
    _expectTidy(layout);
    expect(graph.people.length, 6);
    final heads = layout.pages
        .expand(_texts)
        .where((t) => t.style == BookStyle.familyName)
        .map((t) => t.text)
        .toList();
    expect(heads.where((h) => h == 'Bishnu Prasad Adhikari').length, 1);
    expect(graph.depths().length, 6);
  });

  test('both of a couple in the line keep their own children', () {
    final graph = BookGraph(rootId: 'a');
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      graph.people[id] = BookPerson(
          id: id, nameNe: 'न $id', nameEn: 'Person $id', deceased: false);
    }
    void born(String parent, String child) {
      graph.people[parent]!.childIds.add(child);
      graph.people[child]!.parentIds.add(parent);
    }

    born('a', 'b');
    born('a', 'c');
    born('b', 'd');
    born('c', 'e');
    graph.people['b']!.spouseIds.add('c');
    graph.people['c']!.spouseIds.add('b');
    final all = _layout(graph).pages.expand(_texts).map((t) => t.text);
    expect(all, containsAll(['Person d', 'Person e']));
  });

  test('a family with very many children splits across pages', () async {
    final family = BookFamily()..person('a', 'क', 'Head Person');
    for (var i = 0; i < 90; i++) {
      family
        ..person('c$i', 'सन्तान $i', 'Child Number $i')
        ..born('a', 'c$i');
    }
    final layout = _layout(await _load(family, 'a'));
    _expectTidy(layout);
    expect(_words(layout.pages[3]), contains('Head Person (continued)'));
    final all = layout.pages.expand((p) => _texts(p)).map((t) => t.text);
    for (var i = 0; i < 90; i++) {
      expect(all.where((t) => t == 'Child Number $i').length, 2,
          reason: 'once in the family, once in the index');
    }
  });

  test('a hidden person keeps the tree label and is not indexed', () async {
    final family = smallFamily()
      ..person('r', 'गोप्य सदस्य', 'Private Member');
    final layout = _layout(await _load(family, 'g'));
    expect(_words(layout.pages[2]), contains('Private Member'));
    expect(_words(layout.pages.last), isNot(contains('Private Member')));
    // Living people are a name only; only those who died say so.
    expect(RegExp('In memory').allMatches(_words(layout.pages[2])).length, 2);
  });

  test('missing names fall back, never "Unknown" while one is known', () {
    final person = BookPerson(
        id: 'x', nameNe: 'हरि', nameEn: 'Unknown', deceased: false);
    expect(person.name(false), 'हरि');
  });

  test('a deep or large family is read in smaller parts', () async {
    final family = largeFamily();
    final api = BookApi(family)..answerLimit = 40;
    final graph =
        await BookLoader(api, pause: Duration.zero).load('p0');
    expect(graph.people.length, 150);
    expect(graph.truncated, isFalse);
    expect(api.asked.length, lessThanOrEqualTo(60));
    // Marriages at the edge of one answer are still found.
    final whole = await _load(family, 'p0');
    int couples(BookGraph g) =>
        g.people.values.fold<int>(0, (sum, p) => sum + p.spouseIds.length);
    expect(couples(graph), couples(whole));
  });

  test('a part folded in the middle of an answer is asked for, not left out',
      () async {
    final graph =
        await BookLoader(_FoldingApi(smallFamily()), pause: Duration.zero)
            .load('g');
    expect(graph.people.keys, containsAll(['g', 'gw', 'f', 'fw', 'm', 'r']));
    expect(graph.truncated, isFalse);
  });

  test('the limits are stated in the book, not silently passed', () async {
    final graph = await _load(largeFamily(), 'p0', maxPeople: 40);
    expect(graph.people.length, 40);
    expect(graph.truncated, isTrue);
    final layout = BookBuilder(
            graph,
            const BookInfo(
                nepali: false, madeOn: '', requestedPeopleLimit: 40),
            _measure)
        .build();
    expect(_words(layout.pages[1]), contains('at most 40 people'));

    final few = await _load(largeFamily(), 'p0',
        answerLimit: 12, maxRequests: 4);
    expect(few.truncated, isTrue);
    expect(few.people.values.any((p) => p.moreNotLoaded), isTrue);
    expect(_words(_layout(few).pages[2]), contains('not included'));
  });

  test('cancel stops asking, a busy server is asked once more', () async {
    final api = BookApi(largeFamily())..answerLimit = 30;
    var stop = false;
    await expectLater(
        BookLoader(api, pause: Duration.zero, cancelled: () => stop)
            .load('p0', onProgress: (_) => stop = true),
        throwsA(isA<BookCancelled>()));
    final asked = api.asked.length;
    expect(asked, lessThan(8));

    final busy = BookApi(smallFamily())..busyTimes = 1;
    final graph = await BookLoader(busy,
            pause: Duration.zero, busyWait: Duration.zero)
        .load('g');
    expect(graph.people.length, 6);

    final down = BookApi(smallFamily())..failWith = 500;
    await expectLater(BookLoader(down, pause: Duration.zero).load('g'),
        throwsA(isA<TreeLoadFailed>()));
    expect(down.asked.length, 1);
  });

  test('the book starts from the top of the father\'s line', () async {
    final family = smallFamily()
      ..person('mg', 'आमातर्फका बुबा', 'Mother Side Grandfather')
      ..born('mg', 'fw')
      ..born('fw', 'm');
    final starts =
        await BookLoader(BookApi(family), pause: Duration.zero).starts('m');
    expect(starts.first.id, 'g');
    expect(starts.map((s) => s.id), containsAll(['mg', 'm', 'f']));
    expect(starts.first.stepsUp, 2);
  });
}

/// Answers like a server that folds the grandchildren of a big family.
class _FoldingApi extends BookApi {
  _FoldingApi(super.family);

  @override
  Future<TreeNode> getTree(String id,
      {int ancestors = 2, int descendants = 2}) async {
    final node = await super
        .getTree(id, ancestors: ancestors, descendants: descendants);
    TreeNode copy(TreeNode n, List<TreeNode> children) => TreeNode(
        id: n.id,
        nameNepali: n.nameNepali,
        nameEnglish: n.nameEnglish,
        gender: n.gender,
        livingStatus: n.livingStatus,
        spouses: n.spouses,
        children: children,
        hasMoreDescendants: children.isEmpty && n.children.isNotEmpty,
        hiddenChildren: children.isEmpty ? n.children.length : 0);
    return copy(node, [for (final c in node.children) copy(c, const [])]);
  }
}
