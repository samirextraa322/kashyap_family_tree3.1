import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/article_writing.dart';
import '../services/calendar_time.dart';
import '../services/elder_answers.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/our_roots.dart';
import '../services/voice_audio.dart';
import '../services/voice_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/article_photo.dart';
import '../widgets/elder_stories.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/arch_frame.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/stale_notice.dart';
import 'cultural_content_screen.dart';
import 'home/home_feed_cards.dart' show HomeCultureArticleSheet;
import 'home/home_feed_models.dart' show CultureArticle;
import 'our_roots_editor.dart';
import 'person_search_screen.dart';
import 'read_only_tree_screen.dart';
import 'write_article_screen.dart';

/// "Our roots": the viewer's own line, what their family knows about itself,
/// and short articles to learn from. Never hidden, also when all is empty.
class OurRootsScreen extends StatefulWidget {
  const OurRootsScreen(
      {super.key, required this.api, this.voiceAudio, this.learnFirst = false});

  final GenealogyApiService api;
  final VoiceAudio? voiceAudio;

  /// Opened for an article, so the articles come before the family's own line.
  final bool learnFirst;

  static Future<void> open(BuildContext context, GenealogyApiService api) =>
      Navigator.push(context,
          MaterialPageRoute<void>(builder: (_) => OurRootsScreen(api: api)));

  @override
  State<OurRootsScreen> createState() => _OurRootsScreenState();
}

/// The quiet way in from Home.
class OurRootsCard extends StatelessWidget {
  const OurRootsCard({super.key, required this.api});

  final GenealogyApiService api;

  static const picture = 'assets/heritage/village.webp';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final card = theme.cardTheme.color ?? colors.stone;
    final large = MediaQuery.textScalerOf(context).scale(16) > 21;
    final words = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(context.launchText(ne: 'हाम्रो वंश', en: 'Our roots'),
              style: theme.textTheme.titleLarge),
          Text(
              context.launchText(
                  ne: 'पुर्ख्यौली थलो, इतिहास र परिवारका चलन',
                  en: 'Places of origin, history and family customs'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colors.text)),
        ]);
    final onward = Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: card, shape: BoxShape.circle),
        child: AppIcon(AppGlyph.next, size: 18, color: colors.text));
    // Kept bright in the dark too: the village has to be seen.
    Widget village({double? height}) => ExcludeSemantics(
        child: LayoutBuilder(
            builder: (context, box) => Image.asset(picture,
                height: height,
                width: box.maxWidth,
                fit: BoxFit.cover,
                alignment: const Alignment(.6, .2),
                cacheWidth: (box.maxWidth *
                        MediaQuery.devicePixelRatioOf(context))
                    .round()
                    .clamp(1, 1080))));
    return SoftCard(
        key: const Key('home-our-roots'),
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            onTap: () => OurRootsScreen.open(context, api),
            // Large words take the whole width, under the picture.
            child: large
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                        village(height: 96),
                        Padding(
                            padding: const EdgeInsets.all(16), child: words),
                      ])
                : Stack(children: [
                    Positioned.fill(child: village()),
                    Positioned.fill(
                        child: DecoratedBox(
                            decoration: BoxDecoration(
                                gradient: LinearGradient(colors: [
                      card,
                      card,
                      card.withValues(alpha: 0),
                    ], stops: const [
                      0,
                      .5,
                      .76
                    ])))),
                    ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 100),
                        child: Padding(
                            padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
                            child: Row(children: [
                              // The words stay on the plain part of the card.
                              Expanded(flex: 58, child: words),
                              const Spacer(flex: 30),
                              onward,
                            ]))),
                  ])));
  }
}

class _OurRootsScreenState extends State<OurRootsScreen> {
  late final int _session = widget.api.pushSessionGeneration;
  late final VoiceController _voice =
      VoiceController(widget.voiceAudio ?? NativeVoiceAudio());
  OurRoots? _roots;
  DateTime? _staleAt;
  Object? _error;
  List<CultureArticle>? _articles;
  bool _articlesFailed = false;
  Map<RootsTopic, List<ElderAnswer>> _elders = const {};
  List<MyArticle> _mine = const [];
  bool _hasDraft = false;
  final Set<RootsTopic> _allShown = {};

  /// The rest is one tap away, in the list of all articles.
  static const _learnRows = 12;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    widget.api.sessionChanges.addListener(_onSession);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_onSession);
    _voice.dispose();
    super.dispose();
  }

  void _onSession() {
    if (!mounted || _current) return;
    unawaited(_voice.stopPlayback());
    setState(() {
      _roots = null;
      _staleAt = null;
      _articles = null;
      _elders = const {};
      _mine = const [];
      _hasDraft = false;
    });
  }

  Future<void> _load() =>
      Future.wait([_loadRoots(), _loadArticles(), _loadElders()]);

  Future<void> _loadRoots() async {
    final cache = widget.api.lastSeen;
    if (_roots == null) {
      final saved = await cache.get(ourRootsPath);
      if (!_current) return;
      if (saved != null && _roots == null) {
        try {
          final roots = OurRoots.parse(saved.value);
          setState(() => _roots = roots);
        } catch (_) {
          // An old copy that no longer reads: wait for the server.
        }
      }
    }
    try {
      final raw = await widget.api.requestJson(ourRootsPath);
      final roots = OurRoots.parse(raw);
      if (!_current) return;
      setState(() {
        _roots = roots;
        _staleAt = null;
        _error = null;
      });
      unawaited(cache.put(ourRootsPath, raw));
      if (roots.canWriteArticles) await _loadMine();
    } catch (error) {
      final status = failureStatus(error);
      final refused = status == 401 || status == 403 || status == 404;
      final saved = refused ? null : await cache.get(ourRootsPath);
      if (!_current) return;
      setState(() {
        if (refused) _roots = null;
        _staleAt = _roots == null ? null : saved?.at;
        _error = error;
      });
    }
  }

  /// What this writer sent that is not published yet.
  Future<void> _loadMine() async {
    final kept = await widget.api.articleDrafts.get(null);
    if (_current) setState(() => _hasDraft = kept != null);
    try {
      final mine = await fetchMyArticles(widget.api);
      if (_current) setState(() => _mine = mine);
    } catch (_) {
      // The page stands without them.
    }
  }

  Future<void> _writeArticle({MyArticle? old}) async {
    final sent = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => WriteArticleScreen(api: widget.api, old: old)));
    if (!mounted || !_current) return;
    if (sent == true) {
      _say(context.launchText(
          ne: 'पठाइयो। अर्को एक जनाले जाँचेपछि तपाईंको परिवारका सबै जनाले पढ्न सक्छन्।',
          en: 'Sent. Everyone in your family can read it once another person has checked it.'));
    }
    await _loadMine();
  }

  Future<void> _loadArticles() async {
    try {
      final articles =
          learnArticles(await widget.api.requestJson(publishedArticlesPath));
      if (_current) {
        setState(() {
          _articles = articles;
          _articlesFailed = false;
        });
      }
    } catch (_) {
      // Without a signal the last list still reads; Home keeps the same copy.
      final saved = _articles == null
          ? await widget.api.lastSeen.get(publishedArticlesPath)
          : null;
      if (!_current) return;
      setState(() {
        if (saved != null) _articles = learnArticles(saved.value);
        _articlesFailed = _articles == null;
      });
    }
  }

  Future<void> _loadElders() async {
    try {
      final elders = await fetchElderTopics(widget.api);
      if (_current) setState(() => _elders = elders);
    } catch (_) {
      // Someone not in the tree has none; otherwise the texts still stand.
    }
  }

  void _say(String words) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(words)));

  Future<void> _write(RootsTopic topic, {RootsText? old}) async {
    final vansha = _roots?.vansha;
    if (vansha == null) return;
    final sent = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => RootsTextEditor(
                api: widget.api, topic: topic, vansha: vansha, old: old)));
    if (!mounted || sent != true || !_current) return;
    _say(context.launchText(
        ne: 'पठाइयो। जाँच भएपछि परिवारले पढ्न सक्छ।',
        en: 'Sent. Your family can read it once it is checked.'));
    await _loadRoots();
  }

  /// [seen] is false for words the family was never shown.
  Future<void> _takeBack(RootsText text, {bool seen = true}) async {
    final copy = context.launchText;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(copy(ne: 'फिर्ता लिने?', en: 'Take this back?')),
        content: Text(seen
            ? copy(
                ne: 'यो कुरा यस पानाबाट हट्छ। परिवारका अरूले पनि देख्दैनन्।',
                en: 'It goes away from this page, for everyone in the family.')
            : copy(
                ne: 'यो तपाईं र जाँच्नेले मात्र देख्नुभएको छ। अब यो हट्छ।',
                en: 'Only you and the checkers have seen this. It will be removed.')),
        actions: [
          TextButton(style: context.refusal, 
              onPressed: () => Navigator.pop(context, false),
              child: Text(copy(ne: 'राख्नुहोस्', en: 'Keep it'))),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Take back'))),
        ],
      ),
    );
    if (yes != true || !_current) return;
    try {
      await withdrawRootsText(widget.api, text.id);
    } catch (error) {
      if (mounted && _current) {
        _say(friendlyError(error, nepali: context.usesNepali));
      }
    }
    if (_current) await _loadRoots();
  }

  Future<void> _askGotra(Vansha vansha) async {
    final sent = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => GotraRequestSheet(api: widget.api, vansha: vansha));
    if (!mounted || sent != true || !_current) return;
    _say(context.launchText(
        ne: 'पठाइयो। अर्को एक जनाले हेर्नुहुन्छ।',
        en: 'Sent. Another person will check it.'));
    await _loadRoots();
  }

  void _openTree(Vansha vansha) => Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => ReadOnlyTreeScreen(
              rootPersonId: vansha.personId,
              apiService: widget.api,
              myPersonId: vansha.personId)));

  void _openStories() => Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => CulturalContentScreen(apiService: widget.api)));

  void _read(CultureArticle article) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => HomeCultureArticleSheet(
          api: widget.api,
          article: article,
          onSeeAllCulture: _openStories));

  String _number(int value) =>
      localDigits('$value', nepali: context.usesNepali);

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final roots = _roots;
    final vansha = roots?.vansha;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'हाम्रो वंश', en: 'Our roots')),
      ),
      body: PullToRefresh(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding:
              pageInsets(context, const EdgeInsets.fromLTRB(20, 12, 20, 32)),
          children: [
            if (_staleAt != null) ...[
              StaleNotice(
                  retryKey: 'our-roots',
                  savedAt: _staleAt!,
                  onRetry: _loadRoots),
              const SizedBox(height: 12),
            ],
            const Center(
              child: ExcludeSemantics(
                child: ArchFrame(
                  width: 148,
                  height: 172,
                  child: Image(
                      image: AssetImage('assets/heritage/temple.jpg'),
                      width: 148,
                      height: 172,
                      fit: BoxFit.cover),
                ),
              ),
            ),
            const SizedBox(height: 20),
            if (widget.learnFirst) ...[
              _learn(context),
              const SizedBox(height: 40),
            ],
            if (vansha != null)
              ..._myVansha(context, vansha)
            else if (roots != null) ...[
              _words(copy(
                  ne: 'वंशवृक्षमा जोडिएपछि तपाईंको शाखा, गोत्र (चलेको भए) र परिवारले लेखेका कुरा यहाँ देखिन्छन्।',
                  en: 'Once you are in the family tree, your branch, gotra (if your family uses one) and what your family wrote appear here.')),
              const SizedBox(height: 16),
              Center(
                child: FilledButton(
                  key: const Key('roots-find-place'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => PersonSearchScreen(
                        apiService: widget.api,
                        findFamilyOnOpen: true,
                        canFindFamily: true,
                      ),
                    ),
                  ),
                  child: Text(
                    copy(
                      ne: 'वंशवृक्षमा मेरो ठाउँ खोज्नुहोस्',
                      en: 'Find my place in the tree',
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ]
            else if (_error != null) ...[
              _words(friendlyError(_error!, nepali: context.usesNepali)),
              Center(
                child: TextButton(style: context.redWords, 
                    onPressed: _load,
                    child:
                        Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
              ),
            ] else
              const LoadingRows(count: 2),
            const SizedBox(height: 40),
            if (vansha != null && roots!.topics.any(_written)) ...[
              _heading(
                  copy(ne: 'हाम्रो परिवारलाई थाहा भएको', en: 'What our family knows')),
              for (final topic in roots.topics.where(_written))
                _topic(context, topic, roots.canWrite),
              const SizedBox(height: 28),
            ],
            if (!widget.learnFirst) _learn(context),
            if (vansha != null && !roots!.topics.every(_written)) ...[
              const SizedBox(height: 28),
              _unwritten(context,
                  roots.topics.where((t) => !_written(t)).toList(),
                  roots.canWrite),
            ],
          ],
        ),
      ),
    );
  }

  Widget _words(String words) => Text(words,
      textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge);

  Widget _heading(String words) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Semantics(
            header: true,
            child: Text(words, style: Theme.of(context).textTheme.titleLarge)),
      );

  List<Widget> _myVansha(BuildContext context, Vansha vansha) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final nepali = context.usesNepali;
    final muted = theme.bodyMedium?.copyWith(color: context.colors.muted);
    final gotra = vansha.gotra;
    final branch = vansha.branch(nepali: nepali);
    final first = vansha.forefather(nepali: nepali);
    final back = vansha.generationsBack;
    final recorded = vansha.recordedGeneration;
    return [
      MergeSemantics(
        child: Column(children: [
          Text(
              gotra == null
                  ? copy(ne: 'गोत्र (ऐच्छिक)', en: 'Gotra (optional)')
                  : copy(ne: 'मेरो गोत्र', en: 'My gotra'),
              textAlign: TextAlign.center,
              style: muted),
          Text(gotra ?? copy(ne: 'लेखिएको छैन', en: 'Not added'),
              key: const Key('roots-gotra'),
              textAlign: TextAlign.center,
              style: theme.headlineMedium?.copyWith(
                  color: gotra == null ? null : context.colors.accent)),
          if (branch != null)
            // "Kaski Branch" says what it is; no "Branch:" before it.
            Text(
                RegExp('branch|शाखा', caseSensitive: false).hasMatch(branch)
                    ? branch
                    : copy(ne: 'शाखा: $branch', en: 'Branch: $branch'),
                textAlign: TextAlign.center, style: theme.bodyLarge),
        ]),
      ),
      if (vansha.gotraAsked)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
              copy(
                  ne: 'तपाईंले लेखेको गोत्र जाँच हुँदै छ।',
                  en: 'The gotra you wrote is being checked.'),
              textAlign: TextAlign.center,
              style: muted),
        )
      else if (!vansha.gotraConfirmed) ...[
        if (gotra != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
                copy(
                    ne: 'वंशावलीमा यही लेखिएको छ, तर कसैले पक्का गरेको छैन।',
                    en: 'This is in the record, but nobody has confirmed it.'),
                textAlign: TextAlign.center,
                style: muted),
          ),
        Center(
          child: TextButton(style: context.redWords, 
            key: const Key('roots-ask-gotra'),
            onPressed: () => _askGotra(vansha),
            child: Text(gotra == null
                ? copy(ne: 'गोत्र थप्नुहोस् (चलेको भए)', en: 'Add gotra (if used)')
                : copy(ne: 'के यो ठीक छ?', en: 'Is this right?'),
                textAlign: TextAlign.center),
          ),
        ),
      ],
      const SizedBox(height: 20),
      if (first != null && back != null)
        Text(
            copy(
                ne: 'सबैभन्दा पुराना थाहा भएका पुर्खा $first। उहाँलाई पहिलो पुस्ता मान्दा तपाईं ${_number(back + 1)}औँ पुस्ताको हुनुहुन्छ।',
                en: 'Our oldest known ancestor is $first. Counting $first as the first, you are generation ${back + 1}.'),
            key: const Key('roots-generation'),
            textAlign: TextAlign.center,
            style: theme.bodyLarge)
      else if (recorded != null)
        Text(
            copy(
                ne: 'वंशावलीमा तपाईंलाई ${_number(recorded)}औँ पुस्ता लेखिएको छ।',
                en: 'The family record says you are generation $recorded.'),
            key: const Key('roots-generation'),
            textAlign: TextAlign.center,
            style: theme.bodyLarge),
      const SizedBox(height: 8),
      Text(
          vansha.people < 2
              ? copy(
                  ne: 'वंशवृक्षमा तपाईंले देख्ने मानिस अहिले तपाईं मात्र हुनुहुन्छ।',
                  en: 'You are the only person you can see in the tree so far.')
              : copy(
                  ne: 'वंशवृक्षमा तपाईंले ${_number(vansha.generations)} पुस्ताका ${_number(vansha.people)} जना देख्न सक्नुहुन्छ।',
                  en: 'In the tree you can see ${vansha.people} people from ${vansha.generations} ${vansha.generations == 1 ? 'generation' : 'generations'}.'),
          textAlign: TextAlign.center,
          style: muted),
      const SizedBox(height: 16),
      Center(
        child: OutlinedButton.icon(
          key: const Key('roots-tree'),
          onPressed: () => _openTree(vansha),
          icon: const AppIcon(AppGlyph.tree, size: 20),
          label: Text(copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'See the family tree')),
        ),
      ),
    ];
  }

  /// Somebody has written or told something here, checked or not.
  bool _written(RootsTopicTexts entry) =>
      entry.texts.isNotEmpty ||
      entry.waiting.isNotEmpty ||
      (_elders[entry.topic]?.isNotEmpty ?? false);

  /// The topics with nothing yet, together in one short block.
  Widget _unwritten(
      BuildContext context, List<RootsTopicTexts> entries, bool canWrite) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _heading(copy(ne: 'अझै कसैले नलेखेका', en: 'Nobody has written these yet')),
      SoftCard(
        key: const ValueKey('roots-unwritten'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final entry in entries)
              Padding(
                key: ValueKey('roots-topic-${entry.topic.code}'),
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: SizedBox(
                  width: double.infinity,
                  child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(rootsTopicTitle(context, entry.topic),
                            style: theme.bodyLarge),
                        if (canWrite)
                          TextButton(
                              key: ValueKey('roots-write-${entry.topic.code}'),
                              style: TextButton.styleFrom(foregroundColor: context.colors.accent, 
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(48, 48)),
                              onPressed: () => _write(entry.topic),
                              child: Text(copy(
                                  ne: 'मलाई थाहा छ', en: 'I know this'))),
                      ]),
                ),
              ),
          ]),
        ),
      ),
    ]);
  }

  Widget _topic(BuildContext context, RootsTopicTexts entry, bool canWrite) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final topic = entry.topic;
    final elders = _elders[topic] ?? const <ElderAnswer>[];
    final all = _allShown.contains(topic);
    final texts = all ? entry.texts : entry.texts.take(2).toList();
    final hidden = entry.texts.length - texts.length;
    return Column(
      key: ValueKey('roots-topic-${topic.code}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SoftCard(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                    header: true,
                    child: Text(rootsTopicTitle(context, topic),
                        style: theme.titleMedium)),
                if (entry.texts.isEmpty && entry.waiting.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                        copy(
                            ne: 'घरका पाकाले सुनाएको कुरा तल छ।',
                            en: 'What an elder told us is below.'),
                        style: theme.bodyMedium
                            ?.copyWith(color: context.colors.muted)),
                  ),
                for (final text in texts) _text(context, topic, text, entry),
                if (hidden > 0)
                  TextButton(style: context.redWords, 
                      onPressed: () => setState(() => _allShown.add(topic)),
                      child: Text(copy(
                          ne: 'अरू ${_number(hidden)} वटा पढ्नुहोस्',
                          en: 'Read $hidden more'))),
                for (final waiting in entry.waiting)
                  _waiting(context, topic, waiting,
                      // New words for a text the family reads already: taking
                      // back removes that one too.
                      seen: entry.texts.any((t) => t.id == waiting.text.id)),
                if (canWrite && entry.waiting.isEmpty)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      key: ValueKey('roots-write-${topic.code}'),
                      style: TextButton.styleFrom(foregroundColor: context.colors.accent, padding: EdgeInsets.zero),
                      onPressed: () => _write(topic),
                      icon: const AppIcon(AppGlyph.edit, size: 18),
                      label: Text(
                          copy(ne: 'अरू पनि थाहा छ', en: 'I know more')),
                    ),
                  )
                else
                  const SizedBox(height: 6),
              ],
            ),
          ),
        ),
        for (final answer in elders)
          ElderStoryCard(
            answer: answer,
            voice: _voice,
            voiceSupported:
                NativeVoiceAudio.supported || widget.voiceAudio != null,
            showAuthor: true,
            onPlay: () => _play(answer),
          ),
      ],
    );
  }

  Future<void> _play(ElderAnswer answer) {
    final owner = widget.api.chatAccountId;
    if (owner == null) return Future.value();
    return _voice.toggle(
        answer.id,
        () async =>
            (await downloadStoryAudioWithFreshUrl(widget.api, answer.id, owner))
                .bodyBytes);
  }

  Widget _text(BuildContext context, RootsTopic topic, RootsText text,
      RootsTopicTexts entry) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final nepali = context.usesNepali;
    final writer = text.writer(nepali: nepali);
    final at = DateTime.tryParse(text.writtenAt ?? '');
    final when =
        at == null ? null : friendlyDate(nepalWallClock(at), nepali: nepali);
    final told = text.toldBy != null
        ? copy(ne: 'सुनाउनुभएको: ${text.toldBy}', en: 'Told by ${text.toldBy}')
        : text.mine
            ? copy(ne: 'तपाईंले लेखेको', en: 'Written by you')
            : writer != null
                ? copy(ne: 'लेख्नुभएको: $writer', en: 'Written by $writer')
                : copy(
                    ne: 'परिवारका एक सदस्यले लेखेको',
                    en: 'Written by a family member');
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SelectableText(text.text, style: theme.bodyLarge),
        const SizedBox(height: 6),
        Text(
            [
              told,
              if (when != null) when,
              if (text.forGotra)
                copy(ne: 'हाम्रो गोत्रका लागि', en: 'For our gotra'),
            ].join(' · '),
            style: theme.bodySmall),
        if (text.mine)
          Wrap(spacing: 16, children: [
            if (!entry.checking)
              TextButton(
                  style: TextButton.styleFrom(foregroundColor: context.colors.accent, padding: EdgeInsets.zero),
                  onPressed: () => _write(topic, old: text),
                  child: Text(copy(ne: 'सच्याउनुहोस्', en: 'Correct it'))),
            TextButton(
                key: ValueKey('roots-take-back-${text.id}'),
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => _takeBack(text),
                child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Take back'))),
          ]),
      ]),
    );
  }

  Widget _waiting(BuildContext context, RootsTopic topic, WaitingText entry,
      {required bool seen}) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SoftPill(entry.sentBack
            ? copy(ne: 'फेरि लेख्नुपर्छ', en: 'Needs a change')
            : copy(ne: 'जाँच हुँदै छ', en: 'Being checked')),
        const SizedBox(height: 8),
        if (entry.note != null) ...[
          Text(
              copy(ne: 'जाँच्नेले भन्नुभयो: ${entry.note}',
                  en: 'The checker says: ${entry.note}'),
              style: theme.bodyMedium),
          const SizedBox(height: 8),
        ],
        Text(entry.text.text, style: theme.bodyLarge),
        const SizedBox(height: 4),
        Text(
            copy(
                ne: 'अहिले तपाईं र जाँच्ने व्यक्तिले मात्र देख्नुहुन्छ।',
                en: 'Only you and the checkers see this now.'),
            style: theme.bodySmall),
        Wrap(spacing: 16, children: [
          if (entry.sentBack)
            TextButton(
                key: ValueKey('roots-again-${entry.text.id}'),
                style: TextButton.styleFrom(foregroundColor: context.colors.accent, padding: EdgeInsets.zero),
                onPressed: () => _write(topic, old: entry.text),
                child: Text(copy(ne: 'फेरि लेख्नुहोस्', en: 'Write it again'))),
          TextButton(
              key: ValueKey('roots-take-back-${entry.text.id}'),
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => _takeBack(entry.text, seen: seen),
              child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Take back'))),
        ]),
      ]),
    );
  }

  Widget _learn(BuildContext context) {
    final list = _learnList(context);
    if (_roots?.canWriteArticles != true) return list;
    final copy = context.launchText;
    final waiting = _mine.where((article) => !article.sentBack).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      list,
      const SizedBox(height: 12),
      for (final article in _mine)
        if (article.sentBack || waiting <= 2) _myArticle(context, article),
      if (waiting > 2)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
              copy(
                  ne: 'तपाईंका ${_number(waiting)} वटा लेख जाँच हुँदै छन्।',
                  en: '$waiting of your articles are being checked.'),
              style: Theme.of(context).textTheme.bodyLarge),
        ),
      OutlinedButton.icon(
        key: const Key('roots-write-article'),
        onPressed: _writeArticle,
        icon: const AppIcon(AppGlyph.edit, size: 20),
        label: Text(_hasDraft
            ? copy(ne: 'लेख पूरा गर्नुहोस्', en: 'Finish your article')
            : copy(ne: 'लेख लेख्नुहोस्', en: 'Write an article')),
      ),
    ]);
  }

  Widget _myArticle(BuildContext context, MyArticle article) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final english = article.words.titleEnglish;
    final title = context.usesNepali || english.isEmpty
        ? article.words.titleNepali
        : english;
    return SoftCard(
      key: ValueKey('roots-my-article-${article.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SoftPill(article.sentBack
              ? copy(ne: 'केही मिलाउनुपर्छ', en: 'Needs a change')
              : copy(ne: 'जाँच हुँदै छ', en: 'Being checked')),
          const SizedBox(height: 8),
          Text(title, style: theme.titleMedium),
          const SizedBox(height: 4),
          Text(
              article.note != null
                  ? copy(
                      ne: 'जाँच्नेले भन्नुभयो: ${article.note}',
                      en: 'The checker says: ${article.note}')
                  : copy(
                      ne: 'अहिले तपाईं र जाँच्ने व्यक्तिले मात्र देख्नुहुन्छ।',
                      en: 'Only you and the checkers see this now.'),
              style: theme.bodyMedium),
          if (article.sentBack)
            TextButton(
                key: ValueKey('roots-change-article-${article.id}'),
                style: TextButton.styleFrom(foregroundColor: context.colors.accent, padding: EdgeInsets.zero),
                onPressed: () => _writeArticle(old: article),
                child: Text(copy(
                    ne: 'मिलाएर फेरि पठाउनुहोस्', en: 'Change it and send again'))),
        ]),
      ),
    );
  }

  Widget _learnList(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final articles = _articles;
    final title = copy(ne: 'सिकौँ', en: 'Learn');
    if (articles != null && articles.isNotEmpty) {
      // Every one a minute long tells the reader nothing.
      final times = articles.take(_learnRows).any(
          (article) => article.readMinutes(nepali: nepali) > 1);
      return RowsCard(title: title, children: [
        for (final article in articles.take(_learnRows))
          LinkRow(
            key: ValueKey('roots-learn-${article.id}'),
            leading: ArticleThumbnail.of(widget.api, article) ??
                ExcludeSemantics(
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: Center(
                      child: AppIcon(AppGlyph.book,
                          size: 24, color: context.colors.muted),
                    ),
                  ),
                ),
            title: article.title(nepali: nepali),
            subtitle: !times
                ? null
                : copy(
                    ne: '${_number(article.readMinutes(nepali: true))} मिनेटको पढाइ',
                    en: '${article.readMinutes(nepali: false)} min read'),
            onTap: () => _read(article),
          ),
        LinkRow(
            title: copy(ne: 'सबै कथा र लेख', en: 'All stories and articles'),
            onTap: _openStories),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _heading(title),
      if (articles != null)
        Text(
            copy(
                ne: 'परिवार, इतिहास, चलन र चाडपर्वका छोटा लेख तयार हुँदै छन्। जाँच भएपछि यहाँ आउँछन्।',
                en: 'Short articles about family history, customs and festivals are being prepared. They come here after they are checked.'),
            style: Theme.of(context).textTheme.bodyLarge)
      else if (_articlesFailed)
        Text(
            copy(
                ne: 'लेखहरू अहिले आएनन्। पाना तल तानेर फेरि हेर्नुहोस्।',
                en: 'The articles did not load. Pull down to try again.'),
            style: Theme.of(context).textTheme.bodyLarge)
      else
        const LoadingRows(count: 1),
    ]);
  }
}
