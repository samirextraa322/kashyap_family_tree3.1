import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/bs_calendar.dart';
import '../services/calendar_time.dart';
import '../services/family_book/book_files.dart';
import '../services/family_book/book_graph.dart';
import '../services/family_book/book_layout.dart';
import '../services/family_book/book_loader.dart';
import '../services/family_book/image_pdf.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/family_book_painter.dart';
import '../widgets/look/app_icon.dart';

enum _Stage { loading, ready, error }

enum _Output { save, share }

/// Makes the family book: reads the family, shows the pages, then saves or
/// shares one PDF. Nothing leaves the phone until the member chooses.
class FamilyBookScreen extends StatefulWidget {
  const FamilyBookScreen(
      {super.key,
      required this.apiService,
      required this.focusId,
      this.files = const BookFiles(),
      this.renderPage,
      this.loaderPause = const Duration(milliseconds: 250),
      this.now});

  final GenealogyApiService apiService;

  /// The person the tree was showing.
  final String focusId;
  final BookFiles files;

  /// For tests: draws a page smaller, or not at all.
  final Future<(Uint8List, int, int)> Function(BookPage page)? renderPage;
  final Duration loaderPause;
  final DateTime? now;

  @override
  State<FamilyBookScreen> createState() => _FamilyBookScreenState();
}

class _FamilyBookScreenState extends State<FamilyBookScreen> {
  late final int _session = widget.apiService.pushSessionGeneration;
  final _pages = PageController(viewportFraction: .86);

  _Stage _stage = _Stage.loading;
  List<BookStart> _starts = const [];
  BookStart? _start;
  BookGraph? _graph;
  BookLayout? _layout;
  String? _branch;
  int _found = 0, _page = 0, _run = 0;

  /// The page being written, while a file is made.
  int? _writing;
  String? _message;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    widget.apiService.sessionChanges.addListener(_sessionMoved);
    _load();
  }

  @override
  void dispose() {
    widget.apiService.sessionChanges.removeListener(_sessionMoved);
    _run++;
    _pages.dispose();
    super.dispose();
  }

  bool get _sessionChanged =>
      _session != widget.apiService.pushSessionGeneration;

  /// Names leave the screen as soon as the sign-in changes.
  void _sessionMoved() {
    if (mounted && _sessionChanged) setState(() => _run++);
  }

  bool _stopped(int run) => !mounted || run != _run || _sessionChanged;

  Future<void> _load({BookStart? start}) async {
    final run = ++_run;
    setState(() {
      _stage = _Stage.loading;
      _found = 0;
      _message = null;
      _failed = false;
    });
    try {
      final loader = BookLoader(widget.apiService,
          pause: widget.loaderPause, cancelled: () => _stopped(run));
      final starts = _starts.isEmpty
          ? await loader.starts(widget.focusId)
          : _starts;
      final chosen = start ?? starts.first;
      final graph = await loader.load(chosen.id, onProgress: (count) {
        if (!_stopped(run)) setState(() => _found = count);
      });
      final branch = await _branchName(chosen.id);
      if (_stopped(run)) return;
      setState(() {
        _starts = starts;
        _start = chosen;
        _graph = graph;
        _branch = branch;
        _layout = null;
        _page = 0;
        _stage = _Stage.ready;
      });
    } on BookCancelled {
      if (mounted && _sessionChanged) setState(() => _stage = _Stage.error);
    } catch (_) {
      if (!mounted || run != _run) return;
      setState(() => _stage = _Stage.error);
    }
  }

  /// The name the server gives this person's branch, or none.
  Future<String?> _branchName(String personId) async {
    try {
      final person = await widget.apiService.getPerson(personId);
      if (person.branchId == null || !mounted) return null;
      final branches = await widget.apiService.requestJson('/genealogy/branches');
      if (!mounted) return null;
      for (final branch in branches as List) {
        if (branch['id'] != person.branchId) continue;
        final name =
            branch[context.usesNepali ? 'nameNepali' : 'nameEnglish'];
        if (name is String && name.trim().isNotEmpty) return name.trim();
      }
    } catch (_) {
      // The cover simply has no branch line.
    }
    return null;
  }

  String _madeOn(BuildContext context) {
    final wall = nepalWallClock(widget.now ?? DateTime.now());
    final ad = friendlyDate(wall, nepali: context.usesNepali);
    final bs = BsDay.fromAd(wall);
    if (bs == null) return ad;
    // The same way round as everywhere else in the app.
    return '${context.bsDate(bs)} ($ad)';
  }

  BookLayout _makeLayout(BuildContext context) => BookBuilder(
          _graph!,
          BookInfo(
              nepali: context.usesNepali,
              madeOn: _madeOn(context),
              branchName: _branch),
          measureBookText)
      .build();

  Future<(Uint8List, int, int)> _render(BookPage page) async =>
      widget.renderPage?.call(page) ??
      Future.value(
          (await renderBookPage(page), bookPixelWidth, bookPixelHeight));

  Future<void> _make(_Output output) async {
    final layout = _layout;
    if (layout == null || _writing != null || _sessionChanged) return;
    final run = ++_run;
    final copy = context.launchText;
    final chooser = copy(ne: 'वंशावली पुस्तक पठाउनुहोस्', en: 'Share family book');
    final fileName = copy(ne: 'वंशावली-पुस्तक.pdf', en: 'family-book.pdf');
    setState(() {
      _writing = 0;
      _message = null;
      _failed = false;
    });
    String? path;
    ImagePdfWriter? writer;
    var shared = false;
    try {
      path = await widget.files.newFile();
      if (_stopped(run)) return;
      writer = ImagePdfWriter(File(path));
      for (var i = 0; i < layout.pages.length; i++) {
        setState(() => _writing = i + 1);
        // Lets the progress and the cancel button be drawn between pages.
        await Future<void>.delayed(const Duration(milliseconds: 16));
        if (_stopped(run)) return;
        final (pixels, width, height) = await _render(layout.pages[i]);
        if (_stopped(run)) return;
        await writer.addPage(pixels, width, height);
        if (_stopped(run)) return;
      }
      writer.finish();
      if (output == _Output.share) {
        await widget.files.share(path, chooser);
        // The receiving app reads it later; the next book clears it.
        shared = true;
      } else {
        final saved = await widget.files.save(path, fileName);
        if (saved && mounted && run == _run) {
          setState(() => _message =
              copy(ne: 'पुस्तक सुरक्षित भयो।', en: 'Your book is saved.'));
        }
      }
    } catch (_) {
      if (mounted && run == _run) {
        setState(() {
          _failed = true;
          _message = copy(
              ne: 'पुस्तक बनाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
              en: 'Could not make the book. Please try again.');
        });
      }
    } finally {
      writer?.close();
      if (path != null && !shared) await widget.files.discard(path);
      if (mounted && run == _run) setState(() => _writing = null);
    }
  }

  Future<void> _chooseStart() async {
    final nepali = context.usesNepali;
    final chosen = await showModalBottomSheet<BookStart>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => ListView(shrinkWrap: true, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
              context.launchText(
                  ne: 'पुस्तक कसबाट सुरु गर्ने?',
                  en: 'Who should the book start from?'),
              style: Theme.of(sheet).textTheme.titleLarge),
        ),
        for (final start in _starts)
          ListTile(
            key: ValueKey('book-start-${start.id}'),
            leading: const AppIcon(AppGlyph.user),
            title: Text(_startName(start, nepali)),
            subtitle: Text(_height(start)),
            trailing:
                start.id == _start?.id ? const AppIcon(AppGlyph.check) : null,
            onTap: () => Navigator.pop(sheet, start),
          ),
      ]),
    );
    if (chosen != null && chosen.id != _start?.id && mounted) {
      await _load(start: chosen);
    }
  }

  String _startName(BookStart start, bool nepali) => BookPerson(
          id: start.id,
          nameNe: start.nameNe,
          nameEn: start.nameEn,
          deceased: false)
      .name(nepali);

  String _height(BookStart start) => start.stepsUp == 0
      ? context.launchText(
          ne: 'वंशवृक्षमा हेरिरहेको व्यक्ति',
          en: 'The person you were looking at')
      : context.launchText(
          ne: '${context.bsNumber(start.stepsUp)} पुस्ता माथि',
          en: start.stepsUp == 1
              ? '1 generation above'
              : '${start.stepsUp} generations above');

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
          title: Text(copy(ne: 'वंशावली पुस्तक', en: 'Family Book'),
              maxLines: 2)),
      body: SafeArea(
        child: _sessionChanged
            ? _centre(copy(
                ne: 'तपाईंको साइन इन बदलियो। वंशवृक्ष फेरि खोल्नुहोस्।',
                en: 'Your sign-in changed. Open the tree again.'))
            : switch (_stage) {
                _Stage.loading => _loading(),
                _Stage.error => _centre(
                    copy(
                        ne: 'परिवार पढ्न सकिएन। इन्टरनेट जाँचेर फेरि प्रयास गर्नुहोस्।',
                        en: 'Could not read your family. Check the internet and try again.'),
                    action: FilledButton(
                        onPressed: () => _load(start: _start),
                        child: Text(
                            copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')))),
                _Stage.ready => _graph!.people.length < 2
                    ? _centre(
                        copy(
                            ne: 'पुस्तक बनाउन पहिले वंशवृक्षमा परिवारका सदस्य थप्नुहोस्।',
                            en: 'Add family members to the tree first, then make a book.'),
                        action: _starts.length > 1
                            ? TextButton(
                                onPressed: _chooseStart,
                                child: Text(
                                    copy(
                                        ne: 'अर्को व्यक्तिबाट सुरु गर्नुहोस्',
                                        en: 'Start from someone else'),
                                    textAlign: TextAlign.center))
                            : null)
                    : _ready(),
              },
      ),
    );
  }

  Widget _centre(String text, {Widget? action, Widget? above}) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (above != null) ...[above, const SizedBox(height: 20)],
            Text(text, textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 16), action],
          ]),
        ),
      );

  Widget _loading() {
    final copy = context.launchText;
    return _centre(
      _found == 0
          ? copy(ne: 'तपाईंको परिवार पढ्दै…', en: 'Reading your family…')
          : copy(
              ne: 'तपाईंको परिवार पढ्दै… ${context.bsNumber(_found)} जना भेटिए',
              en: 'Reading your family… $_found people found'),
      action: TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
    );
  }

  Future<void> _enlargePage() async {
    final page = _layout!.pages[_page];
    final copy = context.launchText;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: Text(copy(ne: 'पृष्ठ', en: 'Book page')),
          ),
          body: ListenableBuilder(
            listenable: widget.apiService.sessionChanges,
            builder: (context, _) => _sessionChanged
                ? _centre(
                    copy(
                      ne: 'तपाईंको साइन इन बदलियो। वंशवृक्ष फेरि खोल्नुहोस्।',
                      en: 'Your sign-in changed. Open the tree again.',
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, bounds) => InteractiveViewer(
                      key: const ValueKey('book-page-zoom'),
                      maxScale: 6,
                      child: Center(
                        child: SizedBox(
                          width: bounds.maxWidth,
                          height:
                              bounds.maxWidth * bookPageHeight / bookPageWidth,
                          child: BookPagePreview(page),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _ready() {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    final layout = _layout ??= _makeLayout(context);
    final count = layout.pages.length;
    final writing = _writing;
    final size = MediaQuery.sizeOf(context);
    final previewHeight =
        (size.width * .86 * bookPageHeight / bookPageWidth)
            .clamp(200.0, (size.height * .55).clamp(200.0, 900.0));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      children: [
        // The button moves under the name when the words are large.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              copy(
                  ne: 'सुरुवात: ${_startName(_start!, true)}',
                  en: 'Starts from: ${_startName(_start!, false)}'),
              style: text.titleMedium,
            ),
            if (_starts.length > 1)
              TextButton(
                key: const ValueKey('book-change-start'),
                style: TextButton.styleFrom(
                    foregroundColor: context.colors.text),
                onPressed: writing == null ? _chooseStart : null,
                child: Text(copy(ne: 'बदल्नुहोस्', en: 'Change')),
              ),
          ],
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: previewHeight,
          child: PageView.builder(
            key: const ValueKey('book-preview'),
            controller: _pages,
            itemCount: count,
            onPageChanged: (page) => setState(() => _page = page),
            itemBuilder: (_, index) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Center(
                child: Semantics(
                  image: true,
                  label: copy(
                      ne: 'पुस्तकको पृष्ठ ${context.bsNumber(index + 1)}',
                      en: 'Book page ${index + 1}'),
                  child: AspectRatio(
                    aspectRatio: bookPageWidth / bookPageHeight,
                    child: DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                          border: Border.all(color: context.colors.outline)),
                      child: ExcludeSemantics(
                          child: BookPagePreview(layout.pages[index])),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          copy(
              ne: 'पृष्ठ ${context.bsNumber(_page + 1)} / ${context.bsNumber(count)}',
              en: 'Page ${_page + 1} of $count'),
          textAlign: TextAlign.center,
          style: text.bodySmall,
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            TextButton(
              key: const ValueKey('book-previous-page'),
              style: TextButton.styleFrom(
                  foregroundColor: context.colors.text),
              onPressed: writing == null && _page > 0
                  ? () => _pages.jumpToPage(_page - 1)
                  : null,
              child: Text(copy(ne: 'अघिल्लो पृष्ठ', en: 'Previous page')),
            ),
            TextButton(
              key: const ValueKey('book-next-page'),
              style: TextButton.styleFrom(
                  foregroundColor: context.colors.text),
              onPressed: writing == null && _page + 1 < count
                  ? () => _pages.jumpToPage(_page + 1)
                  : null,
              child: Text(copy(ne: 'अर्को पृष्ठ', en: 'Next page')),
            ),
            TextButton(
              key: const ValueKey('book-enlarge-page'),
              style: TextButton.styleFrom(
                  foregroundColor: context.colors.text),
              onPressed: writing == null ? _enlargePage : null,
              child:
                  Text(copy(ne: 'पृष्ठ ठूलो पार्नुहोस्', en: 'Enlarge page')),
            ),
          ],
        ),
        if (_graph!.truncated) ...[
          const SizedBox(height: 12),
          _note(copy(
              ne: 'परिवार ठूलो भएकाले सबै व्यक्ति यस पुस्तकमा छैनन्। एक पुस्तकमा बढीमा ${context.bsNumber(_graph!.maxPeople)} जना अट्छन्।',
              en: 'This family is too large to include everyone. One book holds at most ${_graph!.maxPeople} people.')),
        ],
        const SizedBox(height: 12),
        _note(copy(
            ne: 'यस फाइलमा परिवारका नाम छन्। परिवारका सदस्यसँग मात्र बाँड्नुहोस्।',
            en: 'This file contains family names. Share it only with family.')),
        if (_message != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(_message!,
                key: ValueKey(_failed ? 'book-failed' : 'book-saved'),
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(
                    color:
                        _failed ? context.colors.accent : context.colors.green)),
          ),
        ],
        const SizedBox(height: 16),
        if (writing != null) ...[
          const SizedBox(height: 8),
          Text(
            copy(
                ne: 'पृष्ठ ${context.bsNumber(writing)} / ${context.bsNumber(count)} बनाउँदै…',
                en: 'Making page $writing of $count…'),
            textAlign: TextAlign.center,
          ),
          TextButton(
            key: const ValueKey('book-cancel'),
            onPressed: () => setState(() {
              _run++;
              _writing = null;
            }),
            child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')),
          ),
        ] else ...[
          FilledButton.icon(
            key: const ValueKey('book-save'),
            onPressed: () => _make(_Output.save),
            icon: const AppIcon(AppGlyph.download),
            label:
                Text(copy(
                    ne: 'किताब सुरक्षित गर्नुहोस् (PDF)', en: 'Save PDF')),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('book-share'),
            onPressed: () => _make(_Output.share),
            icon: const AppIcon(AppGlyph.share, size: 20),
            label: Text(copy(ne: 'पठाउनुहोस्', en: 'Share')),
          ),
        ],
      ],
    );
  }

  Widget _note(String text) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: context.colors.marigoldSoft,
            borderRadius: BorderRadius.circular(16)),
        child: Text(text, style: TextStyle(color: context.colors.marigoldInk)),
      );
}
