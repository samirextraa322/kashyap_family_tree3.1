import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/event_photo_cache.dart';
import '../services/family_dates.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/family_date_tile.dart';
import '../widgets/heritage.dart';
import '../widgets/look/quiet_loading.dart';
import 'calendar_event_detail_screen.dart';
import '../widgets/look/app_icon.dart';

/// Events that are over, newest first, each with its first few photos.
class PastEventsScreen extends StatefulWidget {
  const PastEventsScreen({super.key, required this.api, this.now});

  final GenealogyApiService api;

  /// Clock override for tests.
  final DateTime Function()? now;

  @override
  State<PastEventsScreen> createState() => _PastEventsScreenState();
}

class _PastEventsScreenState extends State<PastEventsScreen> {
  late final int _session = widget.api.pushSessionGeneration;
  List<FamilyDateItem>? _events;
  Object? _error;

  bool get _current =>
      mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    widget.api.sessionChanges.addListener(_sessionChanged);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  void _sessionChanged() {
    if (!mounted || _current) return;
    setState(() => _events = null);
    Navigator.of(context).maybePop();
  }

  Future<void> _load() async {
    try {
      final raw = await widget.api.getPastCalendarEvents();
      if (!_current) return;
      setState(() {
        _events = parsePastEvents(raw, now: widget.now?.call());
        _error = null;
      });
    } catch (error) {
      if (_current) setState(() => _error = error);
    }
  }

  Future<void> _open(String eventId) async {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => CalendarEventDetailScreen(
                api: widget.api, eventId: eventId)));
    if (_current) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final events = _events;
    return Scaffold(
      appBar: AppBar(
          title: Text(copy(ne: 'बितेका कार्यक्रम', en: 'Past events'),
              style: Theme.of(context).textTheme.headlineSmall)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          itemCount:
              events == null || events.isEmpty ? 1 : events.length,
          itemBuilder: (context, index) {
            if (events == null) {
              return _error == null
                  ? const LoadingRows(count: 5)
                  : HeritageEmpty(
                      icon: AppGlyph.eventOff,
                      message: friendlyError(_error!,
                          nepali: context.usesNepali),
                      action: TextButton(style: context.redWords, 
                          onPressed: _load,
                          child: Text(copy(
                              ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry'))));
            }
            if (events.isEmpty) {
              return HeritageEmpty(
                  icon: AppGlyph.event,
                  message: copy(
                      ne: 'अहिलेसम्म कुनै कार्यक्रम बितेको छैन।',
                      en: 'No past events yet.'));
            }
            final item = events[index];
            return Column(
              key: ValueKey('past-event-${item.id}'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FamilyDateTile(
                    api: widget.api,
                    item: item,
                    isCurrent: () => _current,
                    showYear: true,
                    onOpen: () => _open(item.id)),
                _PastPhotos(
                    api: widget.api,
                    eventId: item.id,
                    onTap: () => _open(item.id)),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Up to four small pictures from the event's album; nothing when it has none
/// or the album cannot be read.
class _PastPhotos extends StatefulWidget {
  const _PastPhotos(
      {required this.api, required this.eventId, required this.onTap});

  final GenealogyApiService api;
  final String eventId;
  final VoidCallback onTap;

  @override
  State<_PastPhotos> createState() => _PastPhotosState();
}

class _PastPhotosState extends State<_PastPhotos> {
  final _pictures = <Uint8List>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final owner = widget.api.chatAccountId;
    if (owner == null) return;
    try {
      final response = await widget.api.listEventPhotos(widget.eventId, owner);
      final ids = [
        for (final entry in response['items'] as List)
          if (entry is Map && entry['status'] == 'READY' && entry['id'] is String)
            entry['id'] as String
      ].take(4);
      final cache = EventPhotoCache.of(widget.api);
      for (final id in ids) {
        final bytes = await cache.load(widget.eventId, id, 'thumbnail');
        if (!mounted || widget.api.chatAccountId != owner) return;
        if (bytes != null) setState(() => _pictures.add(bytes));
      }
    } catch (_) {
      // The row still opens the event, where the album says what is wrong.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_pictures.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 76, bottom: 8),
      child: Semantics(
        button: true,
        label: context.launchText(ne: 'फोटो', en: 'Photos'),
        child: InkWell(
          onTap: widget.onTap,
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final picture in _pictures)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(picture,
                    width: 56,
                    height: 56,
                    cacheWidth: 168,
                    fit: BoxFit.cover,
                    errorBuilder: (context, _, __) => ColoredBox(
                        color: context.colors.stone,
                        child: const SizedBox.square(dimension: 56))),
              ),
          ]),
        ),
      ),
    );
  }
}
