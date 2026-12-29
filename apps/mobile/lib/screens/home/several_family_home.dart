import 'dart:async';
import 'package:flutter/material.dart';
import '../../localization/launch_copy.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/home_preloader.dart';
import '../../services/friendly_time.dart';
import '../../widgets/stale_notice.dart';
import '../../widgets/nepal_day.dart';
import '../../widgets/family_places_view.dart';
import '../../widgets/look/quiet_loading.dart';
import '../home_cards.dart';

/// Account Home keeps every row's source independently of Tree selection.
class SeveralFamilyHome extends StatefulWidget {
  const SeveralFamilyHome({super.key, required this.api, required this.header, this.scrollable = true, this.onLegacy, this.now});
  final GenealogyApiService api;
  final Widget header;
  final bool scrollable;
  final VoidCallback? onLegacy;
  final DateTime Function()? now;
  @override
  State<SeveralFamilyHome> createState() => _SeveralFamilyHomeState();
}

class _SeveralFamilyHomeState extends State<SeveralFamilyHome>
    with WidgetsBindingObserver, NepalDayWatcher<SeveralFamilyHome> {
  static const path = '/me/home?limit=20';
  Map<String, dynamic>? _home;
  DateTime? _staleAt;
  DateTime? _receivedAt;
  bool _failed = false;
  final Set<String> _loading = {};
  int _epoch = 0;
  late final bool _shareInitial = HomePreloader.of(widget.api).takeAggregateView();
  late final int _session = widget.api.pushSessionGeneration;
  String get _directory => widget.api.familyPlaces.places
      .map((p) => '${p.familyId}:${widget.api.familyPlaces.revisionOf(p.familyId)}').join('|');
  late String _members = _directory;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.api.familyPlaces.addListener(_placesChanged);
    widget.api.withAccount(() {
      final saved = widget.api.lastSeen.peek(path);
      if (saved != null && saved.value is Map && saved.value['members'] == _members && saved.value['home'] is Map) {
        _home = Map<String, dynamic>.from(saved.value['home'] as Map);
        _staleAt = saved.at;
      }
      return Future<void>.value();
    });
    unawaited(_load(initial: true));
  }
  void _placesChanged() {
    // A selection change leaves account Home alone; membership changes erase
    // rows and cursors before asking again.
    if (_members == _directory) return;
    _members = _directory;
    _epoch++;
    _pendingLoad = null;
    setState(() { _home = null; _staleAt = null; });
    widget.api.withAccount(() => widget.api.lastSeen.remove(path));
    _load();
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.api.familyPlaces.removeListener(_placesChanged);
    super.dispose();
  }
  @override
  DateTime nepalNow() => widget.now?.call() ?? DateTime.now();

  @override
  void onNewNepalDay(DateTime previous) { unawaited(_load()); }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void>? _pendingLoad;
  Future<void> _load({bool initial = false}) {
    if (_pendingLoad != null) return _pendingLoad!;
    late final Future<void> pending;
    pending = _loadPage(initial: initial).whenComplete(() {
      if (identical(_pendingLoad, pending)) _pendingLoad = null;
    });
    return _pendingLoad = pending;
  }

  bool _current(int epoch) => mounted && epoch == _epoch && widget.api.pushSessionGeneration == _session;
  Future<void> _loadPage({bool initial = false}) async {
    final epoch = ++_epoch;
    if (initial) {
      final saved = await widget.api.withAccount(() => widget.api.lastSeen.get(path));
      if (!_current(epoch)) return;
      if (saved != null && saved.value is Map && saved.value['members'] == _members && saved.value['home'] is Map) {
        setState(() {
          _home = Map<String, dynamic>.from(saved.value['home'] as Map);
          _staleAt = saved.at;
          HomePreloader.of(widget.api).publishSeveralUnread(_home!);
        });
      }
    }
    try {
      final raw = await HomePreloader.of(widget.api).aggregateHome(refresh: !initial || !_shareInitial);
      if (raw is! Map) throw const FormatException('Home unavailable');
      await HomePreloader.of(widget.api).waitUntilCanApply();
      if (!_current(epoch)) return;
      final value = Map<String, dynamic>.from(raw);
      await widget.api.withAccount(() => widget.api.lastSeen.put(path, {'members': _members, 'home': {
        ...value,
        for (final section in ['comingDates', 'news', 'openRequests'])
          if (value[section] is Map) section: {...value[section] as Map, 'nextCursor': null},
      }}));
      if (!_current(epoch)) return;
      setState(() { _home = value; _receivedAt = DateTime.now(); _staleAt = null; _failed = false; });
    } catch (error) {
      if (!_current(epoch)) return;
      if (error is ApiRequestException && error.statusCode == 404 && widget.onLegacy != null) {
        HomePreloader.of(widget.api).aggregateUnavailable();
        widget.onLegacy!();
        return;
      }
      final refused = error is ApiRequestException && (error.statusCode == 401 || error.statusCode == 403);
      if (refused) await widget.api.withAccount(() => widget.api.lastSeen.remove(path));
      if (!_current(epoch)) return;
      setState(() {
        _failed = true;
        if (refused) { _home = null; _staleAt = null; }
        else if (_home != null) { _staleAt ??= _receivedAt ?? DateTime.now(); }
      });
    }
  }
  Future<void> _more(String section, String cursorKey) async {
    final part = _home?[section];
    if (part is! Map || part['nextCursor'] is! String || !_loading.add(section)) return;
    setState(() {});
    final epoch = _epoch;
    try {
      final query = Uri(queryParameters: {'limit': '20', cursorKey: part['nextCursor'] as String}).query;
      final raw = await widget.api.withAccount(() => widget.api.requestJsonLarge('/me/home?$query', boundAccountId: widget.api.chatAccountId));
      if (!_current(epoch) || raw is! Map || raw[section] is! Map) return;
      final next = Map<String, dynamic>.from(raw[section] as Map);
      if (next['status'] == 'available') {
        next['items'] = [...?(part['items'] as List?), ...?(next['items'] as List?)];
      }
      setState(() { _home![section] = next; });
    } on ApiRequestException catch (error) {
      if (_current(epoch)) {
        if (error.statusCode == 400) { await _refreshSection(section, epoch); } else { _showError(); }
      }
    } catch (_) { if (_current(epoch)) _showError(); }
    finally { _loading.remove(section); if (mounted) setState(() {}); }
  }
  Future<void> _refreshSection(String section, int epoch) async {
    try {
      final raw = await widget.api.withAccount(() => widget.api.requestJsonLarge(path, boundAccountId: widget.api.chatAccountId));
      if (!_current(epoch) || raw is! Map || raw[section] is! Map) return;
      setState(() { _home![section] = raw[section]; });
    } catch (_) { if (_current(epoch)) _showError(); }
  }

  void _showError() => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
    context.launchText(ne: 'अहिले खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।', en: 'Could not open this now. Please try again.'))));

  Future<void> _open(Map row) async {
    final family = row['familyId'], id = row['id'];
    if (family is! String || id is! String) return;
    final endpoint = switch (row['kind']) {
      'EVENT' => '/calendar/events/${Uri.encodeComponent(id)}',
      'POST' => '/community/posts/${Uri.encodeComponent(id)}',
      'BIRTHDAY' => '/genealogy/people/${Uri.encodeComponent(id)}',
      'LINK_REQUEST' => '/genealogy/link-requests?relations=all',
      'RELATIVE_INVITATION' => '/relative-invitations',
      'ADDITION_TO_CONFIRM' => '/change-requests/to-confirm',
      _ => null,
    };
    try {
      final result = await widget.api.withFamily(family, () async => endpoint == null ? row : await widget.api.requestJson(endpoint));
      if (!mounted || widget.api.pushSessionGeneration != _session || !widget.api.familyPlaces.contains(family)) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => ListenableBuilder(
          listenable: Listenable.merge([
            widget.api.familyPlaces,
            widget.api.sessionChanges,
          ]),
          builder: (context, _) {
            if (widget.api.pushSessionGeneration != _session ||
                !widget.api.familyPlaces.contains(family)) {
              return const SizedBox.shrink();
            }
            final title = (result is Map ? result['title'] : null) ??
                row['title'] ?? context.launchText(
                  ne: 'तपाईंको जवाफ चाहिन्छ', en: 'Needs your reply');
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _familyTag(row),
                    Text('$title', style: Theme.of(context).textTheme.titleLarge),
                    if (result is Map && result['content'] is String)
                      Text(result['content'] as String),
                    if (result is Map && result['location'] is String)
                      Text(result['location'] as String),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(context.launchText(ne: 'बन्द गर्नुहोस्', en: 'Close')),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    } catch (_) { if (mounted) _showError(); }
  }
  Widget _familyTag(Map row) {
    final families = _home?['families'];
    Map? family;
    if (families is List) {
      for (final value in families) {
        if (value is Map && value['id'] == row['familyId']) {
          family = value;
          break;
        }
      }
    }
    final name = (context.usesNepali ? (family?['nameNepali']) : (family?['nameEnglish'])) ?? row['familyName'] ?? '';
    final letter = family?['letter'] ?? (name.toString().characters.firstOrNull ?? '');
    return Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(children: [
      CircleAvatar(radius: 10, child: Text('$letter', textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 13))),
      const SizedBox(width: 6), Flexible(child: Text('$name', style: Theme.of(context).textTheme.labelMedium)),
    ]));
  }
  Widget _itemCard(Map row) {
    final author = (context.usesNepali ? row['authorNameNepali'] : row['authorNameEnglish']) ?? row['authorName'];
    final title = row['title'];
    final content = row['content'];
    return Card(child: InkWell(
      onTap: () => _open(row), borderRadius: BorderRadius.circular(16),
      child: Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          _familyTag(row),
          if (author != null) Text('$author', style: Theme.of(context).textTheme.titleSmall),
          if (title != null) Text('$title', style: Theme.of(context).textTheme.bodyLarge),
          if (content != null) Text('$content', style: Theme.of(context).textTheme.bodyLarge),
          if (title == null && content == null) Text(context.launchText(
            ne: 'तपाईंको जवाफ चाहिन्छ', en: 'Needs your reply')),
          if (row['date'] != null) Text(row['dateBs'] is String
            ? row['dateBs'] as String : friendlyEventDateTime(row['date'], nepali: context.usesNepali)),
          if (row['location'] != null) Text('${row['location']}'),
        ]))));
  }

  Widget _section(String key, String cursor, String title) {
    final part = _home?[key];
    final rows = part is Map && part['items'] is List ? part['items'] as List : const [];
    final unavailable = part is! Map || part['status'] != 'available';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      HomeSectionTitle(title),
      if (unavailable) Text(context.launchText(ne: 'यो जानकारी अहिले उपलब्ध छैन।', en: 'This information is unavailable right now.')),
      if (!unavailable && rows.isEmpty) Text(context.launchText(ne: 'अहिले केही छैन।', en: 'Nothing here right now.')),
      if (key == 'comingDates')
        LayoutBuilder(builder: (context, constraints) {
          final paired = constraints.maxWidth >= 340 && MediaQuery.textScalerOf(context).scale(10) <= 12;
          return Wrap(spacing: 8, runSpacing: 8, children: [
            for (final row in rows.whereType<Map>()) SizedBox(
              width: paired ? (constraints.maxWidth - 8) / 2 : constraints.maxWidth,
              child: _itemCard(row)),
          ]);
        })
      else for (final row in rows.whereType<Map>()) _itemCard(row),
      if (_staleAt == null && part is Map && part['nextCursor'] is String) TextButton(key: ValueKey('more-$key'),
        onPressed: _loading.contains(key) ? null : () => _more(key, cursor), child: Text(context.launchText(ne: 'थप हेर्नुहोस्', en: 'More'))),
      const SizedBox(height: 12),
    ]);
  }
  @override
  Widget build(BuildContext context) {
    final unread = _home?['unread'];
    final children = <Widget>[
      widget.header,
      Padding(padding: const EdgeInsets.symmetric(horizontal: 18), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_staleAt != null) StaleNotice(savedAt: _staleAt!, onRetry: _load, retryKey: 'several-home'),
        if (_home == null && !_failed) const QuietLoading(child: LoadingShape.line()),
        if (_home == null && _failed) TextButton(onPressed: _load, child: Text(context.launchText(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
        if (_home != null) ...[
          Align(alignment: AlignmentDirectional.centerEnd, child: TextButton.icon(
            onPressed: () => showModalBottomSheet<void>(context: context,
              isScrollControlled: true, useSafeArea: true,
              builder: (_) => SingleChildScrollView(padding: const EdgeInsets.all(20),
                child: FamilyPlacesView(api: widget.api))),
            icon: const Icon(Icons.expand_more),
            label: Text(localDigits(context.launchText(
              ne: '${widget.api.familyPlaces.places.length} परिवार',
              en: '${widget.api.familyPlaces.places.length} families'), nepali: context.usesNepali)))),
          if (unread is Map && unread['status'] == 'available') Text(localDigits(context.launchText(
            ne: 'सूचना: ${unread['notifications']} · कुराकानी: ${unread['chat']}', en: 'Notifications: ${unread['notifications']} · Chat: ${unread['chat']}'), nepali: context.usesNepali))
          else Text(context.launchText(ne: 'नपढिएका सन्देशको संख्या अहिले उपलब्ध छैन।', en: 'Unread counts are unavailable right now.')),
          _section('comingDates', 'datesCursor', context.launchText(ne: 'आउने कार्यक्रम', en: 'Coming up')),
          _section('news', 'newsCursor', context.launchText(ne: 'परिवारका खबर', en: 'Family news')),
          _section('openRequests', 'requestsCursor', context.launchText(ne: 'तपाईंको जवाफ चाहिन्छ', en: 'Needs your reply')),
        ], const SizedBox(height: 100),
      ])),
    ];
    if (!widget.scrollable) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    return RefreshIndicator(onRefresh: _load, child: ListView(
      physics: const AlwaysScrollableScrollPhysics(), children: children));
  }
}
