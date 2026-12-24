import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import '../config/app_layout.dart';
import '../models/person.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/close_family.dart';
import '../services/bs_calendar.dart';
import '../services/family_dates.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/person_avatar.dart';
import '../widgets/invite_relative.dart';
import '../services/relative_invitations.dart';
import '../widgets/stale_notice.dart';
import '../widgets/nepal_day.dart';
import '../services/friendly_error.dart';
import 'calendar_event_detail_screen.dart';
import 'chat_screen.dart';
import 'community/community_comments_screen.dart';
import 'community/community_editors.dart';
import 'community_screen.dart';
import 'home/elder_question_source.dart';
import 'home/home_feed_cards.dart';
import 'home/home_feed_controller.dart';
import 'home/home_feed_models.dart';
import 'home/home_feed_slivers.dart';
import 'home/tree_gap_store.dart';
import 'home_cards.dart';
import 'link_request_create_screen.dart';
import 'link_requests_screen.dart';
import 'memorial/shraddha_card.dart';
import 'memorial/shraddha_data.dart';
import 'person_detail_screen.dart';
import 'my_photo_screen.dart';

class HomeDashboard extends StatefulWidget {
  final GenealogyApiService api;
  final List<PersonSummary> directory;
  final ValueChanged<PersonSummary> onPerson;
  final ValueChanged<String?> onTree;
  final VoidCallback onCalendar, onNotices, onCulture, onProfile;
  final VoidCallback? onSignIn, onFindFamily, onViewVerification, onEvents;
  final ValueChanged<String?>? onMyPersonId;

  /// The search box, placed where [HomeSection.search] is configured.
  final Widget? searchField;

  /// While a search is showing results, only the search box stays visible.
  final bool searching;

  /// The buttons beside the greeting, at the top of the page.
  final Widget? headerLeading;
  final List<Widget>? headerActions;

  /// Clock override for tests.
  final DateTime Function()? now;

  /// Optional source for the weekly "Ask an elder" question.
  /// Defaults to this week's question from the server.
  final ElderQuestionSource? elderQuestionSource;

  /// Optional store for 30-day tree gap dismissals.
  final TreeGapDismissalStore? treeGapStore;

  /// Optional callback to enable push alerts on the brand-new user view.
  final VoidCallback? onTurnOnAlerts;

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
      this.onMyPersonId,
      this.onEvents,
      this.searchField,
      this.searching = false,
      this.headerLeading,
      this.headerActions,
      this.now,
      this.elderQuestionSource,
      this.treeGapStore,
      this.onTurnOnAlerts,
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

  /// True once the server has answered; until then an empty list means nothing.
  bool _familyKnown = false;
  bool _onTop = true;

  /// Null until the server has said whether a parent is recorded.
  bool? _hasParent;
  bool _profileFailed = false;
  /// When the profile and the dates on screen came from the server.
  DateTime? _profileAt, _datesAt;
  bool _profileStale = false, _datesStale = false;
  bool _wishing = false;
  int _datesRequest = 0;
  List<ShraddhaDay> _remembrances = const [];
  bool _remembranceBusy = false;
  bool _checkingFamily = false;
  String? _claimStatus;

  /// Where this newcomer's own "yes, this is me" stands.
  JoinProgress? _join;
  late final HomeFeedController _feed;
  final ScrollController _scrollController = ScrollController();
  static const _openClaims = {
    'PENDING_TIER1',
    'PENDING_TIER2',
    'RESUBMITTED',
    'ESCALATED',
    'CORRECTION_REQUESTED',
    'DISPUTED',
  };
  bool get _current => mounted && widget.api.pushSessionGeneration == _session;
  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _feed = HomeFeedController(
      api: widget.api,
      elderQuestionSource:
          widget.elderQuestionSource ?? ServerElderQuestionSource(widget.api),
      treeGapStore: widget.treeGapStore ?? PrefsTreeGapDismissalStore(),
      now: widget.now,
      isScrolledDown: () =>
          _scrollController.hasClients && _scrollController.offset > 80,
    )..addListener(_onFeedChanged);
    widget.api.sessionChanges.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    if (widget.api.authToken != null) {
      // Top loads first; feed starts right after profile determines link state.
      _loadProfile();
      _loadDates();
      _feed.loadLinkRequests();
      _feed.loadInvitations();
    }
  }

  void _onFeedChanged() {
    if (mounted) setState(() {});
  }

  void _sessionChanged() {
    if (mounted && !_current) {
      setState(() {
        _profile = null;
        _dates = null;
        _remembrances = const [];
        _family = [];
        _familyKnown = false;
        _hasParent = null;
        _claimStatus = null;
        _join = null;
        _profileStale = false;
        _datesStale = false;
      });
    }
  }

  @override
  void dispose() {
    _feed.removeListener(_onFeedChanged);
    _feed.dispose();
    _scrollController.dispose();
    widget.api.sessionChanges.removeListener(_sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  DateTime nepalNow() => widget.now?.call() ?? DateTime.now();

  @override
  void onNewNepalDay(DateTime previous) {
    if (_current && widget.api.authToken != null) _loadDates();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // "Today" may have changed while the app was away.
    if (state == AppLifecycleState.resumed &&
        _current &&
        widget.api.authToken != null) {
      _loadDates();
      _feed.loadInvitations();
      // The relative may have said yes meanwhile.
      if (_join?.status == 'WAITING') _loadProfile();
      _reloadFamily();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    // Back from a person, a request or another page: the family may differ.
    if (onTop && !_onTop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_current && widget.api.authToken != null) _reloadFamily();
      });
    }
    _onTop = onTop;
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
        _family = closeFamilyOf(me);
        _familyKnown = true;
      });
    } catch (_) {
      // Coming back again, or pulling down, asks once more.
    }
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
      if (family != null) {
        _family = family;
      }
    });
    widget.onMyPersonId?.call(linked ? id : null);
  }

  Future<List<PersonSummary>?> _savedFamily(String id) async {
    final saved = await widget.api.lastSeen.get('/genealogy/people/$id');
    if (saved == null) return null;
    return closeFamilyOf(PersonDetail.fromJson(
        Map<String, dynamic>.from(saved.value as Map)));
  }

  Future<void> _loadProfile() async {
    if (!_current || _checkingFamily) return;
    setState(() {
      _checkingFamily = true;
      _profileFailed = false;
    });
    try {
      // Ask at once; the copy is drawn while the answer travels.
      final asked = widget.api.getMyProfile()..ignore();
      if (_profile == null) await _showSavedProfile();
      final profile = await asked;
      if (!_current) return;
      setState(() => _profile = profile);
      final id = profile['personId'];
      widget.onMyPersonId?.call(id is String && id.isNotEmpty ? id : null);
      if (id is String && id.isNotEmpty) {
        setState(() => _claimStatus = null);
        final me = await widget.api.getPerson(id);
        if (!_current) return;
        setState(() {
          _hasParent = me.parents.isNotEmpty;
          _family = closeFamilyOf(me);
          _familyKnown = true;
          _profileAt = DateTime.now();
          _profileStale = false;
        });
        _feed.loadFeed(linked: true, myPersonId: id);
      } else {
        setState(() {
          _profileAt = DateTime.now();
          _profileStale = false;
        });
        setState(() => _family = []);
        await _loadJoin();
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
      final saved = await widget.api.lastSeen.get('/profile/me');
      if (!_current) return;
      final refused = const {403, 404}.contains(failureStatus(error));
      final id = _profile?['personId'];
      // A relative the server no longer shows has left the copy already.
      final family = id is String && saved != null
          ? await _savedFamily(id)
          : null;
      if (!_current) return;
      setState(() {
        if (refused) {
          _profile = null;
          _family = [];
        } else if (saved != null) {
          _family = family ?? _family;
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

  Future<void> _loadJoin() async {
    try {
      final join = await widget.api.joinProgress();
      if (_current) setState(() => _join = join);
    } catch (_) {
      // Home works without it and asks again on the next refresh.
    }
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
    if (!_current || _checkingFamily) return;
    final id = _profile?['personId'];
    final linked = id is String && id.isNotEmpty;
    await Future.wait([
      _loadProfile(),
      _loadDates(),
      _feed.loadLinkRequests(force: true),
      _feed.loadInvitations(),
      if (_profile != null)
        _feed.loadFeed(
          linked: linked,
          myPersonId: linked ? id : null,
          userInitiated: true,
        ),
    ]);
  }

  Future<void> _loadDates() async {
    final request = ++_datesRequest;
    bool latest() => _current && request == _datesRequest;
    _loadRemembrances(request);
    final asked =
        loadUpcomingFamilyDates(widget.api, now: widget.now?.call());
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
  }

  /// Remembrance days of the coming week; nothing while the server has them off.
  Future<void> _loadRemembrances(int request) async {
    try {
      final days = await widget.api.shraddhaUpcoming();
      if (_current && request == _datesRequest) {
        setState(() => _remembrances = days);
      }
    } catch (_) {
      // No signal: what is on screen stays.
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
    if (_current) await _loadRemembrances(_datesRequest);
    if (_current) setState(() => _remembranceBusy = false);
  }

  Future<void> _openRemembrance(ShraddhaDay day) async {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => PersonDetailScreen(
                apiService: widget.api, personId: day.personId!)));
    if (_current) await _loadRemembrances(_datesRequest);
  }

  /// The older of the copies still on screen.
  DateTime? get _staleAt {
    final times = [
      if (_profileStale) _profileAt,
      if (_datesStale) _datesAt,
      if (_feed.isStale) _feed.staleAt,
    ].whereType<DateTime>().toList()
      ..sort();
    return times.firstOrNull;
  }

  Future<void> _composePost() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => const CommunityPostEditor()),
    );
    if (result == null || !mounted || !_current) return;
    // The news page sends it, photo and all, and keeps it if that fails.
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CommunityScreen(apiService: widget.api, draft: result),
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

  Future<void> _rsvpFromFeed(FamilyDateItem item, String response) async {
    final saved = await _feed.answerEvent(item.id, response,
        seenVersion: item.rawEvent?['version'] as int?);
    if (!_current) return;
    // Refused, perhaps because the event moved or was cancelled: read it again.
    if (!saved) return _loadDates();
    final current = _dates;
    if (current != null) {
      setState(() {
        _dates = FamilyDatesLoadResult(
          items: [
            for (final entry in current.items)
              if (entry.id == item.id && !entry.isBirthday)
                FamilyDateItem(
                  kind: entry.kind,
                  id: entry.id,
                  title: entry.title,
                  nepalDateYmd: entry.nepalDateYmd,
                  daysAway: entry.daysAway,
                  startsAt: entry.startsAt,
                  solarDate: entry.solarDate,
                  isAllDay: entry.isAllDay,
                  venue: entry.venue,
                  myRsvp: response,
                  isPrivate: entry.isPrivate,
                  pendingProxyInvites: entry.pendingProxyInvites,
                  rawEvent: entry.rawEvent == null
                      ? null
                      : {...entry.rawEvent!, 'myRsvp': response},
                )
              else
                entry,
          ],
          birthdaysEnabled: current.birthdaysEnabled,
          birthdaysFailed: current.birthdaysFailed,
          eventsFailed: current.eventsFailed,
        );
      });
    }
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
        article: article,
        onSeeAllCulture: widget.onCulture,
      ),
    );
  }

  Future<void> _askElder(HomeFeedItem item) async {
    if (!_current) return;
    final targetId = item.elderPersonId ??
        _family.where((p) => p.livingStatus == LivingStatus.living).firstOrNull?.id;
    final question = context.launchText(
      ne: item.elderQuestionNe ?? '',
      en: item.elderQuestionEn ?? '',
    );
    if (targetId == null || question.isEmpty) return;
    await openDirectChatWithPerson(
      context: context,
      api: widget.api,
      personId: targetId,
      isCurrent: () => _current,
      initialDraft: question,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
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
          context.launchText(ne: 'समीक्षा स्थिति', en: 'View review status')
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
    final todayOrTomorrowFirst = _upcoming?.items
        .where((item) => item.daysAway <= 1)
        .firstOrNull;
    final heroEventId = todayOrTomorrowFirst != null &&
            !todayOrTomorrowFirst.isBirthday
        ? todayOrTomorrowFirst.id
        : null;
    final waiting = authenticated && linked
        ? _feed.needsReply(
            upcomingDates: _upcoming?.items ?? const [],
            closeFamily: _family,
            nepali: usesNepali,
            excludeEventIds: {if (heroEventId != null) heroEventId},
          )
        : const <NeedsReplyItem>[];
    final shownAboveEventIds = <String>{
      if (heroEventId != null) heroEventId,
      for (final item in waiting.take(2))
        if (item.kind == NeedsReplyKind.eventInvite) item.id,
    };
    final builtFeed = authenticated && linked
        ? _feed.buildFeed(
            upcomingDates: _upcoming?.items ?? const [],
            closeFamily: _family,
            nepali: usesNepali,
            excludeEventIds: shownAboveEventIds,
          )
        : null;
    final hasOlder = builtFeed != null &&
        (builtFeed.olderGroups.isNotEmpty || _feed.hasMoreOlderOnServer);
    final feedRows = builtFeed == null
        ? const <HomeFeedRow>[]
        : flattenFeedGroups(builtFeed, showOlder: _feed.showingOlder);
    final myPersonIdStr = personId is String && personId.isNotEmpty
        ? personId
        : null;
    // Find myself (not linked), then photo, then parents: one at a time.
    final sentRequest = _feed.outgoingLinks
        .any((link) => link.open && link.viewerSide == 'child');
    final toInvite = _feed.invitations.relatives
        .where((relative) => relative.invitationId == null)
        .firstOrNull;
    final Widget? nextStep = !(authenticated && linked)
        ? null
        : _profile!.containsKey('avatarAssetId') &&
                _profile!['avatarAssetId'] == null &&
                _feed.promptDue('next:photo')
            ? HomeNextStep.photo(
                name: name,
                onPressed: _addPhoto,
                onLater: () => _feed.dismissTreeGap('next:photo'))
            : _hasParent == false &&
                    !sentRequest &&
                    _feed.promptDue('next:parents')
                ? HomeNextStep.parents(
                    onPressed: () => _addParents(personId),
                    onLater: () => _feed.dismissTreeGap('next:parents'))
                : toInvite != null && _feed.promptDue(_inviteStep)
                    ? HomeNextStep.invite(
                        name: toInvite.name(usesNepali),
                        onPressed: () => _invite(toInvite),
                        onLater: () => _feed.dismissTreeGap(_inviteStep,
                            hideFor: _inviteEvery))
                    : null;
    final feedCallbacks = HomeFeedCallbacks(
      onCompose: _composePost,
      onOpenComments: _openPostComments,
      onOpenEvent: _openEvent,
      onRsvpEvent: _rsvpFromFeed,
      onOpenNotices: widget.onNotices,
      onOpenTree: widget.onTree,
      onOpenLinkRequests: _openLinkRequestsAndRefresh,
      onReadArticle: _readCultureArticle,
      onAskElder: _askElder,
    );

    // Top blocks rendered above the lazy feed.
    final topBlocks = <Widget>[
      Padding(
          key: const ValueKey('home-header'),
          padding: const EdgeInsets.only(bottom: 16),
          child: HomeHeader(
              leading: widget.headerLeading,
              actions: widget.headerActions,
              greeting: _greeting(context, name, status: quietGreeting))),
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
    } else if (unlinkedReady) {
      topBlocks.add(Padding(
          key: const ValueKey('home-section-greeting'),
          padding: const EdgeInsets.only(bottom: 20),
          child: HomeUnlinkedSection(
            personName: name,
            hasAvatar: _profile?['avatarAssetId'] != null,
            pending: pending,
            needsCorrection: needsCorrection,
            cultureArticles: _feed.cultureArticles,
            elderQuestion: _feed.elderQuestion,
            onFindFamily: widget.onFindFamily,
            onAddPhoto: _addPhoto,
            onViewVerification: widget.onViewVerification,
            onReadArticle: _readCultureArticle,
            onTurnOnAlerts: widget.onTurnOnAlerts,
            onViewSentRequest: sentRequest ? _openLinkRequestsAndRefresh : null,
            waitingFor: _join?.status == 'WAITING'
                ? _join!.inviter(usesNepali)
                : null,
            onStopWaiting: _stopWaiting,
            onDeclinedSeen: _join?.status == 'DECLINED' &&
                    _feed.promptDue('join:declined')
                ? () => _feed.dismissTreeGap('join:declined')
                : null,
            onRefresh: _checkingFamily ? null : _refreshDashboard,
          )));
    } else {
      if (nextStep != null) {
        topBlocks.add(Padding(
            key: const ValueKey('home-next-step'),
            padding: const EdgeInsets.only(bottom: 12),
            child: nextStep));
      }
      for (final entry in homeSections) {
        if (!entry.visible) continue;
        final Widget? section = switch (entry.section) {
          HomeSection.greeting => quietGreeting
              ? null
              : _guidance(context,
                  authenticated: authenticated,
                  linked: linked,
                  pending: pending,
                  needsCorrection: needsCorrection,
                  action: action,
                  caption: caption),
          HomeSection.nextInFamily => authenticated && linked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (waiting.isNotEmpty) ...[
                      HomeNeedsReplySection(
                        items: waiting,
                        onTapItem: _openNeedsReplyItem,
                        onSeeAll: () => _showAllNeedsReply(waiting),
                        api: widget.api,
                        onAnswered: _refreshDashboard,
                      ),
                      const SizedBox(height: 12),
                    ],
                    _nextInFamily(context, linked: linked),
                  ],
                )
              : authenticated
                  ? _nextInFamily(context, linked: linked)
                  : null,
          HomeSection.myFamily =>
            _myFamily(context, people, linked: authenticated && linked),
          HomeSection.search => widget.searchField,
          HomeSection.notices => null,
          HomeSection.culture => authenticated ? null : _culture(context),
        };
        // A remembrance comes above the family's birthdays and events.
        if (entry.section == HomeSection.nextInFamily) {
          for (final day in _remembrances) {
            topBlocks.add(Padding(
              key: ValueKey('home-remembrance-${day.id}'),
              padding: const EdgeInsets.only(bottom: 20),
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
        }
        if (section == null) continue;
        // Keys keep the search box (and its keyboard focus) while others hide.
        topBlocks.add(Padding(
            key: ValueKey('home-section-${entry.section.name}'),
            padding: const EdgeInsets.only(bottom: 20),
            child: section));
      }
      if (authenticated && linked) {
        topBlocks.add(Padding(
          key: const ValueKey('home-feed-top'),
          padding: const EdgeInsets.only(bottom: 8),
          child: HomeFeedTopBlock(
            authorName: name,
            controller: _feed,
            onCompose: _composePost,
            onRetry: () => _feed.loadFeed(
              linked: true,
              myPersonId: myPersonIdStr,
              userInitiated: true,
            ),
          ),
        ));
      }
    }

    final footer = (!widget.searching && authenticated && linked)
        ? HomeFeedFooter(
            hasOlder: hasOlder,
            showingOlder: _feed.showingOlder,
            loadingOlder: _feed.loadingOlder,
            onSeeOlder: _feed.showOlderNews,
          )
        : null;

    if (widget.useSliverList) {
      return RefreshIndicator(
        onRefresh: _refreshDashboard,
        child: CustomScrollView(
          controller: _scrollController,
          scrollCacheExtent: const ScrollCacheExtent.pixels(250),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              sliver: SliverList.list(children: topBlocks),
            ),
            if (!widget.searching && authenticated && linked && feedRows.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.builder(
                  itemCount: feedRows.length,
                  itemBuilder: (context, index) => buildHomeFeedRowWidget(
                    context: context,
                    row: feedRows[index],
                    api: widget.api,
                    controller: _feed,
                    callbacks: feedCallbacks,
                    myPersonId: myPersonIdStr,
                    now: widget.now?.call(),
                  ),
                ),
              ),
            if (footer != null)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                sliver: SliverToBoxAdapter(child: footer),
              )
            else
              const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...topBlocks,
        if (!widget.searching && authenticated && linked)
          for (final row in feedRows)
            buildHomeFeedRowWidget(
              context: context,
              row: row,
              api: widget.api,
              controller: _feed,
              callbacks: feedCallbacks,
              myPersonId: myPersonIdStr,
              now: widget.now?.call(),
            ),
        if (footer != null) footer,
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
          color: context.colors.softPeach, borderRadius: BorderRadius.circular(26)),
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
              _ when _checkingFamily && _profile == null => context.launchText(
                  ne: 'पारिवारिक स्थिति हेर्दै…',
                  en: 'Checking your family-link status…'),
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
          TextButton(
              onPressed: _checkingFamily ? null : _refreshDashboard,
              child: Text(context.launchText(
                  ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
      ]),
    );
  }

  Widget _greeting(BuildContext context, String name, {required bool status}) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final now = widget.now?.call();
    // A linked member is greeted by first name; others see the name they gave.
    final first = status ? name.trim().split(RegExp(r'\s+')).first : name.trim();
    final bs = BsDay.today(now);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // One line: it shrinks a little, then a long name is cut.
      LayoutBuilder(
        builder: (context, box) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * 1.5),
            child: Text(
                first.isEmpty
                    ? copy(ne: 'नमस्ते!', en: 'Namaste!')
                    : copy(ne: 'नमस्ते, $first', en: 'Namaste, $first'),
                key: const Key('home-greeting'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall),
          ),
        ),
      ),
      if (bs != null) Text(context.bsDate(bs), style: theme.textTheme.bodySmall),
      Text(
          friendlyWeekdayDate(nepalTodayDate(now),
              nepali: context.usesNepali, includeYear: true),
          style: theme.textTheme.bodySmall),
      if (status && _checkingFamily && _profile == null)
        Text(
            copy(
                ne: 'पारिवारिक स्थिति हेर्दै…',
                en: 'Checking your family-link status…'),
            style: theme.textTheme.bodySmall),
      if (status && _profileFailed) ...[
        Text(
            copy(
                ne: 'परिवारको नयाँ जानकारी अहिले आएन।',
                en: 'We could not get the newest family details.'),
            style: theme.textTheme.bodySmall),
        TextButton(
            onPressed: _checkingFamily ? null : _refreshDashboard,
            child: Text(
                copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
      ],
    ]);
  }

  Future<void> _sendWishes(FamilyDateItem item) async {
    if (_wishing || !_current) return;
    _wishing = true;
    try {
      await sendBirthdayWishes(
          context: context,
          api: widget.api,
          personId: item.id,
          isCurrent: () => _current);
    } finally {
      _wishing = false;
    }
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

  void _openFamilyDate(FamilyDateItem item) {
    if (item.isBirthday) {
      _sendWishes(item);
    } else {
      _openEvent(item);
    }
  }

  Widget _nextInFamily(BuildContext context, {required bool linked}) {
    final copy = context.launchText;
    final dates = _upcoming;
    if (dates == null) return const LinearProgressIndicator();
    final todayOrTomorrow =
        dates.items.where((item) => item.daysAway <= 1).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (dates.eventsFailed)
        HeritageEmpty(
            icon: Icons.event_busy,
            message: copy(
                ne: 'पात्रो अहिले उपलब्ध छैन।',
                en: 'Calendar is temporarily unavailable.'),
            action: TextButton(
                onPressed: () {
                  setState(() => _dates = null);
                  _loadDates();
                },
                child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')))),
      if (todayOrTomorrow.isNotEmpty) ...[
        _nextCard(context, todayOrTomorrow.first, linked: linked),
        const SizedBox(height: 4),
      ],
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
            key: const ValueKey('home-all-events'),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              minimumSize: const Size(48, 48),
            ),
            onPressed: widget.onEvents ?? widget.onCalendar,
            icon: Icon(Icons.chevron_right, size: 18, color: context.colors.accent),
            iconAlignment: IconAlignment.end,
            label: Text(
                copy(ne: 'सबै कार्यक्रम हेर्नुहोस्', en: 'See all events'))),
      ),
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
    return HomeHeroCard(
      key: const ValueKey('home-next-card'),
      label: item.isBirthday
          ? '${item.relativeDayLabel(context)} · ${copy(ne: 'जन्मदिन', en: 'Birthday')}'
          : item.relativeDayLabel(context),
      title: title,
      lines: [item.formattedDate(context), if (venue != null) venue],
      archName: item.isBirthday ? title : null,
      button: _cardButton(
          key: const ValueKey('home-next-action'),
          linked: linked,
          onPressed: () => _openFamilyDate(item),
          label: item.isBirthday
              ? copy(ne: 'शुभकामना दिनुहोस्', en: 'Send wishes')
              : copy(ne: 'कार्यक्रम हेर्नुहोस्', en: 'See event')),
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
    final width = MediaQuery.textScalerOf(context).scale(1) > 1.2 ? 128.0 : 92.0;
    Widget tile({Key? key, required VoidCallback onTap, required Widget child}) =>
        SizedBox(
            width: width,
            child: InkWell(
                key: key,
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                child: child));
    final nameStyle =
        theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      HomeSectionTitle(
          linked
              ? copy(ne: 'मेरो परिवार', en: 'My family')
              : copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'Family tree'),
          action: TextButton(
              onPressed: () => widget.onTree(_profile?['personId'] as String?),
              child: Text(copy(ne: 'वंशवृक्ष', en: 'View tree')))),
      const SizedBox(height: 8),
      // Say nothing about the family until its answer has arrived.
      if (people.isEmpty && _checkingFamily)
        const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: LinearProgressIndicator(key: Key('home-family-loading')))
      else if (people.isEmpty && linked && !_familyKnown)
        // Not answered is not the same as nobody there.
        Column(children: [
          HeritageEmpty(
              icon: Icons.cloud_off_outlined,
              message: copy(
                  ne: 'तपाईंको परिवार अहिले देखाउन सकिएन।',
                  en: 'We could not load your family just now.')),
          TextButton.icon(
              key: const ValueKey('home-family-retry'),
              onPressed: _loadProfile,
              icon: const Icon(Icons.refresh),
              label: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
        ])
      else if (people.isEmpty)
        HeritageEmpty(
            icon: Icons.account_tree_outlined,
            message: linked
                ? copy(
                    ne: 'यहाँ देखाउने आफन्त छैनन्। तपाईं आमाबुबा, जीवनसाथी वा सन्तान थप्न सक्नुहुन्छ।',
                    en: 'No relatives to show here. You can add your parents, spouse or children.')
                : copy(
                    ne: 'वंशावलीमा जोडिएपछि तपाईंका आफन्त यहाँ देखिनेछन्।',
                    en: 'Your relatives appear here once you join the tree.')),
      if (people.isNotEmpty || linked)
        // No fixed height: long names and large text make the row taller.
        SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final p in people) ...[
                Column(children: [
                  tile(
                    onTap: () => widget.onPerson(p),
                    child: Column(children: [
                      PersonAvatar(
                          api: widget.api,
                          personId: p.id,
                          photoVersion: p.photoVersion,
                          name: p.displayName(usesNepali),
                          size: 66,
                          deceased: p.livingStatus == LivingStatus.deceased),
                      const SizedBox(height: 8),
                      Text(p.displayName(usesNepali),
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: nameStyle),
                      if (p.generation != null)
                        Text(
                            copy(
                                ne: 'पुस्ता ${context.bsNumber(p.generation!)}',
                                en: 'Generation ${p.generation}'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall),
                    ])),
                  if (_feed.invitations.of(p.id) case final relative?)
                    SizedBox(
                      width: width,
                      child: TextButton(
                        key: ValueKey('home-invite-${p.id}'),
                        style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 4)),
                        onPressed: () => relative.invitationId == null
                            ? _invite(relative)
                            : widget.onPerson(p),
                        child: Text(
                            relative.invitationId == null
                                ? copy(ne: 'निम्तो', en: 'Invite')
                                : copy(ne: 'निम्तो पठाइयो', en: 'Invited'),
                            textAlign: TextAlign.center),
                      ),
                    ),
                ]),
                const SizedBox(width: 10),
              ],
              if (linked)
                tile(
                    key: const ValueKey('home-add-family'),
                    onTap: _openLinkRequests,
                    child: Column(children: [
                      CircleAvatar(
                          radius: 33,
                          backgroundColor: context.colors.stone,
                          child: AppIcon(AppGlyph.plus,
                              size: 28, color: context.colors.text)),
                      const SizedBox(height: 8),
                      Text(copy(ne: 'परिवार थप्नुहोस्', en: 'Add family'),
                          textAlign: TextAlign.center, style: nameStyle),
                    ])),
            ])),
    ]);
  }

  Widget _culture(BuildContext context) {
    final copy = context.launchText;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
          onTap: widget.onCulture,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Image.asset('assets/heritage/temple.jpg',
                    height: 140,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                        height: 100,
                        child: Center(
                            child: Icon(Icons.auto_stories, size: 44)))),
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
