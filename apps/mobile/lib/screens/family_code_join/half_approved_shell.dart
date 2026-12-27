import 'dart:async';

import 'package:flutter/material.dart';

import '../../config/app_layout.dart';
import '../../localization/launch_copy.dart';
import '../../services/family_code_join.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_logo.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import '../new_family/family_page_parts.dart';
import 'family_code_chat_screen.dart';
import 'family_code_tree_view.dart';

/// Page 5 (`code-5-waiting.png`): The half-approved app shell with all 5 tabs
/// (Home, Events, Tree, Community, Profile) strictly read-only to what the
/// server allows, slim waiting banner at the top, auto-check for approval /
/// decline (open, resume, push, slow poll), and full local data clearing on
/// decline / end / withdraw.
class HalfApprovedShell extends StatefulWidget {
  const HalfApprovedShell({
    super.key,
    required this.api,
    required this.initialRequest,
    required this.onApproved,
    required this.onEnded,
    required this.onSignOut,
    this.onLanguageSelected,
    this.initialTab = AppTab.tree,
    this.initialTree,
    this.initialPosts,
    this.initialEvents,
    this.pollInterval = const Duration(seconds: 60),
    this.enablePolling = true,
  });

  final GenealogyApiService api;
  final FamilyCodeJoinRequest initialRequest;

  /// Called after the user taps "Open the app" on the warm approval page.
  final VoidCallback onApproved;

  /// Called after local copies are wiped and the user taps to leave the ended page.
  final ValueChanged<FamilyCodeJoinStatus> onEnded;

  final Future<void> Function() onSignOut;
  final ValueChanged<Locale>? onLanguageSelected;
  final AppTab initialTab;
  final FamilyCodeNamesTree? initialTree;
  final List<FamilyCodeJoinFeedPost>? initialPosts;
  final List<FamilyCodeJoinEvent>? initialEvents;
  final Duration pollInterval;
  final bool enablePolling;

  @override
  State<HalfApprovedShell> createState() => _HalfApprovedShellState();
}

class _HalfApprovedShellState extends State<HalfApprovedShell>
    with WidgetsBindingObserver {
  late final int _session;
  late FamilyCodeJoinRequest _request;
  late AppTab _tab;

  FamilyCodeNamesTree? _tree;
  List<FamilyCodeJoinFeedPost> _posts = const [];
  List<FamilyCodeJoinEvent> _events = const [];

  bool _loadingTree = true;
  bool _loadingFeed = true;
  bool _loadingEvents = true;
  bool _busy = false;
  bool _clearedForEnd = false;
  bool _remindedToday = false;
  Timer? _pollTimer;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session = widget.api.pushSessionGeneration;
    _request = widget.initialRequest;
    _tab = widget.initialTab;
    familyCodeJoinStatusPulse.addListener(_checkStatus);

    if (widget.initialTree != null) {
      _tree = widget.initialTree;
      _loadingTree = false;
    } else {
      _loadTree();
    }
    if (widget.initialPosts != null) {
      _posts = widget.initialPosts!;
      _loadingFeed = false;
    } else {
      _loadFeed();
    }
    if (widget.initialEvents != null) {
      _events = widget.initialEvents!;
      _loadingEvents = false;
    } else {
      _loadEvents();
    }

    if (_request.status.isEnded) {
      _wipeLocalCopies();
    } else if (_request.status.isWaiting) {
      _checkStatus();
      if (widget.enablePolling) {
        _pollTimer = Timer.periodic(widget.pollInterval, (_) => _checkStatus());
      }
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    familyCodeJoinStatusPulse.removeListener(_checkStatus);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkStatus();
    }
  }

  Future<void> _wipeLocalCopies() async {
    if (_clearedForEnd) return;
    _clearedForEnd = true;
    _pollTimer?.cancel();
    await widget.api.clearLocalFamilyData();
    if (!_current) return;
    setState(() {
      _tree = null;
      _posts = const [];
      _events = const [];
    });
  }

  Future<void> _checkStatus() async {
    if (!_current || _request.status.isEnded) return;
    try {
      final items = await loadMyFamilyCodeJoinRequests(widget.api);
      if (!_current) return;
      final latest = items.where((r) => r.id == _request.id).firstOrNull;
      if (latest == null) return;
      if (latest.status != _request.status) {
        setState(() => _request = latest);
        if (latest.status.isApproved) {
          _pollTimer?.cancel();
        } else if (latest.status.isEnded) {
          await _wipeLocalCopies();
        }
      }
    } catch (_) {
      // Weak signal keeps the current calm view; the next return or poll retries.
    }
  }

  Future<void> _loadTree() async {
    if (!_current) return;
    try {
      final tree = await loadFamilyCodeTree(
        widget.api,
        familyId: _request.familyId,
      );
      if (!_current) return;
      setState(() {
        _tree = tree;
        _loadingTree = false;
      });
    } catch (_) {
      if (!_current) return;
      setState(() => _loadingTree = false);
    }
  }

  Future<void> _loadFeed() async {
    if (!_current) return;
    try {
      final res = await loadFamilyCodeJoinFeed(widget.api, _request.id);
      if (!_current) return;
      setState(() {
        _posts = res.items;
        _loadingFeed = false;
      });
    } catch (_) {
      if (!_current) return;
      setState(() => _loadingFeed = false);
    }
  }

  Future<void> _loadEvents() async {
    if (!_current) return;
    try {
      final events = await loadFamilyCodeJoinEvents(widget.api, _request.id);
      if (!_current) return;
      setState(() {
        _events = events;
        _loadingEvents = false;
      });
    } catch (_) {
      if (!_current) return;
      setState(() => _loadingEvents = false);
    }
  }

  Future<void> _remind() async {
    if (_busy || !_current) return;
    final copy = context.launchText;
    setState(() => _busy = true);
    try {
      await remindFamilyCodeJoinAdmin(widget.api, _request.id);
      if (!_current || !mounted) return;
      setState(() {
        _busy = false;
        _remindedToday = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            copy(
              ne: 'व्यवस्थापकलाई सम्झना पठाइयो।',
              en: 'We reminded an admin for you.',
            ),
          ),
        ),
      );
    } catch (error) {
      if (!_current || !mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            familyCodeJoinErrorText(error, nepali: context.usesNepali),
          ),
        ),
      );
    }
  }

  Future<void> _writeAdmin() async {
    if (!_current) return;
    await openAdminChatThreads(
      context,
      api: widget.api,
      requestId: _request.id,
    );
  }

  Future<void> _withdraw() async {
    if (_busy || !_current) return;
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          copy(
            ne: 'अनुरोध फिर्ता लिने?',
            en: 'Withdraw your request?',
          ),
        ),
        content: Text(
          copy(
            ne: 'फिर्ता लिएपछि यो परिवारको विवरण तपाईंको फोनबाट हट्छ।',
            en: 'If you withdraw, this family’s tree and news are removed from your phone.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy(ne: 'यहीँ राख्नुहोस्', en: 'Keep waiting')),
          ),
          FilledButton(
            key: const Key('fcjoin-withdraw-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Withdraw')),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current) return;
    setState(() => _busy = true);
    try {
      final updated =
          await withdrawFamilyCodeJoinRequest(widget.api, _request.id);
      if (!_current) return;
      setState(() {
        _busy = false;
        _request = updated;
      });
      await _wipeLocalCopies();
    } catch (error) {
      if (!_current || !mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            familyCodeJoinErrorText(error, nepali: context.usesNepali),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_request.status.isApproved) {
      return _ApprovedOutcomeScreen(
        request: _request,
        onContinue: widget.onApproved,
      );
    }
    if (_request.status.isEnded) {
      return _EndedOutcomeScreen(
        status: _request.status,
        familyName: _request.familyName(nepali: context.usesNepali),
        onNext: () => widget.onEnded(_request.status),
      );
    }

    return Scaffold(
      extendBody: true,
      bottomNavigationBar: HeritageNavigation(
        selected: _tab,
        onSelect: (tab) => setState(() => _tab = tab),
      ),
      body: Theme(
        data: AppTheme.tabLook(Theme.of(context)),
        child: Builder(
          builder: (context) => ColoredBox(
            color: context.colors.background,
            child: switch (_tab) {
              AppTab.home => _buildHome(context),
              AppTab.events => _buildEvents(context),
              AppTab.tree => _buildTree(context),
              AppTab.community => _buildCommunity(context),
              AppTab.profile => _buildProfile(context),
            },
          ),
        ),
      ),
    );
  }

  Widget _waitingBanner(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('fcjoin-waiting-banner'),
        width: double.infinity,
        color: colors.marigoldSoft,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text(
          context.launchText(
            ne: 'व्यवस्थापकको स्वीकृति पर्खँदै। अहिले हेर्न सक्नुहुन्छ।',
            en: 'Waiting for an admin. You can look around for now.',
          ),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: colors.marigoldInk,
              ),
        ),
      ),
    );
  }

  Widget _buildTree(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final famName = _tree?.familyName(nepali: nepali) ??
        _request.familyName(nepali: nepali);
    final count = _tree?.peopleCount ?? 0;
    final countText = localDigits('$count', nepali: nepali);
    final first = _request.requesterFirstName(nepali: nepali);
    final full = _request.requesterDisplayName(nepali: nepali);

    return Column(
      children: [
        PageHeader(
          compact: true,
          child: PageTitle(
            copy(ne: 'वंशवृक्ष', en: 'Family tree'),
            subtitle: count > 0
                ? copy(
                    ne: '$famName · $countText जना',
                    en: '$famName · $countText people',
                  )
                : famName,
            compact: true,
          ),
        ),
        _waitingBanner(context),
        Expanded(
          child: _loadingTree
              ? const Padding(
                  padding: EdgeInsets.all(20),
                  child: FamilyLoadingBody(cardCount: 2),
                )
              : FamilyCodeNamesTreeView(
                  nodes: _tree?.nodes ?? const [],
                  highlightWaitingId: _request.id,
                  bottomPadding: 20,
                  onNodeTap: (node) {
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(
                            node.state == FamilyCodeTreeNodeState.closedBranch
                                ? copy(
                                    ne: 'यो निजी शाखा हो।',
                                    en: 'This branch is private.',
                                  )
                                : node.name,
                          ),
                        ),
                      );
                  },
                ),
        ),
        DecoratedBox(
          key: const Key('fcjoin-waiting-sheet'),
          decoration: BoxDecoration(
            color: colors.sheet,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            boxShadow: [
              BoxShadow(
                color: colors.shadow.withValues(alpha: 0.14),
                blurRadius: 24,
                offset: const Offset(0, -6),
              ),
            ],
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              18,
              20,
              18 + 72 + MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    FamilyCodeFaceCircle(
                      name: full,
                      toneKey: _request.id,
                      size: 52,
                      waiting: true,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            copy(
                              ne: 'तपाईं वृक्षमा हुनुहुन्छ, $first',
                              en: 'You are in the tree, $first',
                            ),
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            copy(
                              ne: 'व्यवस्थापकले ‘हो’ भनेपछि थोप्ले धर्को सिधा बन्छ।',
                              en: 'The dotted line becomes solid when an admin says yes.',
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                FamilySecondaryButton(
                  buttonKey: const Key('fcjoin-remind'),
                  background: colors.softPeach.withValues(alpha: 0.65),
                  label: _remindedToday
                      ? copy(
                          ne: 'आज सम्झना पठाइयो',
                          en: 'Admin reminded today',
                        )
                      : copy(
                          ne: 'व्यवस्थापकलाई सम्झाउनुहोस्',
                          en: 'Remind the admin',
                        ),
                  onPressed: _busy || _remindedToday ? null : _remind,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHome(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final first = _request.requesterFirstName(nepali: nepali);
    final full = _request.requesterDisplayName(nepali: nepali);

    return Column(
      children: [
        PageHeader(
          compact: true,
          child: PageTitle(
            _request.familyName(nepali: nepali),
            showLogo: true,
            compact: true,
          ),
        ),
        _waitingBanner(context),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              await Future.wait([
                _checkStatus(),
                _loadFeed(),
                _loadEvents(),
              ]);
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 110),
              children: [
                SoftCard(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            FamilyCodeFaceCircle(
                              name: full,
                              toneKey: _request.id,
                              size: 52,
                              waiting: true,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    copy(
                                      ne: 'नमस्ते $first, तपाईंको अनुरोध पठाइयो',
                                      en: 'Hello $first, your request is waiting',
                                    ),
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    copy(
                                      ne: 'व्यवस्थापकले ‘हो’ भनेपछि सबै सुविधा खुल्छन्।',
                                      en: 'Once an admin says yes, everything opens up.',
                                    ),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        FamilySecondaryButton(
                          buttonKey: const Key('fcjoin-home-remind'),
                          background: colors.softPeach.withValues(alpha: 0.65),
                          label: _remindedToday
                              ? copy(
                                  ne: 'आज सम्झना पठाइयो',
                                  en: 'Admin reminded today',
                                )
                              : copy(
                                  ne: 'व्यवस्थापकलाई सम्झाउनुहोस्',
                                  en: 'Remind the admin',
                                ),
                          onPressed: _busy || _remindedToday ? null : _remind,
                        ),
                        const SizedBox(height: 8),
                        FamilySecondaryButton(
                          buttonKey: const Key('fcjoin-write-admin'),
                          label: copy(
                            ne: 'व्यवस्थापकलाई लेख्नुहोस्',
                            en: 'Write to an admin',
                          ),
                          onPressed: _busy ? null : _writeAdmin,
                        ),
                        const SizedBox(height: 4),
                        FamilyTertiaryButton(
                          buttonKey: const Key('fcjoin-withdraw'),
                          foreground: colors.accent,
                          label: copy(
                            ne: 'अनुरोध फिर्ता लिनुहोस्',
                            en: 'Withdraw request',
                          ),
                          onPressed: _busy ? null : _withdraw,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  copy(ne: 'परिवारका पछिल्ला पोस्ट', en: 'Recent family posts'),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (_loadingFeed)
                  const FamilyLoadingBody(cardCount: 1)
                else if (_posts.isEmpty)
                  SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        copy(
                          ne: 'अहिले कुनै पोस्ट छैन।',
                          en: 'No posts to read right now.',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  )
                else
                  for (final post in _posts.take(3))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _ReadOnlyPostCard(post: post),
                    ),
                const SizedBox(height: 12),
                Text(
                  copy(ne: 'आगामी कार्यक्रमहरू', en: 'Upcoming events'),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (_loadingEvents)
                  const FamilyLoadingBody(cardCount: 1)
                else if (_events.isEmpty)
                  SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        copy(
                          ne: 'अहिले कुनै आगामी कार्यक्रम छैन।',
                          en: 'No upcoming events right now.',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  )
                else
                  for (final event in _events.take(3))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _ReadOnlyEventCard(event: event),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEvents(BuildContext context) {
    final copy = context.launchText;
    return Column(
      children: [
        PageHeader(
          compact: true,
          child: PageTitle(
            copy(ne: 'कार्यक्रम', en: 'Events'),
            compact: true,
          ),
        ),
        _waitingBanner(context),
        Expanded(
          child: _loadingEvents
              ? const Padding(
                  padding: EdgeInsets.all(20),
                  child: FamilyLoadingBody(cardCount: 2),
                )
              : _events.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          copy(
                            ne: 'अहिले कुनै आगामी कार्यक्रम छैन।',
                            en: 'No upcoming events right now.',
                          ),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 110),
                      itemCount: _events.length,
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _ReadOnlyEventCard(event: _events[index]),
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildCommunity(BuildContext context) {
    final copy = context.launchText;
    return Column(
      children: [
        PageHeader(
          compact: true,
          child: PageTitle(
            copy(ne: 'समुदाय', en: 'Community'),
            compact: true,
          ),
        ),
        _waitingBanner(context),
        Expanded(
          child: _loadingFeed
              ? const Padding(
                  padding: EdgeInsets.all(20),
                  child: FamilyLoadingBody(cardCount: 2),
                )
              : _posts.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          copy(
                            ne: 'अहिले कुनै पोस्ट छैन।',
                            en: 'No posts to read right now.',
                          ),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 110),
                      itemCount: _posts.length,
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _ReadOnlyPostCard(post: _posts[index]),
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildProfile(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final full = _request.requesterDisplayName(nepali: nepali);

    return Column(
      children: [
        PageHeader(
          compact: true,
          child: PageTitle(
            copy(ne: 'प्रोफाइल', en: 'Profile'),
            compact: true,
          ),
        ),
        _waitingBanner(context),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 110),
            children: [
              SoftCard(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      FamilyCodeFaceCircle(
                        name: full,
                        toneKey: _request.id,
                        size: 56,
                        waiting: true,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(full, style: theme.textTheme.titleLarge),
                            const SizedBox(height: 2),
                            Text(
                              copy(
                                ne: '${_request.familyName(nepali: nepali)} · स्वीकृतिको प्रतीक्षामा',
                                en: '${_request.familyName(nepali: nepali)} · waiting for approval',
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (widget.onLanguageSelected != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: FamilySecondaryButton(
                    icon: const Icon(Icons.language, size: 20),
                    label: copy(ne: 'English मा हेर्नुहोस्', en: 'नेपालीमा हेर्नुहोस्'),
                    onPressed: () =>
                        widget.onLanguageSelected!(Locale(nepali ? 'en' : 'ne')),
                  ),
                ),
              FamilySecondaryButton(
                buttonKey: const Key('fcjoin-profile-write-admin'),
                label: copy(
                  ne: 'व्यवस्थापकलाई लेख्नुहोस्',
                  en: 'Write to an admin',
                ),
                onPressed: _busy ? null : _writeAdmin,
              ),
              const SizedBox(height: 10),
              FamilySecondaryButton(
                buttonKey: const Key('fcjoin-profile-withdraw'),
                foreground: colors.accent,
                label: copy(
                  ne: 'अनुरोध फिर्ता लिनुहोस्',
                  en: 'Withdraw request',
                ),
                onPressed: _busy ? null : _withdraw,
              ),
              const SizedBox(height: 10),
              FamilyTertiaryButton(
                buttonKey: const Key('fcjoin-profile-signout'),
                label: copy(ne: 'साइन आउट', en: 'Sign out'),
                onPressed: widget.onSignOut,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ReadOnlyPostCard extends StatelessWidget {
  const _ReadOnlyPostCard({required this.post});
  final FamilyCodeJoinFeedPost post;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final time = friendlyRelative(post.createdAt, nepali: context.usesNepali);
    return SoftCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (post.title.trim().isNotEmpty) ...[
              Text(post.title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
            ],
            Text(post.content, style: theme.textTheme.bodyMedium),
            if (time.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                time,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReadOnlyEventCard extends StatelessWidget {
  const _ReadOnlyEventCard({required this.event});
  final FamilyCodeJoinEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final when = [
      if (event.dateBs != null && event.dateBs!.isNotEmpty) event.dateBs!,
      if (event.location != null && event.location!.isNotEmpty) event.location!,
    ].join(' · ');
    return SoftCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(event.title, style: theme.textTheme.titleMedium),
            if (when.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(when, style: theme.textTheme.bodySmall),
            ],
            if (event.description != null &&
                event.description!.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(event.description!, style: theme.textTheme.bodyMedium),
            ],
          ],
        ),
      ),
    );
  }
}

class _ApprovedOutcomeScreen extends StatelessWidget {
  const _ApprovedOutcomeScreen({
    required this.request,
    required this.onContinue,
  });

  final FamilyCodeJoinRequest request;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final first = request.requesterFirstName(nepali: nepali);
    final fam = request.familyName(nepali: nepali);
    final theme = Theme.of(context);

    return Scaffold(
      key: const Key('fcjoin-approved-page'),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: AppLogo(size: 64)),
              const SizedBox(height: 22),
              Text(
                copy(
                  ne: 'स्वागत छ, $first!',
                  en: 'Welcome, $first!',
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: 10),
              Text(
                copy(
                  ne: 'अब तपाईं $famको पूर्ण सदस्य हुनुहुन्छ।',
                  en: 'You are now a full member of $fam.',
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: context.colors.muted,
                ),
              ),
              const SizedBox(height: 28),
              FamilyPrimaryButton(
                buttonKey: const Key('fcjoin-open-full-app'),
                label: copy(ne: 'एप खोल्नुहोस्', en: 'Open the app'),
                onPressed: onContinue,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EndedOutcomeScreen extends StatelessWidget {
  const _EndedOutcomeScreen({
    required this.status,
    required this.familyName,
    required this.onNext,
  });

  final FamilyCodeJoinStatus status;
  final String familyName;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final (title, body) = switch (status) {
      FamilyCodeJoinStatus.withdrawn => (
          copy(ne: 'अनुरोध फिर्ता लिइयो', en: 'Request withdrawn'),
          copy(
            ne: 'तपाईंको अनुरोध फिर्ता लिइयो। अर्को पारिवारिक कोड छ भने फेरि प्रयोग गर्न सक्नुहुन्छ।',
            en: 'Your request has been withdrawn. You can enter a new family code anytime.',
          ),
        ),
      FamilyCodeJoinStatus.endedCodeRevoked => (
          copy(ne: 'यो कोड बन्द गरियो', en: 'This code was turned off'),
          copy(
            ne: 'परिवारले यो कोड बन्द गर्नुभयो। आफन्तसँग नयाँ कोड माग्न सक्नुहुन्छ।',
            en: 'The family turned this code off. Ask a relative for a new code if you still need to join.',
          ),
        ),
      FamilyCodeJoinStatus.endedPlaceTaken => (
          copy(ne: 'यो ठाउँ पहिले नै लिइयो', en: 'This place is already taken'),
          copy(
            ne: 'अरू कोही यही नाममा जोडिसक्नुभएको छ। अर्को कोड लिएर वा आफूलाई थपेर फेरि प्रयास गर्नुहोस्।',
            en: 'Someone else has already joined in this place. You can ask for a new code or add yourself instead.',
          ),
        ),
      _ => (
          copy(ne: 'यो अनुरोध स्वीकृत भएन', en: 'Request not approved'),
          copy(
            ne: 'व्यवस्थापकले $familyNameमा यो अनुरोध स्वीकृत गर्नुभएन। सही कोड छ भने फेरि प्रयास गर्न सक्नुहुन्छ, वा आफ्नै परिवार सुरु गर्न सक्नुहुन्छ।',
            en: 'An admin could not approve this request for $familyName. You can try again with a new code, or start your own family.',
          ),
        ),
    };

    return Scaffold(
      key: const Key('fcjoin-ended-page'),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: AppLogo(size: 56)),
              const SizedBox(height: 22),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 10),
              Text(
                body,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: context.colors.muted,
                ),
              ),
              const SizedBox(height: 28),
              FamilyPrimaryButton(
                buttonKey: const Key('fcjoin-ended-continue'),
                label: copy(ne: 'ठीक छ', en: 'Okay'),
                onPressed: onNext,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
