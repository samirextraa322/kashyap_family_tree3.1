import 'package:flutter/foundation.dart';

import '../../models/person.dart';
import '../../models/tree_node.dart';
import '../../services/family_dates.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/relative_invitations.dart';
import '../link_requests_screen.dart';
import 'elder_question_source.dart';
import 'home_feed_builder.dart';
import 'home_feed_models.dart';
import 'tree_gap_store.dart';

/// Holds state and loading logic for the Home feed (top first, feed second).
///
/// Anti-jump rule: if the user has already scrolled down when background feed
/// data refreshes, updates are buffered behind [hasPendingUpdates] until the
/// user taps the banner or pulls to refresh.
class HomeFeedController extends ChangeNotifier {
  HomeFeedController({
    required this.api,
    required this.elderQuestionSource,
    required this.treeGapStore,
    this.now,
    this.isScrolledDown,
  }) : _session = api.pushSessionGeneration {
    api.sessionChanges.addListener(_onSessionChanged);
  }

  final GenealogyApiService api;
  final ElderQuestionSource elderQuestionSource;
  final TreeGapDismissalStore treeGapStore;
  final DateTime Function()? now;
  final bool Function()? isScrolledDown;

  final int _session;
  bool _disposed = false;

  bool _feedLoading = false;
  bool _loadingOlder = false;
  bool _showingOlder = false;
  bool _hasPendingUpdates = false;
  bool _postsFailed = false;
  bool _stale = false;
  DateTime? _staleAt;

  List<LinkRequest> _incomingLinks = const [];
  List<LinkRequest> _outgoingLinks = const [];
  Map<String, Map<String, dynamic>> _rawLinks = const {};
  List<Map<String, dynamic>> _posts = const [];
  String? _postsNextCursor;
  List<HomeNotice> _notices = const [];
  List<CultureArticle> _cultureArticles = const [];
  ElderQuestion? _elderQuestion;
  TreeNode? _tree;
  Map<String, int> _dismissedGaps = const {};
  RelativeInvitations _invitations = RelativeInvitations.none;

  final Set<String> _busyPostLikes = {};
  final Set<String> _busyEventRsvps = {};
  String? _inlineError;
  String? _postNoticeKey;

  // Buffered background update while user is scrolled down.
  List<Map<String, dynamic>>? _bufferedPosts;
  String? _bufferedNextCursor;
  List<HomeNotice>? _bufferedNotices;
  List<CultureArticle>? _bufferedCulture;

  int _requestEpoch = 0;

  bool get _current => !_disposed && api.pushSessionGeneration == _session;
  bool get feedLoading => _feedLoading;
  bool get loadingOlder => _loadingOlder;
  bool get showingOlder => _showingOlder;
  bool get hasPendingUpdates => _hasPendingUpdates;
  bool get postsFailed => _postsFailed;
  bool get isStale => _stale;
  DateTime? get staleAt => _staleAt;
  bool get hasMoreOlderOnServer => _postsNextCursor != null;
  String? get inlineError => _inlineError;
  String? get postNoticeKey => _postNoticeKey;
  List<CultureArticle> get cultureArticles => _cultureArticles;
  ElderQuestion? get elderQuestion => _elderQuestion;

  List<LinkRequest> get incomingLinks => _incomingLinks;
  List<LinkRequest> get outgoingLinks => _outgoingLinks;

  /// Relatives who can be invited and answers waiting; empty while off.
  RelativeInvitations get invitations => _invitations;

  bool isPostLikeBusy(String postId) => _busyPostLikes.contains(postId);
  bool isEventRsvpBusy(String eventId) => _busyEventRsvps.contains(eventId);

  DateTime get _now => now?.call() ?? DateTime.now();

  void clearPostNotice() {
    if (_postNoticeKey != null) {
      _postNoticeKey = null;
      _notify();
    }
  }

  void clearInlineError() {
    if (_inlineError != null) {
      _inlineError = null;
      _notify();
    }
  }

  void _onSessionChanged() {
    if (_disposed || api.pushSessionGeneration == _session) return;
    _requestEpoch++;
    _incomingLinks = const [];
    _outgoingLinks = const [];
    _rawLinks = const {};
    _posts = const [];
    _postsNextCursor = null;
    _notices = const [];
    _cultureArticles = const [];
    _elderQuestion = null;
    _tree = null;
    _invitations = RelativeInvitations.none;
    _bufferedPosts = null;
    _bufferedNextCursor = null;
    _bufferedNotices = null;
    _bufferedCulture = null;
    _hasPendingUpdates = false;
    _stale = false;
    _staleAt = null;
    _postsFailed = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Phase 1 (top): link requests for "Needs your reply". Tiny JSON call.
  Future<void> loadLinkRequests({bool force = false}) async {
    if (!_current || api.authToken == null) return;
    final epoch = _requestEpoch;
    try {
      final asked = api.requestJson(
        '/genealogy/link-requests',
        boundAccountId: api.chatAccountId,
      )..ignore();
      if (_incomingLinks.isEmpty && _outgoingLinks.isEmpty) {
        final saved = await api.lastSeen.get('/genealogy/link-requests');
        if (!_current || epoch != _requestEpoch) return;
        if (saved != null) {
          final parsed = parseLinkRequestsResponse(saved.value);
          _incomingLinks = parsed.incoming;
          _outgoingLinks = parsed.outgoing;
          _rawLinks = parsed.rawById;
          _notify();
        }
      }
      final raw = await asked;
      if (!_current || epoch != _requestEpoch) return;
      final parsed = parseLinkRequestsResponse(raw);
      _incomingLinks = parsed.incoming;
      _outgoingLinks = parsed.outgoing;
      _rawLinks = parsed.rawById;
      _notify();
    } catch (_) {
      if (!_current || epoch != _requestEpoch) return;
      final saved = await api.lastSeen.get('/genealogy/link-requests');
      if (!_current || epoch != _requestEpoch) return;
      if (saved != null) {
        final parsed = parseLinkRequestsResponse(saved.value);
        _incomingLinks = parsed.incoming;
        _outgoingLinks = parsed.outgoing;
        _rawLinks = parsed.rawById;
        _markStale(saved.at);
      }
      _notify();
    }
  }

  Future<void> loadInvitations() async {
    try {
      final all = await api.relativeInvitations();
      if (!_current) return;
      _invitations = all;
      _notify();
    } catch (_) {
      // Home keeps what it showed; nothing else depends on this.
    }
  }

  /// Phase 2 (feed): loads culture, and for linked members also posts,
  /// broadcasts, tree gap check, and weekly elder question.
  /// Unlinked members never request `/community/posts` or `/genealogy/*/tree`.
  Future<void> loadFeed({
    required bool linked,
    String? myPersonId,
    bool userInitiated = false,
  }) async {
    if (!_current || api.authToken == null) return;
    final epoch = ++_requestEpoch;
    _feedLoading = true;
    _postsFailed = false;
    _inlineError = null;
    if (userInitiated) {
      _hasPendingUpdates = false;
      _bufferedPosts = null;
      _bufferedNextCursor = null;
      _bufferedNotices = null;
      _bufferedCulture = null;
    }
    _notify();

    // Load local dismissals first.
    final dismissals = await treeGapStore.readDismissals();
    if (!_current || epoch != _requestEpoch) return;
    _dismissedGaps = dismissals;

    final futures = <Future<void>>[
      _loadCulture(epoch, userInitiated: userInitiated),
      _loadElderQuestion(epoch),
    ];
    if (linked) {
      futures.add(_loadPostsPage(epoch, userInitiated: userInitiated));
      futures.add(_loadNotices(epoch, userInitiated: userInitiated));
      if (myPersonId != null && myPersonId.isNotEmpty) {
        futures.add(_loadTree(epoch, myPersonId));
      }
    } else {
      // Unlinked members never keep or display family posts.
      _posts = const [];
      _postsNextCursor = null;
      _notices = const [];
      _tree = null;
    }

    await Future.wait(futures);
    if (!_current || epoch != _requestEpoch) return;
    _feedLoading = false;
    _notify();
  }

  void applyPendingUpdates() {
    if (!_hasPendingUpdates) return;
    if (_bufferedPosts != null) {
      _posts = _bufferedPosts!;
      _postsNextCursor = _bufferedNextCursor;
      _bufferedPosts = null;
      _bufferedNextCursor = null;
    }
    if (_bufferedNotices != null) {
      _notices = _bufferedNotices!;
      _bufferedNotices = null;
    }
    if (_bufferedCulture != null) {
      _cultureArticles = _bufferedCulture!;
      _bufferedCulture = null;
    }
    _hasPendingUpdates = false;
    _notify();
  }

  bool get _shouldBuffer =>
      _posts.isNotEmpty && (isScrolledDown?.call() ?? false);

  void _markStale(DateTime at) {
    _stale = true;
    if (_staleAt == null || at.isBefore(_staleAt!)) {
      _staleAt = at;
    }
  }

  Future<void> _loadPostsPage(
    int epoch, {
    required bool userInitiated,
  }) async {
    const path = '/community/posts?limit=10';
    try {
      final asked = api.requestJson(path, boundAccountId: api.chatAccountId)
        ..ignore();
      if (_posts.isEmpty) {
        final saved = await api.lastSeen.get(path);
        if (!_current || epoch != _requestEpoch) return;
        if (saved != null) {
          final parsed = parseCommunityPostsPage(saved.value);
          _posts = parsed.items;
          _postsNextCursor = parsed.nextCursor;
          _notify();
        }
      }
      final raw = await asked;
      if (!_current || epoch != _requestEpoch) return;
      final parsed = parseCommunityPostsPage(raw);
      _postsFailed = false;
      _stale = false;
      _staleAt = null;
      if (!userInitiated && _shouldBuffer && _postsChanged(parsed.items)) {
        _bufferedPosts = parsed.items;
        _bufferedNextCursor = parsed.nextCursor;
        _hasPendingUpdates = true;
      } else {
        _posts = parsed.items;
        _postsNextCursor = parsed.nextCursor;
      }
    } catch (_) {
      if (!_current || epoch != _requestEpoch) return;
      final saved = await api.lastSeen.get(path);
      if (!_current || epoch != _requestEpoch) return;
      if (saved != null) {
        final parsed = parseCommunityPostsPage(saved.value);
        if (_posts.isEmpty) {
          _posts = parsed.items;
          _postsNextCursor = parsed.nextCursor;
        }
        _markStale(saved.at);
      } else if (_posts.isEmpty) {
        _postsFailed = true;
      }
    }
  }

  bool _postsChanged(List<Map<String, dynamic>> next) {
    if (next.length != _posts.length) return true;
    for (var i = 0; i < next.length; i++) {
      if (next[i]['id'] != _posts[i]['id']) return true;
    }
    return false;
  }

  Future<void> _loadNotices(
    int epoch, {
    required bool userInitiated,
  }) async {
    const path = '/notifications/broadcasts';
    try {
      final asked = api.requestJson(path, boundAccountId: api.chatAccountId)
        ..ignore();
      if (_notices.isEmpty) {
        final saved = await api.lastSeen.get(path);
        if (!_current || epoch != _requestEpoch) return;
        if (saved != null) {
          _notices = parseBroadcasts(saved.value);
          _notify();
        }
      }
      final raw = await asked;
      if (!_current || epoch != _requestEpoch) return;
      final parsed = parseBroadcasts(raw);
      if (!userInitiated &&
          _shouldBuffer &&
          parsed.length != _notices.length) {
        _bufferedNotices = parsed;
        _hasPendingUpdates = true;
      } else {
        _notices = parsed;
      }
    } catch (_) {
      if (!_current || epoch != _requestEpoch) return;
      final saved = await api.lastSeen.get(path);
      if (!_current || epoch != _requestEpoch) return;
      if (saved != null) {
        if (_notices.isEmpty) _notices = parseBroadcasts(saved.value);
        _markStale(saved.at);
      }
    }
  }

  Future<void> _loadCulture(
    int epoch, {
    required bool userInitiated,
  }) async {
    const path = '/cultural/content/published';
    try {
      final asked = api.requestJson(path, boundAccountId: api.chatAccountId)
        ..ignore();
      if (_cultureArticles.isEmpty) {
        final saved = await api.lastSeen.get(path);
        if (!_current || epoch != _requestEpoch) return;
        if (saved != null) {
          _cultureArticles = parseCultureArticles(saved.value);
          _notify();
        }
      }
      final raw = await asked;
      if (!_current || epoch != _requestEpoch) return;
      final parsed = parseCultureArticles(raw);
      if (!userInitiated &&
          _shouldBuffer &&
          parsed.length != _cultureArticles.length) {
        _bufferedCulture = parsed;
        _hasPendingUpdates = true;
      } else {
        _cultureArticles = parsed;
      }
    } catch (_) {
      if (!_current || epoch != _requestEpoch) return;
      final saved = await api.lastSeen.get(path);
      if (!_current || epoch != _requestEpoch) return;
      if (saved != null && _cultureArticles.isEmpty) {
        _cultureArticles = parseCultureArticles(saved.value);
      }
    }
  }

  Future<void> _loadTree(int epoch, String personId) async {
    final path = '/genealogy/people/$personId/tree?ancestors=2&descendants=2';
    try {
      final tree = await api.getTree(personId, ancestors: 2, descendants: 2);
      if (!_current || epoch != _requestEpoch) return;
      _tree = tree;
    } catch (_) {
      if (!_current || epoch != _requestEpoch) return;
      final saved = await api.lastSeen.get(path);
      if (!_current || epoch != _requestEpoch) return;
      if (saved != null && saved.value is Map) {
        try {
          _tree = TreeNode.fromJson(
              Map<String, dynamic>.from(saved.value as Map));
        } on FormatException {
          // Ignore malformed cached tree.
        }
      }
    }
  }

  Future<void> _loadElderQuestion(int epoch) async {
    try {
      final question = await elderQuestionSource.fetchWeeklyQuestion();
      if (!_current || epoch != _requestEpoch) return;
      _elderQuestion = question;
    } catch (_) {
      if (!_current || epoch != _requestEpoch) return;
      _elderQuestion = null;
    }
  }

  /// Reveals older news and fetches the next cursor page if available.
  Future<void> showOlderNews() async {
    if (!_current || _loadingOlder) return;
    _showingOlder = true;
    final cursor = _postsNextCursor;
    if (cursor == null || api.authToken == null) {
      _notify();
      return;
    }
    _loadingOlder = true;
    _inlineError = null;
    _notify();
    try {
      final raw = await api.requestJson(
        '/community/posts?cursor=${Uri.encodeQueryComponent(cursor)}&limit=10',
        boundAccountId: api.chatAccountId,
      );
      if (!_current) return;
      final parsed = parseCommunityPostsPage(raw);
      final existingIds = {for (final p in _posts) p['id']};
      _posts = [
        ..._posts,
        for (final p in parsed.items)
          if (existingIds.add(p['id'])) p,
      ];
      _postsNextCursor = parsed.nextCursor;
    } catch (_) {
      if (!_current) return;
      _inlineError = 'older_failed';
    } finally {
      if (_current) {
        _loadingOlder = false;
        _notify();
      }
    }
  }

  /// Toggles like on a post with optimistic update and rollback on failure.
  Future<void> togglePostLike(String postId) async {
    if (!_current || _busyPostLikes.contains(postId)) return;
    final idx = _posts.indexWhere((p) => p['id'] == postId);
    if (idx < 0) return;
    final prev = Map<String, dynamic>.from(_posts[idx]);
    final liked = prev['isLiked'] == true;
    final count = (prev['likesCount'] as num?)?.toInt() ?? 0;

    _busyPostLikes.add(postId);
    _inlineError = null;
    final nextPosts = List<Map<String, dynamic>>.from(_posts);
    nextPosts[idx] = {
      ...prev,
      'isLiked': !liked,
      'likesCount': liked ? (count > 0 ? count - 1 : 0) : count + 1,
    };
    _posts = nextPosts;
    _notify();

    try {
      await api.requestJson(
        '/community/posts/${Uri.encodeComponent(postId)}/like',
        method: 'PUT',
        data: {'liked': !liked},
        boundAccountId: api.chatAccountId,
      );
    } catch (_) {
      if (!_current) return;
      final rollback = List<Map<String, dynamic>>.from(_posts);
      final currentIdx = rollback.indexWhere((p) => p['id'] == postId);
      if (currentIdx >= 0) rollback[currentIdx] = prev;
      _posts = rollback;
      _inlineError = 'like_failed';
    } finally {
      if (_current) {
        _busyPostLikes.remove(postId);
        _notify();
      }
    }
  }

  /// Answers an event directly inside the feed. Returns true when saved so
  /// the caller can update its upcomingDates list (and the item leaves).
  Future<bool> answerEvent(String eventId, String response) async {
    if (!_current || _busyEventRsvps.contains(eventId)) return false;
    _busyEventRsvps.add(eventId);
    _inlineError = null;
    _notify();
    try {
      await api.rsvpEvent(eventId, response);
      return true;
    } catch (_) {
      if (_current) _inlineError = 'rsvp_failed';
      return false;
    } finally {
      if (_current) {
        _busyEventRsvps.remove(eventId);
        _notify();
      }
    }
  }

  /// Creates a new post using the payload from `CommunityPostEditor`.
  Future<bool> createPost(Map<String, dynamic> data) async {
    if (!_current) return false;
    _inlineError = null;
    try {
      final response = await api.requestJson(
        '/community/posts',
        method: 'POST',
        data: data,
        boundAccountId: api.chatAccountId,
      );
      if (!_current) return false;
      final status = response is Map ? response['moderationStatus'] : null;
      _postNoticeKey = status == 'PUBLISHED' ? 'posted' : 'sentForReview';
      await _loadPostsPage(_requestEpoch, userInitiated: true);
      _notify();
      return true;
    } catch (_) {
      if (_current) {
        _inlineError = 'post_failed';
        _notify();
      }
      return false;
    }
  }

  /// Hides a tree gap prompt for 30 days.
  /// True until the member says "Not now" to this prompt, then again later.
  bool promptDue(String id) =>
      (_dismissedGaps[id] ?? 0) <= _now.millisecondsSinceEpoch;

  Future<void> dismissTreeGap(String gapId,
      {Duration hideFor = treeGapDismissDuration}) async {
    if (!_current) return;
    final until = _now.add(hideFor).millisecondsSinceEpoch;
    _dismissedGaps = {..._dismissedGaps, gapId: until};
    _notify();
    await treeGapStore.writeDismissals(_dismissedGaps);
  }

  /// Derives the "Needs your reply" list from current state.
  List<NeedsReplyItem> needsReply({
    required List<FamilyDateItem> upcomingDates,
    required List<PersonSummary> closeFamily,
    required bool nepali,
    Set<String> excludeEventIds = const {},
  }) =>
      [
        for (final reply in _invitations.replies)
          NeedsReplyItem(
            id: reply.id,
            kind: NeedsReplyKind.joinReply,
            title: reply.name(nepali),
            joinReply: reply,
            isCloseFamily: true,
          ),
        ...buildNeedsReply(
        upcomingDates: upcomingDates,
        incomingLinkRequests: _incomingLinks,
        outgoingLinkRequests: _outgoingLinks,
        closeFamily: closeFamily,
        nepali: nepali,
        excludeEventIds: excludeEventIds,
      ),
      ];

  /// Derives the grouped, joined, paced feed from current state.
  BuiltHomeFeed buildFeed({
    required List<FamilyDateItem> upcomingDates,
    required List<PersonSummary> closeFamily,
    required bool nepali,
    Set<String> excludeEventIds = const {},
  }) {
    final confirmedLinks = buildConfirmedLinks(
      incoming: _incomingLinks,
      outgoing: _outgoingLinks,
      rawById: _rawLinks,
      closeFamily: closeFamily,
      nepali: nepali,
    );
    final gap = findTreeGap(
      tree: _tree,
      // My own missing parents are Home's "next step", not a second prompt.
      dismissedUntilMs: {
        ..._dismissedGaps,
        if (_tree != null) 'parents:${_tree!.id}': 8640000000000000,
      },
      now: _now,
    );
    return buildHomeFeed(
      posts: _posts,
      upcomingDates: upcomingDates,
      notices: _notices,
      confirmedLinks: confirmedLinks,
      cultureArticles: _cultureArticles,
      elderQuestion: _elderQuestion,
      treeGap: gap,
      closeFamily: closeFamily,
      now: _now,
      excludeEventIds: excludeEventIds,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    api.sessionChanges.removeListener(_onSessionChanged);
    super.dispose();
  }
}
