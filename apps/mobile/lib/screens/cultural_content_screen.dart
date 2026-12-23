import 'package:flutter/material.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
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
                backgroundColor: AppTheme.stone,
                minimumSize: const Size(48, 48),
              ),
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh, color: AppTheme.textDark),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Text(
            copy(
              ne: 'प्रकाशित संस्कृति तथा इतिहास',
              en: 'Published culture and history',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _query,
            maxLength: 120,
            decoration: InputDecoration(
              labelText: copy(ne: 'खोज', en: 'Search published content'),
            ),
            onSubmitted: (_) => _load(),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _loading ? null : _load,
            child: Text(copy(ne: 'खोज्नुहोस्', en: 'Search')),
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
                color: AppTheme.softPeach,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: AppTheme.sindoor),
                ),
              ),
            ),
          if (!_loading && _error == null && _articles.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                copy(
                  ne: 'कुनै प्रकाशित सामग्री भेटिएन।',
                  en: 'No published content found.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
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
                color: AppTheme.stone,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      a['title_nepali'] as String,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (a['title_english'] != null)
                    Text(
                      a['title_english'] as String,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  const SizedBox(height: 8),
                  SelectableText(a['content_nepali'] as String),
                  if (a['content_english'] != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: SelectableText(a['content_english'] as String),
                    ),
                  const SizedBox(height: 10),
                  Text(
                    '${copy(ne: 'संस्करण', en: 'Revision')}: ${a['version']} · ${friendlyDateTime(a['published_at'], nepali: context.usesNepali)}',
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
