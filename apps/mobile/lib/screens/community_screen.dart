import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../services/away_time.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/post_audience.dart';
import '../theme/app_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/heritage.dart';
import '../widgets/look/page_header.dart';
import '../widgets/look/app_icon.dart';
import '../localization/member_name.dart';
import '../widgets/content_report_dialog.dart';
import 'blocked_people_screen.dart' show confirmBlockMember;
import 'community/community_audience.dart';
import 'community/community_comments_screen.dart';
import 'community/community_editors.dart';
import 'community/community_filters.dart';
import 'community/community_write.dart';
import '../widgets/look/page_action_button.dart';
import 'calendar_event_detail_screen.dart';
import 'calendar_events_screen.dart' show addCalendarEvent;
import 'community/community_format.dart';
import 'community/community_photo.dart';
import 'community/community_post_card.dart';
import 'community/community_refresh.dart';
import 'home/home_feed_slivers.dart' show NewFamilyNewsButton;
import 'social_membership.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/stale_notice.dart';

class CommunityScreen extends StatefulWidget {
  const CommunityScreen({
    super.key,
    required this.apiService,
    this.reelsOnly = false,
    this.onFindFamily,
    this.onSignIn,
    this.messagesAction,
    this.draft,
    this.draftFamily,
    this.now,
  });

  final GenealogyApiService apiService;
  final bool reelsOnly;
  final VoidCallback? onFindFamily;
  final VoidCallback? onSignIn;
  final Widget? messagesAction;

  /// A post written on another page, sent as soon as this one opens.
  final Map<String, dynamic>? draft;
  final FamilyOperation? draftFamily;

  /// Clock override for tests.
  final DateTime Function()? now;

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen>
    with WidgetsBindingObserver {
  List<dynamic> _posts = [];

  /// Newer posts waiting for a tap while the reader is further down.
  List<Map>? _newer;
  late final ScrollController _scroll;
  late int _memoryEpoch;
  double _offset = 0;

  /// The everyday news page is kept; a page opened for one thing is not.
  bool get _remembers => !widget.reelsOnly && widget.draft == null;
  String get _memoryKey => 'community:${_family.familyId}';
  final _away = AwayTime();
  late final StreamSubscription<String> _gone;

  CommunityFilter _filter = CommunityFilter.all;

  /// Where the older posts begin; null when there are none.
  String? _next;
  bool _listLoading = false;
  String? _listError;
  DateTime? _savedAt;
  DateTime? _staleAt;
  bool _loadingMore = false;
  bool _moreFailed = false;
  int _more = 0;

  /// A post was written that the chosen filter would not show.
  bool _showedAll = false;
  bool _canAnnounce = false;
  final _list = GlobalKey();
  final _write = GlobalKey<PageActionButtonState>();

  /// A page of the news holds at most this many posts.
  static const _pageSize = 50;
  bool _reels = false;
  bool _reelsEnabled = false;
  bool _loading = true;
  bool _busy = false;
  bool _queue = false;
  String? _error;
  String? _noticeKey;
  bool _canCompose = false;
  bool _canModerate = false;
  SocialAccess _access = SocialAccess.checking;
  int _loadRevision = 0;
  late final int _session;

  late final _family = widget.apiService.captureFamily();

  /// Posts not sent yet. The tab is rebuilt whenever another one was open, so
  /// its own are kept beside the session; a page opened for one draft keeps
  /// them itself.
  late final List<_Outgoing> _outgoing;
  static final _unsent = Expando<Map<String, (int, List<_Outgoing>)>>('unsent posts');
  static final _watchingUnsent = Expando<bool>();

  List<_Outgoing> _keptOutgoing() {
    if (widget.draft != null) return [];
    final partitions = _unsent[widget.apiService]??= {};
    final key = widget.apiService.familyPlaces.slot(_family.familyId);
    if (_watchingUnsent[widget.apiService] != true) {
      _watchingUnsent[widget.apiService] = true;
      final api = widget.apiService;
      void purge() {
        partitions
            .removeWhere((_, value) => value.$1 != api.pushSessionGeneration);
        for (final value in partitions.values) {
          value.$2.removeWhere((item) => !item.family.available);
        }
      }

      api.sessionChanges.addListener(purge);
      api.localDataCleared.addListener(purge);
    }
    final kept = partitions[key];
    partitions.removeWhere((_, value) => value.$1 != _session);
    if (kept != null && kept.$1 == _session) return kept.$2;
    final fresh = <_Outgoing>[];
    partitions[key] = (_session, fresh);
    return fresh;
  }

  final Map<String, Uint8List> _photoCache = {};

  bool get _current =>
      mounted && widget.apiService.pushSessionGeneration == _session&&
      _family.isCurrent;

  @override
  void initState() {
    super.initState();
    _session = widget.apiService.pushSessionGeneration;
    _family;
    _outgoing = _keptOutgoing();
    widget.apiService.sessionChanges.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    _gone = widget.apiService.gonePosts.listen(_dropPost);
    _reels = widget.reelsOnly;
    // The news as it was left, in its place, while the server is asked again.
    _memoryEpoch = widget.apiService.pageMemory.epoch;
    final memory = _remembers && widget.apiService.authToken != null
        ? widget.apiService.pageMemory.read<_CommunityMemory>(_memoryKey)
        : null;
    _offset = memory?.offset ?? 0;
    _scroll = ScrollController(initialScrollOffset: _offset)
      ..addListener(() => _offset = _scroll.offset);
    if (memory != null) {
      _posts = memory.posts;
      _next = memory.next;
      _filter = memory.filter;
      _savedAt = memory.savedAt;
      _canCompose = memory.canCompose;
      _canModerate = memory.canModerate;
      _canAnnounce = memory.canAnnounce;
      _reelsEnabled = memory.reelsEnabled;
      _access = SocialAccess.admitted;
      _loading = false;
    }
    unawaited(_loadCapabilities());
    if (!widget.reelsOnly) unawaited(_loadRoles());
    if (memory == null) {
      _load();
    } else {
      unawaited(_refreshQuietly());
    }
    final draft = widget.draft;
    if (draft != null) {
      final copy = Map<String, dynamic>.from(draft);
      final target = copy.remove('familyId');
      final family = target is String &&
              widget.apiService.familyPlaces.contains(target)
          ? widget.apiService.captureFamilyFor(target)
          : (widget.draftFamily ?? _family);
      unawaited(_send(copy, family));
    }
    // On its way when the tab was left: the same post again, never a second one.
    for (final waiting in [..._outgoing]) {
      if (draft == null && waiting.error == null) {
        waiting.tried = true;
        unawaited(_deliver(waiting));
      }
    }
  }

  /// The server no longer shows this post to the person holding the phone.
  void _dropPost(String id) {
    bool about(Object? post) => post is Map && post['id'] == id;
    if (!mounted || !_posts.any(about) && !(_newer?.any(about) ?? false)) {
      return;
    }
    setState(() {
      _posts = [..._posts.where((post) => !about(post))];
      _newer = _newer?.where((post) => !about(post)).toList();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final now = widget.now?.call() ?? DateTime.now();
    if (_away.backAfterLong(state, now) &&
        _current &&
        _access == SocialAccess.admitted) {
      unawaited(_refreshQuietly());
    }
  }

  /// New counts and posts without moving the page. A failure changes nothing.
  Future<void> _refreshQuietly() async {
    final api = widget.apiService;
    if (!_current || _busy || _loading || api.authToken == null) return;
    final revision = ++_loadRevision;
    final asked = api.pageMemory.epoch;
    final List<Map> fresh;
    final String? next;
    try {
      final page = await _fetch(atLeast: _posts.length);
      fresh = [...page.$1.whereType<Map>()];
      next = page.$2;
    } catch (error) {
      if (!_current || revision != _loadRevision) return;
      // Out of the community, not just out of reach.
      if (const {401, 403}.contains(failureStatus(error))) {
        await _load();
      } else if (_posts.isNotEmpty) {
        setState(() => _staleAt = _savedAt ?? (widget.now?.call() ?? DateTime.now()));
      }
      return;
    }
    if (!_current || revision != _loadRevision) return;
    final shown = _posts.whereType<Map>().toList();
    _forgetGone(shown, fresh, older: next != null);
    // Asked since the last change: this may be remembered again.
    _memoryEpoch = asked;
    final readingBelow = _scroll.hasClients && _scroll.offset > 80;
    setState(() {
      _next = next;
      _savedAt = widget.now?.call() ?? DateTime.now();
      _staleAt = null;
      if (readingBelow) {
        _posts = refreshedInPlace(shown, fresh);
        _newer = hasNewPosts(shown, fresh) ? fresh : null;
      } else {
        _posts = fresh;
        _newer = null;
      }
    });
  }

  void _forgetGone(List<Map> shown, List<Map> fresh, {required bool older}) {
    // Leaving the review list, the videos or a filter says nothing about the
    // post itself.
    if (_queue || _reels || _filter != CommunityFilter.all) return;
    for (final id in postsNoLongerShown(shown, fresh,
        more: older || fresh.length >= _pageSize)) {
      unawaited(widget.apiService.forgetPost(id));
    }
  }

  String get _feedPath =>
      '/community/posts?queue=false&limit=$_pageSize'
      '${_filter == CommunityFilter.all ? '' : '&category=${_filter.categories.join(',')}'}';

  Future<dynamic> _get(String path) => widget.apiService
      .requestJson(path, boundAccountId: widget.apiService.chatAccountId);

  /// What is chosen, from the newest: as many pages as it takes to show
  /// [atLeast] again, and where the older ones begin.
  Future<(List, String?)> _fetch({int atLeast = 0}) async {
    if (_reels) return (await _get('/community/reels') as List, null);
    if (_queue) return (await _get('/community/posts?queue=true') as List, null);
    final path = _feedPath;
    final rows = [];
    String? cursor;
    do {
      final answer =
          await _get(cursor == null ? path : '$path&cursor=$cursor');
      // A server from before cursors answers with the posts alone.
      if (answer is List) return (answer, null);
      rows.addAll(answer['items'] as List);
      cursor = answer['nextCursor'] as String?;
    } while (cursor != null && rows.length < atLeast);
    return (rows, cursor);
  }

  Future<void> _loadMore() async {
    final cursor = _next;
    if (cursor == null || _loadingMore) return;
    final revision = _loadRevision;
    final request = ++_more;
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    bool current() => _current && request == _more;
    try {
      final answer = await _get('$_feedPath&cursor=$cursor') as Map;
      if (!current()) return;
      setState(() {
        _loadingMore = false;
        // Read again meanwhile: these belong to the list as it was.
        if (revision != _loadRevision) return;
        final have = {for (final post in _posts) (post as Map)['id']};
        _posts = [
          ..._posts,
          for (final post in answer['items'] as List)
            if (!have.contains((post as Map)['id'])) post,
        ];
        _next = answer['nextCursor'] as String?;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loadingMore = false;
        _moreFailed = true;
      });
    }
  }

  /// Forgets the list shown, and any answer still on its way for it.
  void _emptyList() {
    _posts = [];
    _newer = null;
    _next = null;
    _listError = null;
    _staleAt = null;
    _loadingMore = false;
    _moreFailed = false;
    _more++;
    WidgetsBinding.instance.addPostFrameCallback((_) => _write.currentState?.show());
  }

  void _selectFilter(CommunityFilter filter) {
    setState(() {
      _filter = filter;
      _showedAll = false;
      _emptyList();
    });
    _load();
  }

  /// A post the filter would hide is shown under all posts, and said so.
  bool _showAllFor(Object? category) {
    if (_filter.takes(category)) return false;
    setState(() {
      _filter = CommunityFilter.all;
      _showedAll = true;
      _emptyList();
    });
    return true;
  }

  void _showNewer() {
    final newer = _newer;
    if (newer == null) return;
    setState(() {
      _posts = newer;
      _newer = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _loadCapabilities() async {
    final caps = await widget.apiService.capabilities();
    if (_current && caps.communityReels != _reelsEnabled) {
      setState(() => _reelsEnabled = caps.communityReels);
    }
  }

  /// The moderation filter is only for moderators; the server decides again.
  Future<void> _loadRoles() async {
    if (widget.apiService.authToken == null) return;
    try {
      final profile = await widget.apiService.getMyProfile();
      final roles = profile['roles'];
      final allowed = roles is List &&
          roles.any(
            const {
              'SUPER_ADMIN',
              'CENTRAL_ADMIN',
              'COMMUNITY_MODERATOR',
              'BRANCH_ADMIN',
            }.contains,
          );
      // A post from the app names no branch: only these may announce there.
      final assigned = profile['roleAssignments'];
      final announce = roles is List &&
              roles.any(const {'SUPER_ADMIN', 'CENTRAL_ADMIN'}.contains) ||
          assigned is List &&
              assigned.any((a) =>
                  a is Map &&
                  a['role'] == 'COMMUNITY_MODERATOR' &&
                  a['branchId'] == null);
      if (_current && (allowed || announce)) {
        setState(() {
          _canModerate = allowed;
          _canAnnounce = announce;
        });
      }
    } catch (_) {
      // Without the roles the everyday feed still works.
    }
  }

  void _sessionChanged() {
    setState(() {
      _emptyList();
      _filter = CommunityFilter.all;
      _listLoading = false;
      _showedAll = false;
      _canAnnounce = false;
      _outgoing.clear();
      _photoCache.clear();
      _access = SocialAccess.signedOut;
      _canCompose = false;
      _loading = false;
      _error = null;
      _noticeKey = null;
      _savedAt = null;
      _staleAt = null;
    });
  }

  @override
  void dispose() {
    if (_remembers &&
        _current &&
        _access == SocialAccess.admitted &&
        !_queue &&
        !_reels &&
        _posts.isNotEmpty &&
        _error == null &&
        _listError == null &&
        _staleAt == null) {
      widget.apiService.pageMemory.keep(
          _memoryKey,
          _CommunityMemory(
              posts: _posts,
              next: _next,
              filter: _filter,
              offset: _offset,
              savedAt: _savedAt,
              canCompose: _canCompose,
              canModerate: _canModerate,
              canAnnounce: _canAnnounce,
              reelsEnabled: _reelsEnabled),
          _memoryEpoch);
    }
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_gone.cancel());
    _scroll.dispose();
    widget.apiService.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    final api = widget.apiService;
    final revision = ++_loadRevision;
    if (api.authToken == null) {
      _sessionChanged();
      return;
    }
    final reels = _reels;
    final queue = _queue;
    // Once inside, only the list is read again: the filters stay in reach.
    final inside = _access == SocialAccess.admitted && !reels && !queue;
    setState(() {
      if (inside) {
        _listLoading = _posts.isEmpty;
        _listError = null;
      } else {
        _loading = true;
      }
      _error = null;
    });
    try {
      final asked = api.pageMemory.epoch;
      final (rows, next) = await _fetch(atLeast: _posts.length);
      if (!_current || revision != _loadRevision) return;
      _forgetGone(
          _posts.whereType<Map>().toList(), rows.whereType<Map>().toList(),
          older: next != null);
      _memoryEpoch = asked;
      setState(() {
        _posts = rows;
        _next = next;
        _newer = null;
        _savedAt = widget.now?.call() ?? DateTime.now();
        _staleAt = null;
        _access = SocialAccess.admitted;
        _canCompose = !queue;
        _loading = false;
        _listLoading = false;
      });
      final choice = PostAudienceChoice.of(api);
      if (!choice.known) unawaited(choice.load());
    } catch (error) {
      if (!_current || revision != _loadRevision) return;
      final failure = error is ApiRequestException ? error : null;
      if (queue && failure?.statusCode == 403) {
        setState(() {
          _canModerate = false;
          _queue = false;
        });
        await _load();
        return;
      }
      var access = socialAccessFailure(error);
      if (access == SocialAccess.unknown) {
        access = await readSocialMembership(api);
      }
      if (!_current || revision != _loadRevision) return;
      if (inside && access == SocialAccess.failed) {
        if (_posts.isNotEmpty) {
          setState(() {
            _listLoading = false;
            _listError = null;
            _staleAt = _savedAt ?? (widget.now?.call() ?? DateTime.now());
          });
          return;
        }
        setState(() {
          _listLoading = false;
          _listError = context.launchText(
              ne: 'पोस्ट लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
              en: 'Posts could not load. Check your connection and retry.');
        });
        return;
      }
      final reelsDisabled = reels &&
          failure?.statusCode == 404 &&
          failure?.message == 'Reels unavailable';
      setState(() {
        _posts = [];
        _next = null;
        _canCompose = false;
        _loading = false;
        _listLoading = false;
        _access = access;
        if (access != SocialAccess.failed) {
          _error = null;
        } else if (reelsDisabled) {
          _error = context.launchText(
            ne: 'रिल्स अहिले बन्द छन्। पछि फेरि हेर्नुहोस्।',
            en: 'Reels are currently turned off. Check back later.',
          );
        } else {
          _error = reels
              ? context.launchText(
                  ne: 'रिल्स लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                  en: 'Family reels could not load. Check your connection and retry.',
                )
              : context.launchText(
                  ne: 'पोस्ट लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                  en: 'Community posts could not load. Check your connection and retry.',
                );
        }
      });
    }
  }

  Future<void> _action(Future<void> Function() work) async {
    if (!_current || _busy || _access != SocialAccess.admitted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
      await _load();
    } catch (error) {
      if (!mounted || !_current) return;
      final access = socialAccessFailure(error);
      if (access == SocialAccess.signedOut || access == SocialAccess.unknown) {
        await _load();
      } else {
        setState(
          () => _error = friendlyError(error, nepali: context.usesNepali),
        );
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _compose({String? category, bool pickPhoto = false}) async {
    final family = widget.apiService.captureFamily();
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
          builder: (_) => CommunityPostEditor(
              api: widget.apiService,
              category: category,
              pickPhoto: pickPhoto)),
    );
    if (result == null || !_current) return;
    final copy = Map<String, dynamic>.from(result);
    final target = copy.remove('familyId');
    final targetFamily = target is String &&
            widget.apiService.familyPlaces.contains(target)
        ? widget.apiService.captureFamilyFor(target)
        : family;
    await _send(copy, targetFamily);
  }

  /// The pencil: what to write, then the page for it.
  Future<void> _choose() async {
    final chosen = await chooseWhatToWrite(context,
        filter: _filter, announce: _canAnnounce);
    if (chosen == null || !_current) return;
    // Help is chosen by hand, and announcements have their own row.
    final kind =
        _filter == CommunityFilter.announcements ? null : _filter.writes;
    switch (chosen) {
      case CommunityWrite.post:
        await _compose(category: kind == 'MEMORY' ? null : kind);
      case CommunityWrite.photo:
        await _compose(category: kind, pickPhoto: true);
      case CommunityWrite.memory:
        await _compose(category: 'MEMORY');
      case CommunityWrite.announcement:
        await _compose(category: 'ANNOUNCEMENT');
      case CommunityWrite.event:
        await _addEvent();
    }
  }

  Future<void> _addEvent() async {
    String? createdFamily;
    final id = await addCalendarEvent(context, widget.apiService,
        onCreatedFamily: (id) => createdFamily = id);
    if (id == null || !mounted || !_current) return;
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => CalendarEventDetailScreen(
                api: widget.apiService, eventId: id, familyId: createdFamily)));
  }

  /// The empty list's own way to write.
  Widget? _writeFirst(BuildContext context) {
    final filter = _filter;
    final words = filter == CommunityFilter.memories
        ? context.launchText(ne: 'सम्झना लेख्नुहोस्', en: 'Write a memory')
        : context.launchText(ne: 'पोस्ट लेख्नुहोस्', en: 'Write a post');
    // With large text the floating "Write" lies over this button and does the
    // same, so only that one is shown.
    if (!_canCompose ||
        MediaQuery.textScalerOf(context).scale(16) > 21 ||
        filter == CommunityFilter.events ||
        filter == CommunityFilter.help ||
        filter == CommunityFilter.announcements && !_canAnnounce) {
      return null;
    }
    return FilledButton(
      key: const ValueKey('community-empty-write'),
      onPressed: () => _compose(category: filter.writes),
      child: Text(words),
    );
  }

  Future<void> _send(Map<String, dynamic> result, FamilyOperation family) async {
    final copy = Map<String, dynamic>.from(result);
    final photo = copy.remove('photo') as CommunityPickedPhoto?;
    final photos =
        (copy.remove('photos') as List?)?.cast<CommunityPickedPhoto>() ??
            [if (photo != null) photo];
    final outgoing = _Outgoing(copy, photos, family);
    setState(() {
      _noticeKey = null;
      _showedAll = false;
      _outgoing.insert(0, outgoing);
    });
    final moved = !_queue && !_reels && _showAllFor(copy['category']);
    if (moved) unawaited(_load());
    await _deliver(outgoing);
  }

  Future<void> _leaveUnsent() async {
    final copy = context.launchText;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        title: Text(
            copy(ne: 'पोस्ट अझै पठाइएको छैन', en: 'Your post is not sent yet')),
        content: Text(copy(
            ne: 'अहिले फर्केमा यो हराउन सक्छ।',
            en: 'It may be lost if you go back now.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'फर्कनुहोस्', en: 'Go back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy(ne: 'यहीँ बस्नुहोस्', en: 'Stay')),
          ),
        ],
      ),
    );
    if (leave != true || !_current) return;
    setState(_outgoing.clear);
    // The route learns that it may close on the next frame.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop();
  }

  /// The post already on the server after a send whose answer never arrived.
  Future<Map?> _findSent(_Outgoing outgoing) async {
    final rows = await widget.apiService.requestJson(
      '/community/posts?queue=false',
      boundAccountId: widget.apiService.chatAccountId,
    ) as List;
    for (final row in rows.whereType<Map>()) {
      if (outgoing.postId != null) {
        if (row['id'] == outgoing.postId) return row;
        continue;
      }
      final at = DateTime.tryParse('${row['createdAt']}');
      if (row['canEdit'] == true &&
          row['title'] == outgoing.data['title'] &&
          row['content'] == outgoing.data['content'] &&
          (at == null ||
              DateTime.now().difference(at) < const Duration(minutes: 15))) {
        return row;
      }
    }
    return null;
  }

  /// Sends the words, then the photo. A failure keeps both on screen, so the
  /// person can try again without writing or choosing anything twice.
  Future<void> _deliver(_Outgoing outgoing) =>
      outgoing.family.run(() => _deliverInFamily(outgoing));

  Future<void> _deliverInFamily(_Outgoing outgoing) async {
    final api = widget.apiService;
    final owner = api.chatAccountId;
    if (outgoing.sending) return;
    outgoing.sending = true;
    setState(() => outgoing.error = null);
    try {
      if (outgoing.tried) {
        final sent = await _findSent(outgoing);
        if (!_current) return;
        if (sent != null) {
          outgoing.postId = '${sent['id']}';
          // Do not infer successful uploads from a photo count: an upload
          // whose answer was lost must replay its own clientUploadId.
          outgoing.version = sent['version'] as int?;
          outgoing.delivery.version = outgoing.version;
          final present =
              communityPhotos(sent).map((p) => p['assetId']).toSet();
          outgoing.removePhotos.removeWhere((id) => !present.contains(id));
          outgoing.noticeKey = communitySubmitNoticeKey(sent);
        }
      }
      if (outgoing.postId == null) {
        await _confirmRelatives(outgoing);
        if (!_current) return;
        outgoing.tried = true;
        final response = await api.requestJson(
          '/community/posts',
          method: 'POST',
          data: {
            ...outgoing.data,
            'clientPostId': outgoing.clientPostId,
          },
        );
        if (!_current) return;
        PostAudienceChoice.of(api).posted();
        outgoing.noticeKey = communitySubmitNoticeKey(response);
        if (response is Map) {
          if (response['id'] != null) outgoing.postId = '${response['id']}';
          outgoing.version = response['version'] as int?;
        }
      }
      outgoing.tried = true;
      while (outgoing.removePhotos.isNotEmpty) {
        final result = await api.communityMedia(
            '/posts/${outgoing.postId}/media', owner!,
            method: 'DELETE',
            data: {
              'version': outgoing.version,
              if (!outgoing.legacyMedia) 'assetId': outgoing.removePhotos.first,
              if (outgoing.data['reason'] != null)
                'reason': outgoing.data['reason']
            });
        outgoing.version = (result as Map)['version'] as int;
        outgoing.delivery.version = outgoing.version;
        outgoing.removePhotos.removeAt(0);
        await api.forgetPost(outgoing.postId!, gone: false);
      }
      if (outgoing.delivery.photos.isNotEmpty &&
          owner != null &&
          outgoing.postId != null &&
          outgoing.version != null) {
        outgoing.delivery.version ??= outgoing.version;
        await outgoing.delivery.send(
            api: api,
            postId: outgoing.postId!,
            owner: owner,
            // The server keeps the writer's own reason for a change.
            reason: outgoing.edit
                ? outgoing.data['reason'] as String?
                : 'Photo added with the new post',
            changed: () {
              if (_current) setState(() {});
            });
        for (final entry in outgoing.delivery.sent.entries) {
          _photoCache[entry.value] = outgoing.delivery.photos[entry.key].bytes;
        }
      }
      if (!_current) return;
      setState(() {
        _outgoing.remove(outgoing);
        _noticeKey = outgoing.noticeKey;
      });
      await _load();
    } catch (error) {
      if (!mounted || !_current) return;
      final access = socialAccessFailure(error);
      if (access == SocialAccess.signedOut) {
        await _load();
        return;
      }
      if (outgoing.postId != null) await _load();
      if (!mounted || !_current) return;
      final nepali = context.usesNepali;
      final refusal = error is _AudienceRefused
          ? error.reason
          : error is ApiRequestException
              ? error.errorCode
              : null;
      setState(
        () => outgoing.error = audienceRefusal(refusal, nepali: nepali) ??
            (error is _AudienceRefused
                ? context.launchText(
                    ne: 'अहिले आफन्तलाई मात्र देखाउन मिल्दैन।',
                    en: 'Sharing with relatives only is not possible right now.',
                  )
                : friendlyError(error, nepali: nepali)),
      );
    } finally {
      outgoing.sending = false;
    }
  }

  /// A post for relatives never leaves the phone for a server that does not
  /// know audiences: there everybody would see it.
  Future<void> _confirmRelatives(_Outgoing outgoing) async {
    if (outgoing.data['audience'] != PostAudience.relatives.code) return;
    final choice = PostAudienceChoice.of(widget.apiService);
    if (!choice.known) await choice.load();
    if (!choice.known) {
      throw TimeoutException('Audience not confirmed');
    }
    if (!choice.canChooseRelatives) throw _AudienceRefused(choice.reason);
  }

  Future<void> _changeUnsentAudience(_Outgoing outgoing) async {
    final current = PostAudience.of(outgoing.data['audience']);
    if (current == null) return;
    final picked = await chooseAudience(context,
        api: widget.apiService, current: current);
    if (picked == null || !_current) return;
    setState(() => outgoing.data['audience'] = picked.code);
  }

  /// Changes who may see a post that is already there.
  Future<void> _audience(Map post) async {
    final current = PostAudience.of(post['audience']);
    if (current == null) return;
    final picked = await chooseAudience(context,
        api: widget.apiService, current: current);
    if (picked == null || picked == current || !_current) return;
    await _action(() async {
      await widget.apiService.requestJson(
        '/community/posts/${post['id']}/audience',
        method: 'PUT',
        data: {'audience': picked.code},
      );
      if (_current) {
        setState(() => _noticeKey = picked == PostAudience.relatives
            ? 'nowRelatives'
            : 'nowEveryone');
      }
    });
  }

  Future<void> _discardOutgoing(_Outgoing outgoing) async {
    final copy = context.launchText;
    final photoOnly = outgoing.postId != null;
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        scrollable: true,
        title: Text(photoOnly
            ? copy(
                ne: outgoing.remaining == 1 ? 'नपठाइएको फोटो छोड्ने?' : 'नपठाइएका फोटो छोड्ने?',
                en: outgoing.remaining == 1 ? 'Leave out the unsent photo?' : 'Leave out the ${outgoing.remaining} unsent photos?')
            : copy(ne: 'नपठाइएको पोस्ट मेटाउने?', en: 'Discard the unsent post?')),
        content: Text(photoOnly
            ? copy(
                ne: outgoing.remaining == 1
                    ? 'शब्दहरू पोस्ट भइसकेका छन्। फोटो फेरि पठाउन राखिने छैन।'
                    : 'शब्द र पठाइएका फोटो राखिन्छन्। नपठाइएका फोटो फेरि पठाउन राखिने छैनन्।',
                en: outgoing.remaining == 1
                    ? 'Your words are already posted. The photo will no longer be kept for retry.'
                    : 'Your words and photos already sent are kept. The unsent photos will no longer be kept for retry.')
            : copy(
                ne: 'राखिएका शब्द र फोटो मेटिन्छन्। फेरि प्रयास गर्न सकिने छैन।',
                en: 'The kept words and photo will be removed. You will no longer be able to retry this post.')),
        actions: [
          TextButton(style: context.refusal, onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'राख्नुहोस्', en: 'Keep it'))),
          FilledButton(
            key: const ValueKey('outgoing-discard-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'मेटाउनुहोस्', en: 'Discard')),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      setState(() => _outgoing.remove(outgoing));
      await _load();
    }
  }

  Widget _buildOutgoing(BuildContext context, _Outgoing outgoing) {
    final copy = context.launchText;
    final failed = outgoing.error != null;
    final wordsSent = outgoing.postId != null;
    final photo = outgoing.photo;
    final status = !failed
        ? (wordsSent && photo != null
            ? (outgoing.delivery.photos.length == 1
                ? copy(ne: 'फोटो पठाउँदै…', en: 'Sending photo…')
                : copy(
                    ne: 'फोटो ${photoNumber(context, outgoing.delivery.next + 1)}/${photoNumber(context, outgoing.delivery.photos.length)} पठाउँदै…',
                    en: 'Sending photo ${outgoing.delivery.next + 1} of ${outgoing.delivery.photos.length}…'))
            : copy(ne: 'पठाउँदै…', en: 'Sending…'))
        : (wordsSent
            ? copy(
                ne: outgoing.remaining == 1
                    ? 'पोस्ट भयो, तर फोटो गएन।'
                    : 'पोस्ट भयो, तर ${photoNumber(context, outgoing.remaining)} फोटो गएनन्।',
                en: outgoing.remaining == 1
                    ? 'Your words are posted, but the photo was not sent.'
                    : 'Your words are posted, but ${outgoing.remaining} photos were not sent.',
              )
            : copy(ne: 'पोस्ट पठाउन सकिएन।', en: 'Your post was not sent.'));
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      decoration: BoxDecoration(
        color: failed ? context.colors.softPeach : context.colors.stone,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (photo != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    photo.bytes,
                    width: 56,
                    height: 56,
                    // The shorter side is what the square needs.
                    cacheHeight:
                        (56 * MediaQuery.devicePixelRatioOf(context)).ceil(),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                      width: 56,
                      height: 56,
                      child: AppIcon(AppGlyph.photo),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  '${outgoing.data['content']}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              failed ? '$status ${outgoing.error}' : status,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: failed ? context.colors.accent : null,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          if (failed)
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: () => _discardOutgoing(outgoing),
                  child: Text(
                    wordsSent
                        ? copy(
                            ne: outgoing.remaining == 1
                                ? 'फोटो छोड्नुहोस्'
                                : 'नपठाइएका फोटो छोड्नुहोस्',
                            en: outgoing.remaining == 1
                                ? 'Leave out photo'
                                : 'Leave out photos')
                        : copy(ne: 'हटाउनुहोस्', en: 'Discard'),
                  ),
                ),
                if (!wordsSent && outgoing.data['audience'] != null)
                  TextButton(style: context.redWords, 
                    onPressed: () => _changeUnsentAudience(outgoing),
                    child: Text(copy(ne: 'कसले देख्ने', en: 'Who can see it')),
                  ),
                TextButton(style: context.redWords, 
                  onPressed: () => _deliver(outgoing),
                  child: Text(
                    copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'),
                  ),
                ),
              ],
            )
          else
            const SizedBox(height: 8),
        ],
      ),
    );
  }

  Future<void> _edit(Map post) async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => CommunityPostEditor(api: widget.apiService, post: post)),
    );
    if (result == null || !mounted) return;
    if (!_queue) _showAllFor(result['category']);
    final photos =
        (result.remove('photos') as List?)?.cast<CommunityPickedPhoto>() ??
            <CommunityPickedPhoto>[];
    final removed =
        (result.remove('removePhotos') as List?)?.cast<String>() ?? <String>[];
    await _action(() async {
      final response = await widget.apiService.requestJson(
          '/community/posts/${post['id']}',
          method: 'PUT',
          data: result);
      if (!_current || response is! Map) return;
      if (photos.isEmpty && removed.isEmpty) {
        setState(() => _noticeKey = communitySubmitNoticeKey(response));
        return;
      }
      final outgoing =
          _Outgoing(result, photos, widget.apiService.captureFamily())
            ..edit = true
            ..legacyMedia = post['photos'] is! List
            ..postId = '${post['id']}'
            ..version = response['version'] as int?
            ..noticeKey = communitySubmitNoticeKey(response)
            ..removePhotos.addAll(removed);
      setState(() => _outgoing.insert(0, outgoing));
      await _deliver(outgoing);
    });
  }

  Future<void> _image(
    Map post, {
    bool remove = false,
    bool retry = false,
    bool original = false,
  }) async {
    final owner = widget.apiService.chatAccountId;
    if (owner == null) return;
    final photos = communityPhotos(post);
    if (photos.isEmpty) return;
    Map selected = photos.first;
    if (photos.length > 1) {
      final picked = await showDialog<Map>(
          context: context,
          builder: (dialog) => SimpleDialog(
                title: Text(context.launchText(
                    ne: 'फोटो छान्नुहोस्', en: 'Choose photo')),
                children: [
                  for (var i = 0; i < photos.length; i++)
                    SimpleDialogOption(
                        onPressed: () => Navigator.pop(dialog, photos[i]),
                        child: Text(context.launchText(
                            ne: 'फोटो ${photoNumber(context, i + 1)}',
                            en: 'Photo ${i + 1}')))
                ],
              ));
      if (picked == null || !mounted || !_current) return;
      selected = picked;
    }
    try {
      if (remove) {
        final result = communityChangesAreReviewed(post)
            ? await Navigator.push<Map<String, dynamic>>(
                context,
                MaterialPageRoute(
                  builder: (_) => CommunityReviewEditor(
                    title: post['title'] as String,
                    review: false,
                    mediaChange: true,
                  ),
                ),
              )
            : await _confirmRemoveImage();
        if (result == null || !_current) return;
        await widget.apiService.communityMedia(
          '/posts/${post['id']}/media',
          owner,
          method: 'DELETE',
          data: {
            'version': post['version'],
            if (post['photos'] is List) 'assetId': selected['assetId'],
            ...result
          },
        );
        await widget.apiService.forgetPost('${post['id']}', gone: false);
        await _load();
      } else if (retry) {
        await widget.apiService.communityMedia(
          '/posts/${post['id']}/media/${selected['assetId']}/retry',
          owner,
          method: 'POST',
        );
      } else {
        final response = await widget.apiService.communityMedia(
          '/posts/${post['id']}/media/${selected['assetId']}?variant=${original ? 'original' : 'display'}',
          owner,
        );
        if (!mounted || widget.apiService.chatAccountId != owner) return;
        await communityReelChannel.invokeMethod('save', {
          'dataBase64': base64Encode(response.bodyBytes),
          'mimeType': original ? selected['mimeType'] : 'image/webp',
          'fileName':
              original ? selected['fileName'] : 'community-display.webp',
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = friendlyError(e, nepali: context.usesNepali));
      }
    }
  }

  Future<Map<String, dynamic>?> _confirmRemoveImage() {
    final copy = context.launchText;
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialog) => AppDialog(
        title: Text(copy(ne: 'फोटो हटाउने?', en: 'Remove the photo?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(copy(ne: 'रद्द', en: 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, <String, dynamic>{}),
            child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove')),
          ),
        ],
      ),
    );
  }

  Future<void> _uploadImage(Map post) async {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) =>
                CommunityImageEditor(api: widget.apiService, post: post)));
    if (mounted) await _load();
  }

  Future<void> _sharing(Map post) async {
    final owner = widget.apiService.chatAccountId;
    if (owner == null) return;
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => CommunitySharingEditor(post: post)),
    );
    if (result == null || !_current) return;
    await _action(() async {
      final response = await widget.apiService.communityMedia(
        '/posts/${post['id']}/sharing',
        owner,
        method: 'PUT',
        data: result,
      );
      if (mounted) {
        setState(() => _noticeKey = communitySubmitNoticeKey(response));
      }
    });
  }

  Future<void> _report(Map post) async {
    final reported = await askReport(
      context,
      titleNe: 'यो पोस्ट रिपोर्ट गर्ने?',
      titleEn: 'Report this post?',
    );
    if (reported == null || !mounted) return;
    await _action(() async {
      await widget.apiService.requestJson(
        '/community/posts/${post['id']}/flag',
        method: 'POST',
        data: {'reason': reported.reason},
      );
      await widget.apiService.forgetPost('${post['id']}');
      if (_current) setState(() => _noticeKey = 'reported');
    });
  }

  Future<void> _reason(
    Map post, {
    bool review = false,
    bool appeal = false,
    bool escalate = false,
  }) async {
    final result = await askPostReason(context, post,
        review: review, appeal: appeal, escalate: escalate);
    if (result == null || !mounted) return;
    await _action(() => sendPostReason(widget.apiService, post, result,
        review: review, escalate: escalate));
  }

  Future<void> _confirmRemove(Map post) async {
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppDialog(
        title: Text(copy(ne: 'पोस्ट हटाउने?', en: 'Remove post?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(copy(ne: 'रद्द', en: 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _action(() async {
        await widget.apiService.requestJson(
          '/community/posts/${post['id']}',
          method: 'DELETE',
        );
        // "Posted" no longer has a post under it.
        if (mounted) setState(() => _noticeKey = null);
      });
    }
  }

  Future<void> _handleMenuAction(
    Map post,
    CommunityPostMenuAction action,
  ) async {
    switch (action) {
      case CommunityPostMenuAction.appeal:
        await _reason(post, appeal: true);
      case CommunityPostMenuAction.report:
        await _report(post);
      case CommunityPostMenuAction.review:
        await _reason(post, review: true);
      case CommunityPostMenuAction.reportEvidence:
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CommunityReportEvidenceScreen(
              api: widget.apiService,
              post: post,
            ),
          ),
        );
      case CommunityPostMenuAction.escalate:
        await _reason(post, escalate: true);
      case CommunityPostMenuAction.edit:
        await _edit(post);
      case CommunityPostMenuAction.audience:
        await _audience(post);
      case CommunityPostMenuAction.revisions:
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                CommunityRevisionScreen(api: widget.apiService, post: post),
          ),
        );
      case CommunityPostMenuAction.moderationHistory:
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CommunityModerationHistoryScreen(
              api: widget.apiService,
              post: post,
            ),
          ),
        );
      case CommunityPostMenuAction.downloadImage:
        await _image(post);
      case CommunityPostMenuAction.originalImage:
        await _image(post, original: true);
      case CommunityPostMenuAction.removeImage:
        await _image(post, remove: true);
      case CommunityPostMenuAction.retryImage:
        await _image(post, retry: true);
      case CommunityPostMenuAction.addImage:
        await _uploadImage(post);
      case CommunityPostMenuAction.sharing:
        await _sharing(post);
      case CommunityPostMenuAction.block:
        await _confirmBlock(post);
      case CommunityPostMenuAction.remove:
        await _confirmRemove(post);
    }
  }

  Future<void> _confirmBlock(Map post) async {
    final authorUserId = post['authorUserId'];
    if (authorUserId is! String || authorUserId.isEmpty) return;
    final name = memberName(post, 'authorName', nepali: context.usesNepali);
    if (!await confirmBlockMember(context, name: name) || !mounted) return;
    await _action(() async {
      await widget.apiService.requestJson(
        '/chat/blocks',
        method: 'POST',
        data: {'userId': authorUserId},
        boundAccountId: widget.apiService.chatAccountId,
      );
    });
  }

  void _selectFeed({bool reels = false, bool queue = false}) {
    setState(() {
      _reels = reels;
      _queue = queue;
      _loading = true;
      _showedAll = false;
      _emptyList();
    });
    _load();
  }

  Future<void> _playReel(String id) async {
    final api = widget.apiService;
    final owner = api.chatAccountId;
    final session = api.pushSessionGeneration;
    if (owner == null) return;
    await _action(() async {
      final bytes = await api.downloadCommunityReel(id, owner);
      if (mounted &&
          api.chatAccountId == owner &&
          api.pushSessionGeneration == session) {
        await communityReelChannel.invokeMethod<void>('playReel', bytes);
      }
    });
  }

  Future<void> _composeReel() async {
    final uploaded = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CommunityReelEditor(api: widget.apiService),
      ),
    );
    if (_current && uploaded == true) {
      setState(() => _noticeKey = 'reelProcessing');
      await _load();
    }
  }

  Widget _buildHeader(BuildContext context) {
    final copy = context.launchText;
    final canPop = Navigator.maybeOf(context)?.canPop() == true;
    // The videos page is opened on top of another, not a tab: a plain title.
    if (widget.reelsOnly) {
      return SafeArea(
          bottom: false,
          child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Row(children: [
                if (canPop) const HeaderBack(),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(copy(ne: 'रिल्स', en: 'Reels'),
                        style: Theme.of(context).textTheme.headlineSmall)),
                if (widget.messagesAction != null) widget.messagesAction!,
              ])));
    }
    return PageHeader(
        leading: canPop ? const HeaderBack() : null,
        actions: [
          if (widget.messagesAction != null) widget.messagesAction!
        ],
        child: PageTitle(copy(ne: 'समुदाय', en: 'Community'),
            subtitle: copy(ne: 'परिवारका खबर', en: 'News from the family'),
            showLogo: !canPop));
  }

  /// The moderators' choice of list: a switch, not a second row of filters.
  Widget _modes(BuildContext context) {
    final copy = context.launchText;
    Widget side(String label, bool selected, VoidCallback act) => Expanded(
          child: Semantics(
            button: true,
            selected: selected,
            inMutuallyExclusiveGroup: true,
            child: Material(
              color: selected
                  ? Theme.of(context).brightness == Brightness.dark
                      ? context.colors.raised
                      : context.colors.surface
                  : Colors.transparent,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _busy ? null : act,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label,
                        maxLines: 1,
                        style: Theme.of(context).textTheme.titleSmall),
                  ),
                ),
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Container(
        key: const ValueKey('community-modes'),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
            color: context.colors.field,
            borderRadius: BorderRadius.circular(30)),
        child: Row(children: [
          side(copy(ne: 'समाचार', en: 'Feed'), !_queue && !_reels,
              () => _selectFeed()),
          if (_reelsEnabled)
            side(copy(ne: 'भिडियो', en: 'Reels'), _reels,
                () => _selectFeed(reels: true)),
          if (_canModerate && _error == null)
            side(copy(ne: 'समीक्षा', en: 'Moderation'), _queue,
                () => _selectFeed(queue: true)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final noticeText = communityNoticeText(_noticeKey, nepali: usesNepali);
    final admitted = _access == SocialAccess.admitted;
    final showMembership = !admitted && _error == null;
    final compose = _reels
        ? copy(ne: 'रिल अपलोड गर्नुहोस्', en: 'Upload reel')
        : copy(ne: 'लेख्नुहोस्', en: 'Write');
    final filtering = admitted && !_queue && !_reels && !widget.reelsOnly;
    // The keyboard is asked of the window: the frame around a tab may already
    // have taken it from the page's own measures.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0 ||
        View.of(context).viewInsets.bottom > 0;
    final purpose = _reels
        ? copy(
            ne: 'परिवारका छोटा भिडियो र सम्झनाहरू हेर्नुहोस्।',
            en: 'Watch and share short videos from family members.',
          )
        : copy(
            ne: 'पारिवारिक सूचना, समाचार र सम्झनाहरू हेर्नुहोस्।',
            en: 'See announcements, updates, and memories shared by family members.',
          );
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return PopScope(
        // The tab keeps what is unsent; a page of its own would lose it.
        canPop: widget.draft == null || _outgoing.isEmpty,
        onPopInvokedWithResult: (popped, _) {
          // A frame around the tab may hold Back for reasons of its own.
          if (!popped && widget.draft != null && _outgoing.isNotEmpty) {
            _leaveUnsent();
          }
        },
        child: Scaffold(
          floatingActionButton:
              admitted && _canCompose && !_loading && !typing
                  ? PageActionButton(
                      key: _write,
                      glyph: AppGlyph.edit,
                      buttonKey: const ValueKey('community-write'),
                      heroTag: 'community-write',
                      scroll: _scroll,
                      page: _list,
                      label: compose,
                      onPressed: _busy
                          ? null
                          : (_reels ? _composeReel : _choose),
                    )
                  : null,
          body: Semantics(
                  sortKey: const OrdinalSortKey(1),
                  explicitChildNodes: true,
                  child: StatusShade(
                  child: _withNewerPosts(_loading
                      ? Column(children: [
                          _buildHeader(context),
                          const Expanded(child: LoadingRows.page()),
                        ])
                      : PullToRefresh(
                          onRefresh: _busy ? () async {} : _load,
                          // Pictures arriving move the buttons too.
                          child: NotificationListener<
                              ScrollMetricsNotification>(
                            onNotification: (_) {
                              _write.currentState?.settle();
                              return false;
                            },
                            child: NotificationListener<ScrollNotification>(
                            onNotification: (notification) {
                              _write.currentState?.scrolled(notification);
                              return false;
                            },
                            child: ListView(
                            key: _list,
                            controller: _scroll,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.only(bottom: 120 + bottomInset),
                            children: [
                              _buildHeader(context),
                              if (showMembership)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 4, 20, 12),
                                  child: SocialMembershipCard(
                                    api: widget.apiService,
                                    access: _access,
                                    purpose: purpose,
                                    onRefresh: _load,
                                    onFindFamily: widget.onFindFamily,
                                    onSignIn: widget.onSignIn,
                                  ),
                                ),
                              if (_error != null)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 4, 20, 12),
                                  child: HeritageEmpty(
                                    icon: AppGlyph.info,
                                    message: _error!,
                                    action: TextButton(style: context.redWords, 
                                      onPressed: _busy ? null : _load,
                                      child: Text(
                                        _reels
                                            ? copy(
                                                ne: 'रिल्स फेरि लोड गर्नुहोस्',
                                                en: 'Retry reels',
                                              )
                                            : copy(
                                                ne: 'समुदाय फेरि लोड गर्नुहोस्',
                                                en: 'Retry community',
                                              ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (!widget.reelsOnly &&
                                  // One choice alone is no choice.
                                  (_reelsEnabled || _canModerate) &&
                                  (admitted || (_reels && !showMembership)))
                                _modes(context),
                              if (admitted && noticeText != null)
                                Semantics(
                                  liveRegion: true,
                                  child: Container(
                                    margin: const EdgeInsets.fromLTRB(
                                      20,
                                      0,
                                      20,
                                      12,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: context.colors.green.withValues(
                                        alpha: 0.1,
                                      ),
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Text(
                                      noticeText,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: context.colors.green,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ),
                              // Kept on screen even when the page cannot load.
                              if (!_queue && !_reels)
                                for (final outgoing in _outgoing)
                                  _buildOutgoing(context, outgoing),
                              if (filtering)
                                CommunityFilterChips(
                                    selected: _filter,
                                    onSelected: _selectFilter),
                              if (filtering && _showedAll)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 4, 20, 4),
                                  child: Semantics(
                                    liveRegion: true,
                                    child: Text(
                                        copy(
                                            ne: 'तपाईंको पोस्ट देखाउन सबै पोस्ट खोलियो।',
                                            en: 'Showing all posts, so yours is here.'),
                                        key: const ValueKey(
                                            'community-showed-all'),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall),
                                  ),
                                ),
                              if (admitted && _staleAt != null)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 4, 20, 12),
                                  child: StaleNotice(
                                    retryKey: 'community-feed',
                                    savedAt: _staleAt!,
                                    onRetry: _load,
                                  ),
                                ),
                              if (admitted && _listLoading)
                                const SizedBox(
                                    height: 360, child: LoadingRows.page()),
                              if (admitted && _listError != null)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 4, 20, 4),
                                  child: HeritageEmpty(
                                    icon: AppGlyph.info,
                                    message: _listError!,
                                    action: TextButton(style: context.redWords, 
                                      key: const ValueKey(
                                          'community-list-retry'),
                                      onPressed: _load,
                                      child: Text(copy(
                                          ne: 'फेरि प्रयास गर्नुहोस्',
                                          en: 'Try again')),
                                    ),
                                  ),
                                ),
                              if (admitted &&
                                  _posts.isEmpty &&
                                  _error == null &&
                                  !_listLoading &&
                                  _listError == null)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                  ),
                                  child: HeritageEmpty(
                                    icon: _reels
                                        ? AppGlyph.video
                                        : AppGlyph.chat,
                                    action: _reels || _queue
                                        ? null
                                        : _writeFirst(context),
                                    message: _reels
                                        ? copy(
                                            ne: 'अहिले कुनै पारिवारिक रिल छैन। भिडियो पठाएपछि समीक्षकले हेर्नुहुनेछ।',
                                            en: 'No family reels to show yet. New videos go through moderation.',
                                          )
                                        : _queue
                                            ? copy(
                                                ne: 'समीक्षा गर्न बाँकी पोस्ट छैन।',
                                                en: 'No posts awaiting review',
                                              )
                                            : _filter.empty(context),
                                  ),
                                ),
                              if (_posts.isNotEmpty) const SizedBox(height: 12),
                              for (var i = 0; i < _posts.length; i++)
                                CommunityPostCard(
                                  api: widget.apiService,
                                  photoCache: _photoCache,
                                  post: _posts[i] as Map,
                                  busy: _busy,
                                  checksPosts: _canModerate,
                                  showReels: _reelsEnabled || widget.reelsOnly,
                                  onLike: () => _action(() async {
                                    final post = _posts[i] as Map;
                                    await widget.apiService.requestJson(
                                      '/community/posts/${post['id']}/like',
                                      method: 'PUT',
                                      data: {'liked': post['isLiked'] != true},
                                    );
                                  }),
                                  onComments: () async {
                                    final post = _posts[i] as Map;
                                    await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => CommunityCommentsScreen(
                                          api: widget.apiService,
                                          post: post,
                                        ),
                                      ),
                                    );
                                    if (mounted) {
                                      await _load();
                                    }
                                  },
                                  onMenuSelected: (action) => _handleMenuAction(
                                      _posts[i] as Map, action),
                                  onPlayReel: () => _playReel(
                                      (_posts[i] as Map)['id'] as String),
                                ),
                              if (filtering &&
                                  _next != null &&
                                  _posts.isNotEmpty)
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 20),
                                  child: Column(children: [
                                    if (_moreFailed)
                                      Text(
                                          copy(
                                              ne: 'थप पोस्ट आएन।',
                                              en: 'Older posts did not load.'),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall),
                                    if (_loadingMore)
                                      Text(copy(ne: 'पुराना पोस्ट आउँदैछन्…', en: 'Loading older posts…'))
                                    else
                                      TextButton(style: context.redWords, 
                                        key: const ValueKey('community-more'),
                                        onPressed: _loadMore,
                                        child: Text(_moreFailed
                                            ? copy(
                                                ne: 'फेरि प्रयास गर्नुहोस्',
                                                en: 'Try again')
                                            : copy(
                                                ne: 'पुराना पोस्ट हेर्नुहोस्',
                                                en: 'See older posts')),
                                      ),
                                  ]),
                                ),
                            ],
                          ),
                        )))),
                )),
        ));
  }

  /// The offer lies over the page, so nothing below it moves.
  Widget _withNewerPosts(Widget page) => Stack(
        fit: StackFit.expand,
        children: [
          page,
          if (_newer != null)
            NewFamilyNewsButton(
              key: const ValueKey('community-new-posts'),
              onPressed: _showNewer,
            ),
        ],
      );
}

class _CommunityMemory {
  const _CommunityMemory(
      {required this.posts,
      required this.next,
      required this.filter,
      required this.offset,
      required this.savedAt,
      required this.canCompose,
      required this.canModerate,
      required this.canAnnounce,
      required this.reelsEnabled});
  final List<dynamic> posts;
  final String? next;
  final CommunityFilter filter;
  final double offset;
  final DateTime? savedAt;
  final bool canCompose, canModerate, canAnnounce, reelsEnabled;
}

class _AudienceRefused implements Exception {
  const _AudienceRefused(this.reason);
  final String? reason;
}

/// A post on its way to the server.
class _Outgoing {
  _Outgoing(this.data, List<CommunityPickedPhoto> photos, this.family)
      : delivery = CommunityPhotoDelivery(photos),
        clientPostId = communityUploadId();

  final FamilyOperation family;

  final String clientPostId;
  final Map<String, dynamic> data;
  final CommunityPhotoDelivery delivery;
  final removePhotos = <String>[];

  /// Photos for a post that was there before.
  bool edit = false;
  bool legacyMedia = false;
  int get remaining => delivery.photos.length - delivery.next;
  CommunityPickedPhoto? get photo =>
      remaining > 0 ? delivery.photos[delivery.next] : null;
  bool sending = false;
  String? postId;
  int? version;
  String? noticeKey;
  String? error;
  bool tried = false;
}
