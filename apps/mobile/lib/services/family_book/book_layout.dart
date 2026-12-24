import 'dart:math' as math;

import '../friendly_time.dart';
import 'book_graph.dart';

/// A4 in PDF points.
const bookPageWidth = 595.0, bookPageHeight = 842.0;

enum BookStyle {
  coverKicker,
  coverTitle,
  coverFamily,
  coverNote,
  pageTitle,
  section,
  familyName,
  body,
  meta,
  label,
  statNumber,
  indexLetter,
  indexName,
  footer,
}

enum BookAlign { left, center, right }

/// How tall [text] is when wrapped at [width].
typedef BookMeasure = double Function(
    String text, BookStyle style, double width);

sealed class BookElement {
  const BookElement(this.x, this.y, this.width, this.height);
  final double x, y, width, height;
}

class BookText extends BookElement {
  const BookText(
      super.x, super.y, super.width, super.height, this.text, this.style,
      {this.align = BookAlign.left});
  final String text;
  final BookStyle style;
  final BookAlign align;
}

enum BookShapeKind {
  card,
  tint,
  rule,
  goldRule,
  dots,
  diamond,
  arch,
  ribbon,
  sideRibbon,
  dot,
  tree
}

class BookShape extends BookElement {
  const BookShape(this.kind, super.x, super.y, super.width, super.height);
  final BookShapeKind kind;
}

class BookPage {
  final List<BookElement> elements = [];
}

class BookLayout {
  BookLayout(this.pages, this.personPage);
  final List<BookPage> pages;

  /// Where each person is read about: their own family, or else the family
  /// that lists them. Page numbers start at 1 on the cover.
  final Map<String, int> personPage;
}

/// The facts on the cover and summary.
class BookInfo {
  const BookInfo(
      {required this.nepali,
      required this.madeOn,
      this.branchName,
      this.requestedPeopleLimit = 600});
  final bool nepali;

  /// The made-on date, already written in BS and AD.
  final String madeOn;

  /// The family's name as the server gives it; nothing is made up when absent.
  final String? branchName;
  final int requestedPeopleLimit;
}

const _side = 48.0, _top = 62.0, _bottom = 782.0;
const _content = bookPageWidth - 2 * _side;
const _pad = 14.0, _gap = 10.0, _column = 76.0;
const _bodyStart = 3; // cover, then the summary page

class BookBuilder {
  BookBuilder(this.graph, this.info, this.measure);

  final BookGraph graph;
  final BookInfo info;
  final BookMeasure measure;

  late final Map<String, int> _depths = graph.depths();
  late final List<String> _order = graph.order();

  /// Who heads a family block. A couple who are both in the line share one.
  late final Map<String, String> _blockOf = () {
    final out = <String, String>{};
    for (final id in _order) {
      if (out.containsKey(id)) continue;
      final person = graph.people[id]!;
      if (person.hidden) continue;
      final alone = person.childIds.isEmpty &&
          person.spouseIds.isEmpty &&
          !person.moreNotLoaded;
      if (alone && id != graph.rootId) continue;
      out[id] = id;
      for (final spouse in person.spouseIds) {
        // Someone with other children keeps a family block of their own.
        if (graph.people[spouse]!.childIds.every(person.childIds.contains)) {
          out.putIfAbsent(spouse, () => id);
        }
      }
    }
    return out;
  }();

  bool _heads(String id) => _blockOf[id] == id;

  String _t(String ne, String en) => info.nepali ? ne : en;
  String _n(int value) => localDigits('$value', nepali: info.nepali);
  String _name(String id) => graph.people[id]!.name(info.nepali);
  String get _memory => _t('स्मृतिमा', 'In memory');

  int get _rootGeneration => graph.people[graph.rootId]?.generation ?? 1;
  String _generation(int depth) => _t('पुस्ता ${_n(depth + _rootGeneration)}',
      'Generation ${depth + _rootGeneration}');

  int get generationCount =>
      _depths.isEmpty ? 0 : _depths.values.reduce(math.max) + 1;

  late List<BookPage> _pages;
  late double _y;
  late Map<String, int> _personPage;
  final Map<int, int> _sectionPage = {};

  /// The generation that begins each page, for the running head.
  final Map<int, int> _pageDepth = {};

  int get _pageNumber => _pages.length + _bodyStart - 1;

  void _newPage() {
    _pages.add(BookPage());
    _y = _top;
  }

  void _add(BookElement element) => _pages.last.elements.add(element);

  double _text(double x, double y, double width, String text, BookStyle style,
      {BookAlign align = BookAlign.left, BookPage? page}) {
    final height = measure(text, style, width);
    (page ?? _pages.last)
        .elements
        .add(BookText(x, y, width, height, text, style, align: align));
    return height;
  }

  BookLayout build() {
    // The first pass finds each person's page, the second writes the references.
    // A reference has its own line, so it never moves anything.
    _personPage = {};
    _body();
    final found = Map<String, int>.of(_personPage);
    _personPage = Map.of(found);
    _body(known: found);
    final body = _pages;

    _pages = [];
    final index = _index(body.length, found);
    final contents = _contents(index.isEmpty ? null : _bodyStart + body.length);
    final pages = [_cover(), contents, ...body, ...index];
    for (var i = 1; i < pages.length; i++) {
      _furniture(pages[i], i + 1);
    }
    return BookLayout(pages, found);
  }

  String? _ref(String id, Map<String, int> pages) {
    final head = _blockOf[id];
    if (head == null) return null;
    final page = pages[head];
    final number = page == null ? '…' : _n(page);
    return _t('परिवार: पृष्ठ $number', 'Family: page $number');
  }

  String _personMeta(String id, Map<String, int>? known,
      {required bool withRef}) {
    final person = graph.people[id]!;
    return [
      if (person.deceased) _memory,
      if (withRef && _blockOf.containsKey(id)) _ref(id, known ?? const {})!,
      if (withRef && !_blockOf.containsKey(id) && person.moreNotLoaded)
        _t('थप सन्तान समावेश छैन', 'More family not included'),
    ].join('  ·  ');
  }

  void _body({Map<String, int>? known}) {
    _pages = [];
    _newPage();
    _sectionPage.clear();
    _pageDepth.clear();
    final listed = <String, int>{};
    for (var depth = 0; depth < generationCount; depth++) {
      final heads = [
        for (final id in _order)
          if (_heads(id) && _depths[id] == depth) id
      ];
      var first = true;
      for (final head in heads) {
        _family(head, depth, known, listed, heading: first);
        first = false;
      }
    }
    for (final entry in listed.entries) {
      _personPage.putIfAbsent(entry.key, () => entry.value);
    }
  }

  void _family(String id, int depth, Map<String, int>? known,
      Map<String, int> listed,
      {required bool heading}) {
    final person = graph.people[id]!;
    const inner = _content - 2 * _pad;
    const x = _side + _pad;

    // Each part is measured first, so a card never runs off the page.
    final rows = <(double, void Function(double y))>[];

    final spouses = person.spouseIds;
    for (var i = 0; i < spouses.length; i++) {
      final spouse = spouses[i];
      final name = _name(spouse);
      final meta = _personMeta(spouse, known, withRef: false);
      const width = inner - _column;
      final nameHeight = measure(name, BookStyle.body, width);
      final metaHeight =
          meta.isEmpty ? 0.0 : measure(meta, BookStyle.meta, width);
      rows.add((
        nameHeight + metaHeight + 3,
        (y) {
          if (i == 0) {
            _text(x, y + 1, _column - 6, _t('जीवनसाथी', 'Spouse'),
                BookStyle.label);
          }
          _text(x + _column, y, width, name, BookStyle.body);
          if (meta.isNotEmpty) {
            _text(x + _column, y + nameHeight, width, meta, BookStyle.meta);
          }
        }
      ));
    }

    final children = person.childIds;
    if (children.isNotEmpty) {
      final title = _t('सन्तान (${_n(children.length)})',
          'Children (${children.length})');
      final titleHeight = measure(title, BookStyle.label, inner);
      const width = (inner - _gap) / 2;
      const number = 22.0;
      for (var i = 0; i < children.length; i += 2) {
        var height = 0.0;
        final cells = <(String, String, String, double)>[];
        for (var j = i; j < math.min(i + 2, children.length); j++) {
          final child = children[j];
          final name = _name(child);
          final meta = _personMeta(child, known, withRef: true);
          final nameHeight = measure(name, BookStyle.body, width - number);
          final metaHeight = meta.isEmpty
              ? 0.0
              : measure(meta, BookStyle.meta, width - number);
          cells.add((child, name, meta, nameHeight));
          height = math.max(height, nameHeight + metaHeight);
        }
        final start = i;
        final head = i == 0 ? titleHeight + 2 : 0.0;
        rows.add((
          head + height + 4,
          (y) {
            if (head > 0) {
              _text(x, y, inner, title, BookStyle.label);
            }
            for (var c = 0; c < cells.length; c++) {
              final (child, name, meta, nameHeight) = cells[c];
              final left = x + c * (width + _gap);
              listed.putIfAbsent(child, () => _pageNumber);
              _text(left, y + head, number, '${_n(start + c + 1)}.',
                  BookStyle.meta);
              _text(left + number, y + head, width - number, name,
                  BookStyle.body);
              if (meta.isNotEmpty) {
                _text(left + number, y + head + nameHeight, width - number,
                    meta, BookStyle.meta);
              }
            }
          }
        ));
      }
    }

    if (person.moreNotLoaded) {
      final note = _t('इनको थप परिवार यस पुस्तकमा समावेश छैन।',
          'More of this family is not included in this book.');
      final height = measure(note, BookStyle.meta, inner);
      rows.add((height + 4, (y) => _text(x, y, inner, note, BookStyle.meta)));
    }

    final name = _name(id);
    final parents = [
      for (final parent in person.parentIds)
        if (graph.people.containsKey(parent) && !graph.people[parent]!.hidden)
          parent
    ];
    var meta = _personMeta(id, known, withRef: false);
    if (parents.isNotEmpty) {
      final parent = parents.first;
      final page = known?[_blockOf[parent]] ;
      final at = page == null ? '…' : _n(page);
      final line = _t('${_name(parent)}को सन्तान (पृष्ठ $at)',
          'Child of ${_name(parent)} (page $at)');
      meta = meta.isEmpty ? line : '$meta  ·  $line';
    }

    double headerHeight(String title, String sub) =>
        _pad +
        measure(title, BookStyle.familyName, inner) +
        (sub.isEmpty ? 0 : measure(sub, BookStyle.meta, inner)) +
        (rows.isEmpty ? 0 : 8);

    final section = _generation(depth);
    final sectionHeight =
        heading ? measure(section, BookStyle.section, _content) + 16 : 0.0;
    final firstRow = rows.isEmpty ? 0.0 : rows.first.$1;
    var header = headerHeight(name, meta);
    final needed = sectionHeight + header + firstRow + _pad;
    // A family that fits on one page is not split.
    final whole = sectionHeight +
        header +
        rows.fold(0.0, (sum, row) => sum + row.$1) +
        _pad;
    if (_y > _top &&
        (_y + needed > _bottom ||
            (_y + whole > _bottom && whole <= _bottom - _top))) {
      _newPage();
    }
    if (heading) {
      _sectionPage[depth] = _pageNumber;
      final height = _text(_side, _y, _content, section, BookStyle.section);
      _add(BookShape(BookShapeKind.goldRule, _side, _y + height + 4, _content, 1));
      _y += sectionHeight;
    }
    _personPage[id] = _pageNumber;
    _pageDepth.putIfAbsent(_pageNumber, () => depth);
    for (final spouse in spouses) {
      if (_blockOf[spouse] == id) _personPage[spouse] = _pageNumber;
    }

    var top = _y;
    var from = _pages.last.elements.length;
    void open(String title, String sub) {
      top = _y;
      from = _pages.last.elements.length;
      var y = _y + _pad - 4;
      y += _text(x, y, inner, title, BookStyle.familyName);
      if (sub.isNotEmpty) y += _text(x, y, inner, sub, BookStyle.meta);
      _y = y + (rows.isEmpty ? 0 : 8);
    }

    void close() {
      _y += _pad - 4;
      _pages.last.elements.insert(
          from, BookShape(BookShapeKind.card, _side, top, _content, _y - top));
      _y += 12;
    }

    open(name, meta);
    for (final (height, draw) in rows) {
      if (_y + height + _pad > _bottom) {
        close();
        _newPage();
        final again = _t('$name (बाँकी)', '$name (continued)');
        header = headerHeight(again, '');
        _pageDepth.putIfAbsent(_pageNumber, () => depth);
        open(again, '');
      }
      draw(_y);
      _y += height;
    }
    close();
  }

  BookPage _cover() {
    final page = BookPage();
    void add(BookElement e) => page.elements.add(e);
    add(const BookShape(BookShapeKind.ribbon, 24, 24, bookPageWidth - 48, 14));
    add(const BookShape(BookShapeKind.ribbon, 24, bookPageHeight - 38,
        bookPageWidth - 48, 14));
    add(const BookShape(
        BookShapeKind.sideRibbon, 24, 38, 14, bookPageHeight - 76));
    add(const BookShape(BookShapeKind.sideRibbon, bookPageWidth - 38, 38, 14,
        bookPageHeight - 76));
    add(const BookShape(BookShapeKind.arch, 82, 92, bookPageWidth - 164, 590));

    const x = 108.0, width = bookPageWidth - 216;
    var y = 232.0;
    double line(String text, BookStyle style) =>
        _text(x, y, width, text, style, align: BookAlign.center, page: page);
    y += line(_t('नेपाली वंशावली', 'Nepali Bansawali'), BookStyle.coverKicker) + 10;
    y += line(_t('वंशावली पुस्तक', 'Family Book'), BookStyle.coverTitle) + 20;
    add(BookShape(BookShapeKind.diamond, bookPageWidth / 2 - 40, y, 80, 14));
    y += 36;
    final branch = info.branchName?.trim() ?? '';
    if (branch.isNotEmpty) {
      y += line(branch, BookStyle.coverFamily) + 14;
    }
    final root = graph.people[graph.rootId];
    if (root != null) {
      y += line(
          _t('${root.name(true)}को वंश', 'The family of ${root.name(false)}'),
          branch.isEmpty ? BookStyle.coverFamily : BookStyle.coverNote);
    }
    add(const BookShape(
        BookShapeKind.tree, bookPageWidth / 2 - 90, 468, 180, 140));
    y = 626;
    line(
        _t('${_n(graph.people.length)} जना  ·  ${_n(generationCount)} पुस्ता',
            '${graph.people.length} people  ·  $generationCount generations'),
        BookStyle.coverKicker);
    y = 704;
    y += line(_t('तयार गरिएको मिति', 'Made on'), BookStyle.meta) + 2;
    y += line(info.madeOn, BookStyle.coverNote) + 6;
    y += line(
        _t('निजी: परिवारका सदस्यसँग मात्र बाँड्नुहोस्',
            'Private: share only with family'),
        BookStyle.meta);
    return page;
  }

  BookPage _contents(int? indexPage) {
    final page = BookPage();
    var y = _top;
    y += _text(_side, y, _content, _t('यस पुस्तकमा', 'In this book'),
            BookStyle.pageTitle,
            page: page) +
        18;

    const boxWidth = (_content - 12) / 2;
    final stats = [
      (_n(graph.people.length), _t('व्यक्ति', 'People')),
      (_n(generationCount), _t('पुस्ता', 'Generations')),
    ];
    var boxHeight = 0.0;
    for (var i = 0; i < stats.length; i++) {
      final left = _side + i * (boxWidth + 12);
      final number = measure(stats[i].$1, BookStyle.statNumber, boxWidth);
      final label = measure(stats[i].$2, BookStyle.body, boxWidth);
      boxHeight = number + label + 18;
      page.elements
          .add(BookShape(BookShapeKind.tint, left, y, boxWidth, boxHeight));
      _text(left, y + 8, boxWidth, stats[i].$1, BookStyle.statNumber,
          align: BookAlign.center, page: page);
      _text(left, y + 8 + number, boxWidth, stats[i].$2, BookStyle.body,
          align: BookAlign.center, page: page);
    }
    y += boxHeight + 18;

    final root = graph.people[graph.rootId];
    if (root != null) {
      y += _text(
              _side,
              y,
              _content,
              _t('सुरुवात: ${root.name(true)}',
                  'Starts from: ${root.name(false)}'),
              BookStyle.familyName,
              page: page) +
          20;
    }

    void entry(String title, int number) {
      final height = _text(_side, y, _content - 60, title, BookStyle.body,
          page: page);
      _text(_side + _content - 60, y, 60, _n(number), BookStyle.body,
          align: BookAlign.right, page: page);
      page.elements.add(
          BookShape(BookShapeKind.dots, _side, y + height + 3, _content, 1));
      y += height + 9;
    }

    for (final section in _sectionPage.entries) {
      entry(_generation(section.key), section.value);
    }
    if (indexPage != null) entry(_t('नामको सूची', 'Index of names'), indexPage);

    final notes = [
      _t('यस पुस्तकमा तपाईंले एपमा देख्न पाउने व्यक्ति मात्र छन्।',
          'This book holds only the people you can see in the app.'),
      _t('नाम मात्र देखाइएको छ; मिति र सम्पर्क विवरण राखिएको छैन।',
          'Names only: no dates or contact details are printed.'),
      if (graph.truncated)
        _t(
            'परिवार ठूलो भएकाले सबै व्यक्ति समावेश हुन सकेनन्। एक पुस्तकमा बढीमा ${_n(info.requestedPeopleLimit)} जना अट्छन्।',
            'This family is too large to include everyone. One book holds at most ${info.requestedPeopleLimit} people.'),
    ];
    y += 14;
    for (final note in notes) {
      page.elements.add(
          BookShape(BookShapeKind.dot, _side, y + 6, 4, 4));
      y += _text(_side + 12, y, _content - 12, note, BookStyle.meta,
              page: page) +
          5;
    }
    return page;
  }

  List<BookPage> _index(int bodyPages, Map<String, int> found) {
    // One line for a name, with every page it is read about.
    final names = <String, Set<int>>{};
    for (final person in graph.people.values) {
      if (person.hidden || !found.containsKey(person.id)) continue;
      (names[person.name(info.nepali)] ??= {}).add(found[person.id]!);
    }
    final entries = [
      for (final entry in names.entries)
        (entry.key, (entry.value.toList()..sort()).map(_n).join(', '))
    ]..sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
    if (entries.isEmpty) return const [];

    const gutter = 24.0, width = (_content - gutter) / 2, number = 94.0;
    final pages = <BookPage>[];
    var column = 1;
    var y = _bottom;
    var start = _top;
    var letter = '';

    void next() {
      if (column == 0 && pages.isNotEmpty) {
        column = 1;
      } else {
        column = 0;
        final page = BookPage();
        pages.add(page);
        start = _top;
        if (pages.length == 1) {
          start += _text(_side, _top, _content,
                  _t('नामको सूची', 'Index of names'), BookStyle.pageTitle,
                  page: page) +
              14;
        }
      }
      y = start;
    }

    for (final (name, numbers) in entries) {
      final first = String.fromCharCode(name.runes.first).toUpperCase();
      final height = math.max(
          measure(name, BookStyle.indexName, width - number),
          measure(numbers, BookStyle.indexName, number));
      final head = first == letter
          ? 0.0
          : measure(first, BookStyle.indexLetter, width) + 6;
      final fresh = y + head + height > _bottom;
      if (fresh) next();
      final x = _side + column * (width + gutter);
      // A new column repeats the letter, so the reader knows where they are.
      if (first != letter || fresh) {
        if (y > start) y += 6;
        y += _text(x, y, width, first, BookStyle.indexLetter,
            page: pages.last);
        letter = first;
      }
      _text(x, y, width - number, name, BookStyle.indexName, page: pages.last);
      _text(x + width - number, y, number, numbers, BookStyle.indexName,
          align: BookAlign.right, page: pages.last);
      y += height + 2;
    }
    return pages;
  }

  /// The running head and page number.
  void _furniture(BookPage page, int number) {
    final root = graph.people[graph.rootId];
    final branch = info.branchName?.trim() ?? '';
    final head = [
      _t('वंशावली पुस्तक', 'Family Book'),
      if (branch.isNotEmpty)
        branch
      else if (root != null)
        root.name(info.nepali),
      if (_pageDepth[number] != null) _generation(_pageDepth[number]!),
    ].join('  ·  ');
    _text(_side, 26, _content, head, BookStyle.footer,
        align: BookAlign.center, page: page);
    page.elements
        .add(const BookShape(BookShapeKind.rule, _side, 46, _content, 1));
    page.elements
        .add(const BookShape(BookShapeKind.rule, _side, 796, _content, 1));
    _text(_side, 804, _content, _n(number), BookStyle.footer,
        align: BookAlign.center, page: page);
  }
}
