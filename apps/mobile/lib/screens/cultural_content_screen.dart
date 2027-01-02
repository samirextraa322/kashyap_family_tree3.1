import 'package:flutter/material.dart';
import '../services/calendar_time.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/article_photo.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/look_parts.dart';
import 'home/home_feed_builder.dart' show parseCultureArticles;
import 'home/home_feed_cards.dart' show HomeCultureArticleSheet;
import 'home/home_feed_models.dart' show CultureArticle;

class CulturalContentScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  const CulturalContentScreen({super.key, required this.apiService});
  @override
  State<CulturalContentScreen> createState() => _CulturalContentScreenState();
}

class _CulturalContentScreenState extends State<CulturalContentScreen> {
  final _query = TextEditingController();
  List<CultureArticle> _articles = const [];
  bool _loading = false;
  String? _error;
  int _epoch = 0;
  bool _searched = false;
  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _epoch++; _query.dispose(); super.dispose(); }
  Future<void> _load() async {
    final epoch = ++_epoch, token = widget.apiService.authToken;
    setState(() { _loading = true; _error = null; _articles = const []; });
    try {
      if (token == null) { throw StateError('Sign in to read cultural content.'); }
      final query = _query.text.trim();
      _searched = query.isNotEmpty;
      final data = await widget.apiService.requestJson('/cultural/content/published${query.isEmpty ? '' : '?q=${Uri.encodeQueryComponent(query)}'}');
      if (!mounted || epoch != _epoch || widget.apiService.authToken != token) { return; }
      setState(() { _articles = parseCultureArticles(data); });
    } catch (e) {
      if (mounted && epoch == _epoch && widget.apiService.authToken == token) {
        setState(() { _error = friendlyError(e, nepali: context.usesNepali); });
      }
    } finally {
      if (mounted && epoch == _epoch) { setState(() { _loading = false; }); }
    }
  }
  void _read(CultureArticle article) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) =>
            HomeCultureArticleSheet(api: widget.apiService, article: article),
      );

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'संस्कृति', en: 'Culture')),
      ),
      body: PullToRefresh(
        onRefresh: _load,
        label: copy(ne: 'कथा र लेख फेरि ल्याउनुहोस्', en: 'Refresh cultural content'),
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), 
        padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 28)),
        children: [
          // Nothing to search until something has been published.
          if (_searched || _loading || _error != null || _articles.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  copy(
                    ne: 'संस्कृति र इतिहास खोज्नुहोस्',
                    en: 'Search culture and history',
                  ),
                ),
                const SizedBox(height: 8),
                Semantics(
                  label: copy(
                    ne: 'संस्कृति र इतिहास खोज्नुहोस्',
                    en: 'Search culture and history',
                  ),
                  child: TextField(
                    controller: _query,
                    maxLength: 120,
                    buildCounter: (
                      _, {
                      required currentLength,
                      required isFocused,
                      maxLength,
                    }) => null,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      // On the left, as in the other search boxes.
                      prefixIcon: IconButton(
                        tooltip: copy(ne: 'खोज्नुहोस्', en: 'Search'),
                        onPressed: _loading ? null : _load,
                        icon: const AppIcon(AppGlyph.search),
                      ),
                    ),
                    onSubmitted: (_) => _load(),
                  ),
                ),
              ],
            ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: LoadingRows(count: 2),
            ),
          if (_error != null)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: context.colors.softPeach,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _error!,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: context.colors.accent),
                    ),
                    TextButton(style: context.redWords, 
                      key: const ValueKey('culture-retry'),
                      onPressed: _loading ? null : _load,
                      child: Text(
                        copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (!_loading && _error == null && _articles.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: HeritageEmpty(
                icon: AppGlyph.book,
                message: _searched
                    ? copy(
                        ne: 'केही भेटिएन। अर्को शब्दले खोज्नुहोस्।',
                        en: 'Nothing found. Try another word.')
                    : copy(
                        ne: 'परिवारको संस्कृति र इतिहासका लेख यहाँ आउनेछन्। अहिले कुनै लेख छैन।',
                        en: 'Stories about your family’s culture and history will appear here. There are none yet.'),
              ),
            ),
          if (_articles.length == 50)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                copy(
                  ne: 'पहिलो ५० नतिजा। खोज अझ स्पष्ट बनाउनुहोस्।',
                  en: 'First 50 results. Refine your search.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 8),
          if (_articles.isNotEmpty)
            RowsCard(children: [
              for (final article in _articles)
                LinkRow(
                  key: ValueKey('culture-${article.id}'),
                  leading: ArticleThumbnail.of(widget.apiService, article),
                  title: article.title(nepali: context.usesNepali),
                  subtitle: article.publishedAt == null || article.prepared
                      ? null
                      : bothDates(nepalWallClock(article.publishedAt!),
                          nepali: context.usesNepali),
                  onTap: () => _read(article),
                ),
            ]),
        ],
      )),
    );
  }
}
