import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_code_join.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/page_header.dart';
import '../new_family/family_page_parts.dart';
import 'add_yourself_screen.dart';
import 'family_code_tree_view.dart';
import '../../widgets/look/app_icon.dart';

/// Pages 2 & 3 (`code-2-tree.png`, `code-3-me.png`):
/// Names-only tree with Joined / Free / Waiting pills, closed private branches,
/// search when > 20 people, "This is me" sheet for Free nodes, and
/// "+ I'm not here, add me" leading to Page 4.
class FindYourselfScreen extends StatefulWidget {
  const FindYourselfScreen({
    super.key,
    required this.api,
    required this.familyId,
    this.familyNameNepali,
    this.familyNameEnglish,
    this.peopleCount,
    this.initialTree,
    this.initialSelectedId,
    this.initialName,
  });

  final GenealogyApiService api;
  final String familyId;
  final String? familyNameNepali;
  final String? familyNameEnglish;
  final int? peopleCount;
  final FamilyCodeNamesTree? initialTree;
  final String? initialSelectedId;
  final String? initialName;

  @override
  State<FindYourselfScreen> createState() => _FindYourselfScreenState();
}

class _FindYourselfScreenState extends State<FindYourselfScreen> {
  late final int _session;
  FamilyCodeNamesTree? _tree;
  String? _selectedId;
  String? _myName;
  String? _error;
  bool _loading = true;
  bool _submitting = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_sessionChanged);
    _selectedId = widget.initialSelectedId;
    if (widget.initialTree != null) {
      _tree = widget.initialTree;
      _loading = false;
    } else {
      _load();
    }
    _loadMyName();
  }

  /// The account's name, to show where it may be in the tree.
  Future<void> _loadMyName() async {
    var name = widget.initialName;
    if (name == null) {
      try {
        final personal =
            (await widget.api.getMyProfile())['personalProfile'];
        name = personal is Map ? '${personal['fullName'] ?? ''}' : null;
      } catch (_) {
        // Looking for yourself works without it.
      }
    }
    if (_current && name != null) setState(() => _myName = name);
  }

  static String _nameKey(String name) =>
      name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  /// The one free place carrying the account's name. With none or several,
  /// nothing is marked; the person always chooses.
  String? get _namesakeId {
    final mine = _nameKey(_myName ?? '');
    if (mine.isEmpty) return null;
    final same = [
      for (final n in _tree?.nodes ?? const <FamilyCodeTreeNode>[])
        if (n.state == FamilyCodeTreeNodeState.free && _nameKey(n.name) == mine)
          n.id,
    ];
    return same.length == 1 ? same.single : null;
  }

  void _sessionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tree =
          await loadFamilyCodeTree(widget.api, familyId: widget.familyId);
      if (!_current) return;
      setState(() {
        _tree = tree;
        _loading = false;
      });
    } catch (error) {
      if (!_current) return;
      setState(() {
        _loading = false;
        _error = familyCodeJoinErrorText(error, nepali: context.usesNepali);
      });
    }
  }

  void _onNodeTap(FamilyCodeTreeNode node) {
    final copy = context.launchText;
    final messenger = ScaffoldMessenger.of(context);
    switch (node.state) {
      case FamilyCodeTreeNodeState.joined:
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                copy(
                  ne: '${node.firstName()} पहिल्यै परिवारमा जोडिसक्नुभएको छ।',
                  en: '${node.firstName()} has already joined this family.',
                ),
              ),
            ),
          );
      case FamilyCodeTreeNodeState.waiting:
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                copy(
                  ne: 'यो नामको अनुरोध व्यवस्थापकको स्वीकृतिको प्रतीक्षामा छ।',
                  en: 'This person is waiting for an admin to say yes.',
                ),
              ),
            ),
          );
      case FamilyCodeTreeNodeState.closedBranch:
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                copy(
                  ne: 'यो निजी शाखा हो। यसका सदस्यले मात्र भित्र हेर्न सक्छन्।',
                  en: 'This branch is private. Only its members can see inside.',
                ),
              ),
            ),
          );
      case FamilyCodeTreeNodeState.free:
        messenger.hideCurrentSnackBar();
        setState(() => _selectedId = node.id);
    }
  }

  Future<void> _confirmMe(FamilyCodeTreeNode node) async {
    if (_submitting || !_current) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final created = await submitFamilyCodeClaim(
        widget.api,
        targetPersonId: node.id,
      );
      if (!_current || !mounted) return;
      familyCodeJoinStatusPulse.value++;
      Navigator.pop(context, created);
    } catch (error) {
      if (!_current || !mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            familyCodeJoinErrorText(error, nepali: context.usesNepali),
          ),
        ),
      );
    }
  }

  Future<void> _openAddYourself() async {
    final tree = _tree;
    if (tree == null || !_current) return;
    final selectable = [
      for (final n in tree.nodes)
        if (n.state == FamilyCodeTreeNodeState.joined ||
            n.state == FamilyCodeTreeNodeState.free)
          n,
    ];
    if (selectable.isEmpty) return;

    final created = await Navigator.push<FamilyCodeJoinRequest>(
      context,
      MaterialPageRoute<FamilyCodeJoinRequest>(
        builder: (_) => AddYourselfScreen(
          api: widget.api,
          relatives: selectable,
          initialName: widget.initialName,
        ),
      ),
    );
    if (!_current || created == null || !mounted) return;
    familyCodeJoinStatusPulse.value++;
    Navigator.pop(context, created);
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) {
      return Scaffold(body: Center(child: Text(context.launchText(
        ne: 'तपाईंको साइन इन बदलियो', en: 'Your sign-in changed'))));
    }

    final copy = context.launchText;
    final nepali = context.usesNepali;
    final tree = _tree;
    final famName = tree?.familyName(nepali: nepali) ??
        (nepali
            ? (widget.familyNameNepali ?? widget.familyNameEnglish ?? 'परिवार')
            : (widget.familyNameEnglish ?? widget.familyNameNepali ?? 'Family'));
    final count = tree?.peopleCount ?? widget.peopleCount ?? 0;
    final countLabel = localDigits('$count', nepali: nepali);

    FamilyCodeTreeNode? selectedNode;
    if (tree != null && _selectedId != null) {
      for (final n in tree.nodes) {
        if (n.id == _selectedId && n.state == FamilyCodeTreeNodeState.free) {
          selectedNode = n;
          break;
        }
      }
    }

    return Theme(
      data: AppTheme.tabLook(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final colors = context.colors;
          return Scaffold(
            backgroundColor: colors.background,
            body: Stack(
              children: [
                Column(
                  children: [
                    PageHeader(
                      compact: true,
                      leading: const HeaderBack(),
                      child: PageTitle(
                        copy(ne: 'आफूलाई खोज्नुहोस्', en: 'Find yourself'),
                        subtitle: copy(
                          ne: '$famName · $countLabel जना',
                          en: '$famName · $countLabel people',
                        ),
                        compact: true,
                      ),
                    ),
                    Expanded(
                      child: _loading
                          ? const Padding(
                              padding: EdgeInsets.all(20),
                              child: FamilyLoadingBody(
                                  cardCount: 2, showRows: true),
                            )
                          : _error != null
                              ? SingleChildScrollView(
                                  padding: const EdgeInsets.all(20),
                                  child: FamilyErrorCard(
                                    message: _error!,
                                    onRetry: _load,
                                  ),
                                )
                              : FamilyCodeNamesTreeView(
                                  nodes: tree?.nodes ?? const [],
                                  selectedId: selectedNode?.id,
                                  suggestedId: _namesakeId,
                                  onNodeTap: _onNodeTap,
                                  bottomPadding: 24,
                                ),
                    ),
                    // Under the tree, never over it: with large letters
                    // the sheet would hide the very name to be tapped.
                    ConstrainedBox(
                      key: const Key('fcjoin-add-sheet'),
                      constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.45),
                      child: _BottomAddSheet(
                        busy: _loading || _error != null,
                        marked: _namesakeId != null,
                        onAddSelf: _openAddYourself,
                      ),
                    ),
                  ],
                ),
                if (selectedNode != null)
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: _submitting
                          ? null
                          : () => setState(() => _selectedId = null),
                      child: ColoredBox(
                        color: colors.shadow.withValues(alpha: 0.30),
                      ),
                    ),
                  ),
                if (selectedNode != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    // A long name in large letters scrolls instead of leaving
                    // the top of the screen.
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height -
                              MediaQuery.paddingOf(context).top -
                              8),
                      child: _ThisIsMeSheet(
                        node: selectedNode,
                        allNodes: tree?.nodes ?? const [],
                        busy: _submitting,
                        onConfirm: () => _confirmMe(selectedNode!),
                        onCancel: () => setState(() => _selectedId = null),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _BottomAddSheet extends StatelessWidget {
  const _BottomAddSheet({
    required this.busy,
    required this.marked,
    required this.onAddSelf,
  });

  final bool busy;

  /// A free place with the account's name is marked in the tree.
  final bool marked;
  final VoidCallback onAddSelf;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    return DecoratedBox(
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
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // With large letters the room belongs to the tree.
              if (MediaQuery.textScalerOf(context).scale(16) <= 22) ...[
                Text(
                  copy(
                    ne: 'के तपाईं यो वृक्षमा हुनुहुन्छ?',
                    en: 'Are you in this tree?',
                  ),
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 2),
              ],
              Text(
                marked
                    ? copy(
                        ne: 'तपाईंको नाम भएको ठाउँ रंगले देखाइएको छ। तपाईं नै भए थिच्नुहोस्।',
                        en: 'A place with your name is shaded. Tap it if it is you.',
                      )
                    : copy(
                        ne: '“खाली” लेखिएको आफ्नो नाम थिच्नुहोस्।',
                        en: 'Tap your name if it says “Free”.',
                      ),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              FamilySecondaryButton(
                buttonKey: const Key('fcjoin-add-me-open'),
                icon: AppIcon(AppGlyph.plus, size: 20, color: colors.text),
                label: copy(
                  ne: 'म यहाँ छैन, मलाई थप्नुहोस्',
                  en: "I'm not here, add me",
                ),
                background: colors.softPeach.withValues(alpha: 0.65),
                onPressed: busy ? null : onAddSelf,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThisIsMeSheet extends StatelessWidget {
  const _ThisIsMeSheet({
    required this.node,
    required this.allNodes,
    required this.busy,
    required this.onConfirm,
    required this.onCancel,
  });

  final FamilyCodeTreeNode node;
  final List<FamilyCodeTreeNode> allNodes;
  final bool busy;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final relation = nodeRelationLine(
      node,
      allNodes,
      nepali: context.usesNepali,
    );
    return DecoratedBox(
      key: const Key('fcjoin-me-sheet'),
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
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  FamilyCodeFaceCircle(
                    name: node.name,
                    toneKey: node.id,
                    size: 64,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          node.name,
                          style: theme.textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          relation,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              FamilyPrimaryButton(
                buttonKey: const Key('fcjoin-confirm-me'),
                label: busy
                    ? copy(ne: 'पठाउँदै…', en: 'Sending…')
                    : copy(ne: 'यो म हुँ', en: 'This is me'),
                onPressed: busy ? null : onConfirm,
              ),
              const SizedBox(height: 4),
              FamilyTertiaryButton(
                buttonKey: const Key('fcjoin-not-me'),
                refusal: true,
                label: copy(
                  ne: 'होइन, अरू कोही हुनुहुन्छ',
                  en: 'No, somebody else',
                ),
                onPressed: busy ? null : onCancel,
              ),
              const SizedBox(height: 2),
              Text(
                copy(
                  ne: 'परिवारका व्यवस्थापकले पहिले जाँच गर्नुहुन्छ।',
                  en: 'An admin of the family checks it first.',
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
