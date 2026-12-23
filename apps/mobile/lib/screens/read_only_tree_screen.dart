import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../models/tree_node.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import 'person_detail_screen.dart';

class ReadOnlyTreeScreen extends StatefulWidget {
  final String rootPersonId;
  final GenealogyApiService apiService;

  const ReadOnlyTreeScreen({
    super.key,
    required this.rootPersonId,
    required this.apiService,
  });

  @override
  State<ReadOnlyTreeScreen> createState() => _ReadOnlyTreeScreenState();
}

class _ReadOnlyTreeScreenState extends State<ReadOnlyTreeScreen> {
  TreeNode? _treeRoot;
  bool _isLoading = true;
  bool _expired = false;
  bool _listView = false;
  String? _errorKey;
  late String _focusId;
  late int _session;
  int _request = 0;
  String _direction = 'All';
  final List<String> _history = [];
  final _graphKey = GlobalKey();
  final _viewportKey = GlobalKey();
  Timer? _sessionWatch;
  final TransformationController _transform = TransformationController();

  @override
  void initState() {
    super.initState();
    _focusId = widget.rootPersonId;
    _session = widget.apiService.pushSessionGeneration;
    _sessionWatch =
        Timer.periodic(const Duration(milliseconds: 500), (_) => _current());
    _loadTree();
  }

  bool _current() {
    if (!mounted || _expired) return false;
    if (_session != widget.apiService.pushSessionGeneration) {
      setState(() {
        _expired = true;
        _request++;
        _treeRoot = null;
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
      _focusId = target;
    });
    try {
      // Refocus a bounded context rather than appending an ever-growing graph.
      // The API rechecks current record/field visibility on every expansion.
      final root =
          await widget.apiService.getTree(target, ancestors: 2, descendants: 2);
      if (!_current() || request != _request) return;
      setState(() {
        _treeRoot = root;
        _isLoading = false;
        _transform.value = Matrix4.identity();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
    } catch (_) {
      if (!_current() || request != _request) return;
      setState(() {
        _errorKey = 'unavailable';
        _isLoading = false;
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
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final displayName = _nodeName(context, node);
    final secondaryName = usesNepali ? node.nameEnglish : node.nameNepali;
    final statusText = node.livingStatus == LivingStatus.deceased
        ? copy(ne: 'दिवंगत', en: 'Deceased')
        : copy(ne: 'जीवित', en: 'Living');
    final generationText = node.generation == null
        ? null
        : copy(
            ne: 'पुस्ता ${context.bsNumber(node.generation!)}',
            en: 'Generation ${node.generation}',
          );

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
                  HeritageAvatar(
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
                          style: AppTheme.editorial.copyWith(fontSize: 18),
                        ),
                        if (secondaryName != null &&
                            secondaryName.trim().isNotEmpty &&
                            secondaryName != displayName)
                          Text(
                            secondaryName,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        Text(
                          [
                            if (generationText != null) generationText,
                            statusText,
                          ].join(' · '),
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Divider(height: 20),
              ListTile(
                key: ValueKey('tree-detail-${node.id}'),
                leading: const Icon(Icons.person_outline),
                title: Text(copy(ne: 'प्रोफाइल हेर्नुहोस्', en: 'View profile')),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _openPerson(node);
                },
              ),
              if (!focus)
                ListTile(
                  key: ValueKey('tree-focus-${node.id}'),
                  leading: const Icon(Icons.center_focus_strong),
                  title: Text(
                    copy(ne: 'यहाँ केन्द्रित गर्नुहोस्', en: 'Centre here'),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _loadTree(focus: node.id);
                  },
                ),
              ListTile(
                key: ValueKey('tree-ancestors-${node.id}'),
                leading: const Icon(Icons.expand_less),
                title: Text(copy(ne: 'पुर्खा देखाउनुहोस्', en: 'Show ancestors')),
                onTap: () {
                  Navigator.pop(sheetContext);
                  if (node.hasMoreAncestors) {
                    _loadTree(focus: node.id);
                  } else {
                    setState(() => _direction = 'Ancestors');
                  }
                },
              ),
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

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final errorMessage = _errorKey == 'sessionChanged'
        ? copy(
            ne: 'सत्र बदलियो। रुख फेरि खोल्नुहोस्',
            en: 'Session changed; reopen the tree',
          )
        : _errorKey == 'unavailable'
            ? copy(
                ne: 'रुख उपलब्ध छैन वा हेर्न अनुमति छैन। फेरि प्रयास गर्नुहोस्',
                en: 'Tree unavailable or access denied; retry',
              )
            : null;
    final directionLabels = {
      'All': copy(ne: 'सबै', en: 'All'),
      'Ancestors': copy(ne: 'पुर्खा', en: 'Ancestors'),
      'Descendants': copy(ne: 'सन्तान', en: 'Descendants'),
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'वंशावली रुख', en: 'Family Tree')),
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
                ? copy(ne: 'रुख दृश्य', en: 'Tree view')
                : copy(ne: 'सूची दृश्य', en: 'List view'),
            onPressed: _expired
                ? null
                : () => setState(() => _listView = !_listView),
            icon: Icon(_listView ? Icons.account_tree : Icons.list),
          ),
          IconButton(
            tooltip: copy(ne: 'दृश्य केन्द्रमा ल्याउनुहोस्', en: 'Center view'),
            onPressed: _isLoading || _expired ? null : _fit,
            icon: const Icon(Icons.center_focus_strong),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.saffron),
            )
          : errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(errorMessage, textAlign: TextAlign.center),
                        if (!_expired)
                          TextButton(
                            onPressed: () => _loadTree(),
                            child: Text(copy(ne: 'फेरि प्रयास', en: 'Retry')),
                          ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final direction in const [
                              'All',
                              'Ancestors',
                              'Descendants',
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(directionLabels[direction]!),
                                  selected: _direction == direction,
                                  onSelected: (_) =>
                                      setState(() => _direction = direction),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: _listView
                          ? ListView(
                              padding: const EdgeInsets.all(16),
                              children: _listNodes(
                                context,
                                _treeRoot!,
                                copy(ne: 'तपाईंको परिवार', en: 'Your family'),
                              ),
                            )
                          : Stack(
                              key: _viewportKey,
                              children: [
                                Positioned.fill(
                                  child: HeritagePaper(
                                    child: InteractiveViewer(
                                      transformationController: _transform,
                                      constrained: false,
                                      boundaryMargin: const EdgeInsets.all(240),
                                      minScale: 0.35,
                                      maxScale: 2.5,
                                      child: Padding(
                                        key: _graphKey,
                                        padding: const EdgeInsets.all(48),
                                        child: _buildTree(context, _treeRoot!),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: 16,
                                  right: 16,
                                  child: Card(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: copy(
                                            ne: 'ठूलो पार्नुहोस्',
                                            en: 'Zoom in',
                                          ),
                                          onPressed: () => _zoom(1.2),
                                          icon: const Icon(Icons.zoom_in),
                                        ),
                                        IconButton(
                                          tooltip: copy(
                                            ne: 'सानो पार्नुहोस्',
                                            en: 'Zoom out',
                                          ),
                                          onPressed: () => _zoom(1 / 1.2),
                                          icon: const Icon(Icons.zoom_out),
                                        ),
                                        IconButton(
                                          tooltip: copy(
                                            ne: 'वंशावली रुख केन्द्रमा ल्याउनुहोस्',
                                            en: 'Center family tree',
                                          ),
                                          onPressed: _fit,
                                          icon: const Icon(
                                            Icons.my_location_outlined,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Positioned(
                                  bottom: 16,
                                  left: 16,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: AppTheme.outline,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.circle,
                                          color: AppTheme.saffronLight,
                                          size: 9,
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          copy(
                                            ne: 'तपाईंको परिवार',
                                            en: 'Your family',
                                          ),
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 64),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        child: Text(
                          copy(
                            ne: 'विकल्पका लागि कुनै पनि कार्डमा ट्याप गर्नुहोस्।',
                            en: 'Tap any card for profile and tree options.',
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }

  void _fit() {
    if (!mounted || _listView || _treeRoot == null) return;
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
        .clamp(.35, 1.0)
        .toDouble();
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        (viewport.size.width - graph.size.width * scale) / 2,
        (viewport.size.height - graph.size.height * scale) / 2,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _zoom(double factor) {
    final scale = _transform.value.getMaxScaleOnAxis();
    final next = scale * factor;
    if (next >= .35 && next <= 2.5) {
      _transform.value = _transform.value.clone()
        ..multiply(Matrix4.diagonal3Values(factor, factor, 1));
    }
  }

  Widget _buildTree(BuildContext context, TreeNode node) {
    final copy = context.launchText;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_direction != 'Descendants' && node.ancestors.isNotEmpty) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: node.ancestors
                .map(
                  (ancestor) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: _buildTree(context, ancestor),
                  ),
                )
                .toList(),
          ),
          _connector(),
          Text(
            copy(ne: 'अभिभावक', en: 'Parents'),
            style: const TextStyle(fontSize: 12),
          ),
        ],
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _nodeCard(context, node),
            ...node.spouses.map(
              (spouse) => Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      copy(ne: 'दम्पती', en: 'Spouse'),
                      style: const TextStyle(fontSize: 12),
                    ),
                    _nodeCard(context, spouse),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_direction != 'Ancestors' && node.children.isNotEmpty) ...[
          _connector(),
          Text(
            copy(ne: 'सन्तान', en: 'Children'),
            style: const TextStyle(fontSize: 12),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: node.children
                .map(
                  (child) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: _buildTree(context, child),
                  ),
                )
                .toList(),
          ),
        ],
      ],
    );
  }

  Widget _connector() => Container(
        width: 1.5,
        height: 30,
        color: AppTheme.heritageBrown.withValues(alpha: 0.4),
      );

  String _nodeName(BuildContext context, TreeNode node) {
    final usesNepali = context.usesNepali;
    final preferred = usesNepali ? node.nameNepali : node.nameEnglish;
    final fallback = usesNepali ? node.nameEnglish : node.nameNepali;
    if (preferred != null && preferred.trim().isNotEmpty) return preferred;
    if (fallback != null && fallback.trim().isNotEmpty) return fallback;
    return context.launchText(ne: 'अज्ञात', en: 'Unknown');
  }

  List<Widget> _listNodes(BuildContext context, TreeNode node, String relation) {
    final copy = context.launchText;
    final labelName = _nodeName(context, node);
    return [
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(relation, style: const TextStyle(fontSize: 12)),
      ),
      _nodeCard(context, node, fullWidth: true),
      if (_direction != 'Descendants')
        ...node.ancestors.expand(
          (ancestor) => _listNodes(
            context,
            ancestor,
            '${copy(ne: 'पुर्खा', en: 'Ancestor')} · $labelName',
          ),
        ),
      ...node.spouses.expand(
        (spouse) => _listNodes(
          context,
          spouse,
          '${copy(ne: 'दम्पती', en: 'Spouse')} · $labelName',
        ),
      ),
      if (_direction != 'Ancestors')
        ...node.children.expand(
          (child) => _listNodes(
            context,
            child,
            '${copy(ne: 'सन्तान', en: 'Descendant')} · $labelName',
          ),
        ),
    ];
  }

  Widget _nodeCard(
    BuildContext context,
    TreeNode node, {
    bool fullWidth = false,
  }) {
    final copy = context.launchText;
    final displayName = _nodeName(context, node);
    final secondaryName =
        context.usesNepali ? node.nameEnglish : node.nameNepali;
    final focus = node.id == _treeRoot?.id;
    final statusText = node.livingStatus == LivingStatus.deceased
        ? copy(ne: 'दिवंगत', en: 'Deceased')
        : copy(ne: 'जीवित', en: 'Living');
    final generationText = node.generation == null
        ? null
        : copy(
            ne: 'पुस्ता ${context.bsNumber(node.generation!)}',
            en: 'Generation ${node.generation}',
          );
    final semanticsLabel = [
      displayName,
      if (secondaryName != null &&
          secondaryName.trim().isNotEmpty &&
          secondaryName != displayName)
        secondaryName,
      if (generationText != null) generationText,
      statusText,
      if (focus) copy(ne: 'तपाईंको परिवार', en: 'Your family'),
    ].join(', ');

    return Semantics(
      button: true,
      label: semanticsLabel,
      child: SizedBox(
        width: fullWidth ? null : 200,
        child: Card(
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: focus ? AppTheme.saffron : const Color(0xFFD3C5B8),
              width: focus ? 1.5 : 0.8,
            ),
          ),
          child: InkWell(
            key: ValueKey('tree-node-${node.id}'),
            onTap: () => _showNodeActions(context, node, focus: focus),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HeritageAvatar(
                    name: displayName,
                    size: fullWidth ? 52 : 44,
                    deceased: node.livingStatus == LivingStatus.deceased,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    displayName,
                    textAlign: TextAlign.center,
                    maxLines: fullWidth ? null : 3,
                    overflow:
                        fullWidth ? TextOverflow.visible : TextOverflow.ellipsis,
                    style: AppTheme.editorial.copyWith(
                      fontSize: 17,
                      fontWeight: focus ? FontWeight.bold : FontWeight.w600,
                    ),
                  ),
                  if (secondaryName != null &&
                      secondaryName.trim().isNotEmpty &&
                      secondaryName != displayName)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        secondaryName,
                        textAlign: TextAlign.center,
                        maxLines: fullWidth ? null : 2,
                        overflow: fullWidth
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ),
                  if (generationText != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        generationText,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      statusText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textMuted,
                      ),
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
