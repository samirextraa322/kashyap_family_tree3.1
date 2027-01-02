import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent, SliverPaintOrder;
import '../config/app_layout.dart';
import '../models/person.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import 'start/waiting_screen.dart';
import '../services/last_seen.dart';
import '../services/away_time.dart';
import '../services/close_family.dart';
import '../services/relation_to_me.dart';
import '../services/bs_calendar.dart';
import '../services/family_dates.dart';
import '../services/families.dart';
import '../services/friendly_time.dart';
import '../services/family_code_join.dart';
import '../services/genealogy_api_service.dart';
import '../services/home_preloader.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/birthday_wishes.dart';
import '../widgets/elder_picker.dart';
import '../widgets/elder_stories.dart';
import '../widgets/family_date_tile.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/app_logo.dart';
import '../widgets/look/opening.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/person_avatar.dart';
import '../widgets/invite_relative.dart';
import 'add_close_family_screen.dart';
import '../services/relative_invitations.dart';
import '../widgets/stale_notice.dart';
import '../widgets/notification_invite.dart';
import '../widgets/nepal_day.dart';
import '../services/friendly_error.dart';
import '../services/open_reports.dart';
import '../services/review_queue.dart';
import 'calendar_event_detail_screen.dart';
import 'chat_screen.dart';
import 'community/community_comments_screen.dart';
import 'community/community_editors.dart';
import 'community_screen.dart';
import 'family_group_screen.dart';
import 'home/elder_question_source.dart';
import '../widgets/newcomer_home.dart';
import 'home/home_feed_builder.dart';
import 'home/home_feed_cards.dart';
import 'home/home_feed_controller.dart';
import 'home/home_feed_models.dart';
import 'home/home_feed_slivers.dart';
import 'home/tree_gap_store.dart';
import 'home/several_family_home.dart';
import 'home_cards.dart';
import 'link_request_create_screen.dart';
import 'link_requests_screen.dart';
import 'memorial/shraddha_card.dart';
import 'memorial/shraddha_data.dart';
import 'our_roots_screen.dart';
import 'person_detail_screen.dart';
import 'my_photo_screen.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/page_header.dart';

class HomeDashboard extends StatefulWidget {
  final GenealogyApiService api;
  final List<PersonSummary> directory;
  final ValueChanged<PersonSummary> onPerson;
  final ValueChanged<String?> onTree;
  final VoidCallback onCalendar, onNotices, onCulture, onProfile;
  final VoidCallback? onSignIn,
      onFindFamily,
      onViewVerification,
      onEvents,
      onCommunity;
  final Future<void> Function()? onSignOut;
  final ValueChanged<String?>? onMyPersonId;

  /// The search box, placed where [HomeSection.search] is configured.
  final Widget? searchField;

  /// While a search is showing results, only the search box stays visible.
  final bool searching;

  /// The buttons beside the greeting, at the top of the page.
  final List<Widget>? headerActions;

  /// Clock override for tests.
  final DateTime Function()? now;

  /// Optional source for the weekly "Ask an elder" question.
  /// Defaults to this week's question from the server.
  final ElderQuestionSource? elderQuestionSource;

  /// Optional store for 30-day tree gap dismissals.
  final TreeGapDismissalStore? treeGapStore;

  /// Turns push alerts on while waiting; says whether they are on now.
  final Future<bool> Function()? onEnableAlerts;

  /// When true, renders a lazy [CustomScrollView] with [RefreshIndicator]
  /// and [SliverList.builder] so images load only near the viewport.
  final bool useSliverList;

  /// Extra widgets rendered after the search field while [searching] is true.
  final List<Widget>? searchResultWidgets;

  const HomeDashboard(
      {super.key,
      required this.api,
      required this.directory,
      required this.onPerson,
      required this.onTree,
      required this.onCalendar,
      required this.onNotices,
      required this.onCulture,
      required this.onProfile,
      this.onSignIn,
      this.onFindFamily,
      this.onViewVerification,
      this.onSignOut,
      this.onMyPersonId,
      this.onEvents,
      this.onCommunity,
      this.searchField,
      this.searching = false,
      this.headerActions,
      this.now,
      this.elderQuestionSource,
      this.treeGapStore,
      this.onEnableAlerts,
      this.useSliverList = false,
      this.searchResultWidgets});
  @override
  State<HomeDashboard> createState() => _HomeDashboardState();
}

class _HomeDashboardState extends State<HomeDashboard>
    with WidgetsBindingObserver, NepalDayWatcher {
  late final int _session;
  Map<String, dynamic>? _profile;
  FamilyDatesLoadResult? _dates;

  /// What is coming, counted from today.
  FamilyDatesLoadResult? get _upcoming => _dates?.asOf(widget.now?.call());
  List<PersonSummary> _family = [];
  Map<String, RelationToMe> _roles = const {};
  String? _myPhoto;

  /// True once the server has answered; until then an empty list means nothing.
  bool _familyKnown = false;
  Family? _activeFamily;
  List<ReviewItem> _reviewItems = const [];
  int _codeJoinCount = 0;
  int _reportedCount = 0, _distantReviewCount = 0;
  String? _reviewFailedFamily;
  int _reviewRequest = 0;
  String? _reviewFamilyId;
  bool _alertsOn = false;
  bool _alertsBusy = false;
  bool _onTop = true;

  /// Null until the server has said whether a parent is recorded.
  bool? _hasParent;
  bool _profileFailed = false;
  /// When the profile and the dates on screen came from the server.
  DateTime? _profileAt, _datesAt;
  bool _profileStale = false, _datesStale = false;
  int _datesRequest = 0;
  int _storyAsked = 0;
  List<ShraddhaDay> _remembrances = const [];
  bool _remembranceBusy = false;
  bool _checkingFamily = false;
  String? _claimStatus;

  /// Where this newcomer's own "yes, this is me" stands.
  JoinProgress? _join;
  late final HomeFeedController _feed;
  late final HomePreloader _preloader;
  late final ScrollController _scrollController;

  /// Set when this Home opened with what the last one showed.
  bool _remembered = false;
  late int _memoryEpoch;
  int _personEpoch = 0;
  DateTime? _reviewAt, _remembranceAt;
  bool _remembranceOld = false;
  String get _memoryKey => 'home:${widget.api.familyPlaces.chosenFamilyId}';
  double _offset = 0;
  final _away = AwayTime();
  // While the opening curtain plays, build Home section by section over a few
  // frames so no single build/layout stalls the animation:
  // 0: header + Coming up, 1: + My family, 2: + Elder story & Family news,
  // 3: + Card of the day & Our roots.
  static const _maxBuildStage = 3;
  int _buildStage = _maxBuildStage;
  bool _buildStageInit = false;
  bool _buildStageScheduled = false;
  bool _openingPlaying = false;
  static const _openClaims = {
    'PENDING_TIER1',
    'PENDING_TIER2',
    'RESUBMITTED',
    'ESCALATED',
    'CORRECTION_REQUESTED',
    'DISPUTED',
  };
  bool get _current => mounted && widget.api.pushSessionGeneration == _session;
  bool? _severalHome;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _preloader = HomePreloader.of(widget.api);
    _memoryEpoch = widget.api.pageMemory.epoch;
    final memory = widget.api.authToken == null
        ? null
        : widget.api.pageMemory.read<_HomeMemory>(_memoryKey);
    _scrollController =
        ScrollController(initialScrollOffset: memory?.offset ?? 0)
          ..addListener(() => _offset = _scrollController.offset);
    _offset = memory?.offset ?? 0;
    _feed = HomeFeedController(
      api: widget.api,
      elderQuestionSource: widget.elderQuestionSource ??
          ServerElderQuestionSource(
            widget.api,
            fetchThisWeek: () => _preloader.elderQuestionThisWeek(),
          ),
      treeGapStore: widget.treeGapStore ?? PrefsTreeGapDismissalStore(),
      now: widget.now,
      isScrolledDown: () =>
          _scrollController.hasClients && _scrollController.offset > 80,
    )..addListener(_onFeedChanged);
    if (memory != null) _restore(memory);
    _preloader.canApplyResults.addListener(_onCanApplyChanged);
    widget.api.sessionChanges.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    if (widget.api.authToken != null) {
      if (widget.api.familyPlaces.several) _severalHome = true;
      if (_severalHome != true) _startWithSavedProfile();
      unawaited(_startHome());
      unawaited(widget.api.eventRsvpOutbox.resume());
      // Messages still waiting go out from any screen, not only from a chat.
      widget.api.chatOutbox.start();
    }
  }

  void _restore(_HomeMemory memory) {
    _remembered = true;
    _profile = memory.profile;
    _profileAt = memory.profileAt;
    _dates = memory.dates;
    _datesAt = memory.datesAt;
    _family = memory.family;
    _roles = memory.roles;
    _myPhoto = memory.myPhoto;
    _familyKnown = memory.familyKnown;
    _hasParent = memory.hasParent;
    _activeFamily = memory.activeFamily;
    _reviewItems = memory.reviewItems;
    _codeJoinCount = memory.codeJoins;
    _reportedCount = memory.reported;
    _distantReviewCount = memory.distant;
    _reviewFamilyId = memory.reviewFamilyId;
    _remembrances = memory.remembrances;
    _remembranceAt = memory.remembranceAt;
    _remembranceOld = memory.remembranceOld;
    _reviewAt = memory.reviewAt;
    _reviewFailedFamily = memory.reviewFailedFamily;
    _feed.restore(memory.feed);
    final id = memory.profile['personId'] as String;
    // The page around Home is still being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current) widget.onMyPersonId?.call(id);
    });
  }

  /// Only a linked member's page is kept, and only for this session.
  void _rememberPage() {
    final profile = _profile;
    if (!_current ||
        profile == null ||
        _severalHome == true ||
        _profileStale ||
        _datesStale ||
        _profileFailed ||
        !HomePreloader.isLinkedProfile(profile)) {
      return;
    }
    widget.api.pageMemory.keep(
        _memoryKey,
        _HomeMemory(
            offset: _offset,
            profile: profile,
            profileAt: _profileAt,
            dates: _dates,
            datesAt: _datesAt,
            family: _family,
            roles: _roles,
            myPhoto: _myPhoto,
            familyKnown: _familyKnown,
            hasParent: _hasParent,
            activeFamily: _activeFamily,
            reviewItems: _reviewItems,
            codeJoins: _codeJoinCount,
            reported: _reportedCount,
            distant: _distantReviewCount,
            reviewFamilyId: _reviewFamilyId,
            remembrances: _remembrances,
            remembranceAt: _remembranceAt,
            remembranceOld: _remembranceOld,
            reviewAt: _reviewAt,
            reviewFailedFamily: _reviewFailedFamily,
            feed: _feed.remember()),
        _memoryEpoch);
  }

  Future<void> _startHome() async {
    if (_severalHome != true) unawaited(_showSavedProfile());
    var several = false;
    try { several = await _preloader.severalHome(); } catch (_) { /* Legacy fallback. */ }
    if (!_current) return;
    if (several) {
      setState(() => _severalHome = true);
      return;
    }
    _startLegacyHome();
  }

  void _startLegacyHome() {
    if (!_current || _severalHome == false) return;
    setState(() => _severalHome = false);
    _startWithSavedProfile();
    final first = _preloader.takeFirstView();
    _loadProfile(initial: first);
    _loadDates(initial: first);
    _feed.loadLinkRequests(usePreloader: first, quiet: _remembered);
    _feed.loadInvitations(usePreloader: first);
    _feed.loadNewlyJoined(usePreloader: first, quiet: _remembered);
  }

  void _onCanApplyChanged() {
    if (!mounted || !_preloader.canApplyResults.value) return;
    _precacheCurrentImages();
    if (_buildStage < _maxBuildStage) _scheduleNextBuildStage();
  }

  void _scheduleNextBuildStage() {
    if (_buildStageScheduled || _buildStage >= _maxBuildStage) return;
    // Build the first screen first. The remaining cards wait for completion:
    // allowing network results at the still moment does not guarantee that
    // the animation stays still for the following build/layout frames.
    if (_buildStage >= 1 && _openingPlaying) return;
    _buildStageScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _buildStageScheduled = false;
      if (!mounted || _buildStage >= _maxBuildStage) return;
      setState(() => _buildStage++);
      _scheduleNextBuildStage();
    });
  }

  void _precacheCurrentImages() {
    if (!mounted || !_current) return;
    final faces = <({String personId, String photoVersion, double size})>[];
    final firstBirthday = _upcoming?.items
        .where((item) => item.isBirthday && item.photoVersion != null)
        .firstOrNull;
    if (firstBirthday != null) {
      faces.add((
        personId: firstBirthday.id,
        photoVersion: firstBirthday.photoVersion!,
        size: HomeHeroCard.faceSize,
      ));
    }
    for (final p in _family.take(4)) {
      if (p.photoVersion != null) {
        faces.add((
          personId: p.id,
          photoVersion: p.photoVersion!,
          size: 56,
        ));
      }
    }
    ({String postId, String assetId})? firstPostPhoto;
    for (final post in _feed.posts.take(2)) {
      final postId = post['id'];
      final photos = post['photos'];
      final media = photos is List
          ? (photos.isEmpty ? null : photos.first)
          : post['media'];
      final assetId = media is Map ? media['assetId'] : null;
      if (postId is String && assetId is String && assetId.isNotEmpty) {
        firstPostPhoto = (postId: postId, assetId: assetId);
        break;
      }
    }
    _preloader.precacheHomeImages(
      context,
      faces: faces,
      firstPostPhoto: firstPostPhoto,
    );
  }

  void _onFeedChanged() {
    if (mounted) setState(() {});
  }

  void _sessionChanged() {
    if (mounted && !_current) setState(_wipeShown);
  }

  /// Everything on the page that belongs to one account and one person in it.
  void _wipeShown() {
    _personEpoch++;
    _datesRequest++;
    _reviewRequest++;
    _profile = null;
    _dates = null;
    _remembrances = const [];
    _remembranceOld = false;
    _remembranceAt = null;
    _family = [];
    _roles = const {};
    _myPhoto = null;
    _familyKnown = false;
    _activeFamily = null;
    _reviewItems = const [];
    _codeJoinCount = 0;
    _reportedCount = _distantReviewCount = 0;
    _reviewFamilyId = null;
    _reviewFailedFamily = null;
    _reviewAt = null;
    _alertsOn = false;
    _alertsBusy = false;
    _hasParent = null;
    _claimStatus = null;
    _join = null;
    _profileStale = false;
    _datesStale = false;
    _answeredOnCard.clear();
  }

  /// The account has left that person: wiped, and asked anew.
  void _dropPerson() {
    _feed.clear();
    setState(_wipeShown);
    _remembered = false;
    _memoryEpoch = widget.api.pageMemory.epoch;
    widget.onMyPersonId?.call(null);
    _loadDates();
    _feed.loadLinkRequests();
    _feed.loadInvitations();
    _feed.loadNewlyJoined();
  }

  @override
  void dispose() {
    _rememberPage();
    _feed.removeListener(_onFeedChanged);
    _feed.dispose();
    _scrollController.dispose();
    _preloader.canApplyResults.removeListener(_onCanApplyChanged);
    widget.api.sessionChanges.removeListener(_sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant HomeDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The search box moves to the top with its results. A box left far above
    // the screen while being typed in breaks the list.
    if (!oldWidget.searching &&
        widget.searching &&
        _scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  /// While names are searched the header is only the room under the phone's
  /// own top line, so that more of them show. It follows the search, never the
  /// keyboard, so nothing jumps as that opens or closes.
  Widget _foldedHeader(BuildContext context) => SizedBox(
      key: const ValueKey('home-header-folded'),
      height: MediaQuery.paddingOf(context).top + 8);

  @override
  DateTime nepalNow() => widget.now?.call() ?? DateTime.now();

  @override
  void onNewNepalDay(DateTime previous) {
    if (_current && _severalHome == false && widget.api.authToken != null) _loadDates();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_severalHome != false) return;
    final long = _away.backAfterLong(state, nepalNow());
    // "Today" may have changed while the app was away.
    if (state == AppLifecycleState.resumed &&
        _current &&
        widget.api.authToken != null) {
      _loadDates();
      _askForStory();
      _feed.loadInvitations();
      // What waits for this member's yes is never left as it was.
      _feed.loadLinkRequests(quiet: true);
      final family = _activeFamily;
      if (family != null && _isFamilyAdmin(family)) {
        unawaited(_loadReviewCount(family.id));
      }
      // The relative may have said yes meanwhile.
      if (_join?.status == 'WAITING') _loadProfile();
      _reloadFamily();
      if (long) _refreshNews();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final openingPlaying = OpeningCurtain.isPlayingOf(context);
    _openingPlaying = openingPlaying;
    if (!_buildStageInit) {
      _buildStageInit = true;
      if (openingPlaying) {
        _buildStage = 0;
        _scheduleNextBuildStage();
      }
    } else if (!openingPlaying && _buildStage < _maxBuildStage) {
      _buildStage = _maxBuildStage;
    }
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    // Back from a person, a request or another page: the family may differ.
    if (onTop && !_onTop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_current || _severalHome != false || widget.api.authToken == null) return;
        _reloadFamily();
        _askForStory();
      });
    }
    _onTop = onTop;
  }

  /// The elder may have taken the story back, or kept a new one.
  void _askForStory() => setState(() => _storyAsked++);

  /// Posts, relatives' requests and who joined, without moving the page.
  void _refreshNews() {
    _feed.loadNewlyJoined(quiet: true);
    final id = _profile?['personId'];
    if (id is String && id.isNotEmpty) {
      _feed.loadFeed(linked: true, myPersonId: id, quiet: true);
    }
  }

  /// What waited may be at the top of Home as well as in the news.
  void _showWaitingNews() {
    _feed.applyPendingUpdates();
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  Future<void> _greet(NewlyJoinedRelative relative) async {
    if (!_current) return;
    await openDirectChatWithPerson(
      context: context,
      api: widget.api,
      personId: relative.personId,
      isCurrent: () => _current,
      initialDraft: context.launchText(
        ne: 'नमस्ते! परिवारको एपमा स्वागत छ।',
        en: 'Namaste! Welcome to our family app.',
      ),
    );
    if (_current) await _feed.dismissTreeGap(relative.promptId);
  }

  /// Reads the relatives again; a failure leaves what is shown.
  Future<void> _reloadFamily() async {
    if (_checkingFamily) return;
    final id = _profile?['personId'];
    if (_profileFailed || _profileStale) return _loadProfile();
    if (id is! String || id.isEmpty) return;
    try {
      final me = await widget.api.getPerson(id);
      if (!_current || _profile?['personId'] != id) return;
      setState(() {
        _hasParent = me.parents.isNotEmpty;
        _takeFamily(me);
        _familyKnown = true;
      });
    } catch (_) {
      // Coming back again, or pulling down, asks once more.
    }
  }

  /// The name and close family in the very first picture, where they are kept.
  void _startWithSavedProfile() {
    final Saved? saved;
    final PersonDetail? family;
    final Map<String, dynamic> profile;
    try {
      saved = widget.api.lastSeen.peek('/profile/me');
      if (saved == null) return;
      profile = Map<String, dynamic>.from(saved.value as Map);
      final id = profile['personId'];
      final person = id is String && id.isNotEmpty
          ? widget.api.lastSeen.peek('/genealogy/people/$id')
          : null;
      family = person == null
          ? null
          : PersonDetail.fromJson(
              Map<String, dynamic>.from(person.value as Map));
    } catch (_) {
      return; // The usual way asks for it again.
    }
    _profile = profile;
    _profileAt = saved.at;
    if (family != null) _takeFamily(family);
    final savedDates = peekSavedFamilyDates(widget.api, now: widget.now?.call());
    if (savedDates != null) {
      _dates = savedDates.result;
      _datesAt = savedDates.at;
    }
    final linked = HomePreloader.isLinkedProfile(profile);
    final personId = profile['personId'];
    _feed.startWithSaved(
      linked: linked,
      myPersonId: linked && personId is String ? personId : null,
    );
    // The page around Home is still being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current || _profile == null) return;
      final id = _profile!['personId'];
      widget.onMyPersonId?.call(id is String && id.isNotEmpty ? id : null);
      if (_preloader.canApplyResults.value) _precacheCurrentImages();
    });
  }

  /// Draws the last-seen profile and close family while the server answers.
  Future<void> _showSavedProfile() async {
    final saved = await widget.api.lastSeen.get('/profile/me');
    if (!_current || saved == null || _profile != null) return;
    final profile = Map<String, dynamic>.from(saved.value as Map);
    final id = profile['personId'];
    final linked = id is String && id.isNotEmpty;
    final family = linked ? await _savedFamily(id) : null;
    if (!_current || _profile != null) return;
    setState(() {
      _profile = profile;
      _profileAt = saved.at;
      if (family != null) _takeFamily(family);
      _feed.startWithSaved(linked: linked, myPersonId: linked ? id : null);
      final dates = peekSavedFamilyDates(widget.api, now: widget.now?.call());
      if (dates != null) {
        _dates = dates.result;
        _datesAt = dates.at;
      }
    });
    widget.onMyPersonId?.call(linked ? id : null);
  }

  void _takeFamily(PersonDetail me) {
    _family = closeFamilyOf(me);
    _roles = closeFamilyRoles(me);
    _myPhoto = me.photoVersion;
  }

  Future<PersonDetail?> _savedFamily(String id) async {
    final saved = await widget.api.lastSeen.get('/genealogy/people/$id');
    if (saved == null) return null;
    return PersonDetail.fromJson(
        Map<String, dynamic>.from(saved.value as Map));
  }

  Future<void> _loadProfile({bool initial = false}) async {
    if (!_current || _checkingFamily) return;
    setState(() {
      _checkingFamily = true;
      _profileFailed = false;
    });
    try {
      // Ask at once; the copy is drawn while the answer travels.
      final asked = (initial
          ? (_preloader.takeDecisionProfile() ?? _preloader.myProfile())
          : _preloader.myProfile(refresh: true))
        ..ignore();
      if (_profile == null) await _showSavedProfile();
      // A remembered page knows whose it is: nothing waits for the profile.
      final knownId =
          !initial && _remembered ? (_profile?['personId'] as String?) : null;
      Future<PersonDetail>? early;
      if (knownId != null) {
        early = _preloader.person(knownId, refresh: true)..ignore();
        unawaited(_loadSoloFamily());
        _feed.loadFeed(linked: true, myPersonId: knownId, quiet: true);
      }
      final profile = await asked;
      if (initial) await _preloader.waitUntilCanApply();
      if (!_current) return;
      final id = profile['personId'];
      // Unlinked, or moved to another person, since the page was drawn.
      final before = _profile?['personId'];
      if (before is String && before.isNotEmpty && before != id) _dropPerson();
      setState(() => _profile = profile);
      widget.onMyPersonId?.call(id is String && id.isNotEmpty ? id : null);
      if (id is String && id.isNotEmpty) {
        setState(() => _claimStatus = null);
        // Feed, families, and person details all load in parallel.
        if (id != knownId) {
          _loadSoloFamily(initial: initial);
          _feed.loadFeed(
            linked: true,
            myPersonId: id,
            usePreloader: initial,
          );
        }
        final me = await (id == knownId
            ? early!
            : initial
                ? _preloader.person(id)
                : _preloader.person(id, refresh: true));
        if (initial) await _preloader.waitUntilCanApply();
        if (!_current) return;
        setState(() {
          _hasParent = me.parents.isNotEmpty;
          _takeFamily(me);
          _familyKnown = true;
          _profileAt = DateTime.now();
          _profileStale = false;
        });
        if (_preloader.canApplyResults.value) _precacheCurrentImages();
      } else {
        setState(() {
          _profileAt = DateTime.now();
          _profileStale = false;
        });
        setState(() => _family = []);
        await _loadJoin();
        _loadAlertsState();
        if (!_current) return;
        final response = await widget.api.requestJson('/claims/mine?paged=true',
            boundAccountId: widget.api.chatAccountId);
        if (!_current) return;
        if (response is! Map || response['items'] is! List) {
          throw const FormatException('Family review status unavailable');
        }
        final statuses = (response['items'] as List)
            .whereType<Map>()
            .map((claim) => claim['status'])
            .whereType<String>();
        final active = statuses.where(_openClaims.contains);
        setState(() => _claimStatus = active.firstOrNull);
        _feed.loadFeed(linked: false);
      }
    } catch (error) {
      if (initial) await _preloader.waitUntilCanApply();
      final saved = await widget.api.lastSeen.get('/profile/me');
      if (!_current) return;
      final refused = const {403, 404}.contains(failureStatus(error));
      final id = _profile?['personId'];
      // A relative the server no longer shows has left the copy already.
      final family = id is String && saved != null
          ? await _savedFamily(id)
          : null;
      if (!_current) return;
      if (refused && _profile != null) _dropPerson();
      setState(() {
        if (refused) {
          _profile = null;
          _family = [];
        } else if (saved != null) {
          if (family != null) _takeFamily(family);
        }
        _profileStale = !refused && saved != null && _profile != null;
        _profileFailed = !_profileStale;
      });
      if (!refused && saved != null && _profile != null) {
        final savedId = _profile?['personId'];
        _feed.loadFeed(
          linked: savedId is String && savedId.isNotEmpty,
          myPersonId: savedId is String ? savedId : null,
        );
      }
    } finally {
      if (_current) setState(() => _checkingFamily = false);
    }
  }

  bool _isFamilyAdmin(Family? family) =>
      family != null &&
      (family.role == 'OWNER' ||
          family.role == 'ADMIN' ||
          family.reviewsRequests);

  Future<void> _loadSoloFamily({bool initial = false}) async {
    final person = _personEpoch;
    try {
      final mine = await (initial
          ? _preloader.myFamilies()
          : loadMyFamilies(widget.api));
      if (initial) await _preloader.waitUntilCanApply();
      if (!_current || person != _personEpoch) return;
      final active = mine.active;
      setState(() => _activeFamily = active);
      if (_isFamilyAdmin(active)) {
        // Load review count only for admins, after the first frame is drawn.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_current) unawaited(_loadReviewCount(active!.id));
        });
      } else if (_reviewItems.isNotEmpty ||
          _codeJoinCount > 0 || _reportedCount > 0 || _distantReviewCount > 0 ||
          _reviewFamilyId != null ||
          _reviewFailedFamily != null) {
        setState(() {
          _reviewItems = const [];
          _codeJoinCount = 0;
          _reportedCount = _distantReviewCount = 0;
          _reviewFamilyId = null;
          _reviewFailedFamily = null;
        });
      }
    } catch (_) {
      // Unread keeps the standard Home layout. An admin's card that is still
      // there is checked all the same, and said to be old if that fails.
      final family = _activeFamily;
      if (_current && person == _personEpoch && _isFamilyAdmin(family)) {
        unawaited(_loadReviewCount(family!.id));
      }
    }
  }

  Future<void> _loadReviewCount(String familyId) async {
    if (!_current || widget.api.authToken == null) return;
    final request = ++_reviewRequest;
    // Each count stands on its own: a lost one keeps what it was, never none.
    var lost = false;
    Future<T?> part<T>(Future<T> work) =>
        work.then<T?>((value) => value, onError: (Object _) {
          lost = true;
          return null;
        });
    final joins = part(() async {
      if (!(await widget.api.capabilities()).familyCodeJoin) { return 0; }
      final requests = await loadAdminFamilyCodeJoinRequests(widget.api, familyId);
      return requests.where((item) => item.status.isWaiting).length;
    }());
    final reports = part(loadOpenReports(widget.api, orFail: true));
    final distant = part(
        loadReviewSecondYes(widget.api, familyId, orFail: true));
    final items = await part(loadReviewQueue(widget.api, familyId));
    final open = await reports;
    final second = await distant;
    final waiting = await joins;
    if (!_current || request != _reviewRequest ||
        _activeFamily?.id != familyId || !_isFamilyAdmin(_activeFamily)) {
      return;
    }
    setState(() {
      final same = _reviewFamilyId == familyId;
      // Never counted yet and the requests are lost: no part-count is shown.
      if (!same && (items == null || waiting == null)) {
        _reviewFailedFamily = familyId;
        return;
      }
      if (!same) _reviewAt = null;
      _reviewItems = items ?? (same ? _reviewItems : const []);
      _codeJoinCount = waiting ?? (same ? _codeJoinCount : 0);
      _reportedCount = open?.total ?? (same ? _reportedCount : 0);
      _distantReviewCount = second?.length ?? (same ? _distantReviewCount : 0);
      _reviewFamilyId = familyId;
      _reviewFailedFamily = lost ? familyId : null;
      if (!lost) _reviewAt = DateTime.now();
    });
  }

  Future<void> _openToReview() async {
    if (!_current) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FamilyGroupScreen(api: widget.api),
      ),
    );
    final familyId = _reviewFamilyId ?? _activeFamily?.id;
    if (_current && familyId != null && _isFamilyAdmin(_activeFamily)) {
      await _loadReviewCount(familyId);
    }
  }

  Future<void> _loadAlertsState() async {
    if (widget.onEnableAlerts == null) return;
    try {
      final current = await widget.api.currentPushRegistration();
      if (!_current) return;
      if (current is Map && current['registration'] != null) {
        setState(() => _alertsOn = true);
      }
    } catch (_) {
      // Leave the button available when status cannot be read.
    }
  }

  Future<void> _turnOnWaitingAlerts() async {
    final enable = widget.onEnableAlerts;
    if (_alertsBusy || enable == null) return;
    setState(() => _alertsBusy = true);
    var enabled = false;
    try {
      enabled = await enable();
    } catch (_) {
      enabled = false;
    }
    if (!mounted || !_current) return;
    setState(() {
      _alertsBusy = false;
      if (enabled) _alertsOn = true;
    });
    final copy = context.launchText;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(enabled
          ? copy(
              ne: 'सूचना खुल्यो। परिवारको जवाफ आउँदा खबर पाउनुहुनेछ।',
              en: 'Alerts are on. We will let you know when your family replies.')
          : copy(
              ne: 'सूचना खुलेन। फोनको सूचना सेटिङ हेरेर फेरि प्रयास गर्नुहोस्।',
              en: 'Alerts could not be turned on. Check your phone notification settings and try again.')),
    ));
  }

  Future<void> _loadJoin() async {
    try {
      final join = await widget.api.joinProgress();
      if (_current) setState(() => _join = join);
    } catch (_) {
      // Home works without it and asks again on the next refresh.
    }
  }

  Future<void> _openInvitationRequest() async {
    await Navigator.push(context,
        MaterialPageRoute<void>(builder: (_) => WaitingScreen(api: widget.api)));
    if (_current) await _refreshDashboard();
  }

  Future<void> _stopWaiting() async {
    try {
      await widget.api.withdrawJoin();
    } catch (_) {
      // Whatever happened, the server's answer below is what is shown.
    }
    if (_current) await _loadJoin();
  }

  /// Opens the invitation for one relative, then shows how it stands.
  Future<void> _invite(InvitableRelative relative) async {
    if (!_current) return;
    final made = await showInviteRelative(context,
        api: widget.api,
        personId: relative.personId,
        name: relative.name(context.usesNepali));
    if (!made || !_current) return;
    await _feed.dismissTreeGap(_inviteStep, hideFor: _inviteEvery);
    await _feed.loadInvitations();
  }

  /// Home suggests inviting somebody at most once a week.
  static const _inviteStep = 'next:invite';
  static const _inviteEvery = Duration(days: 7);

  Future<void> _refreshDashboard() async {
    if (!_current) return;
    _askForStory();
    if (_checkingFamily) return;
    _answeredOnCard.clear();
    final id = _profile?['personId'];
    final linked = id is String && id.isNotEmpty;
    await Future.wait([
      _loadProfile(),
      _loadDates(),
      _feed.loadLinkRequests(force: true),
      _feed.loadInvitations(),
      _feed.loadNewlyJoined(),
      if (_profile != null)
        _feed.loadFeed(
          linked: linked,
          myPersonId: linked ? id : null,
          userInitiated: true,
        ),
    ]);
  }

  Future<void> _loadDates({bool initial = false}) async {
    final request = ++_datesRequest;
    bool latest() => _current && request == _datesRequest;
    _loadRemembrances(initial: initial);
    final asked = loadUpcomingFamilyDates(
      widget.api,
      now: widget.now?.call(),
      fetchBirthdaysJson: initial ? () => _preloader.birthdays() : null,
      fetchEventsJson: initial ? () => _preloader.calendarEvents() : null,
    );
    if (_dates == null) {
      final saved =
          await loadSavedFamilyDates(widget.api, now: widget.now?.call());
      if (!latest()) return;
      if (saved != null) {
        setState(() {
          _dates = saved.result;
          _datesAt = saved.at;
        });
      }
    }
    final result = await asked;
    if (initial) await _preloader.waitUntilCanApply();
    if (!latest()) return;
    final kept = result.eventsFailed
        ? await loadSavedFamilyDates(widget.api, now: widget.now?.call())
        : null;
    if (!latest()) return;
    setState(() {
      _dates = kept?.result ?? result;
      _datesAt = kept?.at ?? DateTime.now();
      _datesStale = kept != null;
    });
    if (_preloader.canApplyResults.value) _precacheCurrentImages();
  }

  /// Remembrance days of the coming week; nothing while the server has them off.
  Future<void> _loadRemembrances({bool initial = false}) async {
    final request = _datesRequest;
    try {
      final days = await (initial
          ? _preloader.shraddhaUpcoming()
          : widget.api.shraddhaUpcoming());
      if (initial) await _preloader.waitUntilCanApply();
      if (_current && request == _datesRequest) {
        setState(() {
          _remembrances = days;
          _remembranceAt = DateTime.now();
          _remembranceOld = false;
        });
      }
    } catch (_) {
      // No signal: what is on screen stays, said to be from earlier.
      if (_current && request == _datesRequest && _remembrances.isNotEmpty) {
        setState(() => _remembranceOld = true);
      }
    }
  }

  Future<void> _replyRemembrance(ShraddhaDay day, String response) async {
    if (_remembranceBusy || !_current) return;
    setState(() => _remembranceBusy = true);
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.launchText(
        ne: 'जवाफ सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
        en: 'Your reply was not saved. Please try again.');
    try {
      await widget.api.shraddhaReply(day.id, response);
    } catch (_) {
      if (_current) messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
    if (_current) await _loadRemembrances();
    if (_current) setState(() => _remembranceBusy = false);
  }

  Future<void> _openRemembrance(ShraddhaDay day) async {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => PersonDetailScreen(
                apiService: widget.api, personId: day.personId!)));
    if (_current) await _loadRemembrances();
  }

  /// The older of the copies still on screen.
  DateTime? get _staleAt {
    final times = [
      if (_profileStale) _profileAt,
      if (_datesStale) _datesAt,
      if (_feed.isStale) _feed.staleAt,
      if (_reviewOld) _reviewAt,
      if (_remembranceOld) _remembranceAt,
    ].whereType<DateTime>().toList()
      ..sort();
    return times.firstOrNull;
  }

  bool get _reviewShown =>
      _reviewItems.isNotEmpty ||
      _codeJoinCount > 0 ||
      _reportedCount > 0 ||
      _distantReviewCount > 0;

  /// The admin's card stands from an earlier answer: the page says so.
  bool get _reviewOld =>
      _isFamilyAdmin(_activeFamily) &&
      _reviewFailedFamily == _activeFamily?.id &&
      _reviewAt != null &&
      _reviewShown;

  Future<void> _composePost() async {
    final family = widget.api.captureFamily();
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => CommunityPostEditor(api: widget.api)),
    );
    if (result == null || !mounted || !_current) return;
    // The news page sends it, photo and all, and keeps it if that fails.
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CommunityScreen(apiService: widget.api, draft: result, draftFamily: family),
      ),
    );
    await _reloadFeed();
  }

  /// After writing something on another page.
  Future<void> _reloadFeed() async {
    if (!_current) return;
    final id = _profile?['personId'];
    await _feed.loadFeed(
      linked: id is String && id.isNotEmpty,
      myPersonId: id is String ? id : null,
      userInitiated: true,
    );
  }

  Future<void> _openPostComments(Map<String, dynamic> post) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CommunityCommentsScreen(api: widget.api, post: post),
      ),
    );
    await _reloadFeed();
  }

  /// Events answered on the "Needs your reply" card since Home was last
  /// pulled to refresh.
  final _answeredOnCard = <String>{};

  /// An invitation this member has not answered, or answered here just now.
  bool _asksMe(FamilyDateItem item) =>
      !item.isBirthday &&
      // Several days are answered one by one, on the event page.
      item.schedule == null &&
      !item.isPrivate &&
      item.rawEvent?['createdByUserId'] != widget.api.chatAccountId &&
      (item.myRsvp == null ||
          item.myRsvp == 'INVITED' ||
          _answeredOnCard.contains(item.id));

  Future<bool> _answerOnCard(FamilyDateItem item, String response) {
    _answeredOnCard.add(item.id);
    return _rsvpFromFeed(item, response);
  }

  Future<bool> _rsvpFromFeed(FamilyDateItem item, String response) async {
    HapticFeedback.lightImpact();
    final saved = await _feed.answerEvent(item.id, response,
        seenVersion: item.rawEvent?['version'] as int?);
    if (!_current) return false;
    // Refused, perhaps because the event moved or was cancelled: read it again.
    if (!saved) {
      await _loadDates();
      return false;
    }
    markNotificationWorthyAct(widget.api);
    final current = _dates;
    if (current != null) {
      setState(() {
        _dates = FamilyDatesLoadResult(
          items: [
            for (final entry in current.items)
              if (entry.id == item.id && !entry.isBirthday)
                entry.answered(response)
              else
                entry,
          ],
          birthdaysEnabled: current.birthdaysEnabled,
          birthdaysFailed: current.birthdaysFailed,
          eventsFailed: current.eventsFailed,
        );
      });
    }
    return true;
  }

  void _openNeedsReplyItem(NeedsReplyItem item) {
    if (item.kind == NeedsReplyKind.eventInvite && item.event != null) {
      _openEvent(item.event!);
    } else if (item.kind == NeedsReplyKind.proxyInvite && item.event != null) {
      _openEvent(
        item.event!,
        openAnswerFor: true,
        focusPersonId: item.proxyPersonId,
      );
    } else {
      _openLinkRequestsAndRefresh();
    }
  }

  void _showAllNeedsReply(List<NeedsReplyItem> items) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => HomeAllNeedsReplySheet(
        items: items,
        onTapItem: _openNeedsReplyItem,
        onAnswerEvent: _answerOnCard,
        api: widget.api,
        onAnswered: _refreshDashboard,
      ),
    );
  }

  Future<void> _openLinkRequestsAndRefresh() async {
    if (!_current) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => LinkRequestsScreen(api: widget.api),
      ),
    );
    if (_current) {
      await _feed.loadLinkRequests(force: true);
    }
  }

  void _readCultureArticle(CultureArticle article) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => HomeCultureArticleSheet(
        api: widget.api,
        article: article,
        onSeeAllCulture: widget.onCulture,
      ),
    );
  }

  /// The question goes to the suggested elder or one the member picks; the
  /// eldest instead picks who to tell, and answers it themself.
  Future<void> _askElder(HomeFeedItem item, {bool someoneElse = false}) async {
    if (!_current) return;
    final question = context.launchText(
      ne: item.elderQuestionNe ?? '',
      en: item.elderQuestionEn ?? '',
    );
    if (question.isEmpty) return;
    final story = item.tellsStory;
    final choices = item.elderChoices;
    var targetId = item.elder?.personId ?? item.elderPersonId;
    if (story || someoneElse) {
      final picked = await pickElder(
          context,
          story
              ? context.launchText(
                  ne: 'कसलाई सुनाउने?', en: 'Who will you tell?')
              : context.launchText(ne: 'कसलाई सोध्ने?', en: 'Who will you ask?'),
          [
            if (!story) ...?choices?.elders.skip(1),
            ...?choices?.others,
          ]);
      if (!mounted) return;
      targetId = picked?.personId;
    }
    if (targetId == null || !_current) return;
    await openDirectChatWithPerson(
      context: context,
      api: widget.api,
      personId: targetId,
      isCurrent: () => _current,
      initialDraft: story ? null : question,
      initialQuestionId: story ? null : item.elderQuestionId,
      storyQuestionId: story ? item.elderQuestionId : null,
      storyQuestion: story ? question : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
    if ((_severalHome == true || (_severalHome == null && _profile == null)) && widget.api.authToken != null) {
      final header = widget.searching
          ? _foldedHeader(context)
          : PageHeader(
              actions: widget.headerActions ?? const [],
              below: _dateHero(context),
              child: const AppLogo.brand());
      if (_severalHome == null) return Column(children: [header, const QuietLoading(child: LoadingShape.line())]);
      if (widget.searching) {
        final found = [
          header,
          for (final child in [
            if (widget.searchField != null) widget.searchField!,
            ...?widget.searchResultWidgets,
          ])
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: child),
        ];
        // Many names scroll, as they do on Home with one family.
        return widget.useSliverList
            ? ListView(
                padding: pageInsets(context, EdgeInsets.zero), children: found)
            : Column(children: found);
      }
      return SeveralFamilyHome(
        api: widget.api,
        header: header,
        scrollable: widget.useSliverList,
        now: widget.now,
        onLegacy: _startLegacyHome,
        onPerson: widget.onPerson,
        onTree: widget.onTree,
        onEvents: widget.onEvents ?? widget.onCalendar,
        onCommunity: widget.onCommunity,
        onCulture: widget.onCulture,
      );
    }
    final usesNepali = context.usesNepali;
    final authenticated = widget.api.authToken != null;
    final person = _profile?['person'];
    final personal = _profile?['personalProfile'];
    final personId = _profile?['personId'];
    final linked = personId is String && personId.isNotEmpty;
    final pending = _claimStatus != null;
    final needsCorrection = _claimStatus == 'CORRECTION_REQUESTED';
    final personalName = personal is Map ? personal['fullName'] : null;
    String pickName(Object? preferred, Object? fallback) {
      final p = preferred is String ? preferred.trim() : '';
      if (p.isNotEmpty) return p;
      return fallback is String ? fallback.trim() : '';
    }

    final name = !linked &&
            personalName is String &&
            personalName.trim().isNotEmpty
        ? personalName.trim()
        : person is Map
            ? pickName(
                person[usesNepali ? 'primaryNameNepali' : 'primaryNameEnglish'],
                person[usesNepali ? 'primaryNameEnglish' : 'primaryNameNepali'],
              )
            : personalName is String
                ? personalName.trim()
                : '';
    final people = authenticated && linked
        ? _family.take(8).toList()
        : authenticated
            ? <PersonSummary>[]
            : widget.directory.take(8).toList();
    final (action, caption) = switch ((authenticated, linked, pending)) {
      (false, _, _) => (
          widget.onSignIn,
          context.launchText(ne: 'साइन इन गर्नुहोस्', en: 'Sign in')
        ),
      (_, _, true) => (
          widget.onViewVerification,
          context.launchText(
              ne: 'मेरो अनुरोध हेर्नुहोस्', en: 'Check my request')
        ),
      _ when _checkingFamily && _profile == null => (null, ''),
      _ when widget.onFindFamily != null => (
          widget.onFindFamily,
          context.launchText(ne: 'परिवार खोज्नुहोस्', en: 'Find my family')
        ),
      _ => (
          widget.onProfile,
          context.launchText(ne: 'मेरो प्रोफाइल', en: 'My profile')
        ),
    };
    // Linked members, and everyone while the link status is still being
    // checked, get a quiet greeting; the others also get a guidance card.
    final quietGreeting = authenticated &&
        (linked ||
            _profile == null && !_profileFailed && _claimStatus == null);
    final unlinkedReady =
        authenticated && !linked && (_profile != null || _claimStatus != null);
    final now = widget.now?.call() ?? DateTime.now();
    // Coming up: today's birthday or next event large, plus one more small.
    // Unanswered invitations are always eligible even beyond 30 days so Home
    // never says "no family dates" while an event waits for a reply.
    final eligibleDates = [
      for (final item in _upcoming?.items ?? const <FamilyDateItem>[])
        if (!item.hasPassed(now) &&
            (item.daysAway <= 1 ||
                _asksMe(item) ||
                item.daysAway <= 30 && (item.isBirthday || !item.isPrivate)))
          item
    ];
    final primaryDate = eligibleDates.firstOrNull;
    // Prefer an unanswered invitation for the second Coming up card so it is
    // not hidden behind closer birthdays or already-answered events.
    final secondaryDate = eligibleDates.length > 1
        ? eligibleDates
                .skip(1)
                .where((item) => _asksMe(item))
                .firstOrNull ??
            eligibleDates[1]
        : null;
    // Events needing a reply are answered right inside "Coming up"; only
    // non-event waiting items (join replies, additions, link requests, proxies)
    // remain separate when present.
    final allWaiting = authenticated && linked
        ? _feed.needsReply(
            upcomingDates: [
              for (final item in _upcoming?.items ?? const <FamilyDateItem>[])
                if (!item.hasPassed(now)) item
            ],
            closeFamily: _family,
            nepali: usesNepali,
            excludeEventIds: {
              if (primaryDate != null && !primaryDate.isBirthday)
                primaryDate.id,
              if (secondaryDate != null && !secondaryDate.isBirthday)
                secondaryDate.id,
            },
            answeredHereIds: _answeredOnCard,
          )
        : const <NeedsReplyItem>[];
    final nonEventWaiting = allWaiting
        .where((item) => item.kind != NeedsReplyKind.eventInvite)
        .toList(growable: false);
    final myPersonIdStr = personId is String && personId.isNotEmpty
        ? personId
        : null;
    // Grow-tree candidates (invite, parents, photo, or tree gap).
    final sentRequest = _feed.outgoingLinks
        .any((link) => link.open && link.viewerSide == 'child');
    final toInvite = _feed.invitations.relatives
        .where((relative) => relative.invitationId == null)
        .firstOrNull;
    final inviteDue = toInvite != null && _feed.promptDue(_inviteStep);
    final photoDue = authenticated &&
        linked &&
        _profile!.containsKey('avatarAssetId') &&
        _profile!['avatarAssetId'] == null &&
        _feed.promptDue('next:photo');
    final parentsDue =
        _hasParent == false && !sentRequest && _feed.promptDue('next:parents');
    final treeGap = _feed.treeGap;
    final elderQuestion = _feed.elderQuestion;
    final hasElderCard = elderQuestion != null &&
        (elderQuestion.suggestedPersonId != null ||
            elderQuestion.choices != null);
    final hasGrowCard =
        inviteDue || parentsDue || photoDue || treeGap != null;
    final cultureArticle =
        pickCultureArticleOfTheDay(_feed.cultureArticles, now);
    final treePeopleCount = _activeFamily?.people ?? _feed.treePeopleCount;
    final cardOfDay = authenticated && linked
        ? pickCardOfTheDay(
            now: now,
            treePeopleCount: treePeopleCount,
            hasElder: hasElderCard,
            hasGrow: hasGrowCard,
            hasCulture: cultureArticle != null,
          )
        : null;
    final recentPosts = authenticated && linked
        ? _feed.posts.take(2).toList(growable: false)
        : const <Map<String, dynamic>>[];
    final hasMorePosts = authenticated &&
        linked &&
        (_feed.posts.length > 2 || _feed.hasMoreOlderOnServer);

    // Top blocks rendered above the lazy feed.
    final header = Padding(
        key: const ValueKey('home-header'),
        padding: EdgeInsets.only(
            bottom: MediaQuery.textScalerOf(context).scale(10) > 12 ? 0 : 6),
        child: widget.searching
            ? _foldedHeader(context)
            : PageHeader(
                actions: widget.headerActions ?? const [],
                below: _dateHero(context),
                child: const AppLogo.brand()));
    final topBlocks = <Widget>[
      if (quietGreeting && _profileFailed)
        Padding(
            key: const ValueKey('home-profile-failed'),
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      context.launchText(
                          ne: 'परिवारको नयाँ जानकारी अहिले आएन।',
                          en: 'We could not get the newest family details.'),
                      style: Theme.of(context).textTheme.bodySmall),
                  TextButton(style: context.redWords, 
                      onPressed: _checkingFamily ? null : _refreshDashboard,
                      child: Text(context.launchText(
                          ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
                ])),
      if (authenticated && _staleAt != null && !widget.searching)
        Padding(
            key: const ValueKey('home-stale'),
            padding: const EdgeInsets.only(bottom: 12),
            child: StaleNotice(
                savedAt: _staleAt!, onRetry: _refreshDashboard)),
    ];

    if (widget.searching) {
      if (widget.searchField != null) {
        topBlocks.add(Padding(
            key: const ValueKey('home-section-search'),
            padding: const EdgeInsets.only(bottom: 16),
            child: widget.searchField!));
      }
      if (widget.searchResultWidgets != null) {
        topBlocks.addAll(widget.searchResultWidgets!);
      }
    } else if (authenticated && !linked && !unlinkedReady && !_profileFailed) {
      // Nothing is known yet: one calm picture, not a page that jumps.
      topBlocks.add(const Padding(
          key: ValueKey('home-opening'),
          padding: EdgeInsets.only(bottom: 24),
          child: LoadingCard()));
    } else if (unlinkedReady) {
      topBlocks.add(Padding(
          key: const ValueKey('home-section-greeting'),
          padding: const EdgeInsets.only(bottom: 20),
          child: HomeUnlinkedSection(
            personName: name,
            hasAvatar: _profile?['avatarAssetId'] != null,
            pending: pending,
            needsCorrection: needsCorrection,
            api: widget.api,
            cultureArticles: _feed.cultureArticles,
            elderQuestion: _feed.elderQuestion,
            onFindFamily: widget.onFindFamily,
            onAddPhoto: _addPhoto,
            onViewVerification: widget.onViewVerification,
            onReadArticle: _readCultureArticle,
            onTurnOnAlerts: widget.onEnableAlerts == null
                ? null
                : _turnOnWaitingAlerts,
            alertsBusy: _alertsBusy,
            alertsOn: _alertsOn,
            onViewSentRequest: sentRequest ? _openLinkRequestsAndRefresh : null,
            waitingFor: _join?.status == 'WAITING'
                ? _join!.inviter(usesNepali)
                : null,
            onViewInvitation: _openInvitationRequest,
            onStopWaiting: _stopWaiting,
            onDeclinedSeen: _join?.status == 'DECLINED' &&
                    _feed.promptDue('join:declined')
                ? () => _feed.dismissTreeGap('join:declined')
                : null,
            onExpiredSeen: _join?.status == 'EXPIRED' &&
                    _feed.promptDue('join:expired')
                ? () => _feed.dismissTreeGap('join:expired')
                : null,
            onRefresh: _checkingFamily ? null : _refreshDashboard,
            newcomer: NewcomerHome(
                api: widget.api,
                onCalendar: widget.onCalendar,
                onProfile: widget.onProfile,
                onSignOut: widget.onSignOut,
                onFind: widget.onFindFamily,
                invitationAwaited: _join?.status == 'WAITING',
                stamp: _checkingFamily,
                now: widget.now),
          )));
    } else if (!authenticated) {
      // Signed-out preview layout.
      topBlocks.add(Padding(
          key: const ValueKey('home-section-greeting'),
          padding: const EdgeInsets.only(bottom: 24),
          child: _guidance(context,
              authenticated: false,
              linked: false,
              pending: false,
              needsCorrection: false,
              action: action,
              caption: caption)));
      topBlocks.add(Padding(
          key: const ValueKey('home-section-myFamily'),
          padding: const EdgeInsets.only(bottom: 24),
          child: _myFamily(context, people, linked: false)));
      topBlocks.add(Padding(
          key: const ValueKey('home-section-culture'),
          padding: const EdgeInsets.only(bottom: 24),
          child: _culture(context)));
    } else {
      // Approved Home order:
      // 1. To review (admins only, when something is waiting)
      if (_isFamilyAdmin(_activeFamily) &&
          (_reviewItems.isNotEmpty || _codeJoinCount > 0 ||
              _reportedCount > 0 || _distantReviewCount > 0)) {
        topBlocks.add(Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: HomeToReviewCard(
            items: _reviewItems,
            codeJoins: _codeJoinCount,
            reported: _reportedCount,
            distantRelatives: _distantReviewCount,
            onTap: _openToReview,
          ),
        ));
      }
      if (_isFamilyAdmin(_activeFamily) &&
          _reviewFailedFamily == _activeFamily?.id &&
          !_reviewOld) {
        topBlocks.add(TextButton(style: context.redWords, 
          key: const ValueKey('review-count-unavailable'),
          onPressed: _openToReview,
          child: Text(context.launchText(ne: 'अनुरोधहरू जाँच गर्न सकिएन', en: 'Could not check requests')),
        ));
      }
      // Non-event waiting items (link requests, join replies, additions, proxies).
      if (nonEventWaiting.isNotEmpty) {
        topBlocks.add(Padding(
          key: const ValueKey('home-waiting'),
          padding: const EdgeInsets.only(bottom: 16),
          child: HomeNeedsReplySection(
            items: nonEventWaiting,
            onTapItem: _openNeedsReplyItem,
            onAnswerEvent: _answerOnCard,
            onSeeAll: () => _showAllNeedsReply(nonEventWaiting),
            api: widget.api,
            onAnswered: _refreshDashboard,
          ),
        ));
      }
      for (final day in _remembrances) {
        topBlocks.add(Padding(
          key: ValueKey('home-remembrance-${day.id}'),
          padding: const EdgeInsets.only(bottom: 18),
          child: ShraddhaCard(
            api: widget.api,
            personId: day.personId!,
            name: (usesNepali ? day.nameNepali : day.nameEnglish) ??
                context.launchText(ne: 'नातेदार', en: 'a relative'),
            day: day,
            busy: _remembranceBusy,
            onOpen: () => _openRemembrance(day),
            onReply: (response) => _replyRemembrance(day, response),
          ),
        ));
      }
      // 2. Coming up (primary large + one more small; inline reply buttons)
      topBlocks.add(Padding(
        key: const ValueKey('home-section-nextInFamily'),
        padding: const EdgeInsets.only(bottom: 12),
        child: _nextInFamily(
          context,
          linked: linked,
          primary: primaryDate,
          secondary: secondaryDate,
          waiting: nonEventWaiting.isNotEmpty,
        ),
      ));
      // 3. My family (clean horizontal row, no repeated red Invite buttons)
      if (_buildStage >= 1) {
        topBlocks.add(Padding(
          key: const ValueKey('home-section-myFamily'),
          padding: const EdgeInsets.only(bottom: 14),
          child: _myFamily(context, people, linked: true),
        ));
        if (_feed.newlyJoined case final relative?) {
          topBlocks.add(Padding(
            key: const ValueKey('home-joined'),
            padding: const EdgeInsets.only(bottom: 18),
            child: HomeNewlyJoinedCard(
              api: widget.api,
              relative: relative,
              onGreet: () => _greet(relative),
              onClose: () => _feed.dismissTreeGap(relative.promptId),
            ),
          ));
        }
      }
      if (_buildStage >= 2) {
        topBlocks.add(HomeElderStoryCard(
          key: ValueKey('home-story-$myPersonIdStr'),
          api: widget.api,
          viewerPersonId: myPersonIdStr,
          asked: _storyAsked,
        ));
        // 4. Family news (newest 2 posts; composer line ONLY when no post)
        topBlocks.add(Padding(
          key: const ValueKey('home-feed-top'),
          padding: const EdgeInsets.only(bottom: 8),
          child: HomeFeedTopBlock(
            authorName: name,
            personId: myPersonIdStr,
            photoVersion: _myPhoto,
            controller: _feed,
            onCompose: _composePost,
            showComposer:
                recentPosts.isEmpty && !_feed.feedLoading && !_feed.postsFailed,
            showShareButton: recentPosts.isNotEmpty,
            onRetry: () => _feed.loadFeed(
              linked: true,
              myPersonId: myPersonIdStr,
              userInitiated: true,
            ),
          ),
        ));
        for (final post in recentPosts) {
          final postId = post['id'] as String? ?? '';
          topBlocks.add(Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: HomePostCard(
              key: ValueKey('feed-item-post:$postId'),
              api: widget.api,
              post: post,
              busy: _feed.isPostLikeBusy(postId),
              onLike: () => _feed.togglePostLike(postId),
              onComments: () => _openPostComments(post),
              now: now,
            ),
          ));
        }
        if (hasMorePosts) {
          topBlocks.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                key: const ValueKey('home-see-all-news'),
                borderRadius: BorderRadius.circular(14),
                onTap: widget.onCommunity ??
                    () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                CommunityScreen(apiService: widget.api),
                          ),
                        ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            context.launchText(
                              ne: 'सबै पारिवारिक समाचार हेर्नुहोस्',
                              en: 'See all family news',
                            ),
                            textAlign: TextAlign.center,
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                                  color: context.colors.muted,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        AppIcon(
                          AppGlyph.next,
                          size: 16,
                          color: context.colors.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }
      }
      // 5. ONE card of the day (elder, grow, or culture)
      if (_buildStage >= 3 && cardOfDay != null) {
        topBlocks.add(Padding(
          key: const ValueKey('home-card-of-day'),
          padding: const EdgeInsets.only(top: 6, bottom: 16),
          child: _buildCardOfDay(
            context,
            kind: cardOfDay,
            elderQuestion: elderQuestion,
            toInvite: inviteDue ? toInvite : null,
            treeGap: treeGap,
            parentsDue: parentsDue,
            photoDue: photoDue,
            cultureArticle: cultureArticle,
            personId: myPersonIdStr,
          ),
        ));
      }
      // 6. Our roots as the last slim row
      if (_buildStage >= 3) {
        topBlocks.add(Padding(
          key: const ValueKey('home-section-culture'),
          padding: const EdgeInsets.only(top: 2, bottom: 18),
          child: OurRootsCard(api: widget.api),
        ));
      }
    }

    if (widget.useSliverList) {
      return RefreshIndicator(
        onRefresh: _refreshDashboard,
        child: StatusShade(child: Stack(fit: StackFit.expand, children: [
          CustomScrollView(
          controller: _scrollController,
          paintOrder: SliverPaintOrder.lastIsTop,
          scrollCacheExtent: const ScrollCacheExtent.pixels(250),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Semantics(
                sortKey: const OrdinalSortKey(0),
                explicitChildNodes: true,
                child: header,
              ),
            ),
            SliverPadding(
              // The same side margin as the header and the other main pages.
              padding: const EdgeInsets.symmetric(horizontal: 20),
              // Keep keyed cards attached to their existing state when an
              // earlier request, greeting or news row appears/disappears.
              // The list delegate still builds/layouts children lazily.
              sliver: SliverList(
                delegate: homeBlocksDelegate(topBlocks),
              ),
            ),
            // The last line ends above the floating bar.
            SliverToBoxAdapter(
                child: Builder(
                    builder: (context) => SizedBox(
                        height: MediaQuery.paddingOf(context).bottom))),
          ],
        ),
          if (_feed.hasPendingUpdates && !widget.searching)
            NewFamilyNewsButton(
                key: const ValueKey('home-feed-new-updates'),
                onPressed: _showWaitingNews),
        ])),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        ...topBlocks,
      ],
    );
  }

  Widget _guidance(BuildContext context,
      {required bool authenticated,
      required bool linked,
      required bool pending,
      required bool needsCorrection,
      required VoidCallback? action,
      required String caption}) {
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('home-guidance'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
          color: context.colors.softPeach, borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            switch ((authenticated, linked, pending)) {
              (false, _, _) => context.launchText(
                  ne: 'परिवारका कार्यक्रम र सन्देशका लागि साइन इन गर्नुहोस्।',
                  en: 'Sign in for family events and messages.'),
              (_, _, true) when needsCorrection => context.launchText(
                  ne: 'समीक्षकले थप जानकारी माग्नुभएको छ।',
                  en: 'Your reviewer has asked for more information.'),
              (_, _, true) => context.launchText(
                  ne: 'तपाईंको परिवार जोड्ने अनुरोध समीक्षामा छ।',
                  en: 'Your request to join the family tree is under review.'),
              _ => context.launchText(
                  ne: 'वंशावलीमा आफूलाई खोज्नुहोस् र आफ्नो परिवारसँग जोडिनुहोस्।',
                  en: 'Find yourself in the family tree and connect with your relatives.'),
            },
            style: theme.textTheme.bodyLarge),
        if (action != null)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: FilledButton(onPressed: action, child: Text(caption)),
          ),
        if (_profileFailed)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                  context.launchText(
                      ne: 'परिवारको नयाँ जानकारी अहिले आएन।',
                      en: 'We could not get the newest family details.'),
                  style: theme.textTheme.bodySmall)),
        if (pending || _profileFailed)
          TextButton(style: context.redWords, 
              onPressed: _checkingFamily ? null : _refreshDashboard,
              child: Text(context.launchText(
                  ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
      ]),
    );
  }

  Widget _buildCardOfDay(
    BuildContext context, {
    required HomeCardOfDayKind kind,
    required ElderQuestion? elderQuestion,
    required InvitableRelative? toInvite,
    required TreeGapPrompt? treeGap,
    required bool parentsDue,
    required bool photoDue,
    required CultureArticle? cultureArticle,
    required String? personId,
  }) {
    final copy = context.launchText;
    final usesNepali = context.usesNepali;
    switch (kind) {
      case HomeCardOfDayKind.elder:
        final q = elderQuestion!;
        final item = HomeFeedItem(
          id: q.id,
          kind: HomeFeedItemKind.elderQuestion,
          timestamp: widget.now?.call() ?? DateTime.now(),
          elderQuestionId: q.id,
          elderQuestionEn: q.questionEn,
          elderQuestionNe: q.questionNe,
          elderPersonId: q.suggestedPersonId,
          elderPersonName: q.suggestedPersonName,
          elderChoices: q.choices,
        );
        return HomeElderQuestionCard(
          key: const ValueKey('home-card-of-day-elder'),
          questionId: q.id,
          questionEn: q.questionEn,
          questionNe: q.questionNe,
          personName: item.elder?.name(context) ?? item.elderPersonName,
          story: item.tellsStory,
          atHome: item.asksAtHome,
          onAsk: () => _askElder(item),
          onSomeoneElse:
              item.tellsStory || item.asksAtHome || item.elderChoices == null
                  ? null
                  : () => _askElder(item, someoneElse: true),
        );
      case HomeCardOfDayKind.grow:
        final String? stepTitle;
        final String? stepSubtitle;
        final AppGlyph stepGlyph;
        final VoidCallback? onAdd;
        final VoidCallback? onNotNow;
        if (photoDue) {
          stepTitle = copy(ne: 'आफ्नो फोटो थप्नुहोस्', en: 'Add your photo');
          stepSubtitle = copy(
            ne: 'आफन्तले सजिलै चिन्नेछन्',
            en: 'So relatives know it is you',
          );
          stepGlyph = AppGlyph.camera;
          onAdd = _addPhoto;
          onNotNow = () => _feed.dismissTreeGap('next:photo');
        } else if (parentsDue && personId != null) {
          stepTitle = copy(ne: 'आफ्ना आमाबुबा थप्नुहोस्', en: 'Add your parents');
          stepSubtitle = copy(
            ne: 'तपाईंको परिवार वृक्ष यहीँबाट सुरु हुन्छ',
            en: 'Your family tree grows from here',
          );
          stepGlyph = AppGlyph.family;
          onAdd = () => _addParents(personId);
          onNotNow = () => _feed.dismissTreeGap('next:parents');
        } else if (treeGap != null) {
          final gapName = treeGap.displayName(nepali: usesNepali);
          stepTitle = copy(
            ne: '$gapName का आमाबुबा को हुनुहुन्थ्यो?',
            en: 'Who were $gapName’s parents?',
          );
          stepSubtitle = copy(
            ne: 'वंशावलीमा अझै राखिएको छैन',
            en: 'Not in the tree yet',
          );
          stepGlyph = AppGlyph.tree;
          onAdd = _openLinkRequestsAndRefresh;
          onNotNow = () => _feed.dismissTreeGap(treeGap.gapId);
        } else {
          stepTitle = null;
          stepSubtitle = null;
          stepGlyph = AppGlyph.tree;
          onAdd = null;
          onNotNow = null;
        }
        return HomeGrowTreeCard(
          inviteName: toInvite?.name(usesNepali),
          onInvite: toInvite == null ? null : () => _invite(toInvite),
          onInviteNotNow: toInvite == null
              ? null
              : () => _feed.dismissTreeGap(_inviteStep, hideFor: _inviteEvery),
          stepTitle: stepTitle,
          stepSubtitle: stepSubtitle,
          stepGlyph: stepGlyph,
          onAdd: onAdd,
          onNotNow: onNotNow,
        );
      case HomeCardOfDayKind.culture:
        final article = cultureArticle!;
        return HomeCultureCard(
          key: const ValueKey('home-card-of-day-culture'),
          api: widget.api,
          article: article,
          onRead: () => _readCultureArticle(article),
        );
    }
  }

  Widget _dateHero(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final usesNepali = context.usesNepali;
    final now = widget.now?.call();
    final bs = BsDay.today(now);
    final adDate = friendlyWeekdayDate(nepalTodayDate(now), nepali: usesNepali);
    final bsYear = bs == null
        ? null
        : usesNepali
            ? '${context.bsNumber(bs.year)} वि.सं.'
            : '${bs.year} BS';
    if (bs == null) {
      return Text(
        adDate,
        key: const Key('home-date'),
        style: theme.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: colors.text,
        ),
      );
    }
    final large = MediaQuery.textScalerOf(context).scale(10) > 12;
    return Wrap(
      key: const Key('home-date'),
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: large ? 10 : 13,
      runSpacing: 2,
      children: [
        Text(
          context.bsDayMonth(bs),
          style: (large
                  ? theme.textTheme.titleLarge
                  : theme.textTheme.headlineMedium)
              ?.copyWith(
            fontWeight: FontWeight.w700,
            height: usesNepali ? 1.15 : 1.08,
            color: colors.text,
          ),
        ),
        Container(
          width: 1.5,
          height: large ? 26 : 34,
          color: AppTheme.gold.withValues(alpha: 0.65),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              adDate,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.text,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (bsYear != null && !large)
              Text(
                bsYear,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _openEvent(
    FamilyDateItem item, {
    bool openAnswerFor = false,
    String? focusPersonId,
  }) async {
    if (!_current) return;
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => CalendarEventDetailScreen(
                  api: widget.api,
                  eventId: item.id,
                  openAnswerFor: openAnswerFor,
                  focusPersonId: focusPersonId,
                )));
    if (_current) await _loadDates();
  }

  /// The loading shape and "nothing is coming" are the same small height, so
  /// "My family" stays still between them. After the first time, the dates kept
  /// on the phone stand here at once.
  static const _upcomingQuietHeight = 64.0;

  Widget _nextInFamily(BuildContext context,
      {required bool linked,
      required FamilyDateItem? primary,
      required FamilyDateItem? secondary,
      required bool waiting}) {
    final copy = context.launchText;
    final dates = _upcoming;
    final Widget? primarySlot;
    if (dates == null) {
      primarySlot = const LoadingCard(
          key: ValueKey('home-upcoming-loading'), height: _upcomingQuietHeight);
    } else if (primary != null) {
      primarySlot = _nextCard(context, primary, linked: linked);
    } else if (!dates.eventsFailed) {
      primarySlot = SoftCard(
          key: const ValueKey('home-upcoming-empty'),
          margin: EdgeInsets.zero,
          child: ConstrainedBox(
              constraints:
                  const BoxConstraints(minHeight: _upcomingQuietHeight),
              child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(children: [
                    Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: context.colors.field,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: AppIcon(AppGlyph.event,
                          size: 20, color: context.colors.muted),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                        child: Text(
                            waiting
                                ? copy(
                                    ne: 'अर्को ३० दिनमा अरू कुनै पारिवारिक मिति छैन।',
                                    en: 'No other family dates in the next 30 days.')
                                : copy(
                                    ne: 'अर्को ३० दिनमा कुनै पारिवारिक मिति छैन।',
                                    en: 'No family dates in the next 30 days.'),
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(color: context.colors.muted))),
                  ]))));
    } else {
      primarySlot = null;
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      HomeSectionTitle(copy(ne: 'आउने कार्यक्रम', en: 'Coming up'),
          action: TextButton(
              key: const ValueKey('home-all-events'),
              style: TextButton.styleFrom(
                foregroundColor: context.colors.muted,
                minimumSize: const Size(48, 48),
              ),
              onPressed: widget.onEvents ?? widget.onCalendar,
              child: Text(primary == null && dates != null
                  ? copy(ne: 'कार्यक्रम थप्नुहोस्', en: 'Add event')
                  : copy(ne: 'सबै हेर्नुहोस्', en: 'See all')))),
      if (dates != null && dates.eventsFailed)
        HeritageEmpty(
            icon: AppGlyph.eventOff,
            message: copy(
                ne: 'पात्रो अहिले उपलब्ध छैन।',
                en: 'Calendar is temporarily unavailable.'),
            action: TextButton(style: context.redWords, 
                onPressed: () {
                  setState(() => _dates = null);
                  _loadDates();
                },
                child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')))),
      if (primarySlot != null) primarySlot,
      if (secondary != null) ...[
        const SizedBox(height: 8),
        HomeComingUpStrip(
          api: widget.api,
          item: secondary,
          asksReply: linked && _asksMe(secondary),
          onOpen: () => secondary.isBirthday
              ? openBirthdayPerson(context, widget.api, secondary)
              : _openEvent(secondary),
          onAnswer: _answerOnCard,
        ),
      ],
    ]);
  }

  /// A button under the card's words: red once the member is linked. Until
  /// then the guidance card holds the one red action.
  Widget _cardButton(
      {required Key key,
      required bool linked,
      required VoidCallback onPressed,
      required String label}) {
    final words = Text(label, textAlign: TextAlign.center);
    return linked
        ? FilledButton(key: key, onPressed: onPressed, child: words)
        : OutlinedButton(key: key, onPressed: onPressed, child: words);
  }

  Widget _nextCard(BuildContext context, FamilyDateItem item,
      {required bool linked}) {
    final copy = context.launchText;
    final venue = item.venue;
    final title = item.displayTitle(context);
    final asks = linked && _asksMe(item);
    return HomeHeroCard(
      key: const ValueKey('home-next-card'),
      onTap: item.isBirthday ? null : () => _openEvent(item),
      label: item.isBirthday
          ? '${item.relativeDayLabel(context)} · ${copy(ne: 'जन्मदिन', en: 'Birthday')}'
          : item.relativeDayLabel(context),
      title: title,
      date: item.isBirthday
          ? null
          : eventDateTile(context, item, color: context.colors.field),
      lines: [
        if (item.programName(context.usesNepali) case final program?) program,
        item.formattedDate(context),
        if (item.yourTime(context) case final mine?) mine,
        if (venue != null) venue,
      ],
      photo: item.isBirthday
          ? PersonAvatar(
              api: widget.api,
              personId: item.id,
              photoVersion: item.photoVersion,
              name: title,
              size: HomeHeroCard.faceSize,
              decorative: true)
          : null,
      ask: asks
          ? EventReplyBox(
              key: ValueKey('home-next-reply-${item.id}'),
              api: widget.api,
              event: item,
              onAnswer: _answerOnCard)
          : null,
      button: item.isBirthday
          ? BirthdayAction(
              api: widget.api,
              item: item,
              isCurrent: () => _current,
              buttonKey: const ValueKey('home-next-action'),
              main: linked)
          : asks
          ? TextButton(
              key: const ValueKey('home-next-action'),
              style: TextButton.styleFrom(foregroundColor: context.colors.accent, padding: EdgeInsets.zero),
              onPressed: () => _openEvent(item),
              child: Text(copy(ne: 'कार्यक्रम हेर्नुहोस्', en: 'See event')))
          : _cardButton(
              key: const ValueKey('home-next-action'),
              linked: linked,
              onPressed: () => _openEvent(item),
              label: copy(ne: 'कार्यक्रम हेर्नुहोस्', en: 'See event')),
    );
  }

  Future<void> _addPhoto() async {
    if (!_current) return;
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => MyPhotoScreen(
                api: widget.api,
                initialAsset: _profile?['avatarAssetId'] as String?)));
    if (_current) await _loadProfile();
  }

  Future<void> _addParents(String personId) async {
    if (!_current) return;
    await Navigator.push(
        context,
        MaterialPageRoute<String>(
            builder: (_) => LinkRequestCreateScreen(
                api: widget.api, ownPersonId: personId)));
    if (!_current) return;
    await Future.wait(
        [_loadProfile(), _feed.loadLinkRequests(force: true)]);
  }

  void _openLinkRequests() {
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => LinkRequestsScreen(api: widget.api)));
  }

  Widget _myFamily(BuildContext context, List<PersonSummary> people,
      {required bool linked}) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final theme = Theme.of(context);
    final width = MediaQuery.textScalerOf(context).scale(1) > 1.2 ? 120.0 : 84.0;
    Widget tile({Key? key, required VoidCallback onTap, required Widget child}) =>
        SizedBox(
            width: width,
            child: InkWell(
                key: key,
                onTap: onTap,
                borderRadius: BorderRadius.circular(12),
                child: child));
    final nameStyle =
        theme.textTheme.titleSmall;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      HomeSectionTitle(
          linked
              ? copy(ne: 'मेरो परिवार', en: 'My family')
              : copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'Family tree'),
          action: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: context.colors.muted,
                minimumSize: const Size(48, 48),
              ),
              onPressed: () => widget.onTree(_profile?['personId'] as String?),
              child: Text(copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'View tree')))),
      const SizedBox(height: 6),
      // Say nothing about the family until its answer has arrived.
      if (people.isEmpty && _checkingFamily)
        const LoadingFaces(key: Key('home-family-loading'))
      else if (people.isEmpty && linked && !_familyKnown)
        // Not answered is not the same as nobody there.
        Column(children: [
          HeritageEmpty(
              icon: AppGlyph.offline,
              message: copy(
                  ne: 'तपाईंको परिवार अहिले देखाउन सकिएन।',
                  en: 'We could not load your family just now.')),
          TextButton.icon(style: context.redWords, 
              key: const ValueKey('home-family-retry'),
              onPressed: () => _loadProfile(),
              icon: const AppIcon(AppGlyph.refresh),
              label: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
        ])
      else if (people.isEmpty)
        HeritageEmpty(
            icon: AppGlyph.tree,
            message: linked
                ? copy(
                    ne: 'यहाँ देखाउने आफन्त छैनन्। तपाईं आमाबुबा, जीवनसाथी वा सन्तान थप्न सक्नुहुन्छ।',
                    en: 'No relatives to show here. You can add your parents, spouse or children.')
                : copy(
                    ne: 'वंशावलीमा जोडिएपछि तपाईंका आफन्त यहाँ देखिनेछन्।',
                    en: 'Your relatives appear here once you join the tree.')),
      if (people.isEmpty && !_checkingFamily && linked && _familyKnown) ...[
        FilledButton(
            key: const ValueKey('home-add-close-family'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () async {
              await openAddCloseFamily(context, widget.api);
              if (mounted) await _loadProfile();
            },
            child: Text(
                copy(
                    ne: 'मेरो नजिकको परिवार थप्नुहोस्',
                    en: 'Add my close family'),
                textAlign: TextAlign.center)),
        const SizedBox(height: 16),
      ],
      if (people.isNotEmpty || linked)
        // No fixed height: long names and large text make the row taller.
        SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final p in people) ...[
                tile(
                  onTap: () => widget.onPerson(p),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(children: [
                      PersonAvatar(
                          api: widget.api,
                          personId: p.id,
                          photoVersion: p.photoVersion,
                          name: p.displayName(usesNepali),
                          size: 56,
                          deceased: p.livingStatus == LivingStatus.deceased,
                          decorative: true),
                      const SizedBox(height: 6),
                      Text(p.displayName(usesNepali).split(RegExp(r'\s+')).first,
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: nameStyle),
                      if (closeRoleLabel(_roles[p.id],
                              nepali: usesNepali, gender: p.gender)
                          case final role?)
                        Text(role,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall),
                    ]),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (linked)
                tile(
                    key: const ValueKey('home-add-family'),
                    onTap: _openLinkRequests,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(children: [
                        CircleAvatar(
                            radius: 28,
                            backgroundColor: context.colors.field,
                            child: AppIcon(AppGlyph.plus,
                                size: 24, color: context.colors.text)),
                        const SizedBox(height: 6),
                        Text(copy(ne: 'परिवार थप्नुहोस्', en: 'Add family'),
                            textAlign: TextAlign.center, style: nameStyle),
                      ]),
                    )),
            ])),
    ]);
  }

  Widget _culture(BuildContext context) {
    final copy = context.launchText;
    return SoftCard(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
          onTap: widget.onCulture,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Image.asset('assets/heritage/village.webp',
                    height: 140,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                        height: 100,
                        child: Center(
                            child: AppIcon(AppGlyph.book, size: 44)))),
                Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              copy(
                                  ne: 'संस्कृति केन्द्र',
                                  en: 'CULTURAL HUB'),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: context.colors.accent)),
                          const SizedBox(height: 8),
                          Text(
                              copy(
                                  ne: 'हाम्रो संस्कृति, हाम्रो सम्पदा',
                                  en: 'Our culture, our heritage'),
                              style:
                                  Theme.of(context).textTheme.titleLarge),
                          const SizedBox(height: 8),
                          Text(
                              copy(
                                  ne: 'हाम्रो समुदायले साझा गरेका कथा र परम्पराहरू हेर्नुहोस्।',
                                  en: 'Explore the stories and traditions shared by our community.'),
                              style: Theme.of(context).textTheme.bodySmall),
                        ])),
              ])));
  }
}

/// What Home showed when it was left, held in memory for the session.
class _HomeMemory {
  const _HomeMemory(
      {required this.offset,
      required this.profile,
      required this.profileAt,
      required this.dates,
      required this.datesAt,
      required this.family,
      required this.roles,
      required this.myPhoto,
      required this.familyKnown,
      required this.hasParent,
      required this.activeFamily,
      required this.reviewItems,
      required this.codeJoins,
      required this.reported,
      required this.distant,
      required this.reviewFamilyId,
      required this.remembrances,
      required this.remembranceAt,
      required this.remembranceOld,
      required this.reviewAt,
      required this.reviewFailedFamily,
      required this.feed});
  final DateTime? reviewAt, remembranceAt;
  final String? reviewFailedFamily;
  final bool remembranceOld;
  final double offset;
  final Map<String, dynamic> profile;
  final DateTime? profileAt, datesAt;
  final FamilyDatesLoadResult? dates;
  final List<PersonSummary> family;
  final Map<String, RelationToMe> roles;
  final String? myPhoto, reviewFamilyId;
  final bool familyKnown;
  final bool? hasParent;
  final Family? activeFamily;
  final List<ReviewItem> reviewItems;
  final int codeJoins, reported, distant;
  final List<ShraddhaDay> remembrances;
  final Object feed;
}
