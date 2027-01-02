import '../widgets/family_places_view.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../models/tree_node.dart';
import '../services/families.dart';
import '../services/relation_to_me.dart' show parentWord;
import '../services/genealogy_api_service.dart';
import '../services/tree_depth.dart';
import '../services/waiting_additions.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart' show HeritageAvatar;
import '../widgets/person_avatar.dart';
import '../widgets/relation_line.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/add_relative.dart';
import '../widgets/stale_notice.dart';
import '../widgets/waiting_person.dart';
import 'change_request_screen.dart';
import 'family_book_screen.dart';
import 'memorial/memorial_page.dart';
import 'person_detail_screen.dart';
import 'tree_graph.dart';
import 'tree_layout.dart';
import 'tree_look_helpers.dart';
import 'tree_path.dart';
import 'tree_zoom.dart';
import 'tree_picture_sheet.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/page_header.dart';

/// Lets the frame around the tree tab send the phone's Back to the tree.
class TreeBack {
  /// Goes to the tree shown before; null when there is none.
  VoidCallback? goBack;
}

class ReadOnlyTreeScreen extends StatefulWidget {
  final String rootPersonId;
  final GenealogyApiService apiService;

  /// The member's own person, for "Back to me"; null when it is not known.
  final String? myPersonId;

  /// Extra app bar buttons from the caller, such as Messages.
  final List<Widget> actions;

  /// The Tree tab starts with the tab's header in place of an app bar.
  final bool asTab;

  const ReadOnlyTreeScreen({
    this.asTab = false,
    this.back,
    super.key,
    required this.rootPersonId,
    required this.apiService,
    this.myPersonId,
    this.actions = const [],
    this.startAt,
  });

  /// Whom to open on, when not [rootPersonId]: as after "Show the tree from
  /// here", with the way back to the member's own tree.
  final String? startAt;

  /// Given where the frame holds Back for the tab.
  final TreeBack? back;

  @override
  State<ReadOnlyTreeScreen> createState() => _ReadOnlyTreeScreenState();
}

class _ReadOnlyTreeScreenState extends State<ReadOnlyTreeScreen>
    with SingleTickerProviderStateMixin {
  TreeNode? _treeRoot;
  bool _isLoading = true;
  bool _expired = false;
  bool _listView = false;
  String? _errorKey;
  DateTime? _staleAt;
  late String _focusId;
  late int _session;
  int _request = 0;
  String _direction = 'All';
  int _depth = TreeDepth.usual;
  final List<String> _history = [];
  final _graphKey = GlobalKey();
  final _pictureKey = GlobalKey();
  final _windowKey = GlobalKey();
  final _viewportKey = GlobalKey();
  Timer? _sessionWatch;
  final TransformationController _transform = TransformationController();
  final _canvasKey = GlobalKey();
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  )..addListener(_step);
  _Move? _opening;
  bool _openPending = false;

  /// The member has moved or resized the tree. Until then it is placed afresh
  /// when more of it arrives.
  bool _moved = false;
  VoidCallback? _backGiven;

  /// Generations drawn around the person in focus. Fewer than were asked for
  /// when they do not fit at a readable size; a choice of the member's own is
  /// kept as it is.
  int _drawn = TreeDepth.highest;
  bool _ownDepth = false;

  /// The member's own additions that are not in the tree yet. Only they are
  /// ever sent these; without them the tree is drawn as it is.
  WaitingAdditions _waiting = WaitingAdditions.none;

  /// Off while a picture is taken: it is for others, and nobody has said yes.
  bool _showWaiting = true;

  /// The words beside the buttons, on the first visit only.
  bool _hints = false;
  Offset _tapped = Offset.zero;

  /// Sideways is the second way of drawing; the choice is kept on the phone.
  bool _sideways = false;
  bool _mapOpen = true;

  /// People whose children the member has put away.
  final Set<String> _folded = {};

  /// The way to somebody that is being shown.
  LocalTreePath? _way;

  /// How close the tree is held, and the step of that for names.
  TreeLevel _level = TreeLevel.near;

  /// A large family's drawing, kept until something it was made from changes.
  _Sheet? _sheet;
  int _revision = 0;

  /// Latest laid-out plan for small trees, so band painting never calls
  /// `findRenderObject()` during a Stack child transition.
  TreePlan? _smallPlan;

  @override
  void setState(VoidCallback fn) {
    _revision++;
    super.setState(fn);
  }

  /// The recorded children of a spouse who is drawn. A tree names the children
  /// of one parent only; this tells which of them are the couple's.
  final Map<String, Set<String>> _childrenOf = {};
  final Set<String> _askedChildren = {};

  /// Confirmed spouse ids per person, so two parents are only joined as a
  /// couple when the server records them as spouses.
  final Map<String, Set<String>> _spousesOf = {};

  /// Real sibling TreeNodes fetched from parents who report hiddenChildren.
  final Map<String, TreeNode> _siblingNodes = {};
  final Map<String, List<int>> _siblingParents = {};
  final Set<String> _askedParents = {};
  bool _meKnownUnder18 = false;

  /// Active family metadata from the server; null when unknown (never invented).
  String? _familyNameEn;
  String? _familyNameNe;
  int? _familyCount;

  @override
  void initState() {
    super.initState();
    _focusId = widget.startAt ?? widget.rootPersonId;
    final me = widget.myPersonId;
    if (widget.startAt != null && me != null && _focusId != me) {
      _history.add(me);
    }
    _session = widget.apiService.pushSessionGeneration;
    _sessionWatch =
        Timer.periodic(const Duration(milliseconds: 500), (_) => _current());
    _transform.addListener(_zoomed);
    _start();
  }

  /// Cards near, round pictures farther off, soft shapes farthest.
  void _zoomed() {
    if (_openPending || !mounted) return;
    final scale = _transform.value.getMaxScaleOnAxis();
    final level = TreeLevel.at(scale);
    final dismissHint =
        _hints && (_moved || (scale - _fittedScale).abs() > 0.05);
    if (level != _level || dismissHint) {
      super.setState(() {
        _level = level;
        if (dismissHint) _hints = false;
      });
    }
  }

  Future<void> _start() async {
    final request = _request;
    _readHints();
    final depth = await TreeDepth.read();
    final layout = await TreeViewPrefs.readLayout();
    final map = await TreeViewPrefs.readMinimapOpen();
    if (!mounted || request != _request) return;
    _sideways = layout == TreeLayoutChoice.sideways;
    _mapOpen = map;
    _depth = depth;
    _ownDepth = depth != TreeDepth.usual;
    await _loadTree();
  }

  static const _hintsKey = 'tree_hints_seen_v1';

  Future<void> _readHints() async {
    try {
      final prefs = SharedPreferencesAsync();
      if (await prefs.getBool(_hintsKey) ?? false) return;
      await prefs.setBool(_hintsKey, true);
      // Nothing in the drawing changes.
      if (mounted) super.setState(() => _hints = true);
    } catch (_) {}
  }

  void _setDepth(int generations) {
    if (!_current() || generations == _depth) return;
    TreeDepth.write(generations);
    _depth = generations;
    _ownDepth = true;
    _loadTree();
  }

  bool _current() {
    if (!mounted || _expired) return false;
    if (_session != widget.apiService.pushSessionGeneration) {
      setState(() {
        _expired = true;
        _request++;
        _treeRoot = null;
        _waiting = WaitingAdditions.none;
        _childrenOf.clear();
        _spousesOf.clear();
        _siblingNodes.clear();
        _siblingParents.clear();
        _askedParents.clear();
        _meKnownUnder18 = false;
        _familyNameEn = null;
        _familyNameNe = null;
        _familyCount = null;
        _smallPlan = null;
        _folded.clear();
        _way = null;
        _sheet = null;
        _staleAt = null;
        _history.clear();
        _isLoading = false;
        _errorKey = 'sessionChanged';
      });
      return false;
    }
    return true;
  }

  Future<void> _loadTree({String? focus, bool back = false}) async {
    if (!_current()) return;
    final previous = _focusId;
    final target = focus ?? _focusId;
    final request = ++_request;
    _askedChildren.clear();
    _askedParents.clear();
    _siblingNodes.clear();
    _siblingParents.clear();
    _motion.stop();
    setState(() {
      if (back && _history.isNotEmpty) {
        _history.removeLast();
      } else if (target != previous) {
        _history.add(previous);
        if (_history.length > 100) _history.removeAt(0);
      }
      // One's own tree is where Back ends.
      if (target == widget.myPersonId) _history.clear();
      _errorKey = null;
      // The same tree again stays on screen; other people or generations are drawn anew.
      if (target != previous || _treeRoot == null || _drawn != _depth) {
        _isLoading = true;
        _treeRoot = null;
      }
      _staleAt = null;
      if (target != previous) {
        _folded.clear();
        _way = null;
      }
      _focusId = target;
    });
    final key = _copyKey(target);
    final saved = await widget.apiService.lastSeen.get(key);
    if (!_current() || request != _request) return;
    if (saved != null) {
      _show(TreeNode.fromJson(Map<String, dynamic>.from(saved.value as Map)));
    }
    await _refresh(target, request);
  }

  String _copyKey(String id) =>
      '/genealogy/people/$id/tree?ancestorGenerations=$_depth&descendantGenerations=$_depth';

  /// A large family is worked out after the loading picture has been shown.
  bool _preparing = false;

  static int _count(TreeNode node) => [
        ...node.spouses,
        ...node.children,
        ...node.ancestors,
      ].fold(1, (all, next) => all + _count(next));

  void _show(TreeNode root) {
    _preparing = _count(root) > treeLargeAbove;
    setState(() {
      _treeRoot = root;
      _isLoading = false;
      _transform.value = Matrix4.identity();
      _openPending = true;
      _level = TreeLevel.near;
      _moved = false;
      _drawn = _depth;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_preparing) return _fit();
      if (!mounted) return;
      setState(() => _preparing = false);
      WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
    });
  }

  /// Asks the server; a tree already drawn keeps its place and zoom.
  Future<void> _refresh(String target, int request) async {
    unawaited(_loadWaiting());
    unawaited(_loadFamilyMeta(request));
    try {
      // Refocus a bounded context rather than appending an ever-growing graph.
      // The API rechecks current record/field visibility on every expansion.
      final root = await widget.apiService
          .getTree(target, ancestors: _depth, descendants: _depth);
      if (!_current() || request != _request) return;
      if (_treeRoot == null) {
        _show(root);
      } else {
        final before = _middle();
        setState(() => _treeRoot = root);
        WidgetsBinding.instance.addPostFrameCallback((_) => _settle(before));
        unawaited(_readBothParents());
        unawaited(_readCloseFamily());
      }
      if (_staleAt != null) setState(() => _staleAt = null);
    } catch (_) {
      final saved = await widget.apiService.lastSeen.get(_copyKey(target));
      if (!_current() || request != _request) return;
      setState(() {
        if (saved != null && _treeRoot != null) {
          _staleAt = saved.at;
        } else {
          _treeRoot = null;
          _staleAt = null;
          _errorKey = 'unavailable';
          _isLoading = false;
        }
      });
    }
  }

  int _waitingRequest = 0;

  /// Best effort. A tree the member has not moved is placed afresh; a moved one
  /// keeps the person in the middle where they are, unless the member has just
  /// added somebody and wants to see them.
  Future<void> _loadWaiting({bool refit = false}) async {
    if (widget.apiService.authToken == null) return;
    final request = ++_waitingRequest;
    final WaitingAdditions waiting;
    try {
      waiting = await widget.apiService.myWaitingAdditions();
    } catch (_) {
      return;
    }
    if (!_current() || request != _waitingRequest) return;
    if (waiting.all.isEmpty && _waiting.all.isEmpty) return;
    final before = _middle();
    setState(() {
      _waiting = waiting;
      if (refit) {
        _openPending = true;
        _drawn = _depth;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (refit || _openPending) {
        _fit();
      } else {
        _settle(before);
      }
    });
  }

  /// After the drawing changed by itself.
  void _settle(Offset? before) {
    if (!mounted) return;
    if (_moved) {
      _keepPlace(before);
    } else {
      _fit();
    }
  }

  /// After people were added to the drawing, the person in the middle is where
  /// they were on the screen. [before] is their place from before.
  void _keepPlace(Offset? before) {
    final after = _middle();
    if (!mounted || before == null || after == null) return;
    if (_motion.isAnimating) {
      _fit();
      return;
    }
    if (after == before) return;
    final now = _transform.value;
    final scale = now.getMaxScaleOnAxis();
    final move = now.getTranslation();
    _transform.value =
        _matrix(Offset(move.x, move.y) - (after - before) * scale, scale);
  }

  TreePlan? get _plan {
    final large = _sheet?.drawn;
    if (large != null) return large.plan;
    final ctx = _canvasKey.currentContext;
    if (ctx != null && ctx.mounted) {
      try {
        final canvas = ctx.findRenderObject();
        if (canvas is RenderTreeCanvas && canvas.attached && canvas.hasSize) {
          return _smallPlan = canvas.plan;
        }
      } on FlutterError {
        // Element is mid-transition inside a Stack rebuild; reuse last plan.
      }
    }
    return _smallPlan;
  }

  /// Where the person in focus is inside the drawing.
  Offset? _middle() => _plan?.cards[_me]?.topLeft;

  /// The place of the person in focus.
  static const _me = '0';

  /// More couples with children than this are not asked about at once; their
  /// children hang from the one parent the tree names.
  static const _mostCouples = 12;

  /// Asks for the recorded children of the spouses drawn beside a parent, so a
  /// child hangs from both only when both are recorded. Best effort: without
  /// an answer the child hangs from the parent the tree names.
  Future<void> _readBothParents() async {
    final root = _treeRoot;
    if (root == null || _expired || _openPending) return;
    final request = _request;
    final spouses = <String>[];
    void look(TreeNode node, int left) {
      if (left == 0 || node.children.isEmpty) return;
      spouses.addAll(node.spouses.map((spouse) => spouse.id));
      for (final child in node.children) {
        look(child, left - 1);
      }
    }

    look(root, _drawn);
    final found = <String, Set<String>>{};
    for (final id in spouses) {
      if (_askedChildren.length >= _mostCouples) break;
      if (!_askedChildren.add(id)) continue;
      try {
        found[id] = await widget.apiService.recordedChildren(id);
      } catch (_) {}
      if (!_current() || request != _request) return;
    }
    if (found.isEmpty) return;
    final before = _middle();
    setState(() => _childrenOf.addAll(found));
    WidgetsBinding.instance.addPostFrameCallback((_) => _settle(before));
  }

  /// Loads the active family's name and server-reported people count for the
  /// compact header. Leaves them null when unavailable (never invents a count).
  Future<void> _loadFamilyMeta(int request) async {
    if (widget.apiService.authToken == null) return;
    try {
      final mine = await loadMyFamilies(widget.apiService);
      final active = mine.active;
      if (!_current() || request != _request || active == null) return;
      final count = active.people > 0 ? active.people : null;
      if (_familyNameEn == active.nameEnglish &&
          _familyNameNe == active.nameNepali &&
          _familyCount == count) {
        return;
      }
      super.setState(() {
        _familyNameEn = active.nameEnglish;
        _familyNameNe = active.nameNepali;
        _familyCount = count;
      });
    } catch (_) {}
  }

  /// Best-effort loader for real siblings of the focus person, confirmed
  /// parent-couple status, and whether the signed-in person is known under 18.
  Future<void> _readCloseFamily() async {
    final root = _treeRoot;
    if (root == null || _expired || widget.apiService.authToken == null) return;
    final request = _request;
    var changed = false;

    // Check minor status & confirmed spouses for root when viewing self.
    if (root.id == widget.myPersonId && _askedParents.add('self:${root.id}')) {
      try {
        final me = await widget.apiService.getPerson(root.id);
        if (!_current() || request != _request) return;
        final under18 = isKnownUnder18(me, DateTime.now());
        if (under18 != _meKnownUnder18) {
          _meKnownUnder18 = under18;
          changed = true;
        }
      } catch (_) {}
    }

    // Load confirmed spouse links on parents & grandparents so two parents are
    // joined by a gold couple ring ONLY when the server records them as spouses.
    final pairParents = <TreeNode>[];
    void collectPairs(TreeNode node, int left) {
      if (left == 0) return;
      if (node.ancestors.length >= 2) pairParents.add(node.ancestors.first);
      for (final anc in node.ancestors) {
        collectPairs(anc, left - 1);
      }
    }
    collectPairs(root, _drawn);
    for (final p in pairParents.take(6)) {
      if (!_askedParents.add('sp:${p.id}')) continue;
      try {
        final detail = await widget.apiService.getPerson(p.id);
        if (!_current() || request != _request) return;
        final ids = {for (final s in detail.spouses) s.targetPersonId};
        _spousesOf[p.id] = ids;
        changed = true;
      } catch (_) {}
    }

    // Fetch real siblings through root's parents when any parent reports
    // hiddenChildren > 0 (avoids showing "+1 more child" for a sister who fits).
    final sibs = <String, TreeNode>{};
    final sibParents = <String, List<int>>{};
    final parents = root.ancestors;
    for (var i = 0; i < parents.length; i++) {
      final parent = parents[i];
      if ((parent.hiddenChildren ?? 0) <= 0 && !parent.hasMoreDescendants) {
        continue;
      }
      if (!_askedParents.add('sib:${parent.id}')) continue;
      try {
        final sub = await widget.apiService
            .getTree(parent.id, ancestors: 0, descendants: 1);
        if (!_current() || request != _request) return;
        for (final child in sub.children) {
          if (child.id == root.id) continue;
          sibs.putIfAbsent(child.id, () => child);
          final list = sibParents.putIfAbsent(child.id, () => []);
          if (!list.contains(i)) list.add(i);
        }
      } catch (_) {}
    }
    if (sibs.isNotEmpty) {
      // Merge with existing map; keep at most 4 siblings directly beside root
      // so wide families remain readable.
      for (final entry in sibs.entries) {
        if (_siblingNodes.length >= 4 && !_siblingNodes.containsKey(entry.key)) {
          continue;
        }
        _siblingNodes[entry.key] = entry.value;
        final existing = _siblingParents.putIfAbsent(entry.key, () => []);
        for (final idx in sibParents[entry.key] ?? const <int>[]) {
          if (!existing.contains(idx)) existing.add(idx);
        }
        existing.sort();
        changed = true;
      }
    }

    if (changed && mounted && !_expired && request == _request) {
      final before = _middle();
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => _settle(before));
    }
  }

  Future<void> _openWaiting(WaitingAddition item) async {
    if (!_current()) return;
    final chosen = await showWaitingPerson(context,
        api: widget.apiService, item: item, all: _waiting);
    if (!mounted || !_current()) return;
    if (chosen == WaitingChoice.takenBack) await _loadWaiting();
    if (chosen == WaitingChoice.addRelative && mounted) {
      await showAddRelative(context,
          api: widget.apiService,
          personId: '',
          waitsForId: item.id,
          personName: item.name(context));
      if (mounted) await _loadWaiting(refit: true);
    }
  }

  @override
  void didUpdateWidget(covariant ReadOnlyTreeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rootPersonId != widget.rootPersonId ||
        oldWidget.apiService != widget.apiService) {
      _request++;
      _session = widget.apiService.pushSessionGeneration;
      _expired = false;
      _waiting = WaitingAdditions.none;
      _childrenOf.clear();
      _spousesOf.clear();
      _siblingNodes.clear();
      _siblingParents.clear();
      _askedParents.clear();
      _meKnownUnder18 = false;
      _folded.clear();
      _way = null;
      _history.clear();
      _focusId = widget.rootPersonId;
      _loadTree();
    }
  }

  @override
  void dispose() {
    _request++;
    if (widget.back?.goBack == _backGiven) widget.back?.goBack = null;
    _sessionWatch?.cancel();
    _motion.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _openPerson(TreeNode node) {
    if (!_current()) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PersonDetailScreen(
          personId: node.id,
          apiService: widget.apiService,
        ),
      ),
    );
  }

  void _showNodeActions(
    BuildContext context,
    TreeNode node, {
    required bool focus,
  }) {
    if (!_current()) return;
    final copy = context.launchText;
    final displayName = _nodeName(context, node);
    final statusText = _statusText(context, node);
    final generationText = _generationText(context, node);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  PersonAvatar(
                    api: widget.apiService,
                    personId: node.id,
                    photoVersion: node.photoVersion,
                    name: displayName,
                    size: 48,
                    deceased: node.livingStatus == LivingStatus.deceased,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayName,
                          style: Theme.of(sheetContext).textTheme.titleMedium,
                        ),
                        if (widget.apiService.authToken != null)
                          AsyncRelationLine(
                            api: widget.apiService,
                            personId: node.id,
                            gender: node.gender,
                            style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
                                  color: sheetContext.colors.muted,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                        Text(
                          [
                            if (generationText != null) generationText,
                            if (!node.nameOnly) statusText,
                          ].join(' · '),
                          style: Theme.of(sheetContext).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Divider(height: 20),
              if (!_isMe(node) && _wayTo(node) != null)
                ListTile(
                  key: ValueKey('tree-related-${node.id}'),
                  leading: const AppIcon(AppGlyph.route),
                  title: Text(copy(
                      ne: 'हामी कसरी जोडिएका छौं',
                      en: 'Show how we are related')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _showWay(node);
                  },
                ),
              if (!_listView && _canFold(node))
                ListTile(
                  key: ValueKey('tree-fold-${node.id}'),
                  leading: const AppIcon(AppGlyph.collapse),
                  title: Text(_folded.contains(node.id)
                      ? copy(ne: 'सन्तान फेरि देखाउनुहोस्', en: 'Open this family')
                      : copy(ne: 'सन्तान लुकाउनुहोस्', en: 'Fold this family')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _fold(node.id);
                  },
                ),
              if (node.nameOnly)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(copy(
                      ne: 'टाढाका नातेदारको नाम र पुस्ता मात्र देखिन्छ।',
                      en: 'For distant relatives, only the name and generation are shown.')),
                )
              else
                ListTile(
                  key: ValueKey('tree-detail-${node.id}'),
                  leading: const AppIcon(AppGlyph.user),
                  title:
                      Text(copy(ne: 'प्रोफाइल हेर्नुहोस्', en: 'View profile')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _openPerson(node);
                  },
                ),
              if (!node.nameOnly && widget.apiService.authToken != null) ...[
                ListTile(
                  key: ValueKey('tree-add-relative-${node.id}'),
                  leading: const AppIcon(AppGlyph.addPerson),
                  title: Text(copy(
                      ne: 'आमाबुबा, सन्तान वा जीवनसाथी थप्नुहोस्',
                      en: 'Add parent / child / spouse')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _addRelative(node);
                  },
                ),
                if (node.livingStatus == LivingStatus.deceased)
                  ListTile(
                    key: ValueKey('tree-memorial-${node.id}'),
                    leading: const AppIcon(AppGlyph.diyo),
                    title: Text(copy(ne: 'स्मृति पृष्ठ', en: 'Memorial page')),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _open(MemorialPage(
                          api: widget.apiService,
                          personId: node.id,
                          name: displayName));
                    },
                  ),
                ListTile(
                  key: ValueKey('tree-suggest-${node.id}'),
                  leading: const AppIcon(AppGlyph.edit),
                  title:
                      Text(copy(ne: 'विवरण सच्याउनुहोस्', en: 'Fix details')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _open(ChangeRequestScreen(
                        personId: node.id,
                        personName: displayName,
                        apiService: widget.apiService));
                  },
                ),
              ],
              if (!focus)
                ListTile(
                  key: ValueKey('tree-focus-${node.id}'),
                  leading: const AppIcon(AppGlyph.target),
                  title: Text(
                    copy(ne: 'यहाँबाट वंशवृक्ष हेर्नुहोस्', en: 'Show the tree from here'),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _loadTree(focus: node.id);
                  },
                ),
              if (!node.nameOnly || _hasUp(node))
                ListTile(
                  key: ValueKey('tree-ancestors-${node.id}'),
                  leading: const AppIcon(AppGlyph.collapse),
                  title: Text(
                      copy(ne: 'आमाबुबातिर देखाउनुहोस्', en: 'Show parents and before')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    if (node.hasMoreAncestors) {
                      _loadTree(focus: node.id);
                    } else {
                      _setDirection('Ancestors');
                    }
                  },
                ),
              if (!node.nameOnly || _hasDown(node))
                ListTile(
                  key: ValueKey('tree-descendants-${node.id}'),
                  leading: const AppIcon(AppGlyph.expand),
                  title: Text(
                    copy(ne: 'छोराछोरीतिर देखाउनुहोस्', en: 'Show children and after'),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    if (node.hasMoreDescendants) {
                      _loadTree(focus: node.id);
                    } else {
                      _setDirection('Descendants');
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  static bool _hasUp(TreeNode node) =>
      node.hasMoreAncestors || node.ancestors.isNotEmpty;
  static bool _hasDown(TreeNode node) =>
      node.hasMoreDescendants || node.children.isNotEmpty;

  /// White cards on the warm page, also when the tree is opened from elsewhere.
  @override
  Widget build(BuildContext context) => Theme(
      data: AppTheme.tabLook(Theme.of(context)),
      child: Builder(builder: _page));

  Widget _page(BuildContext context) {
    final copy = context.launchText;
    final errorMessage = _errorKey == 'sessionChanged'
        ? copy(
            ne: 'तपाईंको साइन इन बदलियो। वंशवृक्ष फेरि खोल्नुहोस्',
            en: 'Your sign-in changed. Open the tree again.',
          )
        : _errorKey == 'unavailable'
            ? copy(
                ne: 'वंशवृक्ष उपलब्ध छैन वा हेर्न अनुमति छैन। फेरि प्रयास गर्नुहोस्',
                en: 'Tree unavailable or access denied; retry',
              )
            : null;
    final back = _history.isEmpty
        ? null
        : IconButton(
            tooltip: copy(ne: 'अघिल्लो व्यक्तिमा फर्कनुहोस्', en: 'Go back'),
            onPressed: _isLoading || _expired ? null : _goBack,
            icon: const AppIcon(AppGlyph.undo),
          );
    final canGoBack = _history.isNotEmpty && !_expired;
    _backGiven = canGoBack ? _goBack : null;
    widget.back?.goBack = _backGiven;
    // The phone's Back walks the trees looked at before it leaves the page.
    Widget holdBack(Widget page) => PopScope(
        canPop: !canGoBack,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && canGoBack && widget.back == null) _goBack();
        },
        child: page);
    final title = copy(ne: 'वंशवृक्ष', en: 'Family tree');
    final famName = context.usesNepali
        ? (_familyNameNe ?? _familyNameEn)
        : (_familyNameEn ?? _familyNameNe);
    final subtitleParts = <String>[
      if (famName != null && famName.trim().isNotEmpty) famName.trim(),
      if (_familyCount != null)
        treePeopleCountText(_familyCount!, nepali: context.usesNepali),
    ];
    final subtitle = subtitleParts.isEmpty ? null : subtitleParts.join(' · ');
    final compact = MediaQuery.sizeOf(context).height < 500;
    if (widget.asTab) {
      return holdBack(Scaffold(
        body: Column(children: [
          compact
              ? _compactHeader(context, title, back)
              : PageHeader(
                  compact: true,
                  leading: back,
                  actions: [_menu(context), ...widget.actions],
                  child: PageTitle(title, subtitle: subtitle, showLogo: back == null, compact: true)),
          if (widget.apiService.familyPlaces.several)
            Card(margin: const EdgeInsets.fromLTRB(20, 0, 20, 4), child: Padding(
              padding: const EdgeInsets.all(12), child: FamilyPlaceTitle(api: widget.apiService, legacy: const SizedBox.shrink()))),
          Expanded(
              child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: _body(context, errorMessage))),
        ]),
      ));
    }
    return holdBack(Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (back != null) back,
          _menu(context),
          ...widget.actions,
        ],
      ),
      body: _body(context, errorMessage),
    ));
  }

  Widget _compactHeader(BuildContext context, String title, Widget? back) {
    final pad = MediaQuery.paddingOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: pageBars(context),
      child: ColoredBox(
        color: context.colors.background,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20 + pad.left,
            pad.top + 4,
            14 + pad.right,
            4,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                if (back != null) ...[
                  back,
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Semantics(
                    header: true,
                    child: FamilyPlaceTitle(
                        api: widget.apiService,
                        legacy: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.headlineSmall,
                        )),
                  ),
                ),
                _menu(context),
                ...widget.actions,
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _goBack() {
    if (_history.isNotEmpty) _loadTree(focus: _history.last, back: true);
  }

  Widget _body(BuildContext context, String? errorMessage) {
    final copy = context.launchText;
    if (_isLoading || _preparing && !_listView) {
      return const LoadingTree();
    }
    if (errorMessage != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(errorMessage, textAlign: TextAlign.center),
              if (!_expired)
                TextButton(style: context.redWords, 
                  onPressed: () => _loadTree(),
                  child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
                ),
              if (_away) _backToMe(context),
            ],
          ),
        ),
      );
    }
    final compact = MediaQuery.sizeOf(context).height < 500;
    final view = _listView
        ? ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: _listNodes(context, _treeRoot!, null),
          )
        : _graph(context);
    if (compact) {
      final pad = MediaQuery.paddingOf(context);
      return Column(
        children: [
          if (_staleAt != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: StaleNotice(
                  savedAt: _staleAt!,
                  onRetry: () => _refresh(_focusId, _request)),
            ),
          if (_away) _seenFrom(context),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: view),
                Positioned(
                  right: 16 + pad.right,
                  bottom: 10,
                  child: _compactButtons(context),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        if (_staleAt != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StaleNotice(
                savedAt: _staleAt!,
                onRetry: () => _refresh(_focusId, _request)),
          ),
        if (_away) _seenFrom(context),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: Semantics(
                  sortKey: const OrdinalSortKey(1),
                  explicitChildNodes: true,
                  child: view,
                ),
              ),
              if (!_listView && _hints)
                Positioned(
                  left: 16,
                  right: 88,
                  bottom: 14,
                  child: IgnorePointer(
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: context.colors.background.withValues(alpha: 0.97),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          child: Text(
                            copy(
                                ne: 'ठूलो पार्न दुई पटक छुनुहोस्',
                                en: 'Tap twice to make it bigger'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_way == null)
                Positioned(
                  right: 12,
                  bottom: 10,
                  child: Semantics(
                    sortKey: const OrdinalSortKey(20),
                    explicitChildNodes: true,
                    child: _floatingButtons(context),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Round "find me" above the 56 px round red "+" button at the lower right.
  /// "Find me" is shown only when the member is out of view, zoomed too small
  /// to read, or viewing someone else's tree.
  Widget _floatingButtons(BuildContext context) {
    final copy = context.launchText;
    final add = copy(ne: 'नातेदार थप्नुहोस्', en: 'Add relative');
    final canAdd =
        widget.apiService.authToken != null && _treeRoot?.nameOnly != true;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final still = MediaQuery.disableAnimationsOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (!_listView)
          ValueListenableBuilder<Matrix4>(
            valueListenable: _transform,
            builder: (context, _, __) {
              final show = _shouldShowFindMe(_viewportSize());
              return IgnorePointer(
                ignoring: !show,
                child: ExcludeSemantics(
                  excluding: !show,
                  child: AnimatedOpacity(
                    opacity: show ? 1 : 0,
                    duration: Duration(milliseconds: still ? 0 : 180),
                    child: Padding(
                      padding: EdgeInsets.only(bottom: canAdd ? 10 : 0),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: context.colors.surface,
                            boxShadow: [
                              BoxShadow(
                                color: context.colors.shadow
                                    .withValues(alpha: dark ? .35 : .14),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: IconButton(
                            key: const ValueKey('tree-find-me'),
                            tooltip: widget.myPersonId == null || _away
                                ? copy(
                                    ne: 'बीचमा ल्याउनुहोस्',
                                    en: 'Back to the middle')
                                : copy(
                                    ne: 'मलाई देखाउनुहोस्', en: 'Find me'),
                            onPressed: () {
                              _moved = false;
                              _fit(showClose: true);
                            },
                            icon: AppIcon(AppGlyph.target,
                                size: 20, color: context.colors.text),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        if (canAdd)
          _roundAddButton(
            context,
            label: add,
            small: false,
            onPressed: () => _addRelative(_treeRoot!),
          ),
      ],
    );
  }

  Widget _compactButtons(BuildContext context) {
    final copy = context.launchText;
    final add = copy(ne: 'नातेदार थप्नुहोस्', en: 'Add relative');
    final canAdd =
        widget.apiService.authToken != null && _treeRoot?.nameOnly != true;
    final alone = canAdd &&
        _treeRoot!.id == widget.myPersonId &&
        _treeRoot!.spouses.isEmpty &&
        _treeRoot!.children.isEmpty &&
        _treeRoot!.ancestors.isEmpty;
    final still = MediaQuery.disableAnimationsOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canAdd)
          _roundAddButton(
            context,
            label: add,
            small: true,
            quiet: alone,
            onPressed: () => _addRelative(_treeRoot!),
          ),
        if (!_listView)
          ValueListenableBuilder<Matrix4>(
            valueListenable: _transform,
            builder: (context, _, __) {
              final show = _shouldShowFindMe(_viewportSize());
              return IgnorePointer(
                ignoring: !show,
                child: ExcludeSemantics(
                  excluding: !show,
                  child: AnimatedOpacity(
                    opacity: show ? 1 : 0,
                    duration: Duration(milliseconds: still ? 0 : 180),
                    child: Padding(
                      padding: EdgeInsets.only(left: canAdd ? 8 : 0),
                      child: FloatingActionButton.small(
                        key: const ValueKey('tree-find-me'),
                        heroTag: null,
                        backgroundColor: context.colors.sheet,
                        foregroundColor: context.colors.text,
                        tooltip: widget.myPersonId == null || _away
                            ? copy(
                                ne: 'बीचमा ल्याउनुहोस्',
                                en: 'Back to the middle')
                            : copy(ne: 'मलाई देखाउनुहोस्', en: 'Find me'),
                        onPressed: () {
                          _moved = false;
                          _fit(showClose: true);
                        },
                        child: const AppIcon(AppGlyph.target),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  /// True only when the reader is out of view, zoomed too small to read, or
  /// the tree is centred on someone else.
  bool _shouldShowFindMe(Size viewport) {
    if (_listView || _way != null || _openPending || _treeRoot == null) {
      return false;
    }
    if (_away) return true;
    final plan = _plan;
    if (plan == null) return false;
    final matrix = _transform.value;
    final scale = matrix.getMaxScaleOnAxis();
    if (scale < _readableScale - 0.001) return true;
    final targetPath = widget.myPersonId != null
        ? (_pathOf(widget.myPersonId!) ?? _me)
        : _me;
    final myCard = plan.cards[targetPath];
    if (myCard == null) return true;
    final screenCard = MatrixUtils.transformRect(matrix, myCard);
    return screenCard.left < -1 ||
        screenCard.right > viewport.width + 1 ||
        screenCard.top < -1 ||
        screenCard.bottom > viewport.height + 1;
  }

  Widget _roundAddButton(
    BuildContext context, {
    required String label,
    required bool small,
    bool quiet = false,
    required VoidCallback onPressed,
  }) {
    final fill = quiet ? context.colors.stone : AppTheme.sindoor;
    final ink = quiet ? context.colors.text : AppTheme.onSindoor;
    if (small) {
      return Semantics(
        container: true,
        button: true,
        label: label,
        onTap: onPressed,
        excludeSemantics: true,
        child: FloatingActionButton.small(
          key: const ValueKey('tree-add'),
          heroTag: null,
          backgroundColor: fill,
          foregroundColor: ink,
          tooltip: label,
          onPressed: onPressed,
          child: AppIcon(AppGlyph.addPerson, size: 22, color: ink),
        ),
      );
    }
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: SizedBox(
        width: 56,
        height: 56,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: context.colors.shadow.withValues(alpha: .28),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: FloatingActionButton(
            key: const ValueKey('tree-add'),
            heroTag: null,
            elevation: 0,
            shape: const CircleBorder(),
            backgroundColor: fill,
            foregroundColor: ink,
            tooltip: label,
            onPressed: onPressed,
            child: const AppIcon(AppGlyph.plus, size: 28, stroke: 2.2),
          ),
        ),
      ),
    );
  }

  /// Removes unused legacy wide button helper? Keep only compactButtons.

  /// Everything done now and then, in words.
  Widget _menu(BuildContext context) {
    final copy = context.launchText;
    final ready = !_isLoading && !_expired && _treeRoot != null;
    PopupMenuItem<VoidCallback> item(
            Key key, Widget icon, String words, VoidCallback act) =>
        PopupMenuItem(
          key: key,
          value: act,
          child: Row(children: [
            icon,
            const SizedBox(width: 16),
            Flexible(child: Text(words)),
          ]),
        );
    return PopupMenuButton<VoidCallback>(
      key: const ValueKey('tree-menu'),
      icon: const AppIcon(AppGlyph.more),
      tooltip: copy(ne: 'थप', en: 'More'),
      enabled: ready,
      onSelected: (act) => act(),
      itemBuilder: (_) => [
        item(
            const ValueKey('tree-list'),
            _listView
                ? const AppIcon(AppGlyph.tree)
                : const AppIcon(AppGlyph.list),
            _listView
                ? copy(ne: 'वंशवृक्षमा हेर्नुहोस्', en: 'See as a tree')
                : copy(ne: 'सूचीमा हेर्नुहोस्', en: 'See as a list'),
            _switchView),
        if (!_listView)
          item(
              const ValueKey('tree-layout'),
              RotatedBox(
                  quarterTurns: _sideways ? 0 : 3,
                  child: const AppIcon(AppGlyph.tree)),
              _sideways
                  ? copy(ne: 'माथिदेखि तल', en: 'Top to bottom')
                  : copy(ne: 'बायाँदेखि दायाँ', en: 'Sideways'),
              _turn),
        item(
            const ValueKey('tree-show'),
            const AppIcon(AppGlyph.people),
            copy(ne: 'कसलाई देखाउने?', en: 'Who to show'),
            _chooseShown),
        if (!_listView)
          item(
              const ValueKey('tree-share'),
              const AppIcon(AppGlyph.share),
              copy(ne: 'फोटो पठाउनुहोस्', en: 'Share a picture'),
              _sharePicture),
        // The phone side that writes the file is Android only.
        if (defaultTargetPlatform == TargetPlatform.android)
          item(
              const ValueKey('tree-book'),
              const AppIcon(AppGlyph.book),
              copy(ne: 'वंशावली पुस्तक बनाउनुहोस्', en: 'Make a family book'),
              () => _open(FamilyBookScreen(
                  apiService: widget.apiService, focusId: _focusId))),
      ],
    );
  }

  /// The drawing opens afresh: in the list somebody else may have been chosen.
  void _switchView() {
    setState(() {
      _listView = !_listView;
      if (!_listView) {
        _openPending = true;
        _drawn = _depth;
      }
    });
    if (!_listView) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
    }
  }

  /// Looking at someone else's part of the tree while we know where "me" is.
  bool get _away =>
      !_expired && widget.myPersonId != null && _focusId != widget.myPersonId;

  bool _isMe(TreeNode node) =>
      widget.myPersonId != null && node.id == widget.myPersonId;

  /// "Parent", "Child" and the rest are counted from the person in the middle,
  /// so say who that is whenever it is not the member.
  Widget _seenFrom(BuildContext context) {
    final name = _nodeName(context, _treeRoot!);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            context.launchText(
                ne: 'आमाबुबा, सन्तान जस्ता शब्द $name बाट गनिएका हुन्।',
                en: 'Words like parent and child are counted from $name.'),
            key: const ValueKey('tree-seen-from'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          _backToMe(context),
        ],
      ),
    );
  }

  Widget _backToMe(BuildContext context) => ActionChip(
        key: const ValueKey('tree-back-to-me'),
        avatar: const AppIcon(AppGlyph.home, size: 18),
        label:
            Text(context.launchText(ne: 'मकहाँ फर्कनुहोस्', en: 'Back to me')),
        onPressed: () => _loadTree(focus: widget.myPersonId),
      );

  /// Which side of the family is drawn, and how far.
  void _chooseShown() {
    if (!_current()) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) {
        final copy = context.launchText;
        final theme = Theme.of(sheet).textTheme;
        Widget choice(Key key, String words, bool chosen, VoidCallback act) =>
            ChoiceChip(
                key: key,
                label: Text(words),
                selected: chosen,
                onSelected: (_) {
                  Navigator.pop(sheet);
                  act();
                });
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(copy(ne: 'कसलाई देखाउने?', en: 'Who to show'),
                    style: theme.titleLarge),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (direction, words) in [
                    ('All', copy(ne: 'सबै', en: 'Everyone')),
                    (
                      'Ancestors',
                      copy(ne: 'आमाबुबातिर', en: 'Parents and before')
                    ),
                    (
                      'Descendants',
                      copy(ne: 'छोराछोरीतिर', en: 'Children and after')
                    ),
                  ])
                    choice(ValueKey('tree-direction-$direction'), words,
                        _direction == direction, () => _setDirection(direction)),
                ]),
                const SizedBox(height: 24),
                Text(copy(ne: 'कति पुस्तासम्म?', en: 'How many generations'),
                    style: theme.titleLarge),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (var n = TreeDepth.lowest; n <= TreeDepth.highest; n++)
                    choice(ValueKey('tree-depth-$n'), context.bsNumber(n),
                        _depth == n, () => _setDepth(n)),
                ]),
              ],
            ),
          ),
        );
      },
    );
  }

  void _setDirection(String direction) {
    if (!_current()) return;
    setState(() {
      _direction = direction;
      _openPending = true;
      _drawn = _depth;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
  }

  Future<void> _addRelative(TreeNode node) async {
    if (!mounted || _expired) return;
    await showAddRelative(context,
        api: widget.apiService,
        personId: node.id,
        personName: _nodeName(context, node),
        isMe: _isMe(node));
    if (mounted && !_expired) await _loadWaiting(refit: true);
  }

  Widget _graph(BuildContext context) {
    final copy = context.launchText;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      customSemanticsActions: {
        CustomSemanticsAction(label: copy(ne: 'ठूलो पार्नुहोस्', en: 'Zoom in')):
            () => _zoomBy(1.4),
        CustomSemanticsAction(
            label: copy(ne: 'सानो पार्नुहोस्', en: 'Zoom out')): () => _zoomBy(
            1 / 1.4),
      },
      child: Stack(children: [
        Positioned.fill(
          key: _viewportKey,
          child: RepaintBoundary(
            key: _windowKey,
            child: GestureDetector(
            key: const ValueKey('tree-double-tap'),
            onDoubleTapDown: (details) => _tapped = details.localPosition,
            onDoubleTap: _toggleZoom,
            child: InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              boundaryMargin: _margin(),
              minScale: _lowestScale,
              maxScale: _highestScale,
              onInteractionStart: (_) {
                _moved = true;
                _motion.stop();
              },
              // Out of sight until it has its size and place.
              child: Opacity(
                opacity: _openPending ? 0 : 1,
                child: Padding(
                  key: _graphKey,
                  padding: EdgeInsets.zero,
                  child: Theme(
                    data: _drawLight
                        ? AppTheme.tabLook(AppTheme.light)
                        : Theme.of(context),
                    child: RepaintBoundary(
                      key: _pictureKey,
                      child: Builder(builder: _drawing),
                    ),
                  ),
                ),
              ),
            ),
            ),
          ),
        ),
        if (!_openPending)
          Positioned.fill(child: TreeEdges(view: _transform, plan: () => _plan)),
        if (!_openPending && !_forPicture)
          Positioned.fill(
              child: TreeOverview(
            view: _transform,
            plan: () => _plan,
            open: _mapOpen,
            onOpen: (open) {
              TreeViewPrefs.writeMinimapOpen(open);
              super.setState(() => _mapOpen = open);
            },
            onGo: _goTo,
          )),
        if (_way != null) Positioned(left: 8, right: 8, bottom: 4, child: _wayWords(context)),
      ]),
    );
  }

  /// Under this the drawing is made of widgets all at once, as it always
  /// was; above it only what is near the screen is built.
  Widget _drawing(BuildContext context) {
    final made = (
      _revision,
      context.usesNepali,
      Theme.of(context).brightness,
      MediaQuery.textScalerOf(context),
    );
    var sheet = _sheet;
    if (sheet == null || sheet.made != made) {
      final drawing = _Drawing();
      final root = _spot(context, _treeRoot!, drawing, path: _me, level: 0);
      _places = {
        for (final entry in drawing.people.entries)
          entry.key: entry.value.personId,
      };
      if (drawing.length > treeLargeAbove) {
        sheet = _Sheet(
            made,
            drawing.large(context, root, _sideways,
                _cardWidth(context, drawing.people.values)));
        _sheet = sheet;
      } else {
        _sheet = null;
        return _small(context, drawing, root);
      }
    }
    return TreeWindow(
      drawn: sheet.drawn!,
      view: _transform,
      viewport: _viewportSize,
      level: _forPicture ? TreeLevel.near : _level,
      lit: _forPicture ? null : _way?.idSet,
      sideways: _sideways,
      isSelf: _isMe(_treeRoot!),
      focusName: _nodeName(context, _treeRoot!),
      forPicture: _forPicture,
      onFar: _comeTo,
    );
  }

  Widget _small(BuildContext context, _Drawing drawing, TreeSpot root) {
    drawing.alikeInRows(context, root);
    final people = drawing.people;
    final way = _forPicture ? null : _way?.idSet;
    final level = _forPicture ? TreeLevel.near : _level;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.colors;
    final isSelf = _isMe(_treeRoot!);
    final focusName = _nodeName(context, _treeRoot!);
    final faces = {
      for (final entry in people.entries) entry.key: entry.value.faceSize,
    };
    final canvas = TreeCanvas(
      key: _canvasKey,
      root: root,
      line: treeGold(context),
      sideways: _sideways,
      accent: colors.accent,
      ringGround: colors.background,
      ringStroke: treeRingGold(context),
      faces: faces,
      cardWidth: _cardWidth(context, people.values),
      bandHead: treeBandLabelHeight *
          treeLabelScale(MediaQuery.textScalerOf(context)),
      bandStyle: TreeBandStyle(
        sideways: _sideways,
        dark: dark,
        nepali: context.usesNepali,
        isSelf: isSelf,
        focusName: focusName,
        labelStyle: Theme.of(context).textTheme.bodySmall,
        forPicture: _forPicture,
      ),
      view: _transform,
      viewMatrix: () => _transform.value,
      viewport: _viewportSize,
      lit: way == null ? null : (line) => treeLineLit(line, way, people),
      slots: drawing.inOrder(root, way),
    );
    // Farther off the same places hold round pictures: the cards keep their
    // room, so nothing moves when one takes over from the other.
    final plan = _plan;
    final far = level != TreeLevel.near && plan != null;
    final still = MediaQuery.disableAnimationsOf(context);
    return Stack(children: [
      Visibility(
          visible: !far,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: canvas),
      if (far)
        TweenAnimationBuilder<double>(
          key: ValueKey(level),
          tween: Tween(begin: still ? 1 : 0, end: 1),
          duration: Duration(milliseconds: still ? 0 : 180),
          builder: (context, value, child) =>
              Opacity(opacity: value, child: child),
          child: TreeWindow(
            drawn: TreeDrawn(
                plan: plan,
                people: people,
                order: drawing.order(root)),
            view: _transform,
            viewport: _viewportSize,
            level: level,
            lit: way,
            sideways: _sideways,
            isSelf: isSelf,
            focusName: focusName,
            forPicture: _forPicture,
            onFar: _comeTo,
          ),
        ),
    ]);
  }

  Size _viewportSize() {
    final ctx = _viewportKey.currentContext;
    if (ctx != null && ctx.mounted) {
      final viewport = ctx.findRenderObject() as RenderBox?;
      if (viewport != null && viewport.attached && viewport.hasSize) {
        return viewport.size;
      }
    }
    return mounted ? MediaQuery.sizeOf(context) : const Size(390, 844);
  }

  /// The place [path] in the middle, close enough to read.
  void _comeTo(String path) {
    final card = _plan?.cards[path];
    if (card == null) return;
    _moved = true;
    final scale = math.max(_readableScale, .9);
    _glide(_transform.value.clone(),
        _matrix(_viewportSize().center(Offset.zero) - card.center * scale, scale));
  }

  /// This point of the drawing in the middle, at the same size.
  void _goTo(Offset point) {
    _moved = true;
    _motion.stop();
    final scale = _transform.value.getMaxScaleOnAxis();
    _transform.value =
        _matrix(_viewportSize().center(Offset.zero) - point * scale, scale);
  }

  /// The place of each person who is drawn.
  String? _pathOf(String personId) {
    final plan = _plan;
    if (plan == null) return null;
    for (final path in plan.cards.keys) {
      if (_places[path] == personId) return path;
    }
    return null;
  }

  /// Who stands at each place of the last drawing.
  Map<String, String> _places = const {};

  bool _canFold(TreeNode node) =>
      node.children.isNotEmpty && _direction != 'Ancestors';

  /// Puts the children of [personId] away or back; that person stays where
  /// they are on the screen.
  void _fold(String personId) {
    final before = _plan?.cards[_pathOf(personId)]?.topLeft;
    _motion.stop();
    _moved = true;
    setState(() {
      if (!_folded.remove(personId)) _folded.add(personId);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final after = _plan?.cards[_pathOf(personId)]?.topLeft;
      if (!mounted || before == null || after == null) return;
      final now = _transform.value;
      final scale = now.getMaxScaleOnAxis();
      final move = now.getTranslation();
      _transform.value =
          _matrix(Offset(move.x, move.y) - (after - before) * scale, scale);
      super.setState(() {});
    });
  }

  /// Everybody below [node] as loaded, with their spouses, each once.
  static int _below(TreeNode node) {
    final seen = <String>{};
    void walk(TreeNode node) {
      for (final child in node.children) {
        seen.add(child.id);
        seen.addAll(child.spouses.map((spouse) => spouse.id));
        walk(child);
      }
    }

    walk(node);
    return seen.length;
  }

  Widget _unfoldChip(BuildContext context, TreeNode node) {
    final copy = context.launchText;
    final count = _below(node);
    final number = context.bsNumber(count);
    return Semantics(
      button: true,
      onTap: () => _fold(node.id),
      label: copy(
          ne: '${_nodeName(context, node)} मुनिका $number जना देखाउनुहोस्',
          en: 'Show $count ${count == 1 ? 'person' : 'people'} under ${_nodeName(context, node)}'),
      excludeSemantics: true,
      child: _groupPill(
        context,
        key: ValueKey('tree-unfold-${node.id}'),
        text: copy(
            ne: '+$number जना',
            en: '+$count ${count == 1 ? 'person' : 'people'}'),
        onPressed: () => _fold(node.id),
      ),
    );
  }

  /// Soft pill with two overlapping circles representing a folded group.
  Widget _groupPill(
    BuildContext context, {
    required Key key,
    required String text,
    required VoidCallback? onPressed,
  }) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pal = dark ? HeritageAvatar.darkPalette : HeritageAvatar.palette;
    final c1 = Color.lerp(pal[0].$1, pal[0].$2, dark ? .55 : .35)!;
    final c2 = Color.lerp(pal[4].$1, pal[4].$2, dark ? .55 : .35)!;
    final ring = colors.surface;
    Widget dot(Color fill) => DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, color: ring),
          child: Padding(
            padding: const EdgeInsets.all(1.5),
            child: SizedBox(
              width: 14,
              height: 14,
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
              ),
            ),
          ),
        );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(24),
          onTap: onPressed,
          child: SizedBox(
            height: 48,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(19),
                  boxShadow: [
                    BoxShadow(
                      color:
                          colors.shadow.withValues(alpha: dark ? .32 : .12),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Container(
                  height: 38,
                  padding: const EdgeInsets.fromLTRB(6, 0, 10, 0),
                  alignment: Alignment.center,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // The two small rounds are only decoration: large
                        // letters get their room.
                        if (!treeLargeWords(
                            MediaQuery.textScalerOf(context))) ...[
                        SizedBox(
                          width: 26,
                          height: 17,
                          child: Stack(
                            children: [
                              Positioned(left: 0, top: 0, child: dot(c1)),
                              Positioned(left: 9, top: 0, child: dot(c2)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 5),
                        ] else
                          const SizedBox(width: 4),
                        Text(
                          text,
                          maxLines: 1,
                          style: _chipWords.copyWith(
                            fontSize: 13,
                            color: colors.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The confirmed way from the member to [node] through what is loaded.
  LocalTreePath? _wayTo(TreeNode node) {
    final me = widget.myPersonId, root = _treeRoot;
    if (me == null || root == null) return null;
    return findTreePath(root, me, node.id);
  }

  void _showWay(TreeNode node) {
    final way = _wayTo(node);
    if (way == null || !_current()) return;
    // Only an opened family or the list changes the drawing itself.
    final opened = _listView || way.personIds.any(_folded.contains);
    (opened ? setState : super.setState)(() {
      _listView = false;
      _folded.removeAll(way.personIds);
      _way = way;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final path = _pathOf(node.id);
      if (path != null && mounted) _comeTo(path);
    });
  }

  /// The way in words, one step on each line.
  Widget _wayWords(BuildContext context) {
    final steps = _way!
        .describe(
            nepali: context.usesNepali,
            nameOf: (node) => _nodeName(context, node))
        .split(' → ');
    return Material(
      key: const ValueKey('tree-way'),
      color: context.colors.surface,
      elevation: 3,
      borderRadius: BorderRadius.circular(20),
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: math.min(220, MediaQuery.sizeOf(context).height * .3)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 10, 0, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, step) in steps.indexed)
                      Text(i == 0 ? step : '${context.bsNumber(i)}. $step',
                          style: Theme.of(context).textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('tree-way-close'),
            tooltip: context.launchText(ne: 'बन्द गर्नुहोस्', en: 'Close'),
            onPressed: () => super.setState(() => _way = null),
            icon: const AppIcon(AppGlyph.close, size: 20),
          ),
        ]),
      ),
    );
  }

  /// Top to bottom or sideways, with the same person in the middle.
  void _turn() {
    final plan = _plan;
    String? middle;
    if (plan != null && !_listView) {
      final centre = _transform.toScene(_viewportSize().center(Offset.zero));
      var nearest = double.infinity;
      for (final MapEntry(key: path, value: card) in plan.cards.entries) {
        final away = (card.center - centre).distanceSquared;
        if (away < nearest) (middle, nearest) = (path, away);
      }
    }
    _motion.stop();
    TreeViewPrefs.writeLayout(_sideways
        ? TreeLayoutChoice.topToBottom
        : TreeLayoutChoice.sideways);
    _moved = true;
    setState(() => _sideways = !_sideways);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _plan?.cards[middle];
      if (!mounted || card == null) return;
      final scale = _transform.value.getMaxScaleOnAxis();
      _transform.value = _matrix(
          _viewportSize().center(Offset.zero) - card.center * scale, scale);
      super.setState(() {});
    });
  }

  /// Room to move past the edge. Extra room at the bottom and right guarantees
  /// nobody ever stays stuck behind the floating red "+" button.
  EdgeInsets _margin() {
    final plan = _plan;
    const usual = 240.0;
    const extraRight = 104.0;
    const extraBottom = 136.0;
    if (plan == null || plan.cards.length < 20) {
      return const EdgeInsets.fromLTRB(
          usual, usual, usual + extraRight, usual + extraBottom);
    }
    final screen = _viewportSize(), lowest = _lowestScale;
    double room(double view, double full) =>
        math.max(usual, (view / lowest - full) / 2);
    final h = room(screen.width, plan.size.width);
    final v = room(screen.height, plan.size.height);
    return EdgeInsets.fromLTRB(h, v, h + extraRight, v + extraBottom);
  }

  /// Opens with every name readable, around the person in focus.
  /// When [showClose] is true (the find-me button), the whole close family
  /// (parents, spouses, children and any attached chips) is fitted between the
  /// header and the bottom button bar using the real measured card heights.
  void _fit({bool showClose = false}) {
    if (!mounted) return;
    final open = _openPending;
    _motion.stop();
    if (_listView || _treeRoot == null) {
      _openPending = false;
      return;
    }
    final graph = _graphKey.currentContext?.findRenderObject() as RenderBox?;
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (graph == null ||
        viewport == null ||
        !graph.hasSize ||
        !viewport.hasSize) {
      return;
    }
    final usableHeight = math.max(1.0, viewport.size.height - 20);
    double fit(Size size) =>
        math.min(viewport.size.width / size.width, usableHeight / size.height);
    // Rather fewer generations than small names or half cards.
    if (open &&
        !_ownDepth &&
        _sheet == null &&
        fit(graph.size) < _readableScale &&
        _drawn > 1) {
      setState(() => _drawn--);
      WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
      return;
    }
    if (open) {
      // The drawing itself has not changed.
      super.setState(() => _openPending = false);
      unawaited(_readBothParents());
      unawaited(_readCloseFamily());
    }
    final plan = _plan!;
    final me = plan.cards[_me]!;
    final bounds = Offset.zero & graph.size;
    // As much as can be read at once: everybody, or the person in focus with
    // parents, spouses and children, or fewer of them.
    var shown = bounds;
    var fitClose = showClose && fit(shown.size) < _readableScale;
    if (fit(shown.size) < _readableScale) {
      final beside = plan.cards.keys.where((id) => _besides.hasMatch(id));
      final parents = plan.cards.keys.where((id) => _parents.hasMatch(id));
      final kids = plan.cards.keys.where((id) => _children.hasMatch(id));
      final closeWithKidsIds = [_me, ...beside, ...parents, ...kids];
      final closeIds = [_me, ...beside, ...parents];
      final closeWithKidsParts = plan.aroundWithParts(closeWithKidsIds)!;
      final closeWithKids = plan.around(closeWithKidsIds)!;
      final closeParts = plan.aroundWithParts(closeIds)!;
      final close = plan.around(closeIds)!;
      // Hundreds of children are not brought in all at once: then the
      // person and those beside them, at a size that is read.
      fitClose = showClose && fit(closeWithKidsParts.size) >= .3;
      if (fitClose) {
        // Bring the whole close family into view, measured from real cards.
        shown = closeWithKidsParts.inflate(6).intersect(bounds);
      } else {
        shown = [
          closeWithKidsParts,
          closeWithKids,
          closeParts,
          close,
          plan.around([_me, ...parents])!,
          plan.around([_me, ...beside])!,
          me,
        ]
            .map((rect) => rect.inflate(6).intersect(bounds))
            .firstWhere((rect) => fit(rect.size) >= _readableScale,
                orElse: () => me.inflate(6).intersect(bounds));
      }
    }
    // Rather a little smaller than cards cut off at the side.
    final wide = viewport.size.width / graph.size.width;
    final scale = _fittedScale = (fitClose
            ? fit(shown.size).clamp(.35, 1.0)
            : math
                .min(fit(shown.size), wide < _readableScale ? 1.0 : wide)
                .clamp(_readableScale, 1.0))
        .toDouble();
    // The person in focus as near the middle as can be while [shown] stays on
    // the screen, and everybody does when all of them fit.
    double place(
        double view, double full, double from, double to, double focus) {
      final want = view / 2 - focus * scale;
      final spare = view - full * scale;
      if (spare >= 0) return want.clamp(0, spare).toDouble();
      final low = view - to * scale, high = -from * scale;
      return (low <= high
              ? want.clamp(low, high)
              : view / 2 - (from + to) / 2 * scale)
          .clamp(spare, 0)
          .toDouble();
    }

    var dx = place(viewport.size.width, graph.size.width, shown.left,
        shown.right, me.center.dx);
    var dy = place(math.max(0, viewport.size.height - 20), graph.size.height,
        shown.top, shown.bottom, me.center.dy);
    // Keep a fully visible small tree close to the family switch bar.
    if (widget.asTab && widget.apiService.familyPlaces.several &&
        graph.size.height * scale <= viewport.size.height - 20) {
      dy = 8;
    }
    final canAdd =
        widget.apiService.authToken != null && _treeRoot?.nameOnly != true;
    if (canAdd) {
      // Keep the closest family clear of the round red "+" button on opening
      // whenever there is room above or to the left.
      final maxBottom = viewport.size.height - 76.0;
      if (shown.bottom * scale + dy > maxBottom) {
        final shiftUp = (shown.bottom * scale + dy) - maxBottom;
        final roomAbove = shown.top * scale + dy;
        if (roomAbove > 0) {
          dy -= math.min(shiftUp, roomAbove);
        }
      }
      final maxRight = viewport.size.width - 72.0;
      if (shown.bottom * scale + dy > maxBottom &&
          shown.right * scale + dx > maxRight) {
        final shiftLeft = (shown.right * scale + dx) - maxRight;
        final roomLeft = shown.left * scale + dx;
        if (roomLeft > 0) {
          dx -= math.min(shiftLeft, roomLeft);
        }
      }
    }
    final target = _matrix(Offset(dx, dy), scale);
    if (!open) {
      _glide(_transform.value.clone(), target);
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _transform.value = target;
      return;
    }
    _opening = _Opening(
      focus: me.center,
      centre: viewport.size.center(Offset.zero),
      scale: scale,
      target: target,
    );
    _transform.value = _opening!.at(0);
    _motion.forward(from: 0);
  }

  /// Places right beside, one step above, and one step below the person in focus.
  static final _besides = RegExp(r'^0\.(s|w|b)\d+$'),
      _parents = RegExp(r'^0\.a(\d+|\.w\d+)$'),
      _children = RegExp(r'^0\.c(\d+|\.w\d+)$');

  void _step() {
    final opening = _opening;
    if (opening == null) return;
    _transform.value = opening.at(Curves.easeOutCubic.transform(_motion.value));
  }

  /// How close the tree was when it opened.
  double _fittedScale = 1;

  static const _highestScale = 2.5;

  /// A family of some size can be held far enough off to be seen whole.
  double get _lowestScale {
    final plan = _plan;
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (plan == null ||
        plan.cards.length < 20 ||
        viewport == null ||
        !viewport.hasSize) {
      return .35;
    }
    final all = math.min(viewport.size.width / plan.size.width,
        viewport.size.height / plan.size.height);
    return all.clamp(.04, .35).toDouble();
  }

  /// Names stay readable on opening while letting 4 generations fit comfortably
  /// on a normal phone screen.
  double get _readableScale =>
      12.5 /
      TreePerson.nameSize /
      (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(1.0, 1.15);

  /// Closer to the place that was tapped, or back to where it opened.
  void _toggleZoom() {
    if (_hints) super.setState(() => _hints = false);
    if (_transform.value.getMaxScaleOnAxis() > _fittedScale * 1.25) {
      _moved = false;
      _fit();
    } else {
      _zoomBy(1.7, at: _tapped);
    }
  }

  void _zoomBy(double factor, {Offset? at}) {
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize) return;
    if (_hints) super.setState(() => _hints = false);
    _moved = true;
    _motion.stop();
    final from = _transform.value.clone();
    final now = from.getMaxScaleOnAxis();
    final next = (now * factor).clamp(_lowestScale, _highestScale);
    final point = at ?? viewport.size.center(Offset.zero);
    final move = from.getTranslation();
    // The point under the finger stays under the finger.
    final target = _matrix(
        point - (point - Offset(move.x, move.y)) * (next / now), next);
    _glide(from, target);
  }

  void _glide(Matrix4 from, Matrix4 target) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _transform.value = target;
      return;
    }
    _opening = _Glide(from, target);
    _motion.forward(from: 0);
  }

  bool _picturing = false;

  /// The tree is drawn light for the moment its picture is taken.
  bool _drawLight = false;

  /// Interactive buttons stay out of the exported picture in both modes.
  bool _forPicture = false;

  Future<void> _sharePicture() async {
    // A whole large family would be too small to read: what is on the screen.
    final drawn = (_sheet == null ? _pictureKey : _windowKey)
        .currentContext
        ?.findRenderObject();
    final root = _treeRoot;
    if (_picturing ||
        _expired ||
        root == null ||
        drawn is! RenderRepaintBoundary) {
      return;
    }
    _picturing = true;
    try {
      // The picture leaves the phone, so it is light whatever the app's mode,
      // and leaves out people nobody has confirmed and folded-branch buttons.
      final dark = Theme.of(context).brightness == Brightness.dark;
      setState(() {
        _drawLight = dark;
        _showWaiting = false;
        _forPicture = true;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _expired) return;
      final size = drawn.size;
      final image = await drawn.toImage(
          pixelRatio: math.min(2.0, 2400 / size.longestSide));
      if (mounted) {
        setState(() {
          _drawLight = false;
          _showWaiting = true;
          _forPicture = false;
        });
      }
      if (!mounted || _expired) {
        image.dispose();
        return;
      }
      await showTreePicture(context,
          tree: image, treeSize: size, name: _nodeName(context, root));
    } finally {
      _picturing = false;
      if (mounted && (_drawLight || !_showWaiting || _forPicture)) {
        setState(() {
          _drawLight = false;
          _showWaiting = true;
          _forPicture = false;
        });
      }
    }
  }

  void _open(Widget screen) {
    if (!mounted || _expired) return;
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));
  }

  bool _isParentPair(TreeNode node) {
    if (node.ancestors.length < 2) return false;
    final p0 = node.ancestors[0];
    final p1 = node.ancestors[1];
    if (p0.spouses.any((s) => s.id == p1.id) ||
        p1.spouses.any((s) => s.id == p0.id)) {
      return true;
    }
    return (_spousesOf[p0.id]?.contains(p1.id) ?? false) ||
        (_spousesOf[p1.id]?.contains(p0.id) ?? false);
  }

  /// Counts real loaded people reachable from [node] (including drawn siblings,
  /// excluding empty places and waiting additions).
  int _realPeopleCount(TreeNode root) {
    final seen = <String>{};
    void walk(TreeNode node, int depth) {
      if (!seen.add(node.id)) return;
      for (final s in node.spouses) {
        seen.add(s.id);
      }
      if (depth >= _drawn) return;
      for (final a in node.ancestors) {
        walk(a, depth + 1);
      }
      if (!_folded.contains(node.id)) {
        for (final c in node.children) {
          walk(c, depth + 1);
        }
      }
    }
    walk(root, 0);
    for (final s in _siblingNodes.values) {
      seen.add(s.id);
      for (final sp in s.spouses) {
        seen.add(sp.id);
      }
    }
    return seen.length;
  }

  /// The place of [node] with everybody drawn around them; their cards go
  /// into [drawing]. [level] counts generations from the focus person along the
  /// direct line: parents are 1, children -1. It is null for anyone off it.
  TreeSpot _spot(
    BuildContext context,
    TreeNode node,
    _Drawing drawing, {
    required String path,
    required int? level,
    bool isRootSibling = false,
  }) {
    final isRoot = path == _me;
    final room = '.'.allMatches(path).length < _drawn;
    final up =
        !isRootSibling && _direction != 'Descendants' && node.ancestors.isNotEmpty;
    final folded = _folded.contains(node.id);
    final down =
        _direction != 'Ancestors' && node.children.isNotEmpty && !folded;
    // Someone reached from below has their parents to show, not the way back.
    final cutUp = up && !room && !path.contains('.c');
    final cutDown = down && !room && !path.contains('.a');

    // Subtract drawn siblings from each parent's hiddenChildren chip count so
    // a sister who is already drawn right beside you never shows "+1 more child".
    var hiddenDown = cutDown ? node.children.length : 0;
    var serverHiddenDown = node.hiddenChildren ?? 0;
    if (!isRoot && path.startsWith('0.a') && path.length <= 4) {
      final parentIdx = int.tryParse(path.substring(3));
      if (parentIdx != null) {
        final drawnForParent = _siblingParents.values
            .where((list) => list.contains(parentIdx))
            .length;
        serverHiddenDown = math.max(0, serverHiddenDown - drawnForParent);
      }
    }

    // The member's own waiting people, where the drawing has a place for them.
    final waiting =
        _showWaiting ? _waiting.on(node.id) : const <WaitingAddition>[];
    final above = _place(waiting, 'ADD_PARENT', !isRootSibling && !path.contains('.c'));
    final below = _place(waiting, 'ADD_CHILD', !path.contains('.a'));
    final beside = _place(waiting, 'ADD_SPOUSE', true);
    final elsewhere = [
      for (final item in waiting)
        if (![...above, ...below, ...beside].contains(item) &&
            _direction !=
                (item.type == 'ADD_PARENT' ? 'Descendants' : 'Ancestors'))
          item,
    ];

    // Empty dotted places for the signed-in person's own closest family.
    final missing = isRoot
        ? computeMissingPlaces(
            root: node,
            myPersonId: widget.myPersonId,
            canAdd: widget.apiService.authToken != null && !node.nameOnly,
            forPicture: _forPicture,
            nepali: context.usesNepali,
            realPeopleShown: _realPeopleCount(node),
            direction: _direction,
            knownUnder18: _meKnownUnder18,
            drawnSiblingsCount: _siblingNodes.length,
            anyParentHasHiddenSiblings: node.ancestors.any(
              (p) =>
                  ((p.hiddenChildren ?? 0) -
                          _siblingParents.values
                              .where((l) => l.contains(node.ancestors.indexOf(p)))
                              .length) >
                      0 ||
                  (p.hasMoreDescendants && _siblingNodes.isEmpty),
            ),
            waitingTypesOnRoot: {for (final w in waiting) w.type},
          )
        : const <MissingPlace>[];
    final addParent = missing
        .where((m) => m.kind == MissingPlaceKind.parent)
        .firstOrNull;
    final addSibling = missing
        .where((m) => m.kind == MissingPlaceKind.sibling)
        .firstOrNull;
    final addSpouse = missing
        .where((m) => m.kind == MissingPlaceKind.spouse)
        .firstOrNull;
    final addChild = missing
        .where((m) => m.kind == MissingPlaceKind.child)
        .firstOrNull;

    // Older generations are above, so what is folded there is above too.
    drawing.put(
      path,
      _person(context, node, level: level, isSibling: isRootSibling),
      above: _foldedUp(context, node, cutUp ? node.ancestors.length : 0),
      below: [
        if (folded && _canFold(node))
          if (!_forPicture) _unfoldChip(context, node) else ...const <Widget>[]
        else
          ..._foldedDown(context, node, hiddenDown,
              overrideHidden: serverHiddenDown),
        if (elsewhere.isNotEmpty)
          _waitingChip(
              context, elsewhere, node.id, _nodeName(context, node)),
      ],
    );
    for (var i = 0; i < node.spouses.length; i++) {
      final spouse = node.spouses[i];
      final hers =
          _showWaiting ? _waiting.on(spouse.id) : const <WaitingAddition>[];
      drawing.put(
        '$path.s$i',
        _person(context, spouse, spouse: true, level: level),
        below: [
          ..._foldedUp(context, spouse),
          ..._foldedDown(context, spouse, 0),
          if (hers.isNotEmpty)
            _waitingChip(context, hers, spouse.id, _nodeName(context, spouse)),
        ],
      );
    }

    // Add dotted empty places into drawing (never counted as people, never in list/picture).
    final parentSpots = <TreeSpot>[
      if (room && up)
        for (var i = 0; i < node.ancestors.length; i++)
          _spot(context, node.ancestors[i], drawing,
              path: '$path.a$i', level: level != null && level >= 0 ? level + 1 : null),
      for (var i = 0; i < above.length; i++)
        _waitingSpot(context, above[i], drawing,
            path: '$path.a.w$i',
            level: level != null && level >= 0 ? level + 1 : null),
    ];
    var parentPair = room && up && _isParentPair(node);
    if (addParent != null) {
      const addPath = '0.a_add';
      drawing.put(addPath, _addPlacePerson(context, node, addParent, faceSize: 68));
      parentSpots.add(const TreeSpot(addPath, waiting: true));
      if (parentSpots.length == 2 && node.ancestors.length == 1) {
        parentPair = true;
      }
    }

    final mateSpots = <TreeMate>[
      for (var i = 0; i < node.spouses.length; i++) TreeMate('$path.s$i'),
      ..._waitingMates(context, beside, drawing, path),
    ];
    int? addSpouseMateIdx;
    if (addSpouse != null) {
      const addPath = '0.s_add';
      drawing.put(addPath, _addPlacePerson(context, node, addSpouse, faceSize: 62));
      addSpouseMateIdx = mateSpots.length;
      mateSpots.add(const TreeMate(addPath, waiting: true));
    }

    final siblingSpots = <TreeSibling>[];
    if (isRoot && _direction != 'Ancestors') {
      var sIdx = 0;
      for (final entry in _siblingNodes.entries) {
        final sibPath = '0.b$sIdx';
        final sNode = entry.value;
        final pIdx = _siblingParents[entry.key] ?? const <int>[];
        if (pIdx.isEmpty) continue;
        final sSpot = _spot(context, sNode, drawing,
            path: sibPath, level: 0, isRootSibling: true);
        siblingSpots.add(TreeSibling(sSpot, parentIndices: pIdx));
        sIdx++;
      }
      if (addSibling != null) {
        const addPath = '0.b_add';
        drawing.put(
            addPath, _addPlacePerson(context, node, addSibling, faceSize: 62));
        final pIndices = parentSpots.isEmpty
            ? const <int>[]
            : [for (var i = 0; i < math.min(2, parentSpots.length); i++) i];
        siblingSpots.add(TreeSibling(
          const TreeSpot(addPath, waiting: true),
          parentIndices: pIndices,
          waiting: true,
        ));
      }
    }

    final higher = level != null && level >= 0 ? level + 1 : null;
    final lower = level != null && level <= 0 ? level - 1 : null;
    final kidSpots = <TreeKid>[
      if (room && down)
        for (var i = 0; i < node.children.length; i++)
          TreeKid(
              _spot(context, node.children[i], drawing,
                  path: '$path.c$i', level: lower),
              mate: _otherParent(node, node.children[i])),
      for (var i = 0; i < below.length; i++)
        TreeKid(_waitingSpot(context, below[i], drawing,
            path: '$path.c.w$i', level: lower)),
    ];
    if (addChild != null) {
      const addPath = '0.c_add';
      drawing.put(addPath, _addPlacePerson(context, node, addChild, faceSize: 60));
      kidSpots.add(TreeKid(
        const TreeSpot(addPath, waiting: true),
        mate: addSpouseMateIdx,
      ));
    }

    // Keep unused warning clean for `higher` when needed.
    assert(higher == null || higher >= 1);
    return TreeSpot(
      path,
      mates: mateSpots,
      parents: parentSpots,
      parentPair: parentPair,
      kids: kidSpots,
      siblings: siblingSpots,
    );
  }

  TreePerson _addPlacePerson(
    BuildContext context,
    TreeNode root,
    MissingPlace place, {
    required double faceSize,
  }) =>
      TreePerson(
        personId: '',
        name: place.label,
        avatar: const SizedBox.shrink(),
        faceSize: faceSize,
        isAddPlace: true,
        waiting: true,
        semanticsLabel: place.semanticsLabel,
        tapKey: ValueKey('tree-add-place-${place.kind.name}'),
        onTap: () async {
          if (!mounted || _expired) return;
          await showAddRelative(
            context,
            api: widget.apiService,
            personId: root.id,
            personName: _nodeName(context, root),
            type: place.addType,
            isMe: _isMe(root),
            relativeGender: place.kind == MissingPlaceKind.parent
                ? missingParentGender([for (final p in root.ancestors) p.gender])
                : null,
            relativeLabelEnglish: place.kind == MissingPlaceKind.parent
                ? missingParentLabel(
                    [for (final p in root.ancestors) p.gender], nepali: false)
                    .replaceFirst('Add ', '')
                : null,
          );
          if (mounted && !_expired) await _loadWaiting(refit: true);
        },
      );

  /// Which of the spouses of [node] is recorded as the other parent.
  int? _otherParent(TreeNode node, TreeNode child) {
    final at = node.spouses.indexWhere(
        (spouse) => _childrenOf[spouse.id]?.contains(child.id) ?? false);
    return at < 0 ? null : at;
  }

  /// Those of [type] that can be drawn here; [free] says the space on that side
  /// is not already taken by the way back to the person in focus.
  List<WaitingAddition> _place(
          List<WaitingAddition> waiting, String type, bool free) =>
      !free ||
              type == 'ADD_PARENT' && _direction == 'Descendants' ||
              type == 'ADD_CHILD' && _direction == 'Ancestors'
          ? const []
          : [
              for (final item in waiting)
                if (item.type == type) item,
            ];

  List<TreeMate> _waitingMates(BuildContext context,
      List<WaitingAddition> beside, _Drawing drawing, String path) {
    for (var i = 0; i < beside.length; i++) {
      _putWaiting(context, beside[i], drawing, '$path.w$i', spouse: true);
    }
    return [
      for (var i = 0; i < beside.length; i++)
        TreeMate('$path.w$i', waiting: true),
    ];
  }

  /// A waiting person above or below somebody, with everyone hung on them.
  TreeSpot _waitingSpot(
    BuildContext context,
    WaitingAddition item,
    _Drawing drawing, {
    required String path,
    required int? level,
  }) {
    final waiting = _waiting.onWaiting(item.id);
    final above = _place(waiting, 'ADD_PARENT', !path.contains('.c'));
    final below = _place(waiting, 'ADD_CHILD', !path.contains('.a'));
    final beside = _place(waiting, 'ADD_SPOUSE', true);
    _putWaiting(context, item, drawing, path, level: level, more: [
      for (final other in waiting)
        if (![...above, ...below, ...beside].contains(other)) other,
    ]);
    return TreeSpot(
      path,
      waiting: true,
      mates: _waitingMates(context, beside, drawing, path),
      parents: [
        for (var i = 0; i < above.length; i++)
          _waitingSpot(context, above[i], drawing,
              path: '$path.a.w$i',
              level: level != null && level >= 0 ? level + 1 : null),
      ],
      kids: [
        for (var i = 0; i < below.length; i++)
          TreeKid(_waitingSpot(context, below[i], drawing,
              path: '$path.c.w$i',
              level: level != null && level <= 0 ? level - 1 : null)),
      ],
    );
  }

  void _putWaiting(
    BuildContext context,
    WaitingAddition item,
    _Drawing drawing,
    String path, {
    int? level,
    bool spouse = false,
    List<WaitingAddition> more = const [],
  }) {
    final name = item.name(context);
    final relation = spouse
        ? context.launchText(ne: 'जीवनसाथी', en: 'Spouse')
        : _relation(context, level) ?? additionRelation(context, item.type);
    final line = waitingLine(context, item, _waiting);
    final others = [...more, if (spouse) ..._waiting.onWaiting(item.id)];
    drawing.put(
        path,
        TreePerson(
          personId: item.id,
          name: name,
          avatar: WaitingFace(name: name, size: TreePerson.face),
          lines: [relation, line],
          waiting: true,
          semanticsLabel: [name, relation, line].join(', '),
          tapKey: ValueKey('tree-waiting-${item.id}'),
          onTap: () => _openWaiting(item),
        ),
        below: [
          if (others.isNotEmpty) _waitingChip(context, others, item.id, name),
        ]);
  }

  /// Small enough for a button to be no wider than a card.
  static final _chipWords = AppTheme.editorial
      .copyWith(fontSize: 15, fontWeight: FontWeight.w600);

  /// Waiting people the drawing has no room for beside this person.
  Widget _waitingChip(BuildContext context, List<WaitingAddition> items,
      String id, String name) {
    final copy = context.launchText;
    final count = context.bsNumber(items.length);
    return TextButton.icon(
      key: ValueKey('tree-waiting-more-$id'),
      style: TextButton.styleFrom(
        backgroundColor: context.colors.field,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        textStyle: _chipWords,
      ),
      onPressed: () async {
        final item = await showModalBottomSheet<WaitingAddition>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (sheet) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                        copy(
                            ne: '$nameसँग जोडेर थपेका, पुष्टि बाँकी',
                            en: 'Added to $name, still waiting'),
                        style: Theme.of(sheet).textTheme.titleMedium),
                  ),
                  for (final item in items) _waitingRow(sheet, item, null,
                      onTap: () => Navigator.pop(sheet, item)),
                ],
              ),
            ),
          ),
        );
        if (item != null && mounted) await _openWaiting(item);
      },
      icon: const AppIcon(AppGlyph.waiting, size: 20),
      label: Text(copy(ne: '$count जना पर्खँदै', en: '$count waiting')),
    );
  }

  /// One waiting person in a list, with [heading] saying whose relative.
  Widget _waitingRow(
      BuildContext context, WaitingAddition item, String? heading,
      {VoidCallback? onTap}) {
    final name = item.name(context);
    final line = waitingLine(context, item, _waiting);
    final note = saidNotRightLine(context, item);
    final relation = heading ?? additionRelation(context, item.type);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        button: true,
        label: [name, relation, line, if (note != null) note].join(', '),
        child: InkWell(
          key: ValueKey('tree-waiting-row-${item.id}'),
          borderRadius: BorderRadius.circular(20),
          onTap: onTap ?? () => _openWaiting(item),
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                WaitingFace(name: name, size: 52),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: text.titleMedium),
                      Text(relation, style: text.bodySmall),
                      Text(line, style: text.bodySmall),
                      if (note != null)
                        Text(note,
                            style: text.bodySmall
                                ?.copyWith(color: context.colors.muted)),
                    ],
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// The waiting people of one person in the list, and those hung on them.
  List<Widget> _waitingRows(BuildContext context, List<WaitingAddition> items,
      String name, bool me) {
    final copy = context.launchText;
    return [
      for (final item in items)
        if (_direction !=
            (item.type == 'ADD_PARENT' ? 'Descendants' : 'Ancestors')) ...[
          _waitingRow(
              context,
              item,
              switch (item.type) {
                'ADD_PARENT' => me
                    ? copy(ne: 'तपाईंका आमाबुबा', en: 'Your parent')
                    : copy(ne: '$name का आमाबुबा', en: 'Parent of $name'),
                'ADD_CHILD' => me
                    ? copy(ne: 'तपाईंका सन्तान', en: 'Your child')
                    : copy(ne: '$name का सन्तान', en: 'Child of $name'),
                _ => me
                    ? copy(ne: 'तपाईंका जीवनसाथी', en: 'Your spouse')
                    : copy(ne: '$name का जीवनसाथी', en: 'Spouse of $name'),
              }),
          ..._waitingRows(
              context, _waiting.onWaiting(item.id), item.name(context), false),
        ],
    ];
  }

  String _you(BuildContext context) =>
      context.launchText(ne: 'तपाईं', en: 'You');

  /// Only what the server's structure and the recorded gender say; neutral
  /// words where the gender is not known, nothing guessed.
  String? _relation(BuildContext context, int? level, [Gender? gender]) {
    final copy = context.launchText;
    return switch (level) {
      null => null,
      0 => null,
      1 => parentWord(gender, nepali: context.usesNepali) ??
          copy(ne: 'आमाबुबा', en: 'Parent'),
      2 => parentWord(gender, nepali: context.usesNepali, grand: true) ??
          copy(ne: 'हजुरबुबा/हजुरआमा', en: 'Grandparent'),
      -1 => copy(ne: 'सन्तान', en: 'Child'),
      -2 => copy(ne: 'नाति/नातिनी', en: 'Grandchild'),
      > 2 => copy(ne: 'अघिल्लो पुस्ता', en: 'Older generation'),
      _ => copy(ne: 'पछिल्लो पुस्ता', en: 'Younger generation'),
    };
  }

  TreePerson _person(
    BuildContext context,
    TreeNode node, {
    int? level,
    bool spouse = false,
    bool isSibling = false,
  }) {
    final focus = node.id == _treeRoot?.id;
    final deceased = node.livingStatus == LivingStatus.deceased;
    final me = _isMe(node);
    final relation = me
        ? null
        : spouse
            ? context.launchText(ne: 'जीवनसाथी', en: 'Spouse')
            : isSibling
                ? context.launchText(
                    ne: 'दाजुभाइ वा दिदीबहिनी', en: 'Brother or sister')
                : _relation(context, level, node.gender);
    final generation = !me && !isSibling && relation == null && (focus || node.nameOnly)
        ? _generationText(context, node)
        : null;
    final name = _nodeName(context, node);
    final face = treeFaceSize(
      isMe: me,
      isFocus: focus,
      level: level,
      isSpouse: spouse,
      isSibling: isSibling,
    );
    return TreePerson(
      personId: node.id,
      branch: node.branchDisplayName(context.usesNepali),
      name: name,
      focus: focus,
      faceSize: face,
      avatar: PersonAvatar(
        api: widget.apiService,
        personId: node.id,
        photoVersion: node.photoVersion,
        name: name,
        size: face,
        deceased: deceased,
      ),
      lines: [
        if (relation != null) relation,
        if (generation != null) generation,
      ],
      you: me ? _you(context) : null,
      memory: deceased ? _statusText(context, node) : null,
      semanticsLabel: _semanticsLabel(context, node, focus),
      tapKey: ValueKey('tree-node-${node.id}'),
      onTap: () => _showNodeActions(context, node, focus: focus),
    );
  }

  /// How wide this drawing's cards are; larger letters ask for more.
  double _cardWidth(BuildContext context, Iterable<TreePerson> cards) =>
      TreePerson.cardWidthFor(
          context,
          cards,
          context.launchText(
              ne: '+${context.bsNumber(88)} जना', en: '+88 people'));

  /// "+12 people": parts of the family that are not drawn yet. One opens there.
  List<Widget> _foldedUp(BuildContext context, TreeNode node,
          [int cutUp = 0]) =>
      [
        if (!_forPicture &&
            _direction != 'Descendants' &&
            (node.hiddenAncestors ?? 0) + cutUp > 0)
          _more(context, node, (node.hiddenAncestors ?? 0) + cutUp, up: true),
      ];

  List<Widget> _foldedDown(BuildContext context, TreeNode node, int cutDown,
      {int? overrideHidden}) {
    final hidden = overrideHidden ?? (node.hiddenChildren ?? 0);
    return [
      if (!_forPicture && _direction != 'Ancestors' && hidden + cutDown > 0)
        _more(context, node, hidden + cutDown, up: false),
    ];
  }

  Widget _more(BuildContext context, TreeNode node, int count,
      {required bool up}) {
    final copy = context.launchText;
    final name = _nodeName(context, node);
    final number = context.bsNumber(count);
    final openThere = _isLoading ? null : () => _loadTree(focus: node.id);
    return Semantics(
      button: true,
      onTap: openThere,
      label: up
          ? copy(
              ne: '$name का थप $number आमाबुबा देखाउनुहोस्',
              en:
                  'Show $count more ${count == 1 ? 'parent' : 'parents'} of $name')
          : copy(
              // Children, and a wife or husband who did not fit.
              ne: '$name सँगका थप $number जना देखाउनुहोस्',
              en: 'Show $count more ${count == 1 ? 'person' : 'people'} with $name'),
      excludeSemantics: true,
      child: _groupPill(
        context,
        key: ValueKey('tree-more-${up ? 'up' : 'down'}-${node.id}'),
        text: copy(
          ne: '+$number जना',
          en: '+$count ${count == 1 ? 'person' : 'people'}',
        ),
        onPressed: openThere,
      ),
    );
  }

  String _statusText(BuildContext context, TreeNode node) =>
      node.livingStatus == LivingStatus.deceased
          ? context.launchText(ne: 'स्मृतिमा', en: 'In memory')
          : context.launchText(ne: 'जीवित', en: 'Living');

  String? _generationText(BuildContext context, TreeNode node) =>
      node.generation == null
          ? null
          : context.launchText(
              ne: 'पुस्ता ${context.bsNumber(node.generation!)}',
              en: 'Generation ${node.generation}',
            );

  String _semanticsLabel(BuildContext context, TreeNode node, bool focus) {
    final name = _nodeName(context, node);
    final generation = _generationText(context, node);
    return [
      name,
      if (generation != null) generation,
      if (!node.nameOnly) _statusText(context, node),
      if (_isMe(node)) _you(context),
    ].join(', ');
  }

  String _nodeName(BuildContext context, TreeNode node) {
    final usesNepali = context.usesNepali;
    final preferred = usesNepali ? node.nameNepali : node.nameEnglish;
    final fallback = usesNepali ? node.nameEnglish : node.nameNepali;
    if (preferred != null && preferred.trim().isNotEmpty) return preferred;
    if (fallback != null && fallback.trim().isNotEmpty) return fallback;
    return context.launchText(ne: 'अज्ञात', en: 'Unknown');
  }

  String _parentHeading(
      BuildContext context, Gender gender, String name, bool me) {
    final copy = context.launchText;
    final word = parentWord(gender, nepali: context.usesNepali);
    if (word == null) {
      return me
          ? copy(ne: 'तपाईंका आमाबुबा', en: 'Your parent')
          : copy(ne: '$name का आमाबुबा', en: 'Parent of $name');
    }
    return me
        ? copy(ne: 'तपाईंको $word', en: 'Your ${word.toLowerCase()}')
        : copy(ne: '$name को $word', en: '$word of $name');
  }

  /// [relation] says whose parent, spouse or child [node] is; the person in
  /// the middle has none.
  List<Widget> _listNodes(
      BuildContext context, TreeNode node, String? relation) {
    final copy = context.launchText;
    final name = _nodeName(context, node);
    final me = _isMe(node);
    final heading = [if (me) _you(context), if (relation != null) relation];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: heading.isEmpty
            ? null
            : Text(heading.join(' · '), style: Theme.of(context).textTheme.bodySmall),
      ),
      _listRow(context, node),
      ...[..._foldedUp(context, node), ..._foldedDown(context, node, 0)]
          .map((more) => Padding(
            padding: const EdgeInsets.only(top: 8),
            child:
                Align(alignment: AlignmentDirectional.centerStart, child: more),
          )),
      ..._waitingRows(context, _waiting.on(node.id), name, me),
      if (_direction != 'Descendants')
        ...node.ancestors.expand(
          (ancestor) => _listNodes(
            context,
            ancestor,
            _parentHeading(context, ancestor.gender, name, me),
          ),
        ),
      ...node.spouses.expand(
        (spouse) => _listNodes(
          context,
          spouse,
          me
              ? copy(ne: 'तपाईंका जीवनसाथी', en: 'Your spouse')
              : copy(ne: '$name का जीवनसाथी', en: 'Spouse of $name'),
        ),
      ),
      if (_direction != 'Ancestors')
        ...node.children.expand(
          (child) => _listNodes(
            context,
            child,
            me
                ? copy(ne: 'तपाईंका सन्तान', en: 'Your child')
                : copy(ne: '$name का सन्तान', en: 'Child of $name'),
          ),
        ),
    ];
  }

  Widget _listRow(BuildContext context, TreeNode node) {
    final displayName = _nodeName(context, node);
    final focus = node.id == _treeRoot?.id;
    final generation = _generationText(context, node);
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: _semanticsLabel(context, node, focus),
      child: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Material(
          color: focus ? context.colors.softPeach : context.colors.stone,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('tree-node-${node.id}'),
            onTap: () => _showNodeActions(context, node, focus: focus),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  PersonAvatar(
                    api: widget.apiService,
                    personId: node.id,
                    photoVersion: node.photoVersion,
                    name: displayName,
                    size: 52,
                    deceased: node.livingStatus == LivingStatus.deceased,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(displayName, style: text.titleMedium),
                        if (generation != null)
                          Text(generation, style: text.bodySmall),
                        if (!node.nameOnly)
                          Text(_statusText(context, node),
                              style: text.bodySmall),
                      ],
                    ),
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

/// The cards and buttons of one drawing, by place.
class _Drawing {
  final _places =
      <String, ({TreePerson card, List<Widget> above, List<Widget> below})>{};

  /// [above] and [below] are buttons right above and below the card.
  void put(String id, TreePerson card,
          {List<Widget> above = const [], List<Widget> below = const []}) =>
      _places[id] = (card: card, above: above, below: below);

  /// Where one card of a row has its name under the face, all of them do.
  void alikeInRows(BuildContext context, TreeSpot root) {
    // Who shares a row does not depend on how high the cards are.
    final drawn = layoutTree(
        root, {for (final id in _places.keys) id: const TreeCell(100)},
        width: treeCardWidth);
    final rows = <double, List<String>>{};
    for (final MapEntry(key: id, value: card) in drawn.cards.entries) {
      rows.putIfAbsent(card.top, () => []).add(id);
    }
    for (final row in rows.values) {
      if (!row.any((id) => _places[id]!.card.needsStack(context))) continue;
      for (final id in row) {
        final place = _places[id]!;
        _places[id] = (
          card: place.card.asStacked(),
          above: place.above,
          below: place.below,
        );
      }
    }
  }

  List<TreeSlot> _slots(String id) {
    final (:card, :above, :below) = _places[id]!;
    // Each its own layer: a photo that arrives repaints one card, and moving
    // the tree paints none.
    TreeSlot slot(TreePart part, int at, Widget child) => TreeSlot(
        key: ValueKey((id, part, at)),
        id: id,
        part: part,
        child: RepaintBoundary(child: child));
    return [
      for (final (i, chip) in above.indexed) slot(TreePart.above, i, chip),
      slot(TreePart.card, 0, card),
      for (final (i, chip) in below.indexed) slot(TreePart.below, i, chip),
    ];
  }

  int get length => _places.length;

  Map<String, TreePerson> get people =>
      {for (final entry in _places.entries) entry.key: entry.value.card};

  Map<String, int> order(TreeSpot root) =>
      {for (final (i, id) in treeOrder(root).indexed) id: i};

  /// A large family is laid out from measured-ahead heights: every face gets
  /// room for its circle + 2-line name + relation + badge without building it.
  TreeDrawn large(BuildContext context, TreeSpot root, bool sideways,
      double cardWidth) {
    final scaler = MediaQuery.textScalerOf(context);
    final words = 2 * scaler.scale(TreePerson.nameSize) * 1.3 +
        scaler.scale(13) * 1.3 +
        scaler.scale(13) * 1.3 +
        10;
    final cells = {
      for (final MapEntry(key: id, value: place) in _places.entries)
        id: TreeCell(
          place.card.faceSize + 4 + words,
          above: place.above.length * 60,
          below: place.below.length * 60,
          face: place.card.faceSize,
        ),
    };
    return TreeDrawn(
      plan: (sideways ? layoutTreeSideways : layoutTree)(
        root,
        cells,
        width: cardWidth,
        gap: treeFaceGap,
        bandHead: treeBandLabelHeight * treeLabelScale(scaler),
      ),
      cardWidth: cardWidth,
      people: people,
      order: order(root),
      above: {
        for (final e in _places.entries)
          if (e.value.above.isNotEmpty) e.key: e.value.above,
      },
      below: {
        for (final e in _places.entries)
          if (e.value.below.isNotEmpty) e.key: e.value.below,
      },
    );
  }

  /// As a screen reader reads them, whatever stands to the left or right.
  List<TreeSlot> inOrder(TreeSpot root, Set<String>? way) {
    var order = 0;
    return [
      for (final id in treeOrder(root))
        for (final slot in _slots(id))
          TreeSlot(
              key: slot.key,
              id: slot.id,
              part: slot.part,
              child: Semantics(
                  sortKey: OrdinalSortKey((order++).toDouble()),
                  child: Opacity(
                      opacity: way == null ||
                              way.contains(_places[id]!.card.personId)
                          ? 1
                          : .28,
                      child: slot.child))),
    ];
  }
}

/// A large family's drawing and what it was made from.
class _Sheet {
  _Sheet(this.made, this.drawn);
  final Object made;
  final TreeDrawn? drawn;
}

/// How the drawing moves.
abstract class _Move {
  Matrix4 at(double t);
}

/// From one place and size to another.
class _Glide implements _Move {
  _Glide(this.from, this.target);

  final Matrix4 from, target;

  @override
  Matrix4 at(double t) =>
      t >= 1 ? target : Matrix4Tween(begin: from, end: target).transform(t);
}

/// The opening zoom: it starts close on the focus person and ends exactly on
/// the fitted [target].
class _Opening implements _Move {
  _Opening({
    required this.focus,
    required this.centre,
    required this.scale,
    required this.target,
  });

  /// The middle of the focus card, in graph coordinates.
  final Offset focus;
  final Offset centre;
  final double scale;
  final Matrix4 target;

  @override
  Matrix4 at(double t) {
    if (t >= 1) return target;
    final move = target.getTranslation();
    final end = focus * scale + Offset(move.x, move.y);
    final zoom = scale * (1 + .8 * (1 - t));
    return _matrix(Offset.lerp(centre, end, t)! - focus * zoom, zoom);
  }
}

Matrix4 _matrix(Offset move, double scale) => Matrix4.identity()
  ..translateByDouble(move.dx, move.dy, 0, 1)
  ..scaleByDouble(scale, scale, scale, 1);
