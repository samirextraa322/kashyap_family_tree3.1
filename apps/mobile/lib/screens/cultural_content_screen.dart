import 'package:flutter/material.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';

class CulturalContentScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  const CulturalContentScreen({super.key, required this.apiService});
  @override
  State<CulturalContentScreen> createState() => _CulturalContentScreenState();
}

class _CulturalContentScreenState extends State<CulturalContentScreen> {
  final _query = TextEditingController();
  List<dynamic> _articles = [];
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
    setState(() { _loading = true; _error = null; _articles = []; });
    try {
      if (token == null) { throw StateError('Sign in to read cultural content.'); }
      final query = _query.text.trim();
      _searched = query.isNotEmpty;
      final data = await widget.apiService.requestJson('/cultural/content/published${query.isEmpty ? '' : '?q=${Uri.encodeQueryComponent(query)}'}');
      if (!mounted || epoch != _epoch || widget.apiService.authToken != token) { return; }
      setState(() { _articles = data as List<dynamic>; });
    } catch (e) {
      if (mounted && epoch == _epoch && widget.apiService.authToken == token) {
        setState(() { _error = friendlyError(e, nepali: context.usesNepali); });
      }
    } finally {
      if (mounted && epoch == _epoch) { setState(() { _loading = false; }); }
    }
  }
  /// The chosen language; Nepali is always written, English may be missing.
  String _inLanguage(Map article, String field) {
    final english = article['${field}_english'];
    return !context.usesNepali && english is String && english.isNotEmpty
        ? english
        : article['${field}_nepali'] as String;
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(copy(ne: 'संस्कृति', en: 'Culture')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              tooltip: copy(
                ne: 'सांस्कृतिक सामग्री पुनः लोड गर्नुहोस्',
                en: 'Refresh cultural content',
              ),
              style: IconButton.styleFrom(
                backgroundColor: context.colors.stone,
                minimumSize: const Size(48, 48),
              ),
              onPressed: _loading ? null : _load,
              icon: Icon(Icons.refresh, color: context.colors.text),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          // Nothing to search until something has been published.
          if (_searched || _loading || _error != null || _articles.isNotEmpty)
            TextField(
              controller: _query,
              maxLength: 120,
              buildCounter: (_,
                      {required currentLength,
                      required isFocused,
                      maxLength}) =>
                  null,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                labelText: copy(
                    ne: 'संस्कृति र इतिहास खोज्नुहोस्',
                    en: 'Search culture and history'),
                suffixIcon: IconButton(
                  tooltip: copy(ne: 'खोज्नुहोस्', en: 'Search'),
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.search),
                ),
              ),
              onSubmitted: (_) => _load(),
            ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_error != null)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: context.colors.softPeach,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: context.colors.accent),
                ),
              ),
            ),
          if (!_loading && _error == null && _articles.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: HeritageEmpty(
                icon: Icons.menu_book_outlined,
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
          for (final a in _articles) ...[
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: context.colors.stone,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      _inLanguage(a as Map, 'title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(_inLanguage(a, 'content')),
                  const SizedBox(height: 10),
                  Text(
                    friendlyDateTime(a['published_at'], nepali: context.usesNepali),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(
                    '${copy(ne: 'स्रोत', en: 'Source')}: ${a['provenance']}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
