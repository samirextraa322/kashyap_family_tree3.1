import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/person.dart';
import '../models/tree_node.dart';
import '../screens/home/home_feed_builder.dart';
import '../screens/link_requests_screen.dart';
import 'close_family.dart';
import 'community_media_cache.dart';
import 'families.dart';
import 'friendly_error.dart';
import 'genealogy_api_service.dart';
import 'person_photo_cache.dart';
import 'post_audience.dart';
import 'relative_invitations.dart';
import '../screens/memorial/shraddha_data.dart';
import '../widgets/look/app_logo.dart';
import '../widgets/look/header_metrics.dart';
import '../widgets/look/page_header.dart';

/// Coordinates early, shared, privacy-safe loading for Home's first view.
///
/// Bound to one [GenealogyApiService]; resets completely on any session
/// change, account switch, sign-out, refused token, or cleared local data.
class HomePreloader {
  HomePreloader._(this._api) {
    _api.sessionChanges.addListener(clear);
    _api.localDataCleared.addListener(_localCleared);
  }

  static final _instances = Expando<HomePreloader>();

  static HomePreloader of(GenealogyApiService api) =>
      _instances[api] ??= HomePreloader._(api);

  final GenealogyApiService _api;

  bool _discovering = false;
  String? _aggregateMembers;
  String get _memberSignature => _api.familyPlaces.places
      .map((p) => '${p.familyId}:${_api.familyPlaces.revisionOf(p.familyId)}').join('|');
  void _localCleared() {
    // Accepting the directory is part of this very preload, not a switch away
    // from its data. Session changes still call clear directly.
    if (_discovering) return;
    if (_api.familyPlaces.several && _aggregateMembers == _memberSignature) {
      // An account feed has no selected-family filter. Discard only the local
      // family's early answers on a selection change.
      _futures.removeWhere((key, _) => key != '/me/home?limit=20' &&
          key != '/profile/me' && key != '/auth/mfa/status' && key != '/families/mine');
      return;
    }
    clear();
  }

  int _epoch = 0;
  String? _owner;
  int _generation = -1;
  bool _started = false;
  bool _holdEnabled = false;
  bool? _mfaAllowed;
  bool? _linked;
  String? _personId;

  final Map<String, Future<dynamic>> _futures = {};

  /// Early answers are for the first view only: a Home opened again later asks
  /// the server anew.
  static const freshFor = Duration(seconds: 20);
  final Map<String, DateTime> _answeredAt = {};
  @visibleForTesting
  DateTime Function() now = DateTime.now;
  final Set<String> _precachedImages = {};
  final List<VoidCallback> _applyWaiters = [];

  /// True once Home's core first view has either settled or does not need
  /// waiting (signed out, MFA required, onboarding incomplete, unlinked, or
  /// half-approved).
  final ValueNotifier<Map<String, dynamic>?> severalUnread = ValueNotifier(null);

  void publishSeveralUnread(Map home) {
    final unread = home['unread'];
    severalUnread.value = unread is Map ? Map<String, dynamic>.from(unread) : null;
  }

  final ValueNotifier<bool> firstViewReady = ValueNotifier<bool>(false);

  /// True during the opening animation's still moment or after it ends (and
  /// always true when no opening animation is playing).
  final ValueNotifier<bool> canApplyResults = ValueNotifier<bool>(true);

  /// Whether the opening animation should hold its still moment for Home's
  /// first view right now.
  bool get shouldHoldOpening =>
      _api.authToken != null && _holdEnabled && !firstViewReady.value;

  bool? get mfaAllowed => _mfaAllowed;
  bool? get isLinked => _linked;
  String? get personId => _personId;
  bool get started => _started;

  bool _isCurrent(int epoch, String? owner, int generation) =>
      epoch == _epoch &&
      _api.authToken != null &&
      _api.chatAccountId == owner &&
      _api.pushSessionGeneration == generation;

  void _syncAccount() {
    if (_owner != _api.chatAccountId ||
        _generation != _api.pushSessionGeneration) {
      clear();
    }
  }

  bool _firstViewTaken = false;
  bool _aggregateViewTaken = false;
  bool takeAggregateView() {
    final first = !_aggregateViewTaken;
    _aggregateViewTaken = true;
    return first;
  }

  /// True for the first Home of this session only; every later one asks anew.
  bool takeFirstView() {
    _syncAccount();
    if (_firstViewTaken) return false;
    return _firstViewTaken = true;
  }

  /// Discards all early requests and results (sign-out, account switch,
  /// refused token, MFA requirement).
  void clear() {
    severalUnread.value = null;
    _aggregateMembers = null;
    _decisionProfile = null;
    _severalDecision = null;
    _aggregateMissing = false;
    _aggregateFirst = null;
    _homeDecision = null;
    _epoch++;
    _owner = _api.chatAccountId;
    _generation = _api.pushSessionGeneration;
    _started = false;
    _firstViewTaken = false;
    _aggregateViewTaken = false;
    _holdEnabled = false;
    _mfaAllowed = null;
    _linked = null;
    _personId = null;
    _futures.clear();
    _answeredAt.clear();
    _precachedImages.clear();
    if (firstViewReady.value) {
      firstViewReady.value = false;
    }
    _releaseApplyWaiters();
  }

  /// Controls whether incoming network results may be applied to Home's UI.
  void setCanApplyResults(bool allowed) {
    if (canApplyResults.value == allowed) return;
    canApplyResults.value = allowed;
    if (allowed) _releaseApplyWaiters();
  }

  void _releaseApplyWaiters() {
    if (_applyWaiters.isEmpty) return;
    final waiters = List<VoidCallback>.from(_applyWaiters);
    _applyWaiters.clear();
    for (final waiter in waiters) {
      waiter();
    }
  }

  /// Completes immediately when [canApplyResults] is true, otherwise waits
  /// until the opening reaches its still moment or ends (or session changes).
  Future<void> waitUntilCanApply() {
    if (canApplyResults.value) return Future<void>.value();
    final completer = Completer<void>();
    _applyWaiters.add(() {
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }

  /// Shares one in-flight/completed request per [key] for the current session.
  /// Passing [refresh] = true starts a fresh request and replaces the entry.
  /// Failed requests are removed so the next caller retries the server.
  Future<T> _share<T>(
    String key,
    Future<T> Function() loader, {
    bool refresh = false,
  }) {
    _syncAccount();
    final epoch = _epoch;
    final owner = _owner;
    final generation = _generation;
    if (!refresh) {
      final existing = _futures[key];
      final answered = _answeredAt[key];
      if (existing != null &&
          (answered == null || now().difference(answered) < freshFor)) {
        return existing as Future<T>;
      }
    }
    late final Future<T> future;
    future = () async {
      try {
        final value = await loader();
        if (identical(_futures[key], future)) _answeredAt[key] = now();
        return value;
      } catch (error) {
        if (epoch == _epoch && identical(_futures[key], future)) {
          _futures.remove(key);
        }
        rethrow;
      } finally {
        if (epoch != _epoch ||
            _api.chatAccountId != owner ||
            _api.pushSessionGeneration != generation) {
          if (identical(_futures[key], future)) _futures.remove(key);
        }
      }
    }();
    _answeredAt.remove(key);
    _futures[key] = future;
    return future;
  }

  /// Removes a single cached key so the next request asks the server again.
  void invalidate(String key) {
    _futures.remove(key);
  }

  /// Removes all cached startup futures while keeping the current session.
  void invalidateAll() {
    _futures.clear();
  }

  /// True only when [profile] shows completed onboarding and a linked person.
  /// Unlinked and half-approved accounts return false.
  static bool isLinkedProfile(Object? profile) {
    if (profile is! Map) return false;
    final onboarding = profile['onboarding'];
    if (onboarding is Map) {
      if (onboarding['required'] == true && onboarding['completed'] != true) {
        return false;
      }
      if (onboarding['familyStatus'] == 'UNLINKED') return false;
    }
    final id = profile['personId'];
    return id is String && id.isNotEmpty;
  }

  /// Starts early loading for the current session as soon as a usable token
  /// exists. Safe to call multiple times; subsequent calls are no-ops for the
  /// same session.
  Future<void> start() async {
    _syncAccount();
    if (_api.authToken == null) {
      _holdEnabled = false;
      return;
    }
    if (_started) return;
    final epoch = _epoch;
    final owner = _owner;
    final generation = _generation;
    _started = true;
    _holdEnabled = true;
    if (firstViewReady.value) {
      firstViewReady.value = false;
    }

    // Same rule as the security check itself: nothing else is asked before it
    // has answered, unless its last answer on this phone was "not needed".
    final savedMfa = await _api.lastSeen.get('/auth/mfa/status');
    if (!_isCurrent(epoch, owner, generation)) return;
    final savedValue = savedMfa?.value;
    final mfaFuture = mfaStatus();
    if (savedValue is! Map || savedValue['required'] != false) {
      Object? first;
      try {
        first = await mfaFuture;
      } catch (_) {
        // Stays closed; Home starts loading once the check has passed.
      }
      if (!_isCurrent(epoch, owner, generation)) return;
      if (first is! Map ||
          first['required'] is! bool ||
          (first['required'] == true && first['verified'] != true)) {
        _mfaAllowed = first is Map ? false : null;
        _finishReady(epoch, owner, generation);
        _started = false;
        return;
      }
    }

    // Round 1: profile and capabilities, beside a warm security check.
    final profileFuture = myProfile();
    final capsFuture = _api.capabilities();

    Object? mfa;
    var mfaFailed = false;
    var mfaRefused = false;
    Object? profile;
    var profileFailed = false;
    var profileRefused = false;

    await Future.wait([
      mfaFuture.then<void>((value) {
        mfa = value;
      }, onError: (Object error) {
        mfaFailed = true;
        final status = failureStatus(error);
        if (status == 401 || status == 403) mfaRefused = true;
      }),
      profileFuture.then<void>((value) {
        profile = value;
      }, onError: (Object error) {
        profileFailed = true;
        final status = failureStatus(error);
        if (status == 401 || status == 403 || status == 404) {
          profileRefused = true;
        }
      }),
    ]);

    if (!_isCurrent(epoch, owner, generation)) return;

    final mfaMap = mfa;
    final mfaBlocks = mfaRefused ||
        (mfaMap is Map &&
            mfaMap['required'] == true &&
            mfaMap['verified'] != true);
    if (mfaBlocks) {
      _mfaAllowed = false;
      _linked = null;
      _personId = null;
      _futures.removeWhere((k, _) => k != '/auth/mfa/status');
      _finishReady(epoch, owner, generation);
      return;
    }
    if (!mfaFailed) {
      _mfaAllowed = true;
    }

    if (profileRefused || profileFailed || !_isReadyProfile(profile)) {
      _linked = false;
      _personId = null;
      _finishReady(epoch, owner, generation);
      return;
    }

    if (!isLinkedProfile(profile)) {
      // Unlinked or half-approved: never ask for linked-family data.
      _linked = false;
      _personId = null;
      _finishReady(epoch, owner, generation);
      return;
    }

    final id = (profile as Map)['personId'] as String;
    _linked = true;
    _personId = id;

    if (await useSeveralHome()) {
      // Account Home survives a phone-local family selection during loading.
      if (_api.chatAccountId != owner || _api.pushSessionGeneration != generation) return;
      _finishReady(_epoch, owner, generation);
      return;
    }

    // Round 2 (parallel): start every Home request immediately without waiting
    // for getPerson(id) or HomeDashboard mount. What fills the first screen
    // is asked first: on a slow line only so many travel at once.
    final coreFutures = <Future<void>>[
      _settle(birthdays().then((raw) {
        if (!_isCurrent(epoch, owner, generation)) return;
        _prefetchBirthdayFace(epoch, owner, generation, raw);
      })),
      _settle(calendarEvents()),
      _settle(linkRequests()),
      _settle(person(id).then((me) {
        if (!_isCurrent(epoch, owner, generation)) return;
        _prefetchFacePhotos(epoch, owner, generation, me);
      })),
    ];
    unawaited(_settle(toConfirm()));
    unawaited(_settle(relativeInvitations()));
    coreFutures.addAll([
      _settle(postsPage().then((raw) {
        if (!_isCurrent(epoch, owner, generation)) return;
        _prefetchFirstPostPhoto(epoch, owner, generation, raw);
      })),
      _settle(cultureArticles()),
      _settle(tree(id)),
    ]);

    // Secondary requests run in parallel without holding the opening curtain.
    unawaited(_settle(newlyJoined()));
    unawaited(_settle(myFamilies()));
    unawaited(_settle(elderHome()));
    unawaited(_settle(elderQuestionThisWeek()));
    final audience = PostAudienceChoice.of(_api);
    if (!audience.known) {
      unawaited(_settle(audience.load()));
    }
    unawaited(capsFuture.then<void>((caps) {
      if (!_isCurrent(epoch, owner, generation)) return;
      if (caps.shraddhaReminders) {
        unawaited(_settle(shraddhaUpcoming()));
      }
    }, onError: (Object _) {}));

    await Future.wait(coreFutures);
    if (!_isCurrent(epoch, owner, generation)) return;
    _finishReady(epoch, owner, generation);
  }

  Future<Map<String, dynamic>>? _decisionProfile;

  /// The legacy first view consumes the decision's profile attempt, including
  /// a refusal, so determining Home's mode never duplicates that request.
  Future<Map<String, dynamic>>? takeDecisionProfile() {
    final attempted = _decisionProfile;
    _decisionProfile = null;
    return attempted;
  }

  Future<bool>? _severalDecision;
  bool _aggregateMissing = false;

  /// Reuses the existing capability and directory requests; no startup probe.
  Future<bool> severalHome() {
    _syncAccount();
    return _severalDecision ??= () async {
      if (_linked == false) return false;
      if (_linked != true) {
        Object? profile;
        try {
          profile = await (_decisionProfile = myProfile());
        } catch (_) {
          profile = (await _api.withAccount(() => _api.lastSeen.get('/profile/me')))?.value;
        }
        if (!isLinkedProfile(profile)) return false;
      }
      await _api.capabilities();
      if (!_api.familyPlaces.supported) return false;
      if (_api.familyPlaces.several) {
        _aggregateMembers = _memberSignature;
        return true;
      }
      _discovering = true;
      try {
        await myFamilies();
      } catch (_) {
        // Offline: the existing directory can identify the saved account feed.
      } finally { _discovering = false; }
      if (_api.familyPlaces.several) _aggregateMembers = _memberSignature;
      return _api.familyPlaces.several;
    }();
  }

  Future<dynamic>? _aggregateFirst;
  Future<bool>? _homeDecision;
  Future<dynamic> aggregateHome({bool refresh = false}) {
    if (!refresh && _aggregateFirst != null) return _aggregateFirst!;
    return _aggregateFirst = _share<dynamic>(
    '/me/home?limit=20',
    () async {
      final session = _api.pushSessionGeneration;
      final members = _memberSignature;
      final raw = await _api.withAccount(() => _api.requestJsonLarge(
        '/me/home?limit=20', boundAccountId: _api.chatAccountId));
      if (_api.pushSessionGeneration == session && members == _memberSignature && raw is Map) {
        _aggregateMembers = members;
        unawaited(waitUntilCanApply().then((_) {
          if (_api.pushSessionGeneration == session && members == _memberSignature) publishSeveralUnread(raw);
        }));
      }
      return raw;
    },
    refresh: refresh,
  );
  }

  void aggregateUnavailable() {
    _aggregateMissing = true;
    _homeDecision = Future.value(false);
  }

  Future<bool> useSeveralHome() => _homeDecision ??= _resolveSeveralHome();

  Future<bool> _resolveSeveralHome() async {
    if (_aggregateMissing || !await severalHome()) return false;
    try {
      await aggregateHome();
    } catch (error) {
      if (failureStatus(error) == 404) {
        _aggregateMissing = true;
        return false;
      }
    }
    return true;
  }

  bool _isReadyProfile(Object? profile) {
    if (profile is! Map) return false;
    final onboarding = profile['onboarding'];
    return onboarding is! Map ||
        onboarding['required'] != true ||
        onboarding['completed'] == true;
  }

  void _finishReady(int epoch, String? owner, int generation) {
    if (epoch != _epoch ||
        _api.chatAccountId != owner ||
        _api.pushSessionGeneration != generation) {
      return;
    }
    _holdEnabled = false;
    if (!firstViewReady.value) {
      firstViewReady.value = true;
    }
  }

  Future<void> _settle(Future<dynamic> future) =>
      future.then<void>((_) {}, onError: (Object _) {});

  void _prefetchFacePhotos(
    int epoch,
    String? owner,
    int generation,
    PersonDetail me,
  ) {
    if (!_isCurrent(epoch, owner, generation) || owner == null) return;
    final cache = PersonPhotoCache.of(_api);
    final candidates = <({String id, String version})>[
      for (final p in closeFamilyOf(me).take(4))
        if (p.photoVersion != null) (id: p.id, version: p.photoVersion!),
    ];
    for (final face in candidates) {
      if (cache.peek(face.id, face.version) == null) {
        unawaited(cache.load(face.id, face.version));
      }
    }
  }

  void _prefetchBirthdayFace(
    int epoch,
    String? owner,
    int generation,
    Object? raw,
  ) {
    if (!_isCurrent(epoch, owner, generation) || owner == null || raw is! Map) {
      return;
    }
    if (raw['enabled'] != true || raw['items'] is! List) return;
    final items = raw['items'] as List;
    if (items.isEmpty) return;
    final first = items.first;
    if (first is! Map) return;
    final id = first['personId'];
    final version = first['photoVersion'];
    if (id is String && id.isNotEmpty && version is String && version.isNotEmpty) {
      final cache = PersonPhotoCache.of(_api);
      if (cache.peek(id, version) == null) {
        unawaited(cache.load(id, version));
      }
    }
  }

  void _prefetchFirstPostPhoto(
    int epoch,
    String? owner,
    int generation,
    Object? raw,
  ) {
    if (!_isCurrent(epoch, owner, generation) || owner == null) return;
    final parsed = parseCommunityPostsPage(raw);
    for (final post in parsed.items) {
      final postId = post['id'];
      final photos = post['photos'];
      final media = photos is List
          ? (photos.isEmpty ? null : photos.first)
          : post['media'];
      final assetId = media is Map ? media['assetId'] : null;
      if (postId is String && assetId is String && assetId.isNotEmpty) {
        final cache = CommunityPostMediaCache.of(_api);
        if (cache.peek(postId, assetId, variant: 'thumbnail') == null) {
          unawaited(cache.load(postId, assetId, variant: 'thumbnail'));
        }
        break;
      }
    }
  }

  /// Decodes Home's core pictures (logo, header, first faces, first news
  /// picture) at their display size, safe to invoke during the opening still
  /// moment.
  void precacheHomeImages(BuildContext context,
      {Iterable<({String personId, String photoVersion, double size})> faces =
          const [],
      ({String postId, String assetId})? firstPostPhoto}) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final owner = _api.chatAccountId;
    final generation = _api.pushSessionGeneration;

    void precacheOnce(String key, ImageProvider provider) {
      if (!_precachedImages.add(key)) return;
      if (!context.mounted) return;
      // A broken picture is the page's business, never an error at start.
      unawaited(precacheImage(provider, context, onError: (_, __) {}));
    }

    precacheOnce(
      'logo:${(HeaderMetrics.brandLogo * dpr).ceil()}',
      ResizeImage(
        const AssetImage(AppLogo.asset),
        width: (HeaderMetrics.brandLogo * dpr).ceil(),
      ),
    );
    final headerAsset = dark ? PageHeader.evening : PageHeader.morning;
    final headerWidth = math.min((width * dpr).ceil(), 1200);
    precacheOnce(
      'header:$headerAsset:$headerWidth',
      ResizeImage(AssetImage(headerAsset), width: headerWidth),
    );

    if (owner == null) return;
    final personCache = PersonPhotoCache.of(_api);
    for (final face in faces.take(5)) {
      if (_api.chatAccountId != owner ||
          _api.pushSessionGeneration != generation) {
        return;
      }
      final bytes = personCache.peek(face.personId, face.photoVersion);
      if (bytes != null) {
        final px = (face.size * dpr).round().clamp(1, 512);
        precacheOnce(
          'face:$owner:${face.personId}:${face.photoVersion}:$px',
          ResizeImage(MemoryImage(bytes), width: px),
        );
      }
    }

    if (firstPostPhoto != null &&
        _api.chatAccountId == owner &&
        _api.pushSessionGeneration == generation) {
      final bytes = CommunityPostMediaCache.of(_api).peek(
        firstPostPhoto.postId,
        firstPostPhoto.assetId,
        variant: 'thumbnail',
      );
      if (bytes != null) {
        final px = (width * dpr).round().clamp(1, 2048);
        precacheOnce(
          'post:$owner:${firstPostPhoto.postId}:${firstPostPhoto.assetId}:$px',
          ResizeImage(MemoryImage(bytes), width: px),
        );
      }
    }
  }

  // --- Shared endpoint getters ---

  Future<dynamic> mfaStatus({bool refresh = false}) => _share<dynamic>(
        '/auth/mfa/status',
        () => _api.requestJson('/auth/mfa/status'),
        refresh: refresh,
      );

  Future<Map<String, dynamic>> myProfile({bool refresh = false}) =>
      _share<Map<String, dynamic>>(
        '/profile/me',
        () => _api.getMyProfile(),
        refresh: refresh,
      );

  Future<PersonDetail> person(String id, {bool refresh = false}) =>
      _share<PersonDetail>(
        '/genealogy/people/$id',
        () => _api.getPerson(id),
        refresh: refresh,
      );

  Future<dynamic> birthdays({int days = 30, bool refresh = false}) =>
      _share<dynamic>(
        '/life/birthdays/upcoming?days=$days',
        () => _api.requestJsonLarge(
          '/life/birthdays/upcoming?days=$days',
          boundAccountId: _api.chatAccountId,
        ),
        refresh: refresh,
      );

  Future<List<dynamic>> calendarEvents({bool refresh = false}) =>
      _share<List<dynamic>>(
        '/calendar/events',
        () async {
          final raw = await _api.requestJsonLarge('/calendar/events');
          if (raw is! List) {
            throw const FormatException('Could not load calendar events');
          }
          return raw;
        },
        refresh: refresh,
      );

  Future<dynamic> linkRequests({bool refresh = false}) => _share<dynamic>(
        linkRequestsPath,
        () => _api.requestJsonLarge(
          linkRequestsPath,
          boundAccountId: _api.chatAccountId,
        ),
        refresh: refresh,
      );

  Future<dynamic> toConfirm({bool refresh = false}) => _share<dynamic>(
        '/change-requests/to-confirm',
        () => _api.requestJson(
          '/change-requests/to-confirm',
          boundAccountId: _api.chatAccountId,
        ),
        refresh: refresh,
      );

  Future<RelativeInvitations> relativeInvitations({bool refresh = false}) =>
      _share<RelativeInvitations>(
        '/relative-invitations',
        () => _api.relativeInvitations(),
        refresh: refresh,
      );

  Future<dynamic> newlyJoined({bool refresh = false}) => _share<dynamic>(
        '/chat/newly-joined',
        () => _api.requestJson(
          '/chat/newly-joined',
          boundAccountId: _api.chatAccountId,
        ),
        refresh: refresh,
      );

  Future<MyFamilies> myFamilies({bool refresh = false}) => _share<MyFamilies>(
        '/families/mine',
        () => loadMyFamilies(_api),
        refresh: refresh,
      );

  Future<dynamic> postsPage({bool refresh = false}) => _share<dynamic>(
        '/community/posts?limit=2',
        () => _api.requestJsonLarge(
          '/community/posts?limit=2',
          boundAccountId: _api.chatAccountId,
        ),
        refresh: refresh,
      );

  Future<dynamic> cultureArticles({bool refresh = false}) => _share<dynamic>(
        '/cultural/content/published',
        () => _api.requestJsonLarge(
          '/cultural/content/published',
          boundAccountId: _api.chatAccountId,
        ),
        refresh: refresh,
      );

  Future<TreeNode> tree(String personId, {bool refresh = false}) =>
      _share<TreeNode>(
        '/genealogy/people/$personId/tree?ancestorGenerations=2&descendantGenerations=2',
        () async {
          final raw = await _api.requestJsonLarge(
            '/genealogy/people/$personId/tree?ancestorGenerations=2&descendantGenerations=2',
          );
          if (raw is! Map) {
            throw const FormatException('Could not load tree');
          }
          return TreeNode.fromJson(Map<String, dynamic>.from(raw));
        },
        refresh: refresh,
      );

  Future<dynamic> elderHome({bool refresh = false}) => _share<dynamic>(
        '/elder-answers/home',
        () => _api.requestJson('/elder-answers/home'),
        refresh: refresh,
      );

  Future<dynamic> elderQuestionThisWeek({bool refresh = false}) =>
      _share<dynamic>(
        '/cultural/content/questions/this-week',
        () => _api.requestJson('/cultural/content/questions/this-week'),
        refresh: refresh,
      );

  Future<List<ShraddhaDay>> shraddhaUpcoming({bool refresh = false}) =>
      _share<List<ShraddhaDay>>(
        '/life/shraddha/upcoming',
        () => _api.shraddhaUpcoming(),
        refresh: refresh,
      );
}
