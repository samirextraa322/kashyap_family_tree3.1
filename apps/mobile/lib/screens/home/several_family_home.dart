import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../models/person.dart';
import '../../services/bs_calendar.dart';
import '../../services/calendar_time.dart';
import '../../services/close_family.dart';
import '../../services/family_places.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/home_preloader.dart';
import '../../services/last_seen.dart';
import '../../services/relation_to_me.dart';
import '../../theme/app_theme.dart';
import '../../widgets/family_places_view.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import '../../widgets/look/quiet_loading.dart';
import '../../widgets/nepal_day.dart';
import '../../widgets/person_avatar.dart';
import '../../widgets/stale_notice.dart';
import '../community/community_format.dart';
import '../home_cards.dart';
import '../our_roots_screen.dart';

/// Account Home keeps every row's source independently of Tree selection.
class SeveralFamilyHome extends StatefulWidget {
  const SeveralFamilyHome({
    super.key,
    required this.api,
    required this.header,
    this.scrollable = true,
    this.onLegacy,
    this.now,
    this.onPerson,
    this.onTree,
    this.onEvents,
    this.onCommunity,
    this.onCulture,
  });

  final GenealogyApiService api;
  final Widget header;
  final bool scrollable;
  final VoidCallback? onLegacy;
  final DateTime Function()? now;
  final ValueChanged<PersonSummary>? onPerson;
  final ValueChanged<String?>? onTree;
  final VoidCallback? onEvents;
  final VoidCallback? onCommunity;
  final VoidCallback? onCulture;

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
  final Map<String, MemoryImage> _familyPhotos = {};
  final Set<String> _requestedFamilyPhotos = {};
  int _epoch = 0;
  int _relativesSerial = 0;
  String? _relativesKey;
  PersonDetail? _relatives;
  late final bool _shareInitial =
      HomePreloader.of(widget.api).takeAggregateView();
  late final int _session = widget.api.pushSessionGeneration;
  String get _directory => widget.api.familyPlaces.places
      .map((p) => '${p.familyId}:${widget.api.familyPlaces.revisionOf(p.familyId)}')
      .join('|');
  late String _members = _directory;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.api.familyPlaces.addListener(_placesChanged);
    widget.api.withAccount(() {
      final saved = widget.api.lastSeen.peek(path);
      if (saved != null &&
          saved.value is Map &&
          saved.value['members'] == _members &&
          saved.value['home'] is Map) {
        _home = Map<String, dynamic>.from(saved.value['home'] as Map);
        _staleAt = saved.at;
      }
      return Future<void>.value();
    });
    _loadChosenRelatives();
    unawaited(_load(initial: true));
  }

  void _placesChanged() {
    _loadChosenRelatives();
    // A selection change leaves account Home alone; membership changes erase
    // rows and cursors before asking again.
    if (_members == _directory) return;
    _members = _directory;
    _epoch++;
    _pendingLoad = null;
    for (final img in _familyPhotos.values) {
      img.evict();
    }
    _familyPhotos.clear();
    _requestedFamilyPhotos.clear();
    setState(() {
      _home = null;
      _staleAt = null;
    });
    widget.api.withAccount(() => widget.api.lastSeen.remove(path));
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.api.familyPlaces.removeListener(_placesChanged);
    for (final img in _familyPhotos.values) {
      img.evict();
    }
    _familyPhotos.clear();
    super.dispose();
  }

  @override
  DateTime nepalNow() => widget.now?.call() ?? DateTime.now();

  @override
  void onNewNepalDay(DateTime previous) {
    unawaited(_load());
  }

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

  bool _current(int epoch) =>
      mounted &&
      epoch == _epoch &&
      widget.api.pushSessionGeneration == _session;

  Future<void> _loadPage({bool initial = false}) async {
    final epoch = ++_epoch;
    if (initial) {
      final saved =
          await widget.api.withAccount(() => widget.api.lastSeen.get(path));
      if (!_current(epoch)) return;
      if (saved != null &&
          saved.value is Map &&
          saved.value['members'] == _members &&
          saved.value['home'] is Map) {
        setState(() {
          _home = Map<String, dynamic>.from(saved.value['home'] as Map);
          _staleAt = saved.at;
          HomePreloader.of(widget.api).publishSeveralUnread(_home!);
        });
      }
    }
    try {
      final raw = await HomePreloader.of(widget.api)
          .aggregateHome(refresh: !initial || !_shareInitial);
      if (raw is! Map) throw const FormatException('Home unavailable');
      await HomePreloader.of(widget.api).waitUntilCanApply();
      if (!_current(epoch)) return;
      final value = Map<String, dynamic>.from(raw);
      await widget.api.withAccount(() => widget.api.lastSeen.put(path, {
            'members': _members,
            'home': {
              ...value,
              for (final section in ['comingDates', 'news', 'openRequests'])
                if (value[section] is Map)
                  section: {...value[section] as Map, 'nextCursor': null},
            }
          }));
      if (!_current(epoch)) return;
      setState(() {
        _home = value;
        _receivedAt = DateTime.now();
        _staleAt = null;
        _failed = false;
      });
    } catch (error) {
      if (!_current(epoch)) return;
      if (error is ApiRequestException &&
          error.statusCode == 404 &&
          widget.onLegacy != null) {
        HomePreloader.of(widget.api).aggregateUnavailable();
        widget.onLegacy!();
        return;
      }
      final refused = error is ApiRequestException &&
          (error.statusCode == 401 || error.statusCode == 403);
      if (refused) {
        await widget.api.withAccount(() => widget.api.lastSeen.remove(path));
      }
      if (!_current(epoch)) return;
      setState(() {
        _failed = true;
        if (refused) {
          _home = null;
          _staleAt = null;
        } else if (_home != null) {
          _staleAt ??= _receivedAt ?? DateTime.now();
        }
      });
    }
  }

  Future<void> _more(String section, String cursorKey) async {
    final part = _home?[section];
    if (part is! Map || part['nextCursor'] is! String || !_loading.add(section)) {
      return;
    }
    setState(() {});
    final epoch = _epoch;
    try {
      final query = Uri(
          queryParameters: {'limit': '20', cursorKey: part['nextCursor'] as String})
          .query;
      final raw = await widget.api.withAccount(() => widget.api.requestJsonLarge(
          '/me/home?$query',
          boundAccountId: widget.api.chatAccountId));
      if (!_current(epoch) || raw is! Map || raw[section] is! Map) return;
      final next = Map<String, dynamic>.from(raw[section] as Map);
      if (next['status'] == 'available') {
        next['items'] = [
          ...?(part['items'] as List?),
          ...?(next['items'] as List?)
        ];
      }
      setState(() {
        _home![section] = next;
      });
    } on ApiRequestException catch (error) {
      if (_current(epoch)) {
        if (error.statusCode == 400) {
          await _refreshSection(section, epoch);
        } else {
          _showError();
        }
      }
    } catch (_) {
      if (_current(epoch)) _showError();
    } finally {
      _loading.remove(section);
      if (mounted) setState(() {});
    }
  }

  Future<void> _refreshSection(String section, int epoch) async {
    try {
      final raw = await widget.api.withAccount(() => widget.api
          .requestJsonLarge(path, boundAccountId: widget.api.chatAccountId));
      if (!_current(epoch) || raw is! Map || raw[section] is! Map) return;
      setState(() {
        _home![section] = raw[section];
      });
    } catch (_) {
      if (_current(epoch)) _showError();
    }
  }

  void _showError() => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.launchText(
          ne: 'अहिले खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।',
          en: 'Could not open this now. Please try again.'))));

  void _openFamilySwitch() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
          child: FamilyPlacesView(api: widget.api),
        ),
      ),
    );
  }

  Map? _familyInfo(Object? familyId) {
    final families = _home?['families'];
    if (families is List) {
      for (final value in families) {
        if (value is Map && value['id'] == familyId) {
          return value;
        }
      }
    }
    return null;
  }

  FamilyPlace? _placeFor(Object? familyId) {
    if (familyId is! String) return null;
    for (final place in widget.api.familyPlaces.places) {
      if (place.familyId == familyId) return place;
    }
    return null;
  }

  String _familyNameForId(Object? familyId, {Object? fallback}) {
    final nepali = context.usesNepali;
    final family = _familyInfo(familyId);
    final place = _placeFor(familyId);
    final preferred = nepali
        ? (family?['nameNepali'] ??
            place?.nameNepali ??
            family?['nameEnglish'] ??
            place?.nameEnglish)
        : (family?['nameEnglish'] ??
            place?.nameEnglish ??
            family?['nameNepali'] ??
            place?.nameNepali);
    if (preferred is String && preferred.trim().isNotEmpty) {
      return preferred.trim();
    }
    if (fallback is String && fallback.trim().isNotEmpty) {
      return fallback.trim();
    }
    return '';
  }

  /// Uses the localized family name's first grapheme, matching the family switch.
  String _familyLetter(String localizedName) {
    final trimmed = localizedName.trim();
    if (trimmed.isEmpty) return '?';
    return trimmed.characters.first;
  }

  MemoryImage? _familyPhotoFor(Object? familyId) {
    if (familyId is! String) return null;
    final family = _familyInfo(familyId);
    final place = _placeFor(familyId);
    final rawUrl = family?['pictureUrl'] ?? place?.photoUrl;
    if (rawUrl is! String || rawUrl.trim().isEmpty) return null;
    final cacheKey = '$familyId|$rawUrl';
    final existing = _familyPhotos[cacheKey];
    if (existing != null) return existing;
    if (_requestedFamilyPhotos.add(cacheKey)) {
      final epoch = _epoch;
      unawaited(widget.api.downloadFamilyPicture(familyId, rawUrl).then(
        (Uint8List bytes) {
          if (!_current(epoch)) return;
          setState(() {
            _familyPhotos[cacheKey] = MemoryImage(bytes);
          });
        },
        onError: (Object _) {
          // Leave letter avatar if picture cannot load.
        },
      ));
    }
    return null;
  }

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
      final result = await widget.api.withFamily(
          family,
          () async => endpoint == null
              ? row
              : await widget.api.requestJson(endpoint));
      if (!mounted ||
          widget.api.pushSessionGeneration != _session ||
          !widget.api.familyPlaces.contains(family)) {
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => ListenableBuilder(
          listenable: Listenable.merge([
            widget.api.familyPlaces,
            widget.api.sessionChanges,
          ]),
          builder: (sheetContext, _) {
            if (widget.api.pushSessionGeneration != _session ||
                !widget.api.familyPlaces.contains(family)) {
              return const SizedBox.shrink();
            }
            final title = (result is Map ? result['title'] : null) ??
                row['title'] ??
                sheetContext.launchText(
                    ne: 'तपाईंको जवाफ चाहिएको', en: 'Needs your reply');
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _familyTag(sheetContext, row),
                    const SizedBox(height: 8),
                    Text('$title',
                        style: Theme.of(sheetContext).textTheme.titleLarge),
                    if (result is Map && result['content'] is String) ...[
                      const SizedBox(height: 8),
                      Text(result['content'] as String,
                          style: Theme.of(sheetContext).textTheme.bodyLarge),
                    ],
                    if (result is Map && result['location'] is String) ...[
                      const SizedBox(height: 8),
                      Text(result['location'] as String,
                          style: Theme.of(sheetContext).textTheme.bodySmall),
                    ],
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: Text(sheetContext.launchText(
                          ne: 'बन्द गर्नुहोस्', en: 'Close')),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    } catch (_) {
      if (mounted) _showError();
    }
  }

  /// Quiet family pill matching the family switch sheet's circle colours & letter.
  Widget _familyTag(BuildContext context, Map row) {
    final name = _familyNameForId(row['familyId'], fallback: row['familyName']);
    if (name.isEmpty) return const SizedBox.shrink();
    final letter = _familyLetter(name);
    final photo = _familyPhotoFor(row['familyId']);
    final brightness = Theme.of(context).brightness;
    final (bg, fg) =
        HeritageAvatar.colorsFor(letter, brightness: brightness);
    final isDark = brightness == Brightness.dark;
    return Semantics(
      label: name,
      child: Container(
        padding: const EdgeInsets.fromLTRB(3, 2, 10, 2),
        decoration: BoxDecoration(
          color: bg.withValues(alpha: isDark ? 0.65 : 0.7),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: HeritageAvatar(name: letter, size: 20, photo: photo),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: fg,
                      height: 1.25,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Parses the Nepali BS day from `dateBs` or converts from an ISO AD `date`.
  BsDay? _bsDayFor(Map row) {
    final rawBs = row['dateBs'];
    if (rawBs is String && rawBs.trim().isNotEmpty) {
      final parsed = BsDay.parse(rawBs.trim());
      if (parsed != null) return parsed;
    }
    final rawDate = row['date'];
    if (rawDate is String && rawDate.trim().isNotEmpty) {
      final isoOnly = parseIsoDateOnly(rawDate.trim());
      if (isoOnly != null) return BsDay.fromAd(isoOnly);
      final dt = DateTime.tryParse(rawDate.trim());
      if (dt != null) {
        final wall = nepalWallClock(dt);
        return BsDay.fromAd(DateTime.utc(wall.year, wall.month, wall.day));
      }
    }
    return null;
  }

  Widget _dateBlock(BuildContext context, Map row) {
    final colors = context.colors;
    final bs = _bsDayFor(row);
    if (bs != null) {
      return DateTile(
        day: context.bsNumber(bs.day),
        month: context.bsMonthName(bs.month),
        color: colors.field,
      );
    }
    final rawDate = row['date'];
    if (rawDate is String && rawDate.trim().isNotEmpty) {
      final parsed =
          parseIsoDateOnly(rawDate.trim()) ?? DateTime.tryParse(rawDate.trim());
      if (parsed != null) {
        final wall = parseIsoDateOnly(rawDate.trim()) ?? nepalWallClock(parsed);
        final parts =
            friendlyDate(wall, nepali: context.usesNepali).split(' ');
        if (parts.length >= 2) {
          return DateTile(
            day: parts[0],
            month: parts[1],
            color: colors.field,
          );
        }
      }
    }
    return Container(
      width: 62,
      height: 56,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(16),
      ),
      child: AppIcon(AppGlyph.event, size: 22, color: colors.muted),
    );
  }

  String _dateSubtitle(BuildContext context, Map row) {
    final lines = <String>[];
    final rawBs = row['dateBs'];
    final rawDate = row['date'];
    if (rawDate is String && rawDate.trim().isNotEmpty) {
      lines.add(friendlyEventDateTime(rawDate, nepali: context.usesNepali));
    } else if (rawBs is String && rawBs.trim().isNotEmpty) {
      lines.add(context.bsText(rawBs));
    }
    final location = row['location'];
    if (location is String && location.trim().isNotEmpty) {
      lines.add(location.trim());
    }
    return lines.join('\n');
  }

  Widget _comingDateCard(BuildContext context, Map row) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final kind = row['kind'];
    final isBirthday = kind == 'BIRTHDAY';
    final isRemembrance = kind == 'REMEMBRANCE';
    final title = (row['title'] is String && (row['title'] as String).trim().isNotEmpty)
        ? (row['title'] as String).trim()
        : isBirthday
            ? copy(ne: 'जन्मदिन', en: 'Birthday')
            : isRemembrance
                ? copy(ne: 'स्मृति दिवस', en: 'Remembrance day')
                : copy(ne: 'परिवारको कार्यक्रम', en: 'Family event');
    final meta = _dateSubtitle(context, row);
    final subtitle = isBirthday
        ? [copy(ne: 'जन्मदिन', en: 'Birthday'), if (meta.isNotEmpty) meta]
            .join(' · ')
        : isRemembrance
            ? [
                copy(ne: 'स्मृति दिवस', en: 'Remembrance day'),
                if (meta.isNotEmpty) meta
              ].join(' · ')
            : meta;
    final lead = isBirthday
        ? SizedBox(
            width: 62,
            child: Center(child: HeritageAvatar(name: title, size: 46)),
          )
        : _dateBlock(context, row);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _familyTag(context, row),
        const SizedBox(height: 6),
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.colors.muted,
            ),
          ),
        ],
      ],
    );
    return SoftCard(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(row),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow =
                  box.maxWidth / MediaQuery.textScalerOf(context).scale(1) <
                      230;
              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    lead,
                    const SizedBox(height: 8),
                    words,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  lead,
                  const SizedBox(width: 12),
                  Expanded(child: words),
                  const SizedBox(width: 4),
                  AppIcon(AppGlyph.next,
                      size: 18, color: context.colors.muted),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _postCard(BuildContext context, Map row) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final usesNepali = context.usesNepali;
    final rawAuthor = (usesNepali
            ? (row['authorNameNepali'] ?? row['authorNameEnglish'])
            : (row['authorNameEnglish'] ?? row['authorNameNepali'])) ??
        row['authorName'];
    final author = communityAuthorName(rawAuthor, nepali: usesNepali);
    final time = communityRelativeTime(
      row['date'],
      nepali: usesNepali,
      now: widget.now?.call(),
    );
    final location = row['location'];
    final subParts = <String>[
      if (time.isNotEmpty) time,
      if (location is String && location.trim().isNotEmpty) location.trim(),
    ];
    final title = row['title'] is String ? (row['title'] as String).trim() : '';
    final content =
        row['content'] is String ? (row['content'] as String).trim() : '';
    final media = row['media'];
    final hasMedia = media is Map &&
        media['assetId'] is String &&
        (media['assetId'] as String).isNotEmpty &&
        row['familyId'] is String &&
        row['id'] is String;
    final likes = row['likesCount'] is num ? (row['likesCount'] as num).toInt() : null;
    final comments =
        row['commentsCount'] is num ? (row['commentsCount'] as num).toInt() : null;
    final avatar = row['authorPhoto'] is Map
        ? MemberAvatar(api: widget.api, photo: row['authorPhoto'], name: author)
        : HeritageAvatar(name: author, size: 44);
    return SoftCard(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(row),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  avatar,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          author,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (subParts.isNotEmpty)
                          Text(
                            subParts.join(' · '),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        const SizedBox(height: 4),
                        _familyTag(context, row),
                      ],
                    ),
                  ),
                ],
              ),
              if (title.isNotEmpty || content.isNotEmpty) ...[
                const SizedBox(height: 10),
                if (title.isNotEmpty && content.isNotEmpty) ...[
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(content, style: theme.textTheme.bodyLarge),
                ] else
                  Text(
                    content.isNotEmpty ? content : title,
                    style: theme.textTheme.bodyLarge,
                  ),
              ],
              if (hasMedia)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: _ScopedPostPhoto(
                    api: widget.api,
                    familyId: row['familyId'] as String,
                    postId: row['id'] as String,
                    assetId: media['assetId'] as String,
                  ),
                ),
              if (likes != null || comments != null) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 18,
                  runSpacing: 6,
                  children: [
                    if (likes != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(AppGlyph.heart,
                              size: 18, color: colors.muted),
                          const SizedBox(width: 6),
                          Text(
                            communityNumber(likes, nepali: usesNepali),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    if (comments != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(AppGlyph.chat,
                              size: 18, color: colors.muted),
                          const SizedBox(width: 6),
                          Text(
                            communityNumber(comments, nepali: usesNepali),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ] else if (row['commentsEnabled'] == true) ...[
                const SizedBox(height: 6),
                Text(
                  copy(ne: 'टिप्पणी हेर्नुहोस्', en: 'View replies'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _requestCard(BuildContext context, Map row) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final kind = row['kind'];
    final rawTitle = row['title'];
    final title = (rawTitle is String && rawTitle.trim().isNotEmpty)
        ? rawTitle.trim()
        : copy(ne: 'तपाईंको जवाफ चाहिएको', en: 'Needs your reply');
    final reason = switch (kind) {
      'LINK_REQUEST' => copy(
          ne: 'परिवार जोड्ने अनुरोध', en: 'Request to connect in the tree'),
      'RELATIVE_INVITATION' => copy(
          ne: 'तपाईंले पठाउनुभएको निम्तो पर्खँदै छ',
          en: 'Waiting on your invitation'),
      'ADDITION_TO_CONFIRM' => copy(
          ne: 'थपिएको आफन्त पक्का गर्नुहोस्',
          en: 'Please confirm this relative'),
      _ => copy(ne: 'हेरेर जवाफ दिनुहोस्', en: 'Open to reply'),
    };
    final date = row['date'] is String
        ? communityRelativeTime(row['date'],
            nepali: context.usesNepali, now: widget.now?.call())
        : '';
    final lead = (rawTitle is String && rawTitle.trim().isNotEmpty)
        ? HeritageAvatar(name: rawTitle.trim(), size: 46)
        : Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.marigoldSoft,
              shape: BoxShape.circle,
            ),
            child: AppIcon(AppGlyph.shield, size: 22, color: colors.marigoldInk),
          );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _familyTag(context, row),
        const SizedBox(height: 6),
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          [reason, if (date.isNotEmpty) date].join('\n'),
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
      ],
    );
    final action = OutlinedButton(
      onPressed: () => _open(row),
      child: Text(copy(ne: 'जाँच्नुहोस्', en: 'Check')),
    );
    return SoftCard(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(row),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow =
                  box.maxWidth / MediaQuery.textScalerOf(context).scale(1) <
                      250;
              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        lead,
                        const SizedBox(width: 12),
                        Expanded(child: words),
                      ],
                    ),
                    const SizedBox(height: 10),
                    action,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  lead,
                  const SizedBox(width: 12),
                  Expanded(child: words),
                  const SizedBox(width: 10),
                  action,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _emptyCard(BuildContext context, AppGlyph glyph, String message) {
    final colors = context.colors;
    return SoftCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.field,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: AppIcon(glyph, size: 20, color: colors.muted),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: colors.muted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _unavailableCard(BuildContext context, IconData icon) => SoftCard(
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: HeritageEmpty(
            icon: icon,
            message: context.launchText(
              ne: 'यो जानकारी अहिले उपलब्ध छैन।',
              en: 'This information is unavailable right now.',
            ),
          ),
        ),
      );

  // A separate request generation keeps late person answers out of a new family.
  void _loadChosenRelatives() {
    final places = widget.api.familyPlaces;
    final chosen = places.places
        .where((p) => p.familyId == places.chosenFamilyId).firstOrNull;
    final key = chosen == null ? null
        : '${chosen.familyId}:${chosen.personId}:${places.revisionOf(chosen.familyId)}';
    if (_relativesKey == key) return;
    _relativesKey = key;
    final serial = ++_relativesSerial;
    _relatives = null;
    if (chosen == null || chosen.personId == null) return;
    final personId = chosen.personId!;
    bool current() => mounted && serial == _relativesSerial &&
        widget.api.pushSessionGeneration == _session;
    unawaited(() async {
      try {
        await widget.api.withFamily(chosen.familyId, () async {
          final path = '/genealogy/people/$personId';
          void takeSaved(Saved? saved) {
            if (!current() || saved == null || saved.value is! Map) return;
            try {
              final person = PersonDetail.fromJson(
                  Map<String, dynamic>.from(saved.value as Map));
              setState(() => _relatives = person);
            } catch (_) {
              // A damaged saved copy must not prevent the fresh request.
            }
          }
          takeSaved(widget.api.lastSeen.peek(path));
          final asked = widget.api.getPerson(personId)..ignore();
          if (_relatives == null) takeSaved(await widget.api.lastSeen.get(path));
          final person = await asked;
          if (current()) setState(() => _relatives = person);
        });
      } catch (_) {
        // Saved relatives remain usable offline; an old family's answer is ignored.
      }
    }());
  }

  Widget _myFamilySection(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final usesNepali = context.usesNepali;
    return ListenableBuilder(
      listenable: widget.api.familyPlaces,
      builder: (context, _) {
        final places = widget.api.familyPlaces;
        final chosen = places.places
            .where((p) => p.familyId == places.chosenFamilyId)
            .firstOrNull ??
            places.places.firstOrNull;
        final familyName = chosen == null
            ? ''
            : _familyNameForId(chosen.familyId,
                fallback: chosen.name(usesNepali));
        final displayName = familyName.isNotEmpty
            ? familyName
            : copy(ne: 'परिवार', en: 'Family');
        final letter = _familyLetter(displayName);
        final photo = chosen == null ? null : _familyPhotoFor(chosen.familyId);
        final ownName = chosen?.own(usesNepali);
        final countText = localDigits(
          copy(
            ne: '${places.places.length} परिवार',
            en: '${places.places.length} families',
          ),
          nepali: usesNepali,
        );
        final subLines = <String>[
          if (ownName != null && ownName.trim().isNotEmpty)
            copy(ne: 'तपाईं $ownName', en: 'You are $ownName'),
          [
            if (chosen?.visiblePeopleCount case final people?)
              copy(
                ne: '${localDigits('$people', nepali: true)} जना',
                en: '$people people',
              ),
            if (places.places.length > 1) countText,
          ].join(' · '),
        ].where((line) => line.isNotEmpty).toList();
        final people = _relatives == null
            ? <PersonSummary>[] : closeFamilyOf(_relatives!);
        final roles = _relatives == null
            ? <String, RelationToMe>{} : closeFamilyRoles(_relatives!);
        final tileWidth =
            MediaQuery.textScalerOf(context).scale(1) > 1.2 ? 116.0 : 84.0;
        final nameStyle = theme.textTheme.titleSmall;

        Widget circleTile({
          Key? key,
          required VoidCallback? onTap,
          required Widget avatar,
          required String label,
          String? role,
        }) =>
            SizedBox(
              width: tileWidth,
              child: InkWell(
                key: key,
                onTap: onTap,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    children: [
                      avatar,
                      const SizedBox(height: 6),
                      Text(
                        label,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: nameStyle,
                      ),
                      if (role != null)
                        Text(
                          role,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ),
            );

        return Column(
          key: const ValueKey('several-home-my-family'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HomeSectionTitle(
              copy(ne: 'मेरो परिवार', en: 'My family'),
              action: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: colors.muted,
                  minimumSize: const Size(48, 48),
                ),
                onPressed: widget.onTree == null
                    ? null
                    : () => widget.onTree!(chosen?.personId),
                child: Text(
                  copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'View tree'),
                ),
              ),
            ),
            const SizedBox(height: 4),
            SoftCard(
              margin: const EdgeInsets.only(bottom: 12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('several-home-switch-family'),
                onTap: _openFamilySwitch,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final narrow = box.maxWidth /
                              MediaQuery.textScalerOf(context).scale(1) <
                          250;
                      final switchBtn = TextButton.icon(
                        style: TextButton.styleFrom(
                          backgroundColor: colors.field,
                          foregroundColor: colors.text,
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: const StadiumBorder(),
                        ),
                        onPressed: _openFamilySwitch,
                        icon: const Icon(Icons.expand_more, size: 18),
                        label: Text(copy(ne: 'बदल्नुहोस्', en: 'Switch')),
                      );
                      final info = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (subLines.isNotEmpty)
                            Text(
                              subLines.join('\n'),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                        ],
                      );
                      if (narrow) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                HeritageAvatar(
                                    name: letter, size: 44, photo: photo),
                                const SizedBox(width: 12),
                                Expanded(child: info),
                              ],
                            ),
                            const SizedBox(height: 8),
                            switchBtn,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          HeritageAvatar(name: letter, size: 44, photo: photo),
                          const SizedBox(width: 12),
                          Expanded(child: info),
                          const SizedBox(width: 8),
                          switchBtn,
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (people.isNotEmpty)
                    for (final p in people) ...[
                      circleTile(
                        onTap: widget.onPerson == null
                            ? null
                            : () => widget.onPerson!(p),
                        avatar: PersonAvatar(
                          key: ValueKey('${chosen?.familyId}:${p.id}'),
                          api: widget.api,
                          personId: p.id,
                          photoVersion: p.photoVersion,
                          name: p.displayName(usesNepali),
                          size: 56,
                          deceased: p.livingStatus == LivingStatus.deceased,
                        ),
                        label: p
                            .displayName(usesNepali)
                            .split(RegExp(r'\s+'))
                            .first,
                        role: closeRoleLabel(roles[p.id],
                            nepali: usesNepali, gender: p.gender),
                      ),
                      const SizedBox(width: 6),
                    ]

                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _shareRow(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final chosen = widget.api.familyPlaces.places
        .where((p) => p.familyId == widget.api.familyPlaces.chosenFamilyId)
        .firstOrNull;
    final ownName = chosen?.own(context.usesNepali)?.trim() ?? '';
    return SoftCard(
      key: const ValueKey('several-home-composer'),
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onCommunity,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                HeritageAvatar(
                  name: ownName.isEmpty ? copy(ne: 'म', en: 'Me') : ownName,
                  size: 36,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    copy(
                      ne: 'परिवारसँग साझा गर्नुहोस्',
                      en: 'Share with your family',
                    ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AppIcon(AppGlyph.photo, size: 22, color: colors.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _cultureCard(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    return SoftCard(
      key: const ValueKey('several-home-culture'),
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onCulture,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      copy(ne: 'संस्कृति', en: 'Culture'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      copy(
                        ne: 'कथा र परम्पराहरू',
                        en: 'Stories and traditions',
                      ),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      copy(
                        ne: 'हाम्रो समुदायले साझा गरेका कथाहरू पढ्नुहोस्',
                        en: 'Read stories shared by your families',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.marigoldSoft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(Icons.menu_book_outlined,
                    size: 26, color: colors.marigoldInk),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _moreButton(String key, String cursor,
          {String? labelNe, String? labelEn}) =>
      Center(
        child: TextButton(
          key: ValueKey('more-$key'),
          style: TextButton.styleFrom(
            minimumSize: const Size(88, 48),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            shape: const StadiumBorder(),
          ),
          onPressed: _loading.contains(key) ? null : () => _more(key, cursor),
          child: Text(context.launchText(
            ne: labelNe ?? 'थप हेर्नुहोस्',
            en: labelEn ?? 'More',
          )),
        ),
      );

  Widget _comingSection(BuildContext context) {
    final copy = context.launchText;
    final part = _home?['comingDates'];
    final rows =
        part is Map && part['items'] is List ? part['items'] as List : const [];
    final unavailable = part is! Map || part['status'] != 'available';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionTitle(
          copy(ne: 'आउने कार्यक्रम', en: 'Coming up'),
          action: TextButton(
            onPressed: widget.onEvents,
            child: Text(copy(ne: 'सबै कार्यक्रम', en: 'All events')),
          ),
        ),
        const SizedBox(height: 4),
        if (unavailable)
          _unavailableCard(context, Icons.event_busy_outlined)
        else if (rows.isEmpty)
          _emptyCard(
            context,
            AppGlyph.event,
            copy(
              ne: 'अर्को ३० दिनमा कुनै पारिवारिक मिति छैन।',
              en: 'No family dates in the next 30 days.',
            ),
          )
        else
          for (final row in rows.whereType<Map>()) _comingDateCard(context, row),
        if (_staleAt == null && part is Map && part['nextCursor'] is String)
          _moreButton('comingDates', 'datesCursor',
              labelNe: 'थप देखाउनुहोस्', labelEn: 'Show more'),
      ],
    );
  }

  Widget _newsSection(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final part = _home?['news'];
    final rows =
        part is Map && part['items'] is List ? part['items'] as List : const [];
    final unavailable = part is! Map || part['status'] != 'available';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionTitle(
          copy(ne: 'परिवारका खबर', en: 'Family news'),
          action: TextButton.icon(
            key: const ValueKey('home-news-share'),
            style: TextButton.styleFrom(
              backgroundColor: colors.softPeach,
              foregroundColor: colors.accent,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: const StadiumBorder(),
            ),
            onPressed: widget.onCommunity,
            icon: AppIcon(AppGlyph.plus, size: 16, color: colors.accent),
            label: Text(copy(ne: 'साझा गर्नुहोस्', en: 'Share')),
          ),
        ),
        const SizedBox(height: 6),
        _shareRow(context),
        if (unavailable)
          _unavailableCard(context, Icons.article_outlined)
        else if (rows.isEmpty)
          _emptyCard(
            context,
            AppGlyph.chat,
            copy(
              ne: 'अहिले परिवारका खबर छैनन्।',
              en: 'No family news yet.',
            ),
          )
        else
          for (final row in rows.whereType<Map>()) _postCard(context, row),
        if (_staleAt == null && part is Map && part['nextCursor'] is String)
          _moreButton('news', 'newsCursor'),
      ],
    );
  }

  Widget _requestsSection(BuildContext context) {
    final copy = context.launchText;
    final part = _home?['openRequests'];
    final rows =
        part is Map && part['items'] is List ? part['items'] as List : const [];
    final unavailable = part is! Map || part['status'] != 'available';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionTitle(
          copy(ne: 'तपाईंको जवाफ चाहिएको', en: 'Needs your reply'),
        ),
        const SizedBox(height: 4),
        if (unavailable)
          _unavailableCard(context, Icons.inbox_outlined)
        else if (rows.isEmpty)
          _emptyCard(
            context,
            AppGlyph.shield,
            copy(
              ne: 'अहिले केही छैन।',
              en: 'Nothing here right now.',
            ),
          )
        else
          for (final row in rows.whereType<Map>()) _requestCard(context, row),
        if (_staleAt == null && part is Map && part['nextCursor'] is String)
          _moreButton('openRequests', 'requestsCursor'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final unread = _home?['unread'];
    final unreadUnavailable =
        _home != null && unread is Map && unread['status'] != 'available';
    final children = <Widget>[
      Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.textScalerOf(context).scale(10) > 12 ? 0 : 6,
        ),
        child: widget.header,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_staleAt != null) ...[
              StaleNotice(
                savedAt: _staleAt!,
                onRetry: _load,
                retryKey: 'several-home',
              ),
              const SizedBox(height: 12),
            ],
            if (_home == null && !_failed) ...[
              const LoadingCard(height: 84),
              const SizedBox(height: 12),
              const LoadingFaces(),
              const SizedBox(height: 12),
              const LoadingCard(height: 112),
            ],
            if (_home == null && _failed)
              SoftCard(
                margin: const EdgeInsets.only(bottom: 16),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: HeritageEmpty(
                    icon: Icons.cloud_off_outlined,
                    message: context.launchText(
                      ne: 'अहिले परिवारको जानकारी लोड हुन सकेन।',
                      en: 'Could not load your families right now.',
                    ),
                    action: TextButton(
                      onPressed: _load,
                      child: Text(
                        context.launchText(
                          ne: 'फेरि प्रयास गर्नुहोस्',
                          en: 'Try again',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_home != null) ...[
              if (unreadUnavailable)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    context.launchText(
                      ne: 'नपढिएका सन्देशको संख्या अहिले उपलब्ध छैन।',
                      en: 'Unread counts are unavailable right now.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.colors.muted,
                        ),
                  ),
                ),
              _comingSection(context),
              const SizedBox(height: 10),
              _myFamilySection(context),
              const SizedBox(height: 14),
              _newsSection(context),
              const SizedBox(height: 12),
              _requestsSection(context),
              const SizedBox(height: 12),
              _cultureCard(context),
              OurRootsCard(api: widget.api),
            ],
            SizedBox(height: MediaQuery.paddingOf(context).bottom + 24),
          ],
        ),
      ),
    ];
    if (!widget.scrollable) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: StatusShade(
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: children,
        ),
      ),
    );
  }
}

/// Loads a post photo strictly under the post's own family scope.
class _ScopedPostPhoto extends StatefulWidget {
  const _ScopedPostPhoto({
    required this.api,
    required this.familyId,
    required this.postId,
    required this.assetId,
  });

  final GenealogyApiService api;
  final String familyId;
  final String postId;
  final String assetId;

  @override
  State<_ScopedPostPhoto> createState() => _ScopedPostPhotoState();
}

class _ScopedPostPhotoState extends State<_ScopedPostPhoto> {
  Uint8List? _bytes;
  bool _failed = false;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_ScopedPostPhoto old) {
    super.didUpdateWidget(old);
    if (old.familyId != widget.familyId ||
        old.postId != widget.postId ||
        old.assetId != widget.assetId) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final serial = ++_serial;
    final owner = widget.api.chatAccountId;
    if (owner == null) return;
    try {
      final response = await widget.api.withFamily(
        widget.familyId,
        () => widget.api.communityMedia(
          '/posts/${Uri.encodeComponent(widget.postId)}/media/${Uri.encodeComponent(widget.assetId)}?variant=thumbnail',
          owner,
        ),
      );
      if (!mounted || serial != _serial) return;
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        setState(() {
          _bytes = response.bodyBytes;
          _failed = false;
        });
      } else {
        setState(() => _failed = true);
      }
    } catch (_) {
      if (mounted && serial == _serial) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final width = MediaQuery.sizeOf(context).width;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Material(
        color: context.colors.field,
        child: bytes != null
            ? AspectRatio(
                aspectRatio: 4 / 3,
                child: Image(
                  image: ResizeImage(
                    MemoryImage(bytes),
                    width: (width * MediaQuery.devicePixelRatioOf(context))
                        .round()
                        .clamp(1, 2048),
                  ),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => const SizedBox(
                    height: 120,
                    child: Center(
                      child: Icon(Icons.broken_image_outlined, size: 32),
                    ),
                  ),
                ),
              )
            : SizedBox(
                height: _failed ? 88 : 140,
                width: double.infinity,
                child: Center(
                  child: _failed
                      ? Icon(Icons.broken_image_outlined,
                          size: 28, color: context.colors.muted)
                      : AppIcon(AppGlyph.photo,
                          size: 28, color: context.colors.muted),
                ),
              ),
      ),
    );
  }
}
