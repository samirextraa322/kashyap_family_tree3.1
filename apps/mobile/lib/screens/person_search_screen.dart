import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import '../services/home_preloader.dart';

import '../config/app_layout.dart';
import '../widgets/family_code.dart';
import '../widgets/no_family_yet.dart';
import '../widgets/heritage.dart';
import '../widgets/old_account.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/messages_icon_button.dart';
import '../widgets/person_avatar.dart';
import '../widgets/relation_line.dart';
import 'family_events_screen.dart';
import 'home_dashboard.dart';
import 'link_request_create_screen.dart';
import 'link_requests_screen.dart';
import 'member_account_screen.dart';
import 'my_claims_screen.dart';
import '../widgets/when_code_waits.dart';
import 'package:flutter/material.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../services/relative_invitations.dart';
import '../theme/app_theme.dart';
import 'person_detail_screen.dart';
import 'read_only_tree_screen.dart';
import 'claim_profile_screen.dart';
import 'choose_person_screen.dart';
import '../widgets/add_relative.dart';
import 'calendar_events_screen.dart';
import 'community_screen.dart';
import 'cultural_content_screen.dart';
import 'chat_screen.dart';
import 'notification_inbox_screen.dart';
import 'official_notices_screen.dart';
import 'person_invitation_screen.dart';
import 'start/ask_to_be_added_screen.dart';
import 'start/waiting_screen.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/page_header.dart';
import '../widgets/look/quiet_loading.dart';

class PersonSearchScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  final DateTime Function()? now;
  final VoidCallback? onSignIn;
  final Future<void> Function()? onSignOut;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;
  final bool findFamilyOnOpen;
  final bool canFindFamily;
  final ValueChanged<Locale>? onLanguageSelected;

  /// Test override for the tabs in `config/app_layout.dart`.
  final List<AppTabConfig>? tabs;

  const PersonSearchScreen(
      {super.key,
      required this.apiService,
      this.now,
      this.onSignIn,
      this.onSignOut,
      this.onEnablePush,
      this.findFamilyOnOpen = false,
      this.canFindFamily = false,
      this.onLanguageSelected,
      this.onDisablePush,
      this.tabs});

  @override
  State<PersonSearchScreen> createState() => _PersonSearchScreenState();
}

class _PersonSearchScreenState extends State<PersonSearchScreen>
    with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  bool _homeSearchOpen = false;
  List<PersonSummary> _results = [];
  List<PersonSummary> _directory = [];
  Map<String, RelationSummary> _relations = const {};
  PersonSummary? _selectedPerson;
  bool _isLoading = false;
  String? _error;
  int _searchVersion = 0;
  Future<void>? _searchOnItsWay;
  AppTab _tab = AppTab.home;
  int _unread = 0;
  int _unreadSession = -1;
  int _unreadRequest = 0;
  bool _unreadNotices = false;
  int? _noticeCount;
  int _noticeSession = -1;
  int _noticeRequest = 0;

  /// Goes up when an unread number changes: only the two buttons are redrawn.
  final _badges = ValueNotifier<int>(0);
  String? _treeId;

  /// The relative the Tree tab was opened on from Home, and a count that draws
  /// the tab afresh when it is tapped again after that.
  String? _treeStart;
  int _treeVisit = 0;
  bool _familyLinkConfirmed = false;
  String? _myPersonId;
  int _myPersonSession = -1;
  bool _loadingMyPersonId = false;

  String? get _currentMyPersonId {
    final places = widget.apiService.familyPlaces;
    if (places.usesScope) {
      return places.places
          .where((p) => p.familyId == places.chosenFamilyId)
          .firstOrNull?.personId;
    }
    return _myPersonSession == widget.apiService.pushSessionGeneration
        ? _myPersonId
        : null;
  }

  Future<void> _loadMyPersonIdForTree() async {
    final session = widget.apiService.pushSessionGeneration;
    if (_loadingMyPersonId || widget.apiService.authToken == null) return;
    _loadingMyPersonId = true;
    try {
      final profile = await widget.apiService.getMyProfile();
      if (!mounted || widget.apiService.pushSessionGeneration != session) {
        return;
      }
      final raw = profile['personId'];
      final id = raw is String && raw.isNotEmpty ? raw : null;
      setState(() {
        _myPersonSession = session;
        _myPersonId = id;
        if (_tab == AppTab.tree &&
            !_canFindFamily &&
            _treeId == null &&
            id != null) {
          _treeId = id;
        }
      });
    } catch (_) {
      // Without a signal the saved profile still says which tree is theirs;
      // otherwise the Tree tab falls back to the person chooser.
      final saved = await widget.apiService.lastSeen.get('/profile/me');
      final id = saved?.value['personId'];
      if (mounted &&
          widget.apiService.pushSessionGeneration == session &&
          id is String &&
          id.isNotEmpty) {
        setState(() {
          _myPersonSession = session;
          _myPersonId = id;
          if (_tab == AppTab.tree && !_canFindFamily) _treeId ??= id;
        });
      }
    } finally {
      _loadingMyPersonId = false;
    }
  }

  bool get _canFindFamily =>
      widget.canFindFamily &&
      !_familyLinkConfirmed &&
      // A relative may confirm the link while the app is open.
      _currentMyPersonId == null &&
      widget.apiService.authToken != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.apiService.sessionChanges.addListener(_sessionChanged);
    widget.apiService.localDataCleared.addListener(_familyDataChanged);
    widget.apiService.chatReads.addListener(_chatRead);
    HomePreloader.of(widget.apiService).severalUnread.addListener(_aggregateUnreadChanged);
    widget.apiService.treeTabRequests.addListener(_onTreeTabRequested);
    if (!_shows(_tab)) _tab = _tabs.firstOrNull?.tab ?? AppTab.home;
    final pendingTree = widget.apiService.takePendingTreeTab();
    if (pendingTree != null && _shows(AppTab.tree)) {
      _myPersonSession = widget.apiService.pushSessionGeneration;
      _myPersonId = pendingTree;
      _tab = AppTab.tree;
      _treeId = pendingTree;
      _treeStart = null;
    } else if (widget.findFamilyOnOpen && _shows(AppTab.tree)) {
      _tab = AppTab.tree;
    }
    // A member's Home shows no list of names: it is asked for when the search
    // or the chooser opens.
    if (!widget.findFamilyOnOpen &&
        pendingTree == null &&
        (widget.apiService.authToken == null ||
            widget.canFindFamily ||
            _tab != AppTab.home)) {
      _performSearch('');
    }
    if (widget.findFamilyOnOpen && pendingTree == null) _lookForMyName();
    _loadNeedsCode();
    _loadUnread();
    _loadUnreadNotices();
  }

  /// The account has used no family code, so its searches show no relatives.
  /// Null until the server has said.
  bool? _needsCode;
  bool _codeAccepted = false;

  /// The invitation this newcomer has said yes to, while nobody has answered.
  JoinProgress? _asked;

  Future<void> _loadNeedsCode() async {
    if (!_canFindFamily) return;
    final session = widget.apiService.pushSessionGeneration;
    final needs = await needsFamilyCode(widget.apiService);
    JoinProgress? asked;
    try {
      asked = await widget.apiService.joinProgress();
    } catch (_) {
      // Without an answer the ways in stay as they were.
    }
    if (mounted && session == widget.apiService.pushSessionGeneration) {
      setState(() {
        _needsCode = needs;
        // Only where searching cannot show anyone yet is it put away.
        _asked = needs == true && asked?.status == 'WAITING' ? asked : null;
      });
    }
  }

  /// "Look for my name" starts with the name they signed up with.
  Future<void> _lookForMyName() async {
    if (!_canFindFamily || _searchController.text.isNotEmpty) return;
    final session = widget.apiService.pushSessionGeneration;
    try {
      final personal =
          (await widget.apiService.getMyProfile())['personalProfile'];
      final name =
          personal is Map ? '${personal['fullName'] ?? ''}'.trim() : '';
      if (!mounted ||
          session != widget.apiService.pushSessionGeneration ||
          name.isEmpty ||
          _searchController.text.isNotEmpty) {
        return;
      }
      _searchController.text = name;
      await _performSearch(name);
    } catch (_) {
      // Typing the name still works.
    }
  }

  List<AppTabConfig> get _tabs => widget.tabs ?? visibleAppTabs;

  bool _shows(AppTab tab) => _tabs.any((entry) => entry.tab == tab);

  /// The server has noted messages as read, in whichever way the chat was opened.
  void _chatRead() {
    if (!mounted) return;
    _loadUnread();
    _loadUnreadNotices();
  }

  void _familyDataChanged() {
    _searchVersion++;
    _searchOnItsWay = null;
    _treeVisit++;
    _error = null;
    _isLoading = false;
    _loadingMyPersonId = false;
    _unread = 0;
    _unreadNotices = false;
    _noticeCount = null;
    _searchController.clear();
    _results = [];
    _directory = [];
    _relations = const {};
    _selectedPerson = null;
    _treeId = _treeStart = _myPersonId = null;
    if (widget.apiService.familyPlaces.usesScope) {
      _treeId = _currentMyPersonId;
    }
    _familyLinkConfirmed = false;
    _myPersonSession = -1;
    _unreadSession = _noticeSession = -1;
    _unreadRequest++;
    _noticeRequest++;
    if (HomePreloader.of(widget.apiService).severalUnread.value != null) {
      _aggregateUnreadChanged();
    }
    if (mounted) setState(() {});
  }

  void _sessionChanged() {
    if (mounted) setState(() {});
  }

  void _onTreeTabRequested() {
    if (!mounted) return;
    final id = widget.apiService.takePendingTreeTab();
    if (id == null) return;
    _myPersonSession = widget.apiService.pushSessionGeneration;
    _myPersonId = id;
    _treeStart = null;
    _selectTab(AppTab.tree);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadUnread();
      _loadUnreadNotices();
    }
  }

  void _aggregateUnreadChanged() {
    if (!mounted) return;
    final api = widget.apiService;
    final unread = HomePreloader.of(api).severalUnread.value;
    final available = unread != null && unread['status'] == 'available';
    final notices = available ? unread['notifications'] : null;
    _unread =
        available && unread['chat'] is int ? unread['chat'] as int : 0;
    _noticeCount = notices is int ? notices : null;
    _unreadNotices = notices is int && notices > 0;
    _unreadSession = _noticeSession = api.pushSessionGeneration;
    _badges.value++;
  }

  Future<bool> _usesAggregateUnread() async {
    final preload = HomePreloader.of(widget.apiService);
    if (!preload.started && !widget.apiService.familyPlaces.supported) return false;
    try {
      if (await HomePreloader.of(widget.apiService).useSeveralHome()) {
        _aggregateUnreadChanged();
        return true;
      }
    } catch (_) { /* Legacy counts still work without discovery. */ }
    return false;
  }

  /// The bell's dot. Asked at the same moments as the Messages count.
  Future<void> _loadUnreadNotices() async {
    final api = widget.apiService;
    if (api.authToken == null) return;
    if ((HomePreloader.of(api).started || api.familyPlaces.supported) &&
        await _usesAggregateUnread()) {
      return;
    }
    final session = api.pushSessionGeneration;
    final request = ++_noticeRequest;
    var waiting = false;
    try {
      final page = await api.requestJson('/notifications?limit=1',
          boundAccountId: api.chatAccountId);
      final count = page is Map ? page['unreadCount'] : null;
      waiting = count is int && count > 0;
    } catch (_) {
      // No answer means no dot.
    }
    if (!mounted ||
        request != _noticeRequest ||
        session != api.pushSessionGeneration) {
      return;
    }
    _unreadNotices = waiting;
    _noticeCount = null;
    _noticeSession = session;
    _badges.value++;
  }

  /// Loaded on opening, on return from Messages and on resume; never polled.
  /// Any failure just leaves the icon without a badge.
  Future<void> _loadUnread() async {
    final api = widget.apiService;
    if (api.authToken == null) return;
    if ((HomePreloader.of(api).started || api.familyPlaces.supported) &&
        await _usesAggregateUnread()) {
      return;
    }
    final session = api.pushSessionGeneration;
    final request = ++_unreadRequest;
    var count = 0;
    try {
      final rows = await api.requestJson('/chat/conversations',
          boundAccountId: api.chatAccountId);
      if (rows is List) {
        for (final row in rows) {
          final unread = row is Map ? row['unreadCount'] : null;
          if (unread is int && unread > 0) count += unread;
        }
      }
    } catch (_) {
      count = 0;
    }
    if (!mounted ||
        request != _unreadRequest ||
        session != api.pushSessionGeneration) {
      return;
    }
    _unread = count;
    _unreadSession = session;
    _badges.value++;
  }

  Future<void> _performSearch(String query) async {
    final version = ++_searchVersion;
    final session = widget.apiService.pushSessionGeneration;
    final normalized = query.trim();
    if (_tab == AppTab.tree && _canFindFamily && normalized.isEmpty) {
      setState(() {
        _isLoading = false;
        _error = null;
        _results = [];
        _relations = const {};
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _error = null;
    });

    // On a slow line only the newest words travel: what is typed while one
    // search is out waits for it, and all but the last are dropped.
    while (_searchOnItsWay != null) {
      await _searchOnItsWay;
      if (!mounted || version != _searchVersion) return;
    }
    final out = Completer<void>();
    _searchOnItsWay = out.future;
    void landed() {
      if (identical(_searchOnItsWay, out.future)) _searchOnItsWay = null;
      if (!out.isCompleted) out.complete();
    }

    try {
      final items = await widget.apiService.searchPersons(query: normalized);
      landed();
      if (!mounted ||
          version != _searchVersion ||
          session != widget.apiService.pushSessionGeneration) {
        return;
      }
      setState(() {
        _results = items;
        _relations = const {};
        if (normalized.isEmpty) _directory = items;
        if (!_results.any((p) => p.id == _selectedPerson?.id)) {
          _selectedPerson = null;
        }
      });
      // A code may have been used elsewhere since this was last asked.
      if (items.isEmpty && normalized.isNotEmpty) {
        unawaited(_loadNeedsCode());
        // Only somebody who is in the tree is offered to add a relative.
        if (_currentMyPersonId == null) unawaited(_loadMyPersonIdForTree());
      }
      if (items.isNotEmpty && widget.apiService.authToken != null) {
        final ownIds =
            items.where((p) => !p.fromConnectedFamily).map((p) => p.id);
        final fetched = ownIds.isEmpty
            ? const <String, RelationSummary>{}
            : await fetchRelationSummaries(
                widget.apiService,
                ownIds,
              );
        if (mounted &&
            version == _searchVersion &&
            session == widget.apiService.pushSessionGeneration) {
          setState(() => _relations = fetched);
        }
      }
    } catch (_) {
      if (!mounted ||
          version != _searchVersion ||
          session != widget.apiService.pushSessionGeneration) {
        return;
      }
      setState(() {
        _error = 'search';
      });
    } finally {
      landed();
      if (mounted &&
          version == _searchVersion &&
          session == widget.apiService.pushSessionGeneration) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.apiService.sessionChanges.removeListener(_sessionChanged);
    widget.apiService.localDataCleared.removeListener(_familyDataChanged);
    widget.apiService.chatReads.removeListener(_chatRead);
    HomePreloader.of(widget.apiService).severalUnread.removeListener(_aggregateUnreadChanged);
    widget.apiService.treeTabRequests.removeListener(_onTreeTabRequested);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _badges.dispose();
    super.dispose();
  }

  Widget _messagesButton() => ValueListenableBuilder<int>(
      valueListenable: _badges,
      builder: (_, __, ___) => MessagesIconButton(
          unreadCount:
              _unreadSession == widget.apiService.pushSessionGeneration &&
                      widget.apiService.authToken != null
                  ? _unread
                  : 0,
          onPressed: _openMessages));

  Future<void> _openMessages() async {
    final api = widget.apiService;
    final findFamily = _canFindFamily;
    final signIn = widget.onSignIn;
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (pageContext) => ListenableBuilder(
                listenable: api.sessionChanges,
                builder: (_, __) => ChatScreen(
                    // A new sign-in gets a fresh inbox, not the old one's state.
                    key: ValueKey('messages-${api.pushSessionGeneration}'),
                    apiService: api,
                    onFindFamily: findFamily
                        ? () {
                            Navigator.pop(pageContext);
                            _openFamilyDiscovery();
                          }
                        : null,
                    onSignIn: signIn == null
                        ? null
                        : () {
                            Navigator.pop(pageContext);
                            signIn();
                          }))));
    // Reading a chat also reads its notices.
    if (mounted) await Future.wait([_loadUnread(), _loadUnreadNotices()]);
  }

  /// Switches to [tab]; a tab hidden in the layout opens as its own page.
  void _selectTab(AppTab tab) {
    if (!_shows(tab)) {
      _openHiddenTab(tab);
      return;
    }
    setState(() {
      // Home always opens as Home, not as an old search.
      if (tab == AppTab.home) {
        _searchController.clear();
        _homeSearchOpen = false;
        ++_searchVersion;
        _isLoading = false;
        _error = null;
      }
      _tab = tab;
      if (tab == AppTab.tree) {
        if (_treeStart != null) {
          _treeStart = null;
          _treeVisit++;
        }
        _treeId =
            _canFindFamily ? null : (_currentMyPersonId ?? _selectedPerson?.id);
      }
    });
    // It may have been answered or taken back since this was last asked.
    if (tab == AppTab.tree) unawaited(_loadNeedsCode());
    if (tab == AppTab.tree &&
        _treeId == null &&
        widget.apiService.authToken != null) {
      _loadMyPersonIdForTree();
    }
    if (tab == AppTab.home &&
        widget.apiService.authToken == null &&
        _directory.isEmpty &&
        _searchController.text.isEmpty) {
      _performSearch('');
    }
    if (tab == AppTab.tree && _treeId == null) _searchIfEmpty();
  }

  /// The names for an open search box or chooser, if not asked for yet.
  void _searchIfEmpty() {
    if (_results.isEmpty &&
        !_isLoading &&
        _searchController.text.isEmpty) {
      _performSearch('');
    }
  }

  void _openHiddenTab(AppTab tab) {
    final Widget? page = switch (tab) {
      AppTab.events => FamilyEventsScreen(
          api: widget.apiService,
          onSignIn: widget.onSignIn,
          showBackButton: true),
      AppTab.community => CommunityScreen(
          apiService: widget.apiService, onSignIn: widget.onSignIn),
      AppTab.profile => MemberAccountScreen(
          api: widget.apiService,
          onSignIn: widget.onSignIn,
          onSignOut: widget.onSignOut,
          onLanguageSelected: widget.onLanguageSelected,
          onEnablePush: widget.onEnablePush,
          onDisablePush: widget.onDisablePush,
          selectedPerson: _selectedPerson),
      // Home and the tree chooser live in this screen.
      AppTab.home || AppTab.tree => null,
    };
    if (page != null) {
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    } else if (_shows(AppTab.home)) {
      _selectTab(AppTab.home);
    }
  }

  /// The notifications button, or sign in for a visitor.
  Widget? _accountButton() {
    if (widget.apiService.authToken == null && widget.onSignIn == null) {
      return null;
    }
    return ValueListenableBuilder<int>(
        valueListenable: _badges,
        builder: (_, __, ___) => _noticesButton()!);
  }

  Widget? _noticesButton() {
    final copy = context.launchText;
    if (widget.apiService.authToken != null) {
      const badgeColor = AppTheme.sindoor;
      final current =
          _noticeSession == widget.apiService.pushSessionGeneration;
      final waiting = _unreadNotices && current;
      final count = current ? _noticeCount : null;
      final showCount = count != null && count > 0;
      Future<void> openInbox() async {
        await Navigator.push(
            context,
            MaterialPageRoute<void>(
                builder: (_) => NotificationInboxScreen(
                    apiService: widget.apiService,
                    onEnablePush: widget.onEnablePush,
                    onDisablePush: widget.onDisablePush)));
        // A chat may have been read from there.
        if (mounted) {
          await Future.wait([_loadUnread(), _loadUnreadNotices()]);
        }
      }
      if (showCount) {
        final label = copy(ne: 'सूचनाहरू', en: 'Notifications');
        final semanticsLabel = copy(
          ne: 'सूचनाहरू, ${context.bsNumber(count)} नपढिएका',
          en: 'Notifications, $count unread',
        );
        final button = IconButton(
          key: const ValueKey('appbar-notifications-button'),
          tooltip: label,
          style: roundIconStyle(context),
          onPressed: openInbox,
          icon: AppIcon(AppGlyph.bell, size: 24, color: context.colors.text),
        );
        return Semantics(
          container: true,
          label: semanticsLabel,
          button: true,
          onTap: openInbox,
          child: ExcludeSemantics(
            child: Badge(
              key: const Key('notifications-dot'),
              backgroundColor: badgeColor,
              textStyle: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(height: 1.2),
              offset: const Offset(2, -4),
              label: MediaQuery.withNoTextScaling(
                  child: Text(context.bsNumber(count))),
              child: button,
            ),
          ),
        );
      }
      return IconButton(
          tooltip: waiting
              ? copy(ne: 'नयाँ सूचनाहरू', en: 'New notifications')
              : copy(ne: 'सूचनाहरू', en: 'Notifications'),
          style: roundIconStyle(context),
          icon: Stack(clipBehavior: Clip.none, children: [
            AppIcon(AppGlyph.bell, size: 24, color: context.colors.text),
            if (waiting)
              Positioned(
                right: -1,
                top: -1,
                child: Container(
                    key: const Key('notifications-dot'),
                    width: 10,
                    height: 10,
                    decoration: const BoxDecoration(
                        color: badgeColor, shape: BoxShape.circle)),
              ),
          ]),
          onPressed: openInbox);
    }
    if (widget.onSignIn == null) return null;
    return IconButton(
        tooltip: copy(ne: 'साइन इन', en: 'Sign in'),
        style: roundIconStyle(context),
        onPressed: widget.onSignIn,
        icon: const AppIcon(AppGlyph.signIn));
  }

  /// Home's own search is showing, so its header is folded away.
  bool get _searchingHome =>
      _tab == AppTab.home &&
      (_homeSearchOpen || _searchController.text.trim().isNotEmpty);

  void _closeHomeSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() => _homeSearchOpen = false);
    _performSearch('');
  }

  Widget _homeSearchButton() {
    final copy = context.launchText;
    return IconButton(
      key: const ValueKey('home-search-button'),
      tooltip: copy(ne: 'खोज्नुहोस्', en: 'Search'),
      style: roundIconStyle(context),
      icon: AppIcon(AppGlyph.search, size: 22, color: context.colors.text),
      onPressed: () {
        setState(() => _homeSearchOpen = !_homeSearchOpen);
        if (_homeSearchOpen) {
          _searchIfEmpty();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _searchFocusNode.requestFocus();
          });
        } else {
          _searchController.clear();
          _searchFocusNode.unfocus();
          _performSearch('');
        }
      },
    );
  }

  /// The round buttons of a header: notices, then messages.
  List<Widget> _topActions() {
    final account = _accountButton();
    return [
      if (account != null) account,
      _messagesButton(),
    ];
  }

  /// Home's top-right actions: Search, Bell, Chat.
  List<Widget> _homeTopActions() => [
        _homeSearchButton(),
        ..._topActions(),
      ];

  @override
  Widget build(BuildContext context) {
    // Back returns to Home, and leaves the app only from there. On the tree it
    // first walks back through the people looked at; on Home it first closes
    // the search.
    return PopScope(
      canPop: (_tab == AppTab.home || !_shows(AppTab.home)) && !_searchingHome,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_searchingHome) return _closeHomeSearch();
        final back = _tab == AppTab.tree ? _treeBack.goBack : null;
        back == null ? _selectTab(AppTab.home) : back();
      },
      child: Scaffold(
      // The page runs behind the floating bar. Its height reaches every page
      // as bottom padding, and keeps each page's own buttons above it.
      extendBody: true,
      bottomNavigationBar: HeritageNavigation(
          selected: _tab, onSelect: _selectTab, tabs: widget.tabs),
      body: Semantics(
          sortKey: const OrdinalSortKey(0),
          explicitChildNodes: true,
          child: Builder(builder: _aboveBar)),
    ));
  }

  Widget _aboveBar(BuildContext context) {
    final media = MediaQuery.of(context);
    var page = Theme(
        data: AppTheme.tabLook(Theme.of(context)),
        child: Builder(
            builder: (context) => ColoredBox(
                color: context.colors.background, child: widget.apiService.familyPlaces.usesScope
                    ? KeyedSubtree(
                        key: ValueKey(
                            'family-view-${widget.apiService.familyPlaces.epoch}'),
                        child: _tabBody())
                    : _tabBody())))
        as Widget;
    // The drawn tree ends above the bar: nobody is left under it.
    if (_tab == AppTab.tree && _treeId != null) {
      // The room beside and under the bar is the page's colour too.
      return ColoredBox(
          color: AppTheme.tabLook(Theme.of(context))
              .extension<AppColors>()!
              .background,
          child: Padding(
              padding: EdgeInsets.only(bottom: media.padding.bottom),
              child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: true,
                  child: MediaQuery.removeViewPadding(
                      context: context, removeBottom: true, child: page))));
    }
    // A page's own round button listens to the view padding only.
    return MediaQuery(
        data: media.copyWith(
            viewPadding: media.viewPadding.copyWith(
                bottom: math.max(
                    media.viewPadding.bottom, media.padding.bottom))),
        child: page);
  }

  /// The tree view owns its app bar, so room for the Messages icon is reserved
  /// at its top right and the icon is laid over that space.
  Widget _treeWithMessages(String rootPersonId) => ReadOnlyTreeScreen(
      key: ValueKey('tree-tab-$_treeVisit'),
      startAt: _treeStart,
      rootPersonId: rootPersonId,
      apiService: widget.apiService,
      myPersonId: _currentMyPersonId,
      asTab: true,
      back: _treeBack,
      actions: [_messagesButton()]);

  final _treeBack = TreeBack();

  /// Someone found through a relative's family code: their page is closed until
  /// the trees are joined, but a link can be asked for.
  Future<void> _askForLink(
      {PersonSummary? person, bool codeAccepted = false}) async {
    final session = widget.apiService.pushSessionGeneration;
    if (_currentMyPersonId == null) await _loadMyPersonIdForTree();
    if (!mounted || session != widget.apiService.pushSessionGeneration) return;
    final query =
        person?.displayName(context.usesNepali) ?? _searchController.text;
    final status = await Navigator.push<String>(
        context,
        MaterialPageRoute<String>(
            builder: (_) => LinkRequestCreateScreen(
                api: widget.apiService,
                ownPersonId: _currentMyPersonId,
                codeAccepted: codeAccepted,
                query: query)));
    if (!mounted || session != widget.apiService.pushSessionGeneration) return;
    if (status != null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(linkRequestSentMessage(context, status))));
    }
  }

  void _openPerson(PersonSummary person) {
    setState(() => _selectedPerson = person);
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => PersonDetailScreen(
                personId: person.id,
                apiService: widget.apiService,
                viewerPersonId: _currentMyPersonId)));
  }

  /// The member's own tree, or a relative's. From Home it is the Tree tab, so
  /// the bar stays; elsewhere, and with that tab hidden, a page of its own.
  void _openTree(String? personId) {
    final id = personId ?? _selectedPerson?.id;
    if (id == null) {
      _selectTab(AppTab.tree);
      return;
    }
    final mine = _currentMyPersonId;
    // Someone with no place in the tree has the joining page on that tab.
    if (_tab == AppTab.home &&
        _shows(AppTab.tree) &&
        (mine != null || !_canFindFamily)) {
      setState(() {
        _tab = AppTab.tree;
        _treeId = mine ?? id;
        _treeStart = mine == null || id == mine ? null : id;
      });
      return;
    }
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ReadOnlyTreeScreen(
                rootPersonId: id,
                apiService: widget.apiService,
                myPersonId: mine)));
  }

  void _openCalendar() {
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                CalendarEventsScreen(apiService: widget.apiService)));
  }

  void _openFamilyDiscovery() {
    if (!_shows(AppTab.tree)) {
      _openHiddenTab(AppTab.tree);
      return;
    }
    setState(() {
      _tab = AppTab.tree;
      _treeId = null;
      _treeStart = null;
    });
    _lookForMyName();
    _loadNeedsCode();
  }

  void _claimExistingRecord(PersonSummary person) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ClaimProfileScreen(
        personId: person.id,
        photoVersion: person.photoVersion,
        personName: person.displayName(context.usesNepali),
        apiService: widget.apiService,
      ),
    ));
  }

  void _openVerification() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => MyClaimsScreen(api: widget.apiService),
    ));
  }

  Future<void> _acceptFamilyInvitation() async {
    final session = widget.apiService.pushSessionGeneration;
    final linked = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PersonInvitationScreen(
          api: widget.apiService,
          onLinked: () {
            if (mounted && widget.apiService.pushSessionGeneration == session) {
              setState(() => _familyLinkConfirmed = true);
            }
          }),
    ));
    if (linked == true &&
        mounted &&
        widget.apiService.pushSessionGeneration == session) {
      _selectTab(AppTab.profile);
    }
  }

  Widget _addThroughRelativeButton() => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: FilledButton.tonalIcon(
          key: const Key('family-search-add'),
          onPressed: _addThroughRelative,
          icon: const AppIcon(AppGlyph.addPerson),
          label: Text(
              context.launchText(
                  ne: 'आफन्तमार्फत उहाँलाई थप्नुहोस्',
                  en: 'Add them through a relative'),
              textAlign: TextAlign.center)));

  /// Somebody already in the tree is chosen, then the usual "Add relative".
  void _addThroughRelative() {
    final typed = _searchController.text.trim();
    final own = _currentMyPersonId;
    final api = widget.apiService;
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (page) => ChoosePersonScreen(
                api: api,
                title: page.launchText(ne: 'नातेदार थप्नुहोस्', en: 'Add relative'),
                question: page.launchText(
                    ne: '“$typed” कसका नातेदार हुनुहुन्छ? वंशवृक्षमा भएका ती व्यक्तिलाई छान्नुहोस्।',
                    en: 'Whose relative is “$typed”? Choose that person, who is already in the tree.'),
                onChosen: (chooser, person) => showAddRelative(chooser,
                    api: api,
                    personId: person.id,
                    personName: person.displayName(chooser.usesNepali),
                    isMe: person.id == own,
                    newName: typed))));
  }

  /// Kept by the server as one request; sending again changes it.
  Widget _askToBeAddedButton() => OutlinedButton.icon(
      key: const Key('family-search-ask'),
      onPressed: () => Navigator.push(
          context,
          MaterialPageRoute<bool>(
              builder: (_) => AskToBeAddedScreen(api: widget.apiService))),
      icon: const AppIcon(AppGlyph.addPerson),
      label: Text(context.launchText(
          ne: 'म सूचीमा छैन, थपिदिनुहोस्',
          en: 'I am not listed: ask to be added')));

  /// For somebody whose relative does not answer.
  Future<void> _useCodeInstead() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (page) => Scaffold(
            appBar: AppBar(),
            body: SafeArea(
                child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: FamilyCodeBox(
                        api: widget.apiService,
                        onRedeemed: () => Navigator.pop(page)))))));
    if (!mounted) return;
    await _loadNeedsCode();
    if (mounted) await _performSearch(_searchController.text);
  }

  void _openWaiting() => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => WaitingScreen(api: widget.apiService)));

  /// Large text needs the whole width for a name.
  bool get _roomy => MediaQuery.textScalerOf(context).scale(1) >= 1.4;

  Widget _photo(PersonSummary person) => PersonAvatar(
      api: widget.apiService,
      personId: person.id,
      photoVersion: person.photoVersion,
      name: person.displayName(context.usesNepali),
      deceased: person.livingStatus == LivingStatus.deceased,
      decorative: true);

  Widget _tabBody() {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    if (_tab == AppTab.events) {
      return FamilyEventsScreen(
          key:
              ValueKey('events-tab-${widget.apiService.pushSessionGeneration}'),
          api: widget.apiService,
          messagesAction: _messagesButton(),
          onSignIn: widget.onSignIn);
    }
    if (_tab == AppTab.community) {
      return CommunityScreen(
        apiService: widget.apiService,
        onFindFamily: _canFindFamily ? _openFamilyDiscovery : null,
        onSignIn: widget.onSignIn,
        messagesAction: _messagesButton(),
      );
    }
    if (_tab == AppTab.profile) {
      return MemberAccountScreen(
          api: widget.apiService,
          onSignIn: widget.onSignIn,
          onSignOut: widget.onSignOut,
          onLanguageSelected: widget.onLanguageSelected,
          onEnablePush: widget.onEnablePush,
          onDisablePush: widget.onDisablePush,
          noticesAction: _accountButton(),
          selectedPerson: _selectedPerson);
    }
    if (_tab == AppTab.tree && _treeId != null) {
      return _treeWithMessages(_treeId!);
    }
    final discovery = _tab == AppTab.tree && _canFindFamily;
    final hasQuery = _searchController.text.trim().isNotEmpty;
    final home = _tab == AppTab.home;
    final searching =
        hasQuery || (home && _homeSearchOpen) || (_tab == AppTab.tree && !discovery);
    final searchField = TextField(
        key: const Key('family-search-query'),
        controller: _searchController,
        focusNode: _searchFocusNode,
        onChanged: _performSearch,
        decoration: InputDecoration(
            // Large letters: the whole hint, and no room kept once typing.
            hintMaxLines: 3,
            maintainHintSize: false,
            hintText: context.launchText(
                ne: 'परिवारका सदस्य खोज्नुहोस्…', en: 'Search family members…'),
            prefixIcon: const AppIcon(AppGlyph.search, size: 20),
            suffixIcon: _searchController.text.isEmpty && !(home && _homeSearchOpen)
                ? null
                : IconButton(
                    tooltip: context.launchText(
                        ne: 'खोज मेट्नुहोस्', en: 'Clear search'),
                    icon: const AppIcon(AppGlyph.close, size: 20),
                    onPressed: () {
                      _searchController.clear();
                      _searchFocusNode.unfocus();
                      if (home) setState(() => _homeSearchOpen = false);
                      _performSearch('');
                    })));
    final searchResultWidgets = <Widget>[
      if (discovery && !hasQuery && _needsCode != true)
        HeritageEmpty(
            icon: AppGlyph.personSearch,
            message: context.launchText(
                ne: 'नेपाली वा अङ्ग्रेजीमा नाम लेख्नुहोस्।',
                en: 'Enter a name in Nepali or English.')),
      if (searching && _isLoading)
        Semantics(
            liveRegion: true,
            label: context.launchText(
                ne: 'खोज हुँदैछ', en: 'Searching the family tree'),
            child: const LoadingRows(count: 2)),
      // Home has its own line for a lost signal.
      if (_error != null && (!home || searching))
        HeritageEmpty(
            icon: AppGlyph.offline,
            message: context.launchText(
                ne: 'खोज अहिले उपलब्ध छैन।',
                en: 'Search is temporarily unavailable.'),
            action: TextButton(style: context.redWords, 
                onPressed: () => _performSearch(_searchController.text),
                child: Text(context.launchText(
                    ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry search')))),
      if (searching && !_isLoading && _error == null) ...[
        // The top of the page has said why.
        if (_results.isEmpty && discovery && _needsCode == true)
          HeritageEmpty(
              message: context.launchText(
                  ne: 'अहिले देखाउने कोही छैन।', en: 'Nobody to show yet.'))
        else if (_results.isEmpty)
          HeritageEmpty(
              message: context.launchText(
                  ne: 'मिल्दो नाम भेटिएन। अर्को हिज्जे वा आफन्तको नाम प्रयोग गर्नुहोस्।',
                  en: 'No matching records. Try another spelling or a relative’s name.'),
              action: discovery
                  ? Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _askToBeAddedButton())
                  : widget.apiService.authToken != null && !_canFindFamily
                      ? Column(children: [
                          if (hasQuery && _currentMyPersonId != null)
                            _addThroughRelativeButton(),
                          FamilyCodeButton(
                              api: widget.apiService,
                              onRedeemed: () =>
                                  _askForLink(codeAccepted: true)),
                        ])
                      : null),
        // Several matches and none of them is them.
        if (discovery && _results.isNotEmpty && _needsCode != true)
          Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _askToBeAddedButton()),
        ..._results.map((person) => SoftCard(
              key: ValueKey('people-result-${person.id}'),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      selected: _selectedPerson?.id == person.id,
                      onTap: () {
                        if (person.askOnly) {
                          _askForLink(person: person);
                        } else if (_tab == AppTab.tree && !discovery) {
                          setState(() {
                            _selectedPerson = person;
                            _treeId = person.id;
                            _treeStart = null;
                          });
                        } else {
                          person.nameOnly
                              ? _openTree(person.id)
                              : _openPerson(person);
                        }
                      },
                      // With large text the photo stands above the name, which
                      // then has the whole width.
                      leading: _roomy ? null : _photo(person),
                      title: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_roomy) ...[
                            _photo(person),
                            const SizedBox(height: 8),
                          ],
                          MergeSemantics(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(person.displayName(usesNepali),
                                    style: Theme.of(context).textTheme.titleMedium),
                                if (person.childOf?.displayName(usesNepali) case final parent? when parent.trim().isNotEmpty)
                                  Text(copy(ne: '$parentको सन्तान', en: 'Child of $parent'),
                                      style: Theme.of(context).textTheme.bodySmall),
                              ],
                            ),
                          ),
                        ],
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (person.fromConnectedFamily)
                            Text(
                              copy(
                                ne: 'जोडिएको परिवारबाट',
                                en: 'From a connected family',
                              ),
                              key: ValueKey('search-connected-${person.id}'),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: context.colors.muted),
                            )
                          else if (_relations[person.id] case final relation?)
                            RelationLine(
                              key: ValueKey('search-relation-${person.id}'),
                              summary: relation,
                              gender: person.gender,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: context.colors.muted,
                                    fontWeight: FontWeight.w500,
                                  ),
                            ),
                          if ([
                                if (person.branchDisplayName(usesNepali)
                                    case final branch?)
                                  branch,
                                if (person.generation case final generation?)
                                  copy(
                                      ne: 'पुस्ता ${context.bsNumber(generation)}',
                                      en: 'Generation $generation'),
                                if (person.livingStatus ==
                                    LivingStatus.deceased)
                                  copy(ne: 'दिवंगत', en: 'Deceased'),
                              ]
                              case final meta when meta.isNotEmpty)
                            Text(meta.join(' · '),
                                style:
                                    Theme.of(context).textTheme.bodySmall),
                        ],
                      ),
                      trailing: discovery || person.askOnly
                          ? const AppIcon(AppGlyph.next, size: 18)
                          : _roomy
                              ? null
                              // The name opens the person, this opens the tree
                              // with them in the middle.
                              : IconButton(
                                  key: ValueKey('search-tree-${person.id}'),
                                  tooltip: copy(
                                      ne: 'वंशवृक्षमा हेर्नुहोस्',
                                      en: 'Show in the tree'),
                                  icon: const AppIcon(AppGlyph.tree, size: 22),
                                  onPressed: () => _openTree(person.id)),
                    ),
                    if (_roomy && !discovery && !person.askOnly)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          key: ValueKey('search-tree-${person.id}'),
                          style: TextButton.styleFrom(foregroundColor: context.colors.accent, minimumSize: const Size(48, 48)),
                          onPressed: () => _openTree(person.id),
                          icon: const AppIcon(AppGlyph.tree, size: 22),
                          label: Text(copy(ne: 'वंशवृक्षमा हेर्नुहोस्', en: 'Show in the tree')),
                        ),
                      ),
                    if (discovery &&
                        !person.fromConnectedFamily &&
                        person.livingStatus == LivingStatus.living &&
                        !person.isClaimed &&
                        !person.isArchived &&
                        !person.isMinorProtected)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: OutlinedButton.icon(
                          onPressed: () => _claimExistingRecord(person),
                          icon: const AppIcon(AppGlyph.idCard),
                          label: Text(context.launchText(
                              ne: 'यो मेरो अभिलेख हो',
                              en: 'This is my record')),
                        ),
                      ),
                    // Joined already: no button to claim it, so say what to do.
                    if (discovery &&
                        !person.fromConnectedFamily &&
                        person.livingStatus == LivingStatus.living &&
                        person.isClaimed)
                      Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(style: context.redWords, 
                              key: ValueKey('search-taken-${person.id}'),
                              onPressed: () => showOldAccountHelp(context,
                                  api: widget.apiService,
                                  onSignOut: widget.onSignOut,
                                  recordTaken: true),
                              child: Text(copy(
                                  ne: 'यो तपाईं हुनुहुन्छ?', en: 'Is this you?')))),
                  ]),
            )),
      ],
    ];
    if (home) {
      return HomeDashboard(
        now: widget.now,
          key: const ValueKey('home-dashboard'),
          api: widget.apiService,
          directory: _directory,
          useSliverList: true,
          onPerson: _openPerson,
          onTree: _openTree,
          onCalendar: _openCalendar,
          onEvents: () => _selectTab(AppTab.events),
          onCommunity: () => _selectTab(AppTab.community),
          onProfile: () => _selectTab(AppTab.profile),
          searchField: searchField,
          searching: searching,
          searchResultWidgets: searchResultWidgets,
          headerActions: _homeTopActions(),
          onSignIn: widget.onSignIn,
          onFindFamily: _canFindFamily ? _openFamilyDiscovery : null,
          onViewVerification: _openVerification,
          onSignOut: widget.onSignOut,
          onEnableAlerts: widget.onEnablePush,
          onMyPersonId: (id) => setState(() {
                _myPersonSession =
                    widget.apiService.pushSessionGeneration;
                _myPersonId = id;
              }),
          onNotices: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => OfficialNoticesScreen(
                      apiService: widget.apiService))),
          onCulture: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => CulturalContentScreen(
                      apiService: widget.apiService))));
    }
    return StatusShade(
        child: Builder(builder: (below) => ListView(
        padding: pageInsets(below, EdgeInsets.zero),
        children: [
          PageHeader(
              leading: Navigator.maybeOf(below)?.canPop() == true
                  ? const HeaderBack()
                  : null,
              actions: _topActions(),
              child: PageTitle(copy(ne: 'वंशवृक्ष', en: 'Family tree'),
                  showLogo: Navigator.maybeOf(below)?.canPop() != true)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (discovery) ...[
            HeritageHeading(
              context.launchText(ne: 'परिवार खोज्नुहोस्', en: 'Find my family'),
              icon: AppGlyph.tree,
              subtitle: _asked != null
                  ? context.launchText(
                      ne: 'हामीले ${_asked!.inviter(true)}लाई सोध्यौं। उहाँले हो भनेपछि तपाईंको परिवार यहाँ खुल्छ।',
                      en: 'We asked ${_asked!.inviter(false)}. Once they say yes, your family opens here.')
                  : switch (_needsCode) {
                null => null,
                true => NoFamilyYet.why(context),
                false => context.launchText(
                    ne: 'आफ्नो नाम खोज्नुहोस्। भेटिएपछि "यो म हुँ" भन्नुहोस्। परिवारले पक्का गरेपछि तपाईं जोडिनुहुन्छ।',
                    en: 'Search for your name. When you find yourself, say “this is me”. You join once your family confirms it.',
                  ),
              },
            ),
            if (_codeAccepted)
              Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(
                      liveRegion: true,
                      child: Text(context.launchText(
                          ne: 'पारिवारिक कोड मिल्यो।',
                          en: 'Family code accepted.')))),
            if (_needsCode == true && _asked == null)
              Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: NoFamilyYet(
                      api: widget.apiService,
                      onCodeAccepted: () {
                        setState(() => _codeAccepted = true);
                        _loadNeedsCode();
                        _performSearch(_searchController.text);
                      },
                      onAddMe: () => Navigator.push(
                          context,
                          MaterialPageRoute<bool>(
                              builder: (_) => AskToBeAddedScreen(
                                  api: widget.apiService))))),
            if (_asked == null)
              WhenCodeWaits(
                api: widget.apiService,
                child: OutlinedButton.icon(
                  key: const Key('family-search-invitation'),
                  onPressed: _acceptFamilyInvitation,
                  icon: const AppIcon(AppGlyph.link),
                  label: Text(context.launchText(
                      ne: 'व्यवस्थापकको कोड प्रयोग गर्नुहोस्',
                      en: 'Use the admin’s code')),
                )),
            TextButton(style: context.redWords, 
              onPressed: _openWaiting,
              child: Text(context.launchText(
                  ne: 'मेरो अनुरोध हेर्नुहोस्', en: 'Check my request')),
            ),
            if (_asked != null)
              TextButton(
                key: const Key('family-search-use-code'),
                style: TextButton.styleFrom(
                    foregroundColor: context.colors.muted),
                onPressed: _useCodeInstead,
                child: Text(
                    context.launchText(
                        ne: 'बरु पारिवारिक कोड प्रयोग गर्नुहोस्',
                        en: 'Use a family code instead'),
                    textAlign: TextAlign.center),
              ),
            const SizedBox(height: 8),
          ],
          if (_tab == AppTab.tree && !_canFindFamily)
            HeritageHeading(
                context.launchText(
                    ne: 'आफ्नो वंशवृक्ष हेर्नुहोस्',
                    en: 'Explore your family tree'),
                subtitle: context.launchText(
                    ne: 'वंशवृक्ष हेर्न व्यक्ति छान्नुहोस्।',
                    en: 'Choose a person to start.'),
                icon: AppGlyph.tree),
          if (!discovery || _asked == null) ...[
            searchField,
            const SizedBox(height: 16),
            ...searchResultWidgets,
          ],
            ]),
          ),
        ])));
  }
}
