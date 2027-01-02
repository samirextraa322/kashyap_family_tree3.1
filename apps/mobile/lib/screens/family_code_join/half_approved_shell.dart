import 'dart:async';

import 'package:flutter/material.dart';

import '../../config/app_layout.dart';
import '../../localization/launch_copy.dart';
import '../../services/family_code_join.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/join_invitation.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_logo.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import '../new_family/family_page_parts.dart';
import '../start/join_invitation_screen.dart';
import '../start/start_family_screen.dart';
import 'enter_family_code_screen.dart';
import 'family_code_chat_screen.dart';
import 'family_code_tree_view.dart';
import '../tree_graph.dart' show treeGold;
import '../../widgets/look/app_icon.dart';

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
    this.initialSheetCollapsed = false,
    this.pollInterval = const Duration(seconds: 60),
    this.enablePolling = true,
    this.preserveExistingFamily = false,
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
  final bool initialSheetCollapsed;
  final Duration pollInterval;
  final bool enablePolling;

  /// A second-family request owns only this shell's in-memory preview.
  /// Ending it must not erase the family's existing drafts or queues.
  final bool preserveExistingFamily;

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
  // A list that could not be read is never shown as an empty one.
  Object? _treeError, _feedError, _eventsError;
  bool _busy = false;
  bool _clearedForEnd = false;
  bool _remindedToday = false;
  bool _noAdminTold = false;
  bool _sheetCollapsed = false;
  Timer? _pollTimer;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_sessionChanged);
    _request = widget.initialRequest;
    _tab = widget.initialTab;
    _sheetCollapsed = widget.initialSheetCollapsed;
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
      _wipeLocalCopies().then((_) => _checkStatus());
    } else if (_request.status.isWaiting) {
      _checkStatus();
      if (widget.enablePolling) {
        _pollTimer = Timer.periodic(widget.pollInterval, (_) => _checkStatus());
      }
    }
  }

  void _sessionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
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
    if (!widget.preserveExistingFamily) {
      await widget.api.clearLocalFamilyData();
    }
    if (!_current) return;
    setState(() {
      _tree = null;
      _posts = const [];
      _events = const [];
    });
  }

  Future<void> _checkStatus() async {
    // Only a refusal can be taken back; any other end is final.
    if (!_current ||
        (_request.status.isEnded &&
            _request.status != FamilyCodeJoinStatus.declined)) {
      return;
    }
    try {
      final items = await loadMyFamilyCodeJoinRequests(widget.api);
      if (!_current) return;
      final latest = items.where((r) => r.id == _request.id).firstOrNull;
      if (latest == null) return;
      if (latest.status != _request.status ||
          latest.reviewState != _request.reviewState ||
          latest.firstApprovalAt != _request.firstApprovalAt) {
        setState(() => _request = latest);
        if (latest.status.isApproved) {
          _pollTimer?.cancel();
        } else if (latest.status.isWaiting) {
          _clearedForEnd = false;
          _remindedToday = false;
          _loadTree();
          _loadFeed();
          _loadEvents();
          if (widget.enablePolling && !(_pollTimer?.isActive ?? false)) {
            _pollTimer = Timer.periodic(widget.pollInterval, (_) => _checkStatus());
          }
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
        _treeError = null;
        _loadingTree = false;
      });
    } catch (error) {
      if (!_current) return;
      setState(() {
        _loadingTree = false;
        _treeError = error;
      });
    }
  }

  Future<void> _loadFeed() async {
    if (!_current) return;
    try {
      final res = await loadFamilyCodeJoinFeed(widget.api, _request.id);
      if (!_current) return;
      setState(() {
        _posts = res.items;
        _feedError = null;
        _loadingFeed = false;
      });
    } catch (error) {
      if (!_current) return;
      setState(() {
        _loadingFeed = false;
        _feedError = error;
      });
    }
  }

  Future<void> _loadEvents() async {
    if (!_current) return;
    try {
      final events = await loadFamilyCodeJoinEvents(widget.api, _request.id);
      if (!_current) return;
      setState(() {
        _events = events;
        _eventsError = null;
        _loadingEvents = false;
      });
    } catch (error) {
      if (!_current) return;
      setState(() {
        _loadingEvents = false;
        _eventsError = error;
      });
    }
  }

  /// Asks again for whatever could not be read.
  Future<void> _retryFailed() async {
    final tree = _treeError != null && _tree == null;
    final feed = _feedError != null && _posts.isEmpty;
    final events = _eventsError != null && _events.isEmpty;
    setState(() {
      if (tree) _loadingTree = true;
      if (feed) _loadingFeed = true;
      if (events) _loadingEvents = true;
    });
    await Future.wait([
      if (tree) _loadTree(),
      if (feed) _loadFeed(),
      if (events) _loadEvents(),
    ]);
  }

  Widget _loadFailed(BuildContext context, Object error) => FamilyErrorCard(
        key: const Key('fcjoin-load-failed'),
        retryKey: const Key('fcjoin-load-retry'),
        message: familyCodeJoinErrorText(error, nepali: context.usesNepali),
        onRetry: _retryFailed,
      );

  Widget _failedPage(BuildContext context, Object error) =>
      SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 110),
          child: _loadFailed(context, error));

  Future<void> _remind() async {
    if (_busy || !_current) return;
    final copy = context.launchText;
    setState(() => _busy = true);
    try {
      final adminsTold = await remindFamilyCodeJoinAdmin(widget.api, _request.id);
      if (!_current || !mounted) return;
      setState(() {
        _busy = false;
        _remindedToday = true;
        _noAdminTold = adminsTold == 0;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            copy(
              ne: adminsTold == 0 ? 'अहिले कुनै व्यवस्थापकलाई खबर गर्न सकिएन। च्याटमा कुरा गर्नुहोस्।' : 'व्यवस्थापकलाई सम्झना पठाइयो।',
              en: adminsTold == 0 ? 'No admin could be told now. Please use the chat to go on.' : 'We reminded an admin for you.',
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
      builder: (dialog) => AppDialog(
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
          TextButton(style: context.refusal, 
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

  bool _previewOpen = false;
  Widget _secondFamilyWaiting(BuildContext context) {
    final copy = context.launchText;
    final family = _request.familyName(nepali: context.usesNepali);
    final current = widget.api.familyPlaces.places.where((p) => p.familyId == widget.api.familyPlaces.chosenFamilyId).firstOrNull;
    final currentName = current?.name(context.usesNepali);
    Widget card(List<Widget> children) => SoftCard(child: Padding(
      padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)));
    return Scaffold(body: Column(children: [
      PageHeader(compact: true, leading: const HeaderBack(), child: PageTitle(
        copy(ne: 'स्वीकृतिको पर्खाइमा', en: 'Waiting for approval'),
        subtitle: copy(ne: '$family' 'मा अनुरोध पठाइयो', en: 'Request sent to $family'), compact: true)),
      Expanded(child: ListView(padding: const EdgeInsets.all(20), children: [
        card([
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            HeritageAvatar(name: current?.own(context.usesNepali) ?? _request.requesterDisplayName(nepali: context.usesNepali), size: 64),
            SizedBox(width: 80, height: 40, child: Stack(alignment: Alignment.center, children: [const DottedHorizontalLine(width: 80), AppIcon(AppGlyph.waiting, color: treeGold(context))])),
            HeritageAvatar(name: family.characters.first, size: 64),
          ]),
          const SizedBox(height: 16),
          Text(copy(ne: 'परिवारका व्यवस्थापकले तपाईंको अनुरोध जाँच्नुहुन्छ', en: 'A family admin checks your request'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(copy(ne: 'पर्खँदा परिवारले उपलब्ध गराएको वंशवृक्ष, समाचार र कार्यक्रम हेर्न सक्नुहुन्छ।', en: 'While you wait, you can see the tree, news and events the family makes available.'), textAlign: TextAlign.center),
        ]),
        const SizedBox(height: 16),
        if (currentName != null) card([
          Text(copy(ne: '$currentName खुलै छ', en: '$currentName is still open'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(copy(ne: 'पर्खँदा आफ्नो परिवार चलाइरहन सक्नुहुन्छ।', en: 'You can keep using your family while you wait.')),
        ]),
        const SizedBox(height: 16),
        card([
          Text(copy(ne: 'अब के हुन्छ', en: 'What happens next'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(copy(ne: 'परिवारका व्यवस्थापकले तपाईंको नाम र फोटो जाँच्नुहुन्छ।', en: 'A family admin checks your name and photo.')),
        ]),
        const SizedBox(height: 20),
        FilledButton(onPressed: () => Navigator.maybePop(context), child: Text(copy(ne: currentName == null ? 'आफ्नो परिवारमा फर्कनुहोस्' : '$currentNameमा फर्कनुहोस्', en: currentName == null ? 'Go back to your family' : 'Go back to $currentName'))),
        const SizedBox(height: 12),
        TextButton(style: context.redWords, onPressed: () => setState(() => _previewOpen = true), child: Text(copy(ne: 'परिवार हेर्नुहोस्', en: 'Look around the family'))),
        const SizedBox(height: 24),
        TextButton(
          onPressed: _busy ? null : _withdraw,
          style: TextButton.styleFrom(foregroundColor: context.colors.muted),
          child: Text(copy(ne: 'अनुरोध रद्द गर्नुहोस्', en: 'Cancel this request')),
        ),
      ])),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) {
      return Scaffold(body: Center(child: Text(context.launchText(
        ne: 'तपाईंको साइन इन बदलियो', en: 'Your sign-in changed'))));
    }

    if (_request.status.isApproved) {
      return _ApprovedOutcomeScreen(
        request: _request,
        onContinue: widget.onApproved,
      );
    }
    if (_request.status.isEnded) {
      return RefreshIndicator(
        onRefresh: _checkStatus,
        child: _EndedOutcomeScreen(
          api: widget.api,
          status: _request.status,
          reason: _request.decisionReason,
          familyName: _request.familyName(nepali: context.usesNepali),
          onSignOut: widget.onSignOut,
          onNewRequest: (next) {
            if (!_current) return;
            setState(() {
              _request = next;
              _clearedForEnd = false;
              _loadingTree = true;
              _loadingFeed = true;
              _loadingEvents = true;
              _tab = AppTab.tree;
            });
            _loadTree();
            _loadFeed();
            _loadEvents();
          },
          onNext: () => widget.onEnded(_request.status),
        ),
      );
    }

    if (widget.preserveExistingFamily && !_previewOpen) return _secondFamilyWaiting(context);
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
    final copy = context.launchText;
    final text = _request.needsOneMoreAdmin
        ? copy(
            ne: 'एक जना व्यवस्थापकले ‘हो’ भन्नुभएको छ। अर्को एक जनाको बाँकी छ।',
            en: 'One admin has said yes. One more is needed.',
          )
        : copy(
            ne: 'व्यवस्थापकको स्वीकृति पर्खँदै। अहिले हेर्न सक्नुहुन्छ।',
            en: 'Waiting for an admin. You can look around for now.',
          );
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('fcjoin-waiting-banner'),
        width: double.infinity,
        color: colors.marigoldSoft,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text(
          text,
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
    final full = _request.requesterDisplayName(nepali: nepali);
    final waitingDetail = _request.needsOneMoreAdmin
        ? copy(
            ne: 'एक जना व्यवस्थापकले ‘हो’ भन्नुभएको छ। अर्को एक जनाको बाँकी छ।',
            en: 'One admin has said yes. One more is needed.',
          )
        : copy(
            ne: 'परिवारका व्यवस्थापकले जवाफ दिनुहुन्छ। पर्खँदा परिवार हेर्न सक्नुहुन्छ।',
            en: 'A family admin answers. Meanwhile you can look around.',
          );
    // What is true until then: what they asked for.
    final asked = _request.isAddSelf
        ? copy(
            ne: 'तपाईंले आफूलाई थप्न भन्नुभएको छ',
            en: 'You asked to be added',
          )
        : copy(
            ne: 'तपाईंले यो व्यक्ति आफू हुँ भन्नुभएको छ',
            en: 'You asked to be this person',
          );
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;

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
            showLogo: true,
            compact: true,
          ),
        ),
        _waitingBanner(context),
        Expanded(
          child: LayoutBuilder(
            builder: (context, bodyBox) {
              final maxSheetH = (bodyBox.maxHeight * (_sheetCollapsed ? 0.35 : 0.50))
                  .clamp(72.0, bodyBox.maxHeight);
              return Column(
                children: [
                  Expanded(
                    child: _loadingTree
                        ? const SingleChildScrollView(
                            padding: EdgeInsets.all(20),
                            child: FamilyLoadingBody(cardCount: 2),
                          )
                        : _tree == null && _treeError != null
                        ? SingleChildScrollView(
                            padding: const EdgeInsets.all(20),
                            child: _loadFailed(context, _treeError!),
                          )
                        : FamilyCodeNamesTreeView(
                            nodes: _tree?.nodes ?? const [],
                            // Somebody who said "this is me" waits on that
                            // person's place; somebody added waits on their own
                            // dotted one, which carries the request's id.
                            highlightWaitingId:
                                _request.targetPersonId ?? _request.id,
                            bottomPadding: 20,
                            onNodeTap: (node) {
                              ScaffoldMessenger.of(context)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      node.state ==
                                              FamilyCodeTreeNodeState
                                                  .closedBranch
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
                  // With no tree read, the whole room is for saying so.
                  if (_tree != null || _treeError == null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxSheetH),
                    child: DecoratedBox(
                      key: const Key('fcjoin-waiting-sheet'),
                      decoration: BoxDecoration(
                        color: colors.sheet,
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(24)),
                        boxShadow: [
                          BoxShadow(
                            color: colors.shadow.withValues(alpha: 0.14),
                            blurRadius: 20,
                            offset: const Offset(0, -4),
                          ),
                        ],
                      ),
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          _sheetCollapsed ? 6 : 12,
                          12,
                          (_sheetCollapsed ? 6 : 8) + bottomInset,
                        ),
                        child: _sheetCollapsed
                            ? InkWell(
                                key: const Key('fcjoin-waiting-sheet-toggle'),
                                borderRadius: BorderRadius.circular(14),
                                onTap: () =>
                                    setState(() => _sheetCollapsed = false),
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(minHeight: 48),
                                  child: Row(
                                    children: [
                                      if (!largeText) ...[
                                        FamilyCodeFaceCircle(
                                          name: full,
                                          toneKey: _request.id,
                                          size: 32,
                                          waiting: true,
                                        ),
                                        const SizedBox(width: 10),
                                      ],
                                      Expanded(
                                        child: Text(
                                          _request.needsOneMoreAdmin
                                              ? copy(
                                                  ne: 'एक जनाको ‘हो’ भयो · अर्को बाँकी',
                                                  en: 'One admin said yes · one more needed',
                                                )
                                              : asked,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      AppIcon(
                                        AppGlyph.collapse,
                                        color: colors.muted,
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      if (!largeText) ...[
                                        FamilyCodeFaceCircle(
                                          name: full,
                                          toneKey: _request.id,
                                          size: 46,
                                          waiting: true,
                                        ),
                                        const SizedBox(width: 12),
                                      ],
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              asked,
                                              style: theme.textTheme.titleMedium
                                                  ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              waitingDetail,
                                              style: theme.textTheme.bodySmall,
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        key: const Key(
                                            'fcjoin-waiting-sheet-toggle'),
                                        tooltip: copy(
                                            ne: 'सानो पार्नुहोस्', en: 'Hide'),
                                        constraints: const BoxConstraints(
                                          minWidth: 48,
                                          minHeight: 48,
                                        ),
                                        onPressed: () => setState(
                                            () => _sheetCollapsed = true),
                                        icon: AppIcon(
                                          AppGlyph.expand,
                                          color: colors.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    alignment: WrapAlignment.center,
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      _SheetChipButton(
                                        buttonKey: const Key('fcjoin-remind'),
                                        background: colors.softPeach
                                            .withValues(alpha: 0.72),
                                        foreground: colors.text,
                                        label: _remindedToday
                                            ? copy(
                                                ne: _noAdminTold ? 'आज प्रयास गरियो' : 'आज सम्झना पठाइयो',
                                                en: _noAdminTold ? 'Tried today' : 'Reminded today',
                                              )
                                            : copy(
                                                ne: 'सम्झाउनुहोस्',
                                                en: 'Remind admin',
                                              ),
                                        onPressed: _busy || _remindedToday
                                            ? null
                                            : _remind,
                                      ),
                                      _SheetChipButton(
                                        buttonKey: const Key(
                                            'fcjoin-sheet-write-admin'),
                                        background: colors.field,
                                        foreground: colors.text,
                                        label: copy(
                                          ne: 'व्यवस्थापकलाई लेख्नुहोस्',
                                          en: 'Write to an admin',
                                        ),
                                        onPressed: _busy ? null : _writeAdmin,
                                      ),
                                    ],
                                  ),
                                  Align(
                                    alignment: Alignment.center,
                                    child: TextButton(
                                      key: const Key('fcjoin-sheet-withdraw'),
                                      style: TextButton.styleFrom(
                                        foregroundColor: colors.muted,
                                        minimumSize: const Size(48, 48),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 4,
                                        ),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: _busy ? null : _withdraw,
                                      child: Text(
                                        copy(
                                            ne: 'फिर्ता लिनुहोस्',
                                            en: 'Withdraw'),
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
                                          fontWeight: FontWeight.w600,
                                          color: colors.muted,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ],
              );
            },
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
                            // With large text the words need the whole card.
                            if (MediaQuery.textScalerOf(context).scale(16) <=
                                21) ...[
                            FamilyCodeFaceCircle(
                              name: full,
                              toneKey: _request.id,
                              size: 52,
                              waiting: true,
                            ),
                            const SizedBox(width: 14),
                            ],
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
                                    _request.needsOneMoreAdmin
                                        ? copy(
                                            ne: 'एक जना व्यवस्थापकले ‘हो’ भन्नुभएको छ। अर्को एक जनाको बाँकी छ।',
                                            en: 'One admin has said yes. One more is needed.',
                                          )
                                        : copy(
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
                                  ne: _noAdminTold ? 'आज प्रयास गरियो' : 'आज सम्झना पठाइयो',
                                  en: _noAdminTold ? 'Tried today' : 'Admin reminded today',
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
                else if (_posts.isEmpty && _feedError != null)
                  _loadFailed(context, _feedError!)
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
                else if (_events.isEmpty && _eventsError != null)
                  // The posts above may already say so, once is enough.
                  _feedError != null && _posts.isEmpty
                      ? const SizedBox.shrink()
                      : _loadFailed(context, _eventsError!)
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
            showLogo: true,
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
              : _events.isEmpty && _eventsError != null
                  ? _failedPage(context, _eventsError!)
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
            showLogo: true,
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
              : _posts.isEmpty && _feedError != null
                  ? _failedPage(context, _feedError!)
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
            showLogo: true,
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
                              _request.needsOneMoreAdmin
                                  ? copy(
                                      ne: 'एक जना व्यवस्थापकले ‘हो’ भन्नुभएको छ। अर्को एक जनाको बाँकी छ।',
                                      en: 'One admin has said yes. One more is needed.',
                                    )
                                  : copy(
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
                    icon: const AppIcon(AppGlyph.globe, size: 20),
                    label: copy(ne: 'अङ्ग्रेजीमा हेर्नुहोस्', en: 'नेपालीमा हेर्नुहोस्'),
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

    return Theme(
      data: AppTheme.tabLook(Theme.of(context)),
      child: Builder(
        builder: (context) => Scaffold(
          key: const Key('fcjoin-approved-page'),
          backgroundColor: context.colors.background,
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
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
          ),
        ),
      ),
    );
  }
}

class _SheetChipButton extends StatelessWidget {
  const _SheetChipButton({
    required this.buttonKey,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onPressed,
  });

  final Key buttonKey;
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;
    final colors = context.colors;
    return Material(
      color: disabled ? colors.field : background,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(18),
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: disabled ? colors.muted : foreground,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EndedOutcomeScreen extends StatelessWidget {
  const _EndedOutcomeScreen({
    required this.api,
    required this.status,
    required this.familyName,
    this.reason,
    required this.onSignOut,
    required this.onNewRequest,
    required this.onNext,
  });

  final GenealogyApiService api;
  final FamilyCodeJoinStatus status;
  final String familyName;
  final String? reason;
  final Future<void> Function() onSignOut;
  final ValueChanged<FamilyCodeJoinRequest> onNewRequest;
  final VoidCallback onNext;

  Future<void> _useAnotherCode(BuildContext context) async {
    final created = await Navigator.push<FamilyCodeJoinRequest>(
      context,
      MaterialPageRoute<FamilyCodeJoinRequest>(
        builder: (_) => EnterFamilyCodeScreen(api: api),
      ),
    );
    if (created != null && context.mounted) {
      familyCodeJoinStatusPulse.value++;
      onNewRequest(created);
    }
  }

  Future<void> _useInvitation(BuildContext context) async {
    // Kept here and not in a controller: the dialog still draws its field while it fades out.
    var typed = '';
    String? error;
    final token = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setDialogState) {
          final copy = dialog.launchText;
          return AppDialog(
            scrollable: true,
            title: Text(
              copy(
                ne: 'निम्तोको लिङ्क राख्नुहोस्',
                en: 'Paste your invitation link',
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('fcjoin-ended-invite-input'),
                  onChanged: (value) => typed = value,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: copy(
                      ne: 'आफन्तले पठाउनुभएको लिङ्क',
                      en: 'Link your relative sent you',
                    ),
                    errorText: error,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')),
              ),
              FilledButton(
                key: const Key('fcjoin-ended-invite-open'),
                onPressed: () {
                  final parsed = joinTokenIn(typed.trim());
                  if (parsed == null) {
                    setDialogState(() {
                      error = copy(
                        ne: 'यसमा निम्तोको लिङ्क भेटिएन।',
                        en: 'No invitation link was found there.',
                      );
                    });
                    return;
                  }
                  Navigator.pop(dialog, parsed);
                },
                child: Text(copy(ne: 'खोल्नुहोस्', en: 'Open')),
              ),
            ],
          );
        },
      ),
    );
    if (token == null || !context.mounted) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        fullscreenDialog: true,
        builder: (_) => JoinInvitationScreen(api: api, token: token),
      ),
    );
  }

  Future<void> _startOwnFamily(BuildContext context) async {
    await openStartFamily(context, api, onSignOut: onSignOut);
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final hasFamilyName = familyName.trim().isNotEmpty &&
        familyName != 'Family' &&
        familyName != 'परिवार';
    final (title, body) = switch (status) {
      FamilyCodeJoinStatus.withdrawn => (
          copy(ne: 'अनुरोध फिर्ता लिइयो', en: 'Request withdrawn'),
          copy(
            ne: 'तपाईंको अनुरोध फिर्ता लिइयो। अर्को कोड, निम्तो प्रयोग गर्न वा आफ्नै परिवार सुरु गर्न सक्नुहुन्छ।',
            en: 'Your request has been withdrawn. You can use another code, open an invitation, or start your own family.',
          ),
        ),
      FamilyCodeJoinStatus.endedCodeRevoked => (
          copy(ne: 'यो कोड बन्द गरियो', en: 'This code was turned off'),
          copy(
            ne: 'यो कोड अब चल्दैन। नयाँ कोड वा निम्तो प्रयोग गर्न, वा आफ्नै परिवार सुरु गर्न सक्नुहुन्छ।',
            en: 'This code no longer works. You can use another code, open an invitation, or start your own family.',
          ),
        ),
      FamilyCodeJoinStatus.endedPlaceTaken => (
          copy(ne: 'यो ठाउँ पहिले नै लिइयो', en: 'This place is already taken'),
          copy(
            ne: 'अरू कोही यही नाममा जोडिसक्नुभएको छ। अर्को कोड वा निम्तो प्रयोग गर्न, वा आफ्नै परिवार सुरु गर्न सक्नुहुन्छ।',
            en: 'Someone else has already joined in this place. You can use another code, open an invitation, or start your own family.',
          ),
        ),
      _ => (
          copy(ne: 'यो अनुरोध स्वीकृत भएन', en: 'Request not approved'),
          hasFamilyName
              ? copy(
                  ne: 'व्यवस्थापकले $familyNameमा यो अनुरोध स्वीकृत गर्नुभएन। अर्को कोड वा निम्तो प्रयोग गर्न, वा आफ्नै परिवार सुरु गर्न सक्नुहुन्छ।',
                  en: 'An admin could not approve this request for $familyName. You can use another code, open an invitation, or start your own family.',
                )
              : copy(
                  ne: 'यो अनुरोध स्वीकृत भएन। अर्को कोड वा निम्तो प्रयोग गर्न, वा आफ्नै परिवार सुरु गर्न सक्नुहुन्छ।',
                  en: 'This request was not approved. You can use another code, open an invitation, or start your own family.',
                ),
        ),
    };

    return Theme(
      data: AppTheme.tabLook(Theme.of(context)),
      child: Builder(
        builder: (context) => Scaffold(
          key: const Key('fcjoin-ended-page'),
          backgroundColor: context.colors.background,
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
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
                      status == FamilyCodeJoinStatus.declined && reason?.trim().isNotEmpty == true
                          ? '${copy(ne: 'व्यवस्थापकको कारण', en: 'Reason from the admin')}: ${reason!.trim()}'
                          : body,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: context.colors.muted,
                      ),
                    ),
                    const SizedBox(height: 26),
                    FamilyPrimaryButton(
                      buttonKey: const Key('fcjoin-ended-use-code'),
                      label: copy(
                        ne: 'अर्को पारिवारिक कोड प्रयोग गर्नुहोस्',
                        en: 'Use another family code',
                      ),
                      onPressed: () => _useAnotherCode(context),
                    ),
                    const SizedBox(height: 10),
                    FamilySecondaryButton(
                      buttonKey: const Key('fcjoin-ended-use-invite'),
                      label: copy(
                        ne: 'निम्तो प्रयोग गर्नुहोस्',
                        en: 'Use an invitation',
                      ),
                      onPressed: () => _useInvitation(context),
                    ),
                    const SizedBox(height: 10),
                    FamilySecondaryButton(
                      buttonKey: const Key('fcjoin-ended-start-family'),
                      label: copy(
                        ne: 'आफ्नै परिवार सुरु गर्नुहोस्',
                        en: 'Start my own family',
                      ),
                      onPressed: () => _startOwnFamily(context),
                    ),
                    const SizedBox(height: 6),
                    FamilyTertiaryButton(
                      buttonKey: const Key('fcjoin-ended-continue'),
                      label: copy(ne: 'ठीक छ', en: 'Okay'),
                      onPressed: onNext,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
