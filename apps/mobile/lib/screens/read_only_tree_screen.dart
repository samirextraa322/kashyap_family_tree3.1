import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../models/tree_node.dart';
import '../services/relation_to_me.dart' show parentWord;
import '../services/genealogy_api_service.dart';
import '../services/tree_depth.dart';
import '../services/waiting_additions.dart';
import '../theme/app_theme.dart';
import '../widgets/person_avatar.dart';
import '../widgets/relation_line.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/add_relative.dart';
import 'add_close_family_screen.dart';
import '../widgets/stale_notice.dart';
import '../widgets/waiting_person.dart';
import 'change_request_screen.dart';
import 'family_book_screen.dart';
import 'memorial/memorial_page.dart';
import 'person_detail_screen.dart';
import 'tree_graph.dart';
import 'tree_picture_sheet.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/page_header.dart';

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
    super.key,
    required this.rootPersonId,
    required this.apiService,
    this.myPersonId,
    this.actions = const [],
  });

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
  final _viewportKey = GlobalKey();
  Timer? _sessionWatch;
  final TransformationController _transform = TransformationController();
  final _linesKey = GlobalKey();
  final Map<String, GlobalKey> _personKeys = {};
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  )..addListener(_step);
  _Move? _opening;
  bool _openPending = false;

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

  @override
  void initState() {
    super.initState();
    _focusId = widget.rootPersonId;
    _session = widget.apiService.pushSessionGeneration;
    _sessionWatch =
        Timer.periodic(const Duration(milliseconds: 500), (_) => _current());
    _start();
  }

  Future<void> _start() async {
    final request = _request;
    _readHints();
    final depth = await TreeDepth.read();
    if (!mounted || request != _request) return;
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
      if (mounted) setState(() => _hints = true);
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
    _motion.stop();
    setState(() {
      if (back && _history.isNotEmpty) {
        _history.removeLast();
      } else if (target != previous) {
        _history.add(previous);
        if (_history.length > 100) _history.removeAt(0);
      }
      _errorKey = null;
      // The same tree again stays on screen; other people or generations are drawn anew.
      if (target != previous || _treeRoot == null || _drawn != _depth) {
        _isLoading = true;
        _treeRoot = null;
      }
      _staleAt = null;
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

  void _show(TreeNode root) {
    setState(() {
      _treeRoot = root;
      _isLoading = false;
      _transform.value = Matrix4.identity();
      _personKeys.clear();
      _openPending = true;
      _drawn = _depth;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
  }

  /// Asks the server; a tree already drawn keeps its place and zoom.
  Future<void> _refresh(String target, int request) async {
    unawaited(_loadWaiting());
    try {
      // Refocus a bounded context rather than appending an ever-growing graph.
      // The API rechecks current record/field visibility on every expansion.
      final root = await widget.apiService
          .getTree(target, ancestors: _depth, descendants: _depth);
      if (!_current() || request != _request) return;
      if (_treeRoot == null) {
        _show(root);
      } else {
        setState(() => _treeRoot = root);
      }
      setState(() => _staleAt = null);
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

  /// Best effort. The person in the middle stays where they are on the screen,
  /// unless the member has just added somebody and wants to see them.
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
        return;
      }
      final after = _middle();
      if (!mounted || before == null || after == null) return;
      _motion.stop();
      final now = _transform.value;
      final scale = now.getMaxScaleOnAxis();
      final move = now.getTranslation();
      _transform.value = _matrix(
          Offset(move.x, move.y) - (after - before) * scale, scale);
    });
  }

  /// Where the person in focus is inside the drawing.
  Offset? _middle() {
    final graph = _graphKey.currentContext?.findRenderObject();
    final face = _personKeys['0']?.currentContext?.findRenderObject();
    return graph is RenderBox && face is RenderBox && face.hasSize
        ? face.localToGlobal(Offset.zero, ancestor: graph)
        : null;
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
      _history.clear();
      _focusId = widget.rootPersonId;
      _loadTree();
    }
  }

  @override
  void dispose() {
    _request++;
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
                    leading: const Icon(Icons.local_florist_outlined),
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
                  leading: const AppIcon(AppGlyph.plus),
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
                  leading: const Icon(Icons.expand_less),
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
                  leading: const Icon(Icons.expand_more),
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

  @override
  Widget build(BuildContext context) {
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
            onPressed: _isLoading || _expired
                ? null
                : () => _loadTree(focus: _history.last, back: true),
            icon: const Icon(Icons.undo),
          );
    final title = copy(ne: 'वंशवृक्ष', en: 'Family Tree');
    if (widget.asTab) {
      return Scaffold(
        body: Column(children: [
          PageHeader(
              leading: back,
              actions: [_menu(context), ...widget.actions],
              child: PageTitle(title)),
          Expanded(
              child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: _body(context, errorMessage))),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (back != null) back,
          _menu(context),
          ...widget.actions,
        ],
      ),
      body: _body(context, errorMessage),
    );
  }

  Widget _body(BuildContext context, String? errorMessage) {
    final copy = context.launchText;
    if (_isLoading) {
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
                TextButton(
                  onPressed: () => _loadTree(),
                  child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
                ),
              if (_away) _backToMe(context),
            ],
          ),
        ),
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
          child: _listView
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: _listNodes(context, _treeRoot!, null),
                )
              : _graph(context),
        ),
        // Under the drawing, so they never lie on a name.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: _buttons(context),
        ),
      ],
    );
  }

  /// The two things done most, and at first how to make it bigger.
  Widget _buttons(BuildContext context) {
    final copy = context.launchText;
    final add = copy(ne: 'नातेदार थप्नुहोस्', en: 'Add relative');
    final canAdd =
        widget.apiService.authToken != null && _treeRoot?.nameOnly != true;
    // Never below zero: the tree is built before the view has a size.
    final room = math.max(0.0, MediaQuery.sizeOf(context).width - 32);
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        if (_hints && !_listView)
          Text(
              copy(
                  ne: 'ठूलो पार्न दुई पटक छुनुहोस्',
                  en: 'Tap twice to make it bigger'),
              style: Theme.of(context).textTheme.bodySmall),
        // Nobody around the member yet: the one page for all of them.
        if (canAdd &&
            _treeRoot!.id == widget.myPersonId &&
            _treeRoot!.spouses.isEmpty &&
            _treeRoot!.children.isEmpty &&
            _treeRoot!.ancestors.isEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room),
            child: FilledButton(
              key: const ValueKey('tree-add-close'),
              onPressed: () async {
                await openAddCloseFamily(context, widget.apiService);
                if (mounted && !_expired) await _loadTree();
              },
              child: Text(
                  copy(
                      ne: 'मेरो नजिकको परिवार थप्नुहोस्',
                      en: 'Add my close family'),
                  textAlign: TextAlign.center),
            ),
          ),
        if (canAdd)
          _hints
              ? ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: room),
                  child: FloatingActionButton.extended(
                    key: const ValueKey('tree-add'),
                    heroTag: null,
                    onPressed: () => _addRelative(_treeRoot!),
                    icon: const AppIcon(AppGlyph.plus,
                        size: 24, color: Colors.white),
                    label: Flexible(child: Text(add)),
                  ),
                )
              : FloatingActionButton(
                  key: const ValueKey('tree-add'),
                  heroTag: null,
                  tooltip: add,
                  onPressed: () => _addRelative(_treeRoot!),
                  child: const AppIcon(AppGlyph.plus,
                      size: 24, color: Colors.white),
                ),
        if (!_listView)
          FloatingActionButton.small(
            key: const ValueKey('tree-find-me'),
            heroTag: null,
            backgroundColor: context.colors.sheet,
            foregroundColor: context.colors.text,
            tooltip: widget.myPersonId == null
                ? copy(ne: 'बीचमा ल्याउनुहोस्', en: 'Back to the middle')
                : copy(ne: 'मलाई देखाउनुहोस्', en: 'Find me'),
            onPressed: () =>
                _away ? _loadTree(focus: widget.myPersonId) : _fit(),
            child: const AppIcon(AppGlyph.target),
          ),
      ],
    );
  }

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
      tooltip: copy(ne: 'थप', en: 'More'),
      enabled: ready,
      onSelected: (act) => act(),
      itemBuilder: (_) => [
        item(
            const ValueKey('tree-list'),
            _listView
                ? const AppIcon(AppGlyph.tree)
                : const Icon(Icons.format_list_bulleted),
            _listView
                ? copy(ne: 'वंशवृक्षमा हेर्नुहोस्', en: 'See as a tree')
                : copy(ne: 'सूचीमा हेर्नुहोस्', en: 'See as a list'),
            () => setState(() => _listView = !_listView)),
        item(
            const ValueKey('tree-show'),
            const AppIcon(AppGlyph.people),
            copy(ne: 'कसलाई देखाउने?', en: 'Who to show'),
            _chooseShown),
        if (!_listView)
          item(
              const ValueKey('tree-share'),
              const AppIcon(AppGlyph.share),
              copy(ne: 'तस्बिर पठाउनुहोस्', en: 'Share a picture'),
              _sharePicture),
        // The phone side that writes the file is Android only.
        if (defaultTargetPlatform == TargetPlatform.android)
          item(
              const ValueKey('tree-book'),
              const Icon(Icons.menu_book_outlined),
              copy(ne: 'वंशावली पुस्तक बनाउनुहोस्', en: 'Make a family book'),
              () => _open(FamilyBookScreen(
                  apiService: widget.apiService, focusId: _focusId))),
      ],
    );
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
        personName: _nodeName(context, node));
    if (mounted && !_expired) await _loadWaiting(refit: true);
  }

  Widget _graph(BuildContext context) {
    final links = <TreeLink>[];
    final tree = _buildTree(context, _treeRoot!, links, path: '0', level: 0);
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
          child: GestureDetector(
            key: const ValueKey('tree-double-tap'),
            onDoubleTapDown: (details) => _tapped = details.localPosition,
            onDoubleTap: _toggleZoom,
            child: InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              boundaryMargin: const EdgeInsets.all(240),
              minScale: _lowestScale,
              maxScale: _highestScale,
              onInteractionStart: (_) => _motion.stop(),
              // Out of sight until it has its size and place.
              child: Opacity(
                opacity: _openPending ? 0 : 1,
                child: Padding(
                  key: _graphKey,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                  child: Theme(
                    data: _drawLight ? AppTheme.light : Theme.of(context),
                    child: RepaintBoundary(
                      key: _pictureKey,
                      child: CustomPaint(
                        key: _linesKey,
                        painter: TreeLinesPainter(links, _linesKey,
                            branch: _drawLight
                                ? AppColors.light.branch
                                : context.colors.branch),
                        child: RepaintBoundary(child: tree),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  /// Opens with every name readable, around the person in focus.
  void _fit() {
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
    final fits = math.min(
      (viewport.size.width - 16) / graph.size.width,
      (viewport.size.height - 16) / graph.size.height,
    );
    // Rather fewer generations than small names or half faces.
    if (open && !_ownDepth && fits < _readableScale && _drawn > 1) {
      setState(() => _drawn--);
      WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
      return;
    }
    if (open) setState(() => _openPending = false);
    final scale = _fittedScale = fits.clamp(_readableScale, 1.0).toDouble();
    final face = _personKeys['0']?.currentContext?.findRenderObject();
    final middle = face is RenderBox
        ? face.localToGlobal(face.size.center(Offset.zero), ancestor: graph)
        : graph.size.center(Offset.zero);
    double place(double view, double full, double focus) => full <= view
        ? (view - full) / 2
        : (view / 2 - focus).clamp(view - full, 0).toDouble();
    final target = _matrix(
      Offset(
        place(viewport.size.width, graph.size.width * scale, middle.dx * scale),
        place(
            viewport.size.height, graph.size.height * scale, middle.dy * scale),
      ),
      scale,
    );
    if (!open || face is! RenderBox) {
      _glide(_transform.value.clone(), target);
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _transform.value = target;
      return;
    }
    _opening = _Opening(
      focus: face.localToGlobal(
        Offset(face.size.width / 2, focusFace / 2),
        ancestor: graph,
      ),
      centre: viewport.size.center(Offset.zero),
      scale: scale,
      target: target,
    );
    _transform.value = _opening!.at(0);
    _motion.forward(from: 0);
  }

  void _step() {
    final opening = _opening;
    if (opening == null) return;
    _transform.value = opening.at(Curves.easeOutCubic.transform(_motion.value));
  }

  /// How close the tree was when it opened.
  double _fittedScale = 1;

  static const _lowestScale = .35, _highestScale = 2.5;

  /// Names are 17, so they are never drawn below 14 on opening.
  /// Large text stays larger than that, but gives way a little to whole faces.
  double get _readableScale =>
      .83 / (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(1.0, 1.3);

  /// Closer to the place that was tapped, or back to where it opened.
  void _toggleZoom() {
    if (_transform.value.getMaxScaleOnAxis() > _fittedScale * 1.25) {
      _fit();
    } else {
      _zoomBy(1.7, at: _tapped);
    }
  }

  void _zoomBy(double factor, {Offset? at}) {
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize) return;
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

  Future<void> _sharePicture() async {
    final drawn = _pictureKey.currentContext?.findRenderObject();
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
      // and leaves out people nobody has confirmed.
      final dark = Theme.of(context).brightness == Brightness.dark;
      if (dark || _waiting.all.isNotEmpty) {
        setState(() {
          _drawLight = dark;
          _showWaiting = false;
        });
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || _expired) return;
      }
      final size = drawn.size;
      final image = await drawn.toImage(
          pixelRatio: math.min(2.0, 2400 / size.longestSide));
      if (mounted) {
        setState(() {
          _drawLight = false;
          _showWaiting = true;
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
      if (mounted && (_drawLight || !_showWaiting)) {
        setState(() {
          _drawLight = false;
          _showWaiting = true;
        });
      }
    }
  }

  void _open(Widget screen) {
    if (!mounted || _expired) return;
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));
  }

  GlobalKey _personKey(String path) =>
      _personKeys.putIfAbsent(path, GlobalKey.new);

  /// [level] counts generations from the focus person along the direct line:
  /// parents are 1, children -1. It is null for anyone off that line.
  Widget _buildTree(
    BuildContext context,
    TreeNode node,
    List<TreeLink> links, {
    required String path,
    required int? level,
  }) {
    final focus = path == '0';
    final size = focus
        ? focusFace
        : (level == 1 || level == -1)
            ? closeFace
            : otherFace;
    final spouseSize = focus ? closeFace : otherFace;
    final me = _personKey(path);
    final row = _personKey('$path/row');
    final room = '.'.allMatches(path).length < _drawn;
    final up = _direction != 'Descendants' && node.ancestors.isNotEmpty;
    final down = _direction != 'Ancestors' && node.children.isNotEmpty;
    final showUp = room && up, showDown = room && down;
    // Someone reached from below has their parents to show, not the way back.
    final cutUp = up && !room && !path.contains('.c');
    final cutDown = down && !room && !path.contains('.a');

    // The member's own waiting people, where the drawing has a place for them.
    final waiting = _showWaiting ? _waiting.on(node.id) : const <WaitingAddition>[];
    final above = _place(waiting, 'ADD_PARENT', !path.contains('.c'));
    final below = _place(waiting, 'ADD_CHILD', !path.contains('.a'));
    final beside = _place(waiting, 'ADD_SPOUSE', true);
    final elsewhere = [
      for (final item in waiting)
        if (![...above, ...below, ...beside].contains(item) &&
            _direction != (item.type == 'ADD_PARENT' ? 'Descendants' : 'Ancestors'))
          item,
    ];

    final parents = <Widget>[];
    if (showUp) {
      for (var i = 0; i < node.ancestors.length; i++) {
        final next = '$path.a$i';
        final higher = level != null && level >= 0 ? level + 1 : null;
        links.add(TreeLink.branch(
          _personKey(next),
          me,
          row: _personKey('$next/row'),
          own: higher != null,
        ));
        parents.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _buildTree(context, node.ancestors[i], links,
              path: next, level: higher),
        ));
      }
    }

    for (var i = 0; i < above.length; i++) {
      parents.add(_waitingBranch(context, above[i], links,
          path: '$path.a.w$i',
          from: _personKey('$path.a.w$i'),
          to: me,
          row: _personKey('$path.a.w$i/row'),
          level: level != null && level >= 0 ? level + 1 : null));
    }

    final couple = <Widget>[
      _person(context, node, me, size,
          level: level,
          cutDown: cutDown ? node.children.length : 0,
          waiting: elsewhere)
    ];
    for (var i = 0; i < node.spouses.length; i++) {
      final key = _personKey('$path.s$i');
      links.add(TreeLink.spouse(me, key, fromFace: size, toFace: spouseSize));
      couple.add(Padding(
        padding: const EdgeInsets.only(left: 8),
        child: _person(context, node.spouses[i], key, spouseSize, spouse: true),
      ));
    }

    for (var i = 0; i < beside.length; i++) {
      final key = _personKey('$path.w$i');
      links.add(TreeLink.spouse(me, key,
          fromFace: size, toFace: spouseSize, waiting: true));
      couple.add(Padding(
        padding: const EdgeInsets.only(left: 8),
        child: _waitingFace(context, beside[i], key, spouseSize, spouse: true),
      ));
    }

    final children = <Widget>[];
    if (showDown) {
      for (var i = 0; i < node.children.length; i++) {
        final next = '$path.c$i';
        final lower = level != null && level <= 0 ? level - 1 : null;
        links.add(TreeLink.branch(
          me,
          _personKey(next),
          row: row,
          own: focus,
        ));
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _buildTree(context, node.children[i], links,
              path: next, level: lower),
        ));
      }
    }
    for (var i = 0; i < below.length; i++) {
      children.add(_waitingBranch(context, below[i], links,
          path: '$path.c.w$i',
          from: me,
          to: _personKey('$path.c.w$i'),
          row: row,
          level: level != null && level <= 0 ? level - 1 : null));
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (parents.isNotEmpty) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: parents,
          ),
          const SizedBox(height: 36),
        ],
        // Older generations are above, so what is folded there is above too.
        for (final chip in _foldedUp(
            context, node, cutUp ? node.ancestors.length : 0))
          Padding(padding: const EdgeInsets.only(bottom: 12), child: chip),
        Row(
          key: row,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: couple,
        ),
        if (children.isNotEmpty) ...[
          const SizedBox(height: 36),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ],
      ],
    );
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

  /// A waiting person above or below somebody, with everyone hung on them.
  Widget _waitingBranch(
    BuildContext context,
    WaitingAddition item,
    List<TreeLink> links, {
    required String path,
    required GlobalKey from,
    required GlobalKey to,
    required GlobalKey row,
    required int? level,
  }) {
    links.add(TreeLink.branch(from, to, row: row, waiting: true));
    final me = _personKey(path);
    final own = _personKey('$path/row');
    final waiting = _waiting.onWaiting(item.id);
    final above = _place(waiting, 'ADD_PARENT', !path.contains('.c'));
    final below = _place(waiting, 'ADD_CHILD', !path.contains('.a'));
    final beside = _place(waiting, 'ADD_SPOUSE', true);
    final size = level == 1 || level == -1 ? closeFace : otherFace;
    Widget line(List<Widget> people, CrossAxisAlignment align) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: align,
        children: people);
    for (var i = 0; i < beside.length; i++) {
      links.add(TreeLink.spouse(me, _personKey('$path.w$i'),
          fromFace: size, toFace: otherFace, waiting: true));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (above.isNotEmpty) ...[
          line([
            for (var i = 0; i < above.length; i++)
              _waitingBranch(context, above[i], links,
                  path: '$path.a.w$i',
                  from: _personKey('$path.a.w$i'),
                  to: me,
                  row: _personKey('$path.a.w$i/row'),
                  level: level != null && level >= 0 ? level + 1 : null),
          ], CrossAxisAlignment.end),
          const SizedBox(height: 36),
        ],
        Row(
          key: own,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _waitingFace(context, item, me, size, level: level, more: [
              for (final other in waiting)
                if (![...above, ...below, ...beside].contains(other)) other,
            ]),
            for (var i = 0; i < beside.length; i++)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: _waitingFace(
                    context, beside[i], _personKey('$path.w$i'), otherFace,
                    spouse: true),
              ),
          ],
        ),
        if (below.isNotEmpty) ...[
          const SizedBox(height: 36),
          line([
            for (var i = 0; i < below.length; i++)
              _waitingBranch(context, below[i], links,
                  path: '$path.c.w$i',
                  from: me,
                  to: _personKey('$path.c.w$i'),
                  row: own,
                  level: level != null && level <= 0 ? level - 1 : null),
          ], CrossAxisAlignment.start),
        ],
      ]),
    );
  }

  Widget _waitingFace(
    BuildContext context,
    WaitingAddition item,
    GlobalKey key,
    double size, {
    int? level,
    bool spouse = false,
    List<WaitingAddition> more = const [],
  }) {
    final name = item.name(context);
    final relation = spouse
        ? context.launchText(ne: 'जीवनसाथी', en: 'Spouse')
        : _relation(context, level) ?? additionRelation(context, item.type);
    final line = waitingLine(context, item, _waiting);
    final person = KeyedSubtree(
      key: key,
      child: TreePerson(
        name: name,
        face: size,
        avatar: WaitingFace(name: name, size: size - 8),
        lines: [relation, line],
        semanticsLabel: [name, relation, line].join(', '),
        tapKey: ValueKey('tree-waiting-${item.id}'),
        onTap: () => _openWaiting(item),
      ),
    );
    final others = [...more, if (spouse) ..._waiting.onWaiting(item.id)];
    return others.isEmpty
        ? person
        : Column(mainAxisSize: MainAxisSize.min, children: [
            person,
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _waitingChip(context, others, item.id, name)),
          ]);
  }

  /// Waiting people the drawing has no room for beside this person.
  Widget _waitingChip(BuildContext context, List<WaitingAddition> items,
      String id, String name) {
    final copy = context.launchText;
    final count = context.bsNumber(items.length);
    return TextButton.icon(
      key: ValueKey('tree-waiting-more-$id'),
      style: TextButton.styleFrom(
        backgroundColor: context.colors.field,
        foregroundColor: context.colors.text,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12),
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
      icon: const Icon(Icons.hourglass_empty_rounded, size: 20),
      label: Text(copy(ne: '$count जना पर्खँदै', en: '$count waiting')),
    );
  }

  /// One waiting person in a list, with [heading] saying whose relative.
  Widget _waitingRow(
      BuildContext context, WaitingAddition item, String? heading,
      {VoidCallback? onTap}) {
    final name = item.name(context);
    final line = waitingLine(context, item, _waiting);
    final relation = heading ?? additionRelation(context, item.type);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        button: true,
        label: [name, relation, line].join(', '),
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

  Widget _person(
    BuildContext context,
    TreeNode node,
    GlobalKey key,
    double size, {
    int? level,
    bool spouse = false,
    int cutDown = 0,
    List<WaitingAddition> waiting = const [],
  }) {
    final focus = node.id == _treeRoot?.id;
    final deceased = node.livingStatus == LivingStatus.deceased;
    final relation = _isMe(node)
        ? _you(context)
        : spouse
            ? context.launchText(ne: 'जीवनसाथी', en: 'Spouse')
            : _relation(context, level, node.gender);
    final generation =
        relation == null && (focus || node.nameOnly)
            ? _generationText(context, node)
            : null;
    final person = KeyedSubtree(
      key: key,
      child: TreePerson(
        name: _nodeName(context, node),
        face: size,
        focus: focus,
        avatar: PersonAvatar(
          api: widget.apiService,
          personId: node.id,
          photoVersion: node.photoVersion,
          name: _nodeName(context, node),
          size: size - 8,
          deceased: deceased,
        ),
        lines: [
          if (relation != null) relation,
          if (deceased) _statusText(context, node),
          if (generation != null) generation,
        ],
        semanticsLabel: _semanticsLabel(context, node, focus),
        tapKey: ValueKey('tree-node-${node.id}'),
        onTap: () => _showNodeActions(context, node, focus: focus),
      ),
    );
    final more = [
      if (spouse) ..._foldedUp(context, node),
      ..._foldedDown(context, node, cutDown),
      if ([...waiting, if (spouse && _showWaiting) ..._waiting.on(node.id)]
          case final items when items.isNotEmpty)
        _waitingChip(context, items, node.id, _nodeName(context, node)),
    ];
    if (more.isEmpty) return person;
    // Under the person and outside their key, so the lines still meet the face.
    return Column(mainAxisSize: MainAxisSize.min, children: [
      person,
      for (final chip in more)
        Padding(padding: const EdgeInsets.only(top: 12), child: chip),
    ]);
  }

  /// "+12 more": parts of the family that are not drawn yet. One opens there.
  List<Widget> _foldedUp(BuildContext context, TreeNode node,
          [int cutUp = 0]) =>
      [
        if (_direction != 'Descendants' &&
            (node.hiddenAncestors ?? 0) + cutUp > 0)
          _more(context, node, (node.hiddenAncestors ?? 0) + cutUp, up: true),
      ];

  List<Widget> _foldedDown(BuildContext context, TreeNode node, int cutDown) =>
      [
        if (_direction != 'Ancestors' &&
            (node.hiddenChildren ?? 0) + cutDown > 0)
          _more(context, node, (node.hiddenChildren ?? 0) + cutDown, up: false),
      ];

  Widget _more(BuildContext context, TreeNode node, int count,
      {required bool up}) {
    final copy = context.launchText;
    final name = _nodeName(context, node);
    final number = context.bsNumber(count);
    final colors = _drawLight ? AppColors.light : context.colors;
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
              ne: '$name का थप $number सन्तान देखाउनुहोस्',
              en: 'Show $count more ${count == 1 ? 'child' : 'children'} of $name'),
      excludeSemantics: true,
      child: TextButton.icon(
        key: ValueKey('tree-more-${up ? 'up' : 'down'}-${node.id}'),
        style: TextButton.styleFrom(
          // The shared picture is taken one frame later: no fading of colours.
          animationDuration: _drawLight ? Duration.zero : null,
          backgroundColor: colors.field,
          foregroundColor: colors.text,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        onPressed: openThere,
        icon: Icon(up ? Icons.expand_less : Icons.expand_more, size: 20),
        label: Text(up
            ? copy(
                ne: '+$number थप आमाबुबा',
                en: '+$count more ${count == 1 ? 'parent' : 'parents'}')
            : copy(
                ne: '+$number थप सन्तान',
                en: '+$count more ${count == 1 ? 'child' : 'children'}')),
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
    final other = context.usesNepali ? node.nameEnglish : node.nameNepali;
    final generation = _generationText(context, node);
    return [
      name,
      if (other != null && other.trim().isNotEmpty && other != name) other,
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

  /// The focus face, in graph coordinates.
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
