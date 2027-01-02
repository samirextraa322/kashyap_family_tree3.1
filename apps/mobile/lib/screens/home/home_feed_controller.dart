import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/person.dart';
import '../../models/tree_node.dart';
import '../../services/family_dates.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/home_preloader.dart';
import '../../services/post_audience.dart';
import '../../services/relative_invitations.dart';
import '../community/community_refresh.dart';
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
    _gone = api.gonePosts.listen(_dropPost);
  }

  final GenealogyApiService api;
  final ElderQuestionSource elderQuestionSource;
  final TreeGapDismissalStore treeGapStore;
  final DateTime Function()? now;
  final bool Function()? isScrolledDown;

  final int _session;
  late final StreamSubscription<String> _gone;
  bool _disposed = false;

  bool _feedLoading = false;
  bool _hasPendingUpdates = false;
  bool _postsFailed = false;
  bool _stale = false;
  DateTime? _staleAt;

  List<LinkRequest> _incomingLinks = const [];
  List<LinkRequest> _outgoingLinks = const [];
  Map<String, Map<String, dynamic>> _rawLinks = const {};
  List<Map<String, dynamic>> _posts = const [];
  String? _postsNextCursor;
  List<CultureArticle> _cultureArticles = const [];
  ElderQuestion? _elderQuestion;
  TreeNode? _tree;
  Map<String, int> _dismissedGaps = const {};
  RelativeInvitations _invitations = RelativeInvitations.none;
  List<NewlyJoinedRelative> _joined = const [];

  final Set<String> _busyPostLikes = {};
  final Set<String> _busyEventRsvps = {};
  String? _inlineError;

  // Buffered background update while user is scrolled down.
  List<Map<String, dynamic>>? _bufferedPosts;
  String? _bufferedNextCursor;
  List<CultureArticle>? _bufferedCulture;
  final _waitingTop = <String, void Function()>{};

  int _requestEpoch = 0;

  /// Its own count: a feed reload must not throw away the requests' answer.
  int _linkEpoch = 0;

  bool get _current => !_disposed && api.pushSessionGeneration == _session;
  bool get feedLoading => _feedLoading;
  bool get hasPendingUpdates => _hasPendingUpdates;
  bool get postsFailed => _postsFailed;
  bool get isStale => _stale || _old.isNotEmpty;
  DateTime? get staleAt => [if (_stale) _staleAt, ..._old.values]
      .whereType<DateTime>()
      .fold(null, (a, b) => a == null || b.isBefore(a) ? b : a);

  /// For each kind of card that asks for an answer: when the server last gave
  /// it, and since when what is shown is from earlier.
  Map<String, DateTime> _at = {};
  Map<String, DateTime> _old = {};
  int _wipes = 0;

  void _good(String kind) {
    _at[kind] = DateTime.now();
    _old.remove(kind);
  }

  void _lost(String kind, bool shown) {
    if (shown) _old[kind] = _at[kind] ?? DateTime.now();
  }
  bool get hasMoreOlderOnServer => _postsNextCursor != null;
  String? get inlineError => _inlineError;
  List<CultureArticle> get cultureArticles => _cultureArticles;
  ElderQuestion? get elderQuestion => _elderQuestion;
  List<Map<String, dynamic>> get posts => _posts;
  TreeNode? get tree => _tree;

  /// One parent-gap prompt when not dismissed; excludes the viewer's own node.
  TreeGapPrompt? get treeGap => findTreeGap(
        tree: _tree,
        dismissedUntilMs: {
          ..._dismissedGaps,
          if (_tree != null) 'parents:${_tree!.id}': 8640000000000000,
        },
        now: _now,
      );

  /// Distinct people visible in the loaded tree, or null before it loads.
  int? get treePeopleCount => _tree == null ? null : countTreePeople(_tree);

  List<LinkRequest> get incomingLinks => _incomingLinks;
  List<LinkRequest> get outgoingLinks => _outgoingLinks;

  /// Relatives' additions that wait for this member's yes.
  List<Map<String, dynamic>> _toConfirm = const [];

  /// Relatives who can be invited and answers waiting; empty while off.
  RelativeInvitations get invitations => _invitations;

  bool isPostLikeBusy(String postId) => _busyPostLikes.contains(postId);
  bool isEventRsvpBusy(String eventId) => _busyEventRsvps.contains(eventId);

  DateTime get _now => now?.call() ?? DateTime.now();

  void clearInlineError() {
    if (_inlineError != null) {
      _inlineError = null;
      _notify();
    }
  }

  void _onSessionChanged() {
    if (_disposed || api.pushSessionGeneration == _session) return;
    clear();
  }

  /// Another account, or this one is no longer that person: all of it goes,
  /// and answers still on their way are dropped.
  void clear() {
    _wipes++;
    _at = {};
    _old = {};
    _feedLoading = false;
    _requestEpoch++;
    _linkEpoch++;
    _incomingLinks = const [];
    _outgoingLinks = const [];
    _rawLinks = const {};
    _toConfirm = const [];
    _posts = const [];
    _postsNextCursor = null;
    _cultureArticles = const [];
    _elderQuestion = null;
    _tree = null;
    _invitations = RelativeInvitations.none;
    _joined = const [];
    _bufferedPosts = null;
    _bufferedNextCursor = null;
    _bufferedCulture = null;
    _waitingTop.clear();
    _hasPendingUpdates = false;
    _stale = false;
    _staleAt = null;
    _postsFailed = false;
    _notify();
  }

  /// The server no longer shows this post to the person holding the phone.
  void _dropPost(String id) {
    bool about(Map post) => post['id'] == id;
    if (!_posts.any(about) && !(_bufferedPosts?.any(about) ?? false)) return;
    _posts = [..._posts.where((post) => !about(post))];
    _bufferedPosts = _bufferedPosts?.where((post) => !about(post)).toList();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Takes news for the top of the page. When it would [move] the page under
  /// somebody reading further down, it waits for the "new" button; [meanwhile]
  /// still takes away what the server no longer has and changes what it changed.
  void _whenAtTop(String what, bool move, void Function() take,
      void Function() meanwhile) {
    if (move && (isScrolledDown?.call() ?? false)) {
      meanwhile();
      _waitingTop[what] = take;
      _hasPendingUpdates = true;
    } else {
      _waitingTop.remove(what);
      take();
      _hasPendingUpdates = _waitingTop.isNotEmpty ||
          _bufferedPosts != null ||
          _bufferedCulture != null;
    }
    _notify();
  }

  /// [shown] as [fresh] has it now, without anything new.
  static List<T> _stillThere<T>(
      List<T> shown, List<T> fresh, Object? Function(T) id) {
    final now = {for (final item in fresh) id(item): item};
    return [
      for (final item in shown)
        if (now[id(item)] case final T again) again,
    ];
  }

  static bool _hasNew<T>(
      List<T> shown, List<T> fresh, Object? Function(T) id) {
    final had = {for (final item in shown) id(item)};
    return fresh.any((item) => !had.contains(id(item)));
  }

  /// What this Home shows, for the next one of the same session.
  Object remember() => _FeedMemory(
      incoming: _incomingLinks,
      outgoing: _outgoingLinks,
      rawLinks: _rawLinks,
      toConfirm: _toConfirm,
      posts: _posts,
      cursor: _postsNextCursor,
      culture: _cultureArticles,
      question: _elderQuestion,
      tree: _tree,
      dismissed: _dismissedGaps,
      invitations: _invitations,
      joined: _joined,
      at: _at,
      old: _old);

  /// The first picture of a Home opened again; every part is then asked anew.
  void restore(Object memory) {
    if (memory is! _FeedMemory) return;
    _incomingLinks = memory.incoming;
    _outgoingLinks = memory.outgoing;
    _rawLinks = memory.rawLinks;
    _toConfirm = memory.toConfirm;
    _posts = memory.posts;
    _postsNextCursor = memory.cursor;
    _cultureArticles = memory.culture;
    _elderQuestion = memory.question;
    _tree = memory.tree;
    _dismissedGaps = memory.dismissed;
    _invitations = memory.invitations;
    _joined = memory.joined;
    _at = {...memory.at};
    _old = {...memory.old};
  }

  /// Reads cached Home data already in memory for the very first frame,
  /// respecting the same account and linked-only privacy rules.
  void startWithSaved({required bool linked, String? myPersonId}) {
    if (!_current || api.authToken == null) return;
    final savedCulture = api.lastSeen.peek('/cultural/content/published');
    if (savedCulture != null && _cultureArticles.isEmpty) {
      _cultureArticles = parseCultureArticles(savedCulture.value);
    }
    if (!linked) return;
    final savedLinks = api.lastSeen.peek(linkRequestsPath);
    if (savedLinks != null &&
        _incomingLinks.isEmpty &&
        _outgoingLinks.isEmpty) {
      final parsed = parseLinkRequestsResponse(savedLinks.value);
      _incomingLinks = parsed.incoming;
      _outgoingLinks = parsed.outgoing;
      _rawLinks = parsed.rawById;
    }
    final savedPosts = api.lastSeen.peek('/community/posts?limit=2');
    if (savedPosts != null && _posts.isEmpty) {
      final parsed = parseCommunityPostsPage(savedPosts.value);
      _posts = parsed.items;
      _postsNextCursor = parsed.nextCursor;
    }
    if (myPersonId != null && myPersonId.isNotEmpty && _tree == null) {
      final treePath =
          '/genealogy/people/$myPersonId/tree?ancestorGenerations=2&descendantGenerations=2';
      final savedTree = api.lastSeen.peek(treePath);
      if (savedTree != null && savedTree.value is Map) {
        try {
          _tree = TreeNode.fromJson(
              Map<String, dynamic>.from(savedTree.value as Map));
        } on FormatException {
          // Ignore malformed cached tree.
        }
      }
    }
  }

  /// Phase 1 (top): link requests for "Needs your reply". Tiny JSON call.
  Future<void> loadLinkRequests(
      {bool force = false,
      bool quiet = false,
      bool usePreloader = false}) async {
    if (!_current || api.authToken == null) return;
    final epoch = ++_linkEpoch;
    final preloader = usePreloader ? HomePreloader.of(api) : null;
    final additions = _loadToConfirm(epoch, quiet, usePreloader: usePreloader);
    try {
      final asked = (preloader != null
          ? preloader.linkRequests()
          : api.requestJson(
              linkRequestsPath,
              boundAccountId: api.chatAccountId,
            ))
        ..ignore();
      if (_incomingLinks.isEmpty && _outgoingLinks.isEmpty) {
        final saved = await api.lastSeen.get(linkRequestsPath);
        if (!_current || epoch != _linkEpoch) return;
        if (saved != null) {
          final parsed = parseLinkRequestsResponse(saved.value);
          _incomingLinks = parsed.incoming;
          _outgoingLinks = parsed.outgoing;
          _rawLinks = parsed.rawById;
          _notify();
        }
      }
      final raw = await asked;
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || epoch != _linkEpoch) return;
      final parsed = parseLinkRequestsResponse(raw);
      _good('links');
      _whenAtTop('links',
          quiet && parsed.rawById.keys.any((id) => !_rawLinks.containsKey(id)),
          () {
        _incomingLinks = parsed.incoming;
        _outgoingLinks = parsed.outgoing;
        _rawLinks = parsed.rawById;
      }, () {
        _incomingLinks =
            _stillThere(_incomingLinks, parsed.incoming, (link) => link.id);
        _outgoingLinks =
            _stillThere(_outgoingLinks, parsed.outgoing, (link) => link.id);
        _rawLinks = {
          for (final id in _rawLinks.keys)
            if (parsed.rawById[id] case final again?) id: again,
        };
      });
    } catch (_) {
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || epoch != _linkEpoch) return;
      final saved = await api.lastSeen.get(linkRequestsPath);
      if (!_current || epoch != _linkEpoch) return;
      if (saved != null) {
        final parsed = parseLinkRequestsResponse(saved.value);
        _incomingLinks = parsed.incoming;
        _outgoingLinks = parsed.outgoing;
        _rawLinks = parsed.rawById;
        _markStale(saved.at);
        _at.putIfAbsent('links', () => saved.at);
      }
      _lost('links', _rawLinks.isNotEmpty);
      _notify();
    } finally {
      await additions;
    }
  }

  /// Without an answer Home keeps what it showed.
  Future<void> _loadToConfirm(int epoch, bool quiet,
      {bool usePreloader = false}) async {
    try {
      final preloader = usePreloader ? HomePreloader.of(api) : null;
      final raw = await (preloader != null
          ? preloader.toConfirm()
          : api.requestJson('/change-requests/to-confirm',
              boundAccountId: api.chatAccountId));
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || epoch != _linkEpoch || raw is! List) return;
      final rows = [
        for (final row in raw)
          if (row is Map && row['id'] is String)
            Map<String, dynamic>.from(row),
      ];
      Object? id(Map<String, dynamic> row) => row['id'];
      _whenAtTop(
          'confirm',
          quiet && _hasNew(_toConfirm, rows, id),
          () => _toConfirm = rows,
          () => _toConfirm = _stillThere(_toConfirm, rows, id));
      _good('confirm');
      _notify();
    } catch (_) {
      // The cards stay, said to be from earlier.
      if (!_current || epoch != _linkEpoch) return;
      _lost('confirm', _toConfirm.isNotEmpty);
      _notify();
    }
  }

  /// One card for each relative who asks, naming who is to be added.
  List<NeedsReplyItem> _additionReplies(bool nepali) {
    String? pick(Object? names) {
      if (names is! Map) return null;
      final value = nepali
          ? names['ne'] ?? names['en']
          : names['en'] ?? names['ne'];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    final groups = <Object, List<Map<String, dynamic>>>{};
    for (final row in _toConfirm) {
      groups.putIfAbsent(row['group'] ?? row['id'] as Object, () => []).add(row);
    }
    return [
      for (final rows in groups.values)
        () {
          final first = rows.first;
          final by = pick(first['requesterName']) ??
              (nepali ? 'एक आफन्त' : 'A relative');
          final who = [
            for (final row in rows)
              if (pick(row['personName']) case final name?) name,
          ];
          final named = who.isEmpty
              ? (nepali ? 'कसैलाई' : 'someone')
              : who.join(nepali ? ' र ' : ' and ');
          final isYou = rows.length == 1 && first['targetIsYou'] == true;
          final target = rows.length == 1 ? pick(first['targetName']) : null;
          final place = isYou
              ? switch (first['type']) {
                  'ADD_PARENT' => nepali ? 'तपाईंका आमाबुबा' : 'Your parent',
                  'ADD_CHILD' => nepali ? 'तपाईंका सन्तान' : 'Your child',
                  _ => nepali ? 'तपाईंका जीवनसाथी' : 'Your spouse',
                }
              : target == null
                  ? null
                  : switch (first['type']) {
                      'ADD_PARENT' =>
                        nepali ? '$targetका आमाबुबा' : 'Parent of $target',
                      'ADD_CHILD' =>
                        nepali ? '$targetको सन्तान' : 'Child of $target',
                      _ => nepali ? '$targetको जीवनसाथी' : 'Spouse of $target',
                    };
          return NeedsReplyItem(
            id: first['id'] as String,
            kind: NeedsReplyKind.addition,
            title: by,
            subtitle: [
              nepali ? '$namedलाई थप्न चाहनुहुन्छ' : 'Wants to add $named',
              if (place != null) place,
            ].join('\n'),
            isCloseFamily: true,
          );
        }(),
    ];
  }

  Future<void> loadInvitations({bool usePreloader = false}) async {
    final wipes = _wipes;
    try {
      final preloader = usePreloader ? HomePreloader.of(api) : null;
      final all = await (preloader != null
          ? preloader.relativeInvitations()
          : api.relativeInvitations());
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || wipes != _wipes) return;
      _invitations = all;
      _good('invitations');
      _notify();
    } catch (_) {
      // Home keeps what it showed, said to be from earlier.
      if (!_current || wipes != _wipes) return;
      _lost('invitations',
          _invitations.replies.isNotEmpty || _invitations.relatives.isNotEmpty);
      _notify();
    }
  }

  /// The relative whose card Home shows now: one at a time, until it is closed.
  NewlyJoinedRelative? get newlyJoined => _joined
      .where((relative) => promptDue(relative.promptId))
      .firstOrNull;

  Future<void> loadNewlyJoined(
      {bool quiet = false, bool usePreloader = false}) async {
    if (!_current || api.authToken == null) return;
    final wipes = _wipes;
    try {
      final preloader = usePreloader ? HomePreloader.of(api) : null;
      final raw = await (preloader != null
          ? preloader.newlyJoined()
          : api.requestJson('/chat/newly-joined',
              boundAccountId: api.chatAccountId));
      // Closed cards stay closed, also when Home has only just opened.
      final dismissals = await treeGapStore.readDismissals();
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || wipes != _wipes) return;
      _dismissedGaps = {...dismissals, ..._dismissedGaps};
      final joined = NewlyJoinedRelative.parse(raw);
      Object? id(NewlyJoinedRelative relative) => relative.personId;
      _whenAtTop(
          'joined',
          quiet && _hasNew(_joined, joined, id),
          () => _joined = joined,
          () => _joined = _stillThere(_joined, joined, id));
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
    bool quiet = false,
    bool usePreloader = false,
  }) async {
    if (!_current || api.authToken == null) return;
    // A load that is already on its way brings the same news.
    if (quiet && _feedLoading) return;
    final epoch = ++_requestEpoch;
    // Quiet: no loading card, which would push the page down.
    _feedLoading = !quiet;
    _postsFailed = false;
    _inlineError = null;
    if (userInitiated) {
      applyPendingUpdates();
      _hasPendingUpdates = false;
      _bufferedPosts = null;
      _bufferedNextCursor = null;
      _bufferedCulture = null;
    }
    _notify();

    // Load local dismissals first.
    final dismissals = await treeGapStore.readDismissals();
    if (!_current || epoch != _requestEpoch) return;
    _dismissedGaps = dismissals;

    final futures = <Future<void>>[
      _loadCulture(epoch,
          userInitiated: userInitiated, usePreloader: usePreloader),
      _loadElderQuestion(epoch, usePreloader: usePreloader),
    ];
    if (linked) {
      final audience = PostAudienceChoice.of(api);
      if (!audience.known) futures.add(audience.load());
      // The news shows as soon as it is there; it does not wait for the tree,
      // the articles or the question.
      futures.add(_loadPostsPage(epoch,
              userInitiated: userInitiated, usePreloader: usePreloader)
          .whenComplete(() {
        if (!_current || epoch != _requestEpoch || !_feedLoading) return;
        _feedLoading = false;
        _notify();
      }));
      if (myPersonId != null && myPersonId.isNotEmpty) {
        futures.add(
            _loadTree(epoch, myPersonId, usePreloader: usePreloader));
      }
    } else {
      // Unlinked members never keep or display family posts.
      _posts = const [];
      _postsNextCursor = null;
      _tree = null;
    }

    await Future.wait(futures);
    if (!_current || epoch != _requestEpoch) return;
    _feedLoading = false;
    _notify();
  }

  void applyPendingUpdates() {
    if (!_hasPendingUpdates) return;
    for (final take in _waitingTop.values) {
      take();
    }
    _waitingTop.clear();
    if (_bufferedPosts != null) {
      _posts = _bufferedPosts!;
      _postsNextCursor = _bufferedNextCursor;
      _bufferedPosts = null;
      _bufferedNextCursor = null;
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
    bool usePreloader = false,
  }) async {
    const path = '/community/posts?limit=2';
    final preloader = usePreloader ? HomePreloader.of(api) : null;
    try {
      final asked = (preloader != null
          ? preloader.postsPage()
          : api.requestJson(path, boundAccountId: api.chatAccountId))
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
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || epoch != _requestEpoch) return;
      final parsed = parseCommunityPostsPage(raw);
      _postsFailed = false;
      _stale = false;
      _staleAt = null;
      final shown = _posts;
      if (!userInitiated && _shouldBuffer && hasNewPosts(shown, parsed.items)) {
        // What the server took away goes at once; only new posts wait.
        _posts = refreshedInPlace(shown, parsed.items);
        _bufferedPosts = parsed.items;
        _bufferedNextCursor = parsed.nextCursor;
        _hasPendingUpdates = true;
      } else {
        _posts = parsed.items;
        _postsNextCursor = parsed.nextCursor;
        _bufferedPosts = null;
        _bufferedNextCursor = null;
      }
      for (final id in postsNoLongerShown(shown, parsed.items,
          more: parsed.nextCursor != null)) {
        unawaited(api.forgetPost(id));
      }
    } catch (_) {
      if (preloader != null) await preloader.waitUntilCanApply();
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

  Future<void> _loadCulture(
    int epoch, {
    required bool userInitiated,
    bool usePreloader = false,
  }) async {
    const path = '/cultural/content/published';
    final preloader = usePreloader ? HomePreloader.of(api) : null;
    try {
      final asked = (preloader != null
          ? preloader.cultureArticles()
          : api.requestJson(path, boundAccountId: api.chatAccountId))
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
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || epoch != _requestEpoch) return;
      final parsed = parseCultureArticles(raw);
      Object? id(CultureArticle article) => article.id;
      if (!userInitiated &&
          _shouldBuffer &&
          _hasNew(_cultureArticles, parsed, id)) {
        _cultureArticles = _stillThere(_cultureArticles, parsed, id);
        _bufferedCulture = parsed;
        _hasPendingUpdates = true;
      } else {
        _cultureArticles = parsed;
        _bufferedCulture = null;
      }
    } catch (_) {
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || epoch != _requestEpoch) return;
      final saved = await api.lastSeen.get(path);
      if (!_current || epoch != _requestEpoch) return;
      if (saved != null && _cultureArticles.isEmpty) {
        _cultureArticles = parseCultureArticles(saved.value);
      }
    }
  }

  Future<void> _loadTree(int epoch, String personId,
      {bool usePreloader = false}) async {
    final path =
        '/genealogy/people/$personId/tree?ancestorGenerations=2&descendantGenerations=2';
    final preloader = usePreloader ? HomePreloader.of(api) : null;
    try {
      final tree = await (preloader != null
          ? preloader.tree(personId)
          : api.getTree(personId, ancestors: 2, descendants: 2));
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || epoch != _requestEpoch) return;
      _tree = tree;
    } catch (_) {
      if (preloader != null) await preloader.waitUntilCanApply();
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

  Future<void> _loadElderQuestion(int epoch,
      {bool usePreloader = false}) async {
    try {
      final preloader = usePreloader ? HomePreloader.of(api) : null;
      final question = await elderQuestionSource.fetchWeeklyQuestion();
      if (preloader != null) await preloader.waitUntilCanApply();
      if (!_current || epoch != _requestEpoch) return;
      _elderQuestion = question;
    } catch (_) {
      if (!_current || epoch != _requestEpoch) return;
      _elderQuestion = null;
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

  /// Answers an event directly inside the feed. Returns true when confirmed
  /// by the server; offline replies are queued as "Will be sent" and return false
  /// (so the card keeps showing it as pending until sent).
  Future<bool> answerEvent(String eventId, String response,
      {int? seenVersion}) async {
    if (!_current || _busyEventRsvps.contains(eventId)) return false;
    _busyEventRsvps.add(eventId);
    _inlineError = null;
    _notify();
    try {
      await api.rsvpEvent(eventId, response, seenVersion: seenVersion);
      await api.eventRsvpOutbox.discard(eventId);
      return true;
    } catch (error) {
      if (isConnectionProblem(error) && api.chatAccountId != null) {
        await api.eventRsvpOutbox.enqueue(
          eventId: eventId,
          response: response,
          seenVersion: seenVersion,
        );
        return false;
      }
      if (_current) _inlineError = 'rsvp_failed';
      return false;
    } finally {
      if (_current) {
        _busyEventRsvps.remove(eventId);
        _notify();
      }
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
    Set<String> answeredHereIds = const {},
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
        ..._additionReplies(nepali),
        ...buildNeedsReply(
          viewerId: api.chatAccountId,
          upcomingDates: upcomingDates,
          incomingLinkRequests: _incomingLinks,
          outgoingLinkRequests: _outgoingLinks,
          closeFamily: closeFamily,
          nepali: nepali,
          excludeEventIds: excludeEventIds,
          answeredHereIds: answeredHereIds,
        ),
      ];

  @override
  void dispose() {
    _disposed = true;
    unawaited(_gone.cancel());
    api.sessionChanges.removeListener(_onSessionChanged);
    super.dispose();
  }
}

class _FeedMemory {
  const _FeedMemory(
      {required this.incoming,
      required this.outgoing,
      required this.rawLinks,
      required this.toConfirm,
      required this.posts,
      required this.cursor,
      required this.culture,
      required this.question,
      required this.tree,
      required this.dismissed,
      required this.invitations,
      required this.joined,
      required this.at,
      required this.old});
  final Map<String, DateTime> at, old;
  final List<LinkRequest> incoming, outgoing;
  final Map<String, Map<String, dynamic>> rawLinks;
  final List<Map<String, dynamic>> toConfirm, posts;
  final String? cursor;
  final List<CultureArticle> culture;
  final ElderQuestion? question;
  final TreeNode? tree;
  final Map<String, int> dismissed;
  final RelativeInvitations invitations;
  final List<NewlyJoinedRelative> joined;
}
