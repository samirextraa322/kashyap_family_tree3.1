import 'dart:async';
import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';

class OfficialNoticesScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  final String? initialNoticeId;
  const OfficialNoticesScreen({super.key, required this.apiService, this.initialNoticeId});

  @override
  State<OfficialNoticesScreen> createState() => _OfficialNoticesScreenState();
}

class _OfficialNoticesScreenState extends State<OfficialNoticesScreen> {
  late final GenealogyApiService _sessionApi;
  late final int _sessionGeneration;
  Timer? _sessionWatch;
  final _scroll = ScrollController();
  bool _expired = false;
  int _epoch = 0;
  bool _busy = true;
  String? _errorKey;
  List<_Notice> _notices = [];
  _Notice? _selected;

  String _errorMessage(BuildContext context, String key) {
    final copy = context.launchText;
    switch (key) {
      case 'signIn':
        return copy(ne: 'सूचना हेर्न फेरि साइन इन गर्नुहोस्।', en: 'Sign in again to view notices.');
      case 'unavailable':
        return copy(ne: 'सूचनाहरू अहिले उपलब्ध छैनन्। फेरि प्रयास गर्नुहोस्।', en: 'Notices unavailable. Please retry.');
      case 'noticeUnavailable':
        return copy(ne: 'यो सूचना उपलब्ध छैन।', en: 'This notice is unavailable.');
      default:
        return key;
    }
  }

  bool get _sameSession => !_expired && identical(widget.apiService, _sessionApi) && widget.apiService.authToken != null &&
      widget.apiService.pushSessionGeneration == _sessionGeneration;

  @override
  void initState() {
    super.initState();
    _sessionApi = widget.apiService;
    _sessionGeneration = widget.apiService.pushSessionGeneration;
    _sessionWatch = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!_sameSession) { _expireSession(); }
    });
    _load();
  }

  @override
  void didUpdateWidget(covariant OfficialNoticesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.apiService, widget.apiService)) { _expireSession(); }
    else if (oldWidget.initialNoticeId != widget.initialNoticeId && _sameSession) { _load(); }
  }

  @override
  void dispose() {
    _epoch++;
    _sessionWatch?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _expireSession() {
    if (!mounted || _expired) { return; }
    _sessionWatch?.cancel();
    setState(() {
      _expired = true;
      _epoch++;
      _notices = [];
      _selected = null;
      _errorKey = 'signIn';
      _busy = false;
    });
  }

  bool _canPresent(int epoch) {
    if (!mounted || epoch != _epoch) { return false; }
    if (_sameSession) { return true; }
    _expireSession();
    return false;
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    setState(() { _busy = true; _errorKey = null; _notices = []; _selected = null; });
    if (!_canPresent(epoch)) { return; }
    final initialId = widget.initialNoticeId;
    if (initialId != null && !_Notice.validId(initialId)) {
      setState(() { _errorKey = 'noticeUnavailable'; _busy = false; });
      return;
    }
    try {
      // The server returns the latest 50 authorized summaries, not a paged feed.
      final data = await widget.apiService.requestJson('/notifications/broadcasts');
      if (!_canPresent(epoch)) { return; }
      if (data is! List || data.length > 50) { throw const FormatException(); }
      final notices = data.map((value) => _Notice.parse(value)).toList();
      setState(() { _notices = notices; });
    } catch (_) {
      if (_canPresent(epoch)) { setState(() { _errorKey = 'unavailable'; }); }
    }
    if (!_canPresent(epoch)) { return; }
    // The exact notice can be older than the bounded list. Its ID is only a
    // locator: this fresh authenticated detail request establishes permission.
    if (initialId != null) { await _openId(initialId); }
    else { setState(() { _busy = false; }); }
  }

  Future<void> _openId(String id) async {
    final epoch = ++_epoch;
    setState(() { _busy = true; _errorKey = null; _selected = null; });
    if (!_canPresent(epoch)) { return; }
    try {
      // Recheck current audience permission before revealing the notice body.
      final data = await widget.apiService.requestJson('/notifications/broadcasts/$id');
      if (!_canPresent(epoch)) { return; }
      final selected = _Notice.parse(data, detail: true);
      if (selected.id != id) { throw const FormatException(); }
      setState(() { _selected = selected; });
      if (_scroll.hasClients) { _scroll.jumpTo(0); }
      // The opened notice is inserted at the top, which can push the list down again.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) { _scroll.jumpTo(0); }
      });
    } catch (_) {
      if (_canPresent(epoch)) { setState(() { _errorKey = 'noticeUnavailable'; }); }
    } finally {
      if (mounted && epoch == _epoch) { setState(() { _busy = false; }); }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final errorMessage = _errorKey == null ? null : _errorMessage(context, _errorKey!);
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(copy(ne: 'प्रशासनिक सूचनाहरू', en: 'Official notices')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              tooltip: copy(
                ne: 'सूचनाहरू पुनः लोड गर्नुहोस्',
                en: 'Refresh official notices',
              ),
              style: IconButton.styleFrom(
                backgroundColor: context.colors.stone,
                minimumSize: const Size(48, 48),
              ),
              onPressed: _busy || !_sameSession ? null : _load,
              icon: Icon(Icons.refresh, color: context.colors.text),
            ),
          ),
        ],
      ),
      body: !_sameSession
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(_errorMessage(context, 'signIn')),
              ),
            )
          : ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (errorMessage != null)
                  Container(
                    margin: const EdgeInsets.only(top: 8, bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: context.colors.softPeach,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        errorMessage,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: context.colors.accent),
                      ),
                    ),
                  ),
                if (errorMessage != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      onPressed: _busy ? null : _load,
                      child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
                    ),
                  ),
                if (!_busy &&
                    errorMessage == null &&
                    _notices.isEmpty &&
                    _selected == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      copy(
                        ne: 'हाल कुनै प्रशासनिक सूचना उपलब्ध छैन।',
                        en: 'No official notices available.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (_notices.length == 50)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      copy(ne: 'पछिल्ला ५० सूचनाहरू।', en: 'Latest 50 notices.'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (_selected != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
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
                            _selected!.title,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SelectableText(_selected!.body!),
                        const SizedBox(height: 8),
                        Text(
                          friendlyDateTime(_selected!.createdAt,
                              nepali: context.usesNepali),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                for (final notice in _notices) ...[
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                    title: Text(notice.title),
                    subtitle: Text(
                      friendlyDateTime(notice.createdAt,
                          nepali: context.usesNepali),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    trailing: Icon(
                      Icons.chevron_right,
                      color: context.colors.muted,
                    ),
                    onTap: _busy ? null : () => _openId(notice.id),
                  ),
                  Divider(height: 1, color: context.colors.outline),
                ],
              ],
            ),
    );
  }
}

class _Notice {
  final String id, title, createdAt;
  final String? body;
  const _Notice(this.id, this.title, this.createdAt, this.body);
  static bool validId(String id) => RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false).hasMatch(id);

  factory _Notice.parse(dynamic value, {bool detail = false}) {
    if (value is! Map || value['id'] is! String || value['title'] is! String || value['createdAt'] is! String ||
        !validId(value['id'] as String) ||
        (value['title'] as String).trim().isEmpty || (value['title'] as String).length > 180 ||
        DateTime.tryParse(value['createdAt'] as String) == null ||
        (detail && (value['body'] is! String || (value['body'] as String).trim().isEmpty || (value['body'] as String).length > 4000))) {
      throw const FormatException();
    }
    // Summary bodies, provider data and extra response fields never drive UI.
    return _Notice(value['id'] as String, value['title'] as String, value['createdAt'] as String,
      detail ? value['body'] as String : null);
  }
}
