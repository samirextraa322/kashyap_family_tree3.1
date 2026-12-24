import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../models/tree_node.dart';
import '../services/genealogy_api_service.dart';
import '../services/tree_depth.dart';
import '../theme/app_theme.dart';
import '../widgets/person_avatar.dart';
import '../widgets/relation_line.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/add_relative.dart';
import '../widgets/stale_notice.dart';
import 'change_request_screen.dart';
import 'family_book_screen.dart';
import 'memorial/memorial_page.dart';
import 'person_detail_screen.dart';
import 'tree_graph.dart';
import 'tree_picture_sheet.dart';

class ReadOnlyTreeScreen extends StatefulWidget {
  final String rootPersonId;
  final GenealogyApiService apiService;

  /// The member's own person, for "Back to me"; null when it is not known.
  final String? myPersonId;

  /// Extra app bar buttons from the caller, such as Messages.
  final List<Widget> actions;

  const ReadOnlyTreeScreen({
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
    duration: const Duration(milliseconds: 600),
  )..addListener(_step);
  _Opening? _opening;
  bool _openPending = false;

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
    final depth = await TreeDepth.read();
    if (!mounted || request != _request) return;
    _depth = depth;
    await _loadTree();
  }

  void _setDepth(int generations) {
    if (!_current() || generations == _depth) return;
    TreeDepth.write(generations);
    _depth = generations;
    _loadTree();
  }

  bool _current() {
    if (!mounted || _expired) return false;
    if (_session != widget.apiService.pushSessionGeneration) {
      setState(() {
        _expired = true;
        _request++;
        _treeRoot = null;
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
      _isLoading = true;
      _errorKey = null;
      _treeRoot = null;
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
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
  }

  /// Asks the server; a tree already drawn keeps its place and zoom.
  Future<void> _refresh(String target, int request) async {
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

  @override
  void didUpdateWidget(covariant ReadOnlyTreeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rootPersonId != widget.rootPersonId ||
        oldWidget.apiService != widget.apiService) {
      _request++;
      _session = widget.apiService.pushSessionGeneration;
      _expired = false;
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
                  leading: const Icon(Icons.person_add_alt),
                  title: Text(copy(
                      ne: 'अभिभावक, सन्तान वा जीवनसाथी थप्नुहोस्',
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
                    copy(ne: 'यहाँबाट हेर्नुहोस्', en: 'Centre here'),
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
                      copy(ne: 'पुर्खा देखाउनुहोस्', en: 'Show ancestors')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    if (node.hasMoreAncestors) {
                      _loadTree(focus: node.id);
                    } else {
                      setState(() => _direction = 'Ancestors');
                    }
                  },
                ),
              if (!node.nameOnly || _hasDown(node))
                ListTile(
                  key: ValueKey('tree-descendants-${node.id}'),
                  leading: const Icon(Icons.expand_more),
                  title: Text(
                    copy(ne: 'सन्तान देखाउनुहोस्', en: 'Show descendants'),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    if (node.hasMoreDescendants) {
                      _loadTree(focus: node.id);
                    } else {
                      setState(() => _direction = 'Descendants');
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
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'वंशवृक्ष', en: 'Family Tree')),
        actions: [
          IconButton(
            tooltip: copy(ne: 'अघिल्लो केन्द्र', en: 'Previous focus'),
            onPressed: _isLoading || _expired || _history.isEmpty
                ? null
                : () => _loadTree(focus: _history.last, back: true),
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: _listView
                ? copy(ne: 'वंशवृक्ष दृश्य', en: 'Tree view')
                : copy(ne: 'सूची दृश्य', en: 'List view'),
            onPressed:
                _expired ? null : () => setState(() => _listView = !_listView),
            icon: _listView
                ? const AppIcon(AppGlyph.tree)
                : const Icon(Icons.list),
          ),
          ...widget.actions,
        ],
      ),
      body: _body(context, errorMessage),
    );
  }

  Widget _body(BuildContext context, String? errorMessage) {
    final copy = context.launchText;
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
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
        _directionChips(context),
        Expanded(
          child: _listView
              ? ListView(
                  padding: const EdgeInsets.all(16),
                  children: _listNodes(context, _treeRoot!, null),
                )
              : _graph(context),
        ),
        ConstrainedBox(
          // A short screen keeps the tree; this strip then scrolls.
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height < 500 ? 64 : 172),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.apiService.authToken != null &&
                    _treeRoot?.nameOnly != true)
                  FilledButton.icon(
                    key: const ValueKey('tree-add'),
                    onPressed: _treeRoot == null
                        ? null
                        : () => _addRelative(_treeRoot!),
                    icon: const Icon(Icons.person_add_alt),
                    label: Text(
                        copy(ne: 'नातेदार थप्नुहोस्', en: 'Add relative'),
                        textAlign: TextAlign.center),
                  ),
                // The phone side that writes the file is Android only.
                if (defaultTargetPlatform == TargetPlatform.android)
                  TextButton(
                    key: const ValueKey('tree-book'),
                    onPressed: () => _open(FamilyBookScreen(
                        apiService: widget.apiService, focusId: _focusId)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.menu_book_outlined),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            copy(
                                ne: 'वंशावली पुस्तक बनाउनुहोस्',
                                en: 'Make a family book'),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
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
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Text(
        context.launchText(
            ne: '$name बाट हेर्दा: अभिभावक, सन्तान भनेको $name को हो।',
            en: 'Seen from $name: parent, child and so on mean $name’s.'),
        key: const ValueKey('tree-seen-from'),
        style: Theme.of(context).textTheme.bodyMedium,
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

  /// How many generations up and down are drawn at once.
  Widget _depthChoice(BuildContext context) {
    String label(int n) => context.launchText(
        ne: '${context.bsNumber(n)} पुस्ता',
        en: n == 1 ? '1 generation' : '$n generations');
    return PopupMenuButton<int>(
      key: const ValueKey('tree-depth'),
      tooltip: context.launchText(
          ne: 'कति पुस्ता देखाउने?', en: 'How many generations to show'),
      initialValue: _depth,
      onSelected: _setDepth,
      itemBuilder: (_) => [
        for (var n = TreeDepth.lowest; n <= TreeDepth.highest; n++)
          PopupMenuItem(
              key: ValueKey('tree-depth-$n'), value: n, child: Text(label(n))),
      ],
      child: Chip(
        label: Text(label(_depth)),
        avatar: const Icon(Icons.unfold_more, size: 18),
      ),
    );
  }

  void _addRelative(TreeNode node) {
    if (!mounted || _expired) return;
    showAddRelative(context,
        api: widget.apiService,
        personId: node.id,
        personName: _nodeName(context, node));
  }

  Widget _directionChips(BuildContext context) {
    final copy = context.launchText;
    final labels = {
      'All': copy(ne: 'सबै', en: 'All'),
      'Ancestors': copy(ne: 'पुर्खा', en: 'Ancestors'),
      'Descendants': copy(ne: 'सन्तान', en: 'Descendants'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      // They go on to a second line rather than off the edge. With very large
      // text the strip scrolls, so the tree keeps most of the screen.
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height < 500
                ? 48
                : MediaQuery.sizeOf(context).height / 4),
        child: SingleChildScrollView(
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              children: [
                if (_away) _backToMe(context),
                for (final direction in labels.keys)
                  ChoiceChip(
                    label: Text(labels[direction]!),
                    selected: _direction == direction,
                    onSelected: (_) => setState(() => _direction = direction),
                  ),
                _depthChoice(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _graph(BuildContext context) {
    final links = <TreeLink>[];
    final tree = _buildTree(context, _treeRoot!, links, path: '0', level: 0);
    return Stack(
      children: [
        // The buttons keep their own strip below, so they never cover anyone.
        Positioned.fill(
          key: _viewportKey,
          bottom: 60,
          child: InteractiveViewer(
            transformationController: _transform,
            constrained: false,
            boundaryMargin: const EdgeInsets.all(240),
            minScale: 0.35,
            maxScale: 2.5,
            onInteractionStart: (_) => _motion.stop(),
            child: Padding(
              key: _graphKey,
              padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 16),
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
        Positioned(right: 12, bottom: 8, child: _zoomButtons(context)),
        Positioned(
          left: 12,
          bottom: 8,
          child: IconButton(
            key: const ValueKey('tree-share'),
            style: IconButton.styleFrom(
              backgroundColor: context.colors.stone,
              foregroundColor: context.colors.text,
              minimumSize: const Size(48, 48),
            ),
            tooltip: context.launchText(
                ne: 'वंशवृक्ष पठाउनुहोस्', en: 'Share family tree'),
            onPressed: _sharePicture,
            icon: const AppIcon(AppGlyph.share, size: 22),
          ),
        ),
      ],
    );
  }

  Widget _zoomButtons(BuildContext context) {
    final copy = context.launchText;
    Widget button(String tooltip, VoidCallback onPressed, Widget icon) =>
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 8),
          child: IconButton(
            style: IconButton.styleFrom(
              backgroundColor: context.colors.stone,
              foregroundColor: context.colors.text,
              minimumSize: const Size(48, 48),
            ),
            tooltip: tooltip,
            onPressed: onPressed,
            icon: icon,
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(
          copy(ne: 'ठूलो पार्नुहोस्', en: 'Zoom in'),
          () => _zoom(1.2),
          const Icon(Icons.add),
        ),
        button(
          copy(ne: 'सानो पार्नुहोस्', en: 'Zoom out'),
          () => _zoom(1 / 1.2),
          const Icon(Icons.remove),
        ),
        button(
          copy(ne: 'वंशवृक्ष केन्द्रमा ल्याउनुहोस्', en: 'Center family tree'),
          () => _fit(whole: true),
          const AppIcon(AppGlyph.target),
        ),
      ],
    );
  }

  /// Opens close enough to read the names, around the person in focus. The
  /// centre button shows the [whole] family.
  void _fit({bool whole = false}) {
    if (!mounted) return;
    final open = _openPending;
    _openPending = false;
    _motion.stop();
    if (_listView || _treeRoot == null) return;
    final graph = _graphKey.currentContext?.findRenderObject() as RenderBox?;
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (graph == null ||
        viewport == null ||
        !graph.hasSize ||
        !viewport.hasSize) {
      return;
    }
    final scale = math
        .min(
          (viewport.size.width - 32) / graph.size.width,
          (viewport.size.height - 40) / graph.size.height,
        )
        .clamp(whole ? .35 : _readableScale, 1.0)
        .toDouble();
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
    if (!open ||
        face is! RenderBox ||
        MediaQuery.disableAnimationsOf(context)) {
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

  void _zoom(double factor) {
    _motion.stop();
    final scale = _transform.value.getMaxScaleOnAxis();
    final next = scale * factor;
    if (next >= .35 && next <= 2.5) {
      _transform.value = _transform.value.clone()
        ..multiply(Matrix4.diagonal3Values(factor, factor, factor));
    }
  }

  static const _readableScale = .78;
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
      // The picture leaves the phone, so it is light whatever the app's mode.
      if (Theme.of(context).brightness == Brightness.dark) {
        setState(() => _drawLight = true);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || _expired) return;
      }
      final size = drawn.size;
      final image = await drawn.toImage(
          pixelRatio: math.min(2.0, 2400 / size.longestSide));
      if (mounted && _drawLight) setState(() => _drawLight = false);
      if (!mounted || _expired) {
        image.dispose();
        return;
      }
      await showTreePicture(context,
          tree: image, treeSize: size, name: _nodeName(context, root));
    } finally {
      _picturing = false;
      if (mounted && _drawLight) setState(() => _drawLight = false);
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
    final showUp = _direction != 'Descendants' && node.ancestors.isNotEmpty;
    final showDown = _direction != 'Ancestors' && node.children.isNotEmpty;

    final parents = <Widget>[];
    if (showUp) {
      for (var i = 0; i < node.ancestors.length; i++) {
        final next = '$path.a$i';
        final up = level != null && level >= 0 ? level + 1 : null;
        links.add(TreeLink.branch(
          _personKey(next),
          me,
          row: _personKey('$next/row'),
          own: up != null,
        ));
        parents.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _buildTree(context, node.ancestors[i], links,
              path: next, level: up),
        ));
      }
    }

    final couple = <Widget>[_person(context, node, me, size, level: level)];
    for (var i = 0; i < node.spouses.length; i++) {
      final key = _personKey('$path.s$i');
      links.add(TreeLink.spouse(me, key, fromFace: size, toFace: spouseSize));
      couple.add(Padding(
        padding: const EdgeInsets.only(left: 8),
        child: _person(context, node.spouses[i], key, spouseSize, spouse: true),
      ));
    }

    final children = <Widget>[];
    if (showDown) {
      for (var i = 0; i < node.children.length; i++) {
        final next = '$path.c$i';
        final down = level != null && level <= 0 ? level - 1 : null;
        links.add(TreeLink.branch(
          me,
          _personKey(next),
          row: row,
          own: focus,
        ));
        children.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _buildTree(context, node.children[i], links,
              path: next, level: down),
        ));
      }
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

  String _you(BuildContext context) =>
      context.launchText(ne: 'तपाईं', en: 'You');

  /// Only what the server's structure says; neutral words, nothing guessed.
  String? _relation(BuildContext context, int? level) {
    final copy = context.launchText;
    return switch (level) {
      null => null,
      0 => null,
      1 => copy(ne: 'अभिभावक', en: 'Parent'),
      2 => copy(ne: 'हजुरबुबा/हजुरआमा', en: 'Grandparent'),
      -1 => copy(ne: 'सन्तान', en: 'Child'),
      -2 => copy(ne: 'नाति/नातिनी', en: 'Grandchild'),
      > 2 => copy(ne: 'पुर्खा', en: 'Ancestor'),
      _ => copy(ne: 'सन्तान', en: 'Descendant'),
    };
  }

  Widget _person(
    BuildContext context,
    TreeNode node,
    GlobalKey key,
    double size, {
    int? level,
    bool spouse = false,
  }) {
    final focus = node.id == _treeRoot?.id;
    final deceased = node.livingStatus == LivingStatus.deceased;
    final relation = _isMe(node)
        ? _you(context)
        : spouse
            ? context.launchText(ne: 'जीवनसाथी', en: 'Spouse')
            : _relation(context, level);
    final generation =
        focus || node.nameOnly ? _generationText(context, node) : null;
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
          size: size - 6,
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
    final more = _folded(context, node);
    if (more.isEmpty) return person;
    // Under the person and outside their key, so the lines still meet the face.
    return Column(mainAxisSize: MainAxisSize.min, children: [
      person,
      for (final chip in more)
        Padding(padding: const EdgeInsets.only(top: 12), child: chip),
    ]);
  }

  /// "+12 more": parts of the family that are not drawn yet. One opens there.
  List<Widget> _folded(BuildContext context, TreeNode node) => [
        if (_direction != 'Descendants' && (node.hiddenAncestors ?? 0) > 0)
          _more(context, node, node.hiddenAncestors!, up: true),
        if (_direction != 'Ancestors' && (node.hiddenChildren ?? 0) > 0)
          _more(context, node, node.hiddenChildren!, up: false),
      ];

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
              ne: '$name का थप $number अभिभावक देखाउनुहोस्',
              en:
                  'Show $count more ${count == 1 ? 'parent' : 'parents'} of $name')
          : copy(
              ne: '$name का थप $number सन्तान देखाउनुहोस्',
              en: 'Show $count more ${count == 1 ? 'child' : 'children'} of $name'),
      excludeSemantics: true,
      child: TextButton.icon(
        key: ValueKey('tree-more-${up ? 'up' : 'down'}-${node.id}'),
        style: TextButton.styleFrom(
          backgroundColor: context.colors.stone,
          foregroundColor: context.colors.text,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        onPressed: openThere,
        icon: Icon(up ? Icons.expand_less : Icons.expand_more, size: 20),
        label: Text(up
            ? copy(
                ne: '+$number थप अभिभावक',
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
            : Text(heading.join(' · '), style: const TextStyle(fontSize: 14)),
      ),
      _listRow(context, node),
      ..._folded(context, node).map((more) => Padding(
            padding: const EdgeInsets.only(top: 8),
            child:
                Align(alignment: AlignmentDirectional.centerStart, child: more),
          )),
      if (_direction != 'Descendants')
        ...node.ancestors.expand(
          (ancestor) => _listNodes(
            context,
            ancestor,
            me
                ? copy(ne: 'तपाईंका अभिभावक', en: 'Your parent')
                : copy(ne: '$name का अभिभावक', en: 'Parent of $name'),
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

/// The opening zoom: it starts close on the focus person and ends exactly on
/// the fitted [target].
class _Opening {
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
