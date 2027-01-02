import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_code_join.dart';
import '../../theme/app_theme.dart';
import '../tree_graph.dart';
import '../tree_layout.dart';
import '../tree_look_helpers.dart';
import '../../widgets/look/app_icon.dart';

/// Soft pastel circle palette (background, ink) matching the approved tree look.
const _lightFaceTones = <(int, int)>[
  (0xFFEDE4D7, 0xFF6B4A22), // warm sand
  (0xFFE3EFE0, 0xFF2E5C31), // soft sage
  (0xFFECE4F4, 0xFF533378), // soft lavender
  (0xFFF3DEE3, 0xFF7B2F44), // soft rose
  (0xFFDCEBF2, 0xFF24566B), // soft sky
  (0xFFF4ECC4, 0xFF6B5915), // soft butter
];

const _darkFaceTones = <(int, int)>[
  (0xFF3A3025, 0xFFF0D9B5),
  (0xFF243525, 0xFFC8E6C3),
  (0xFF332840, 0xFFDDC8F4),
  (0xFF3E262E, 0xFFF3C6D2),
  (0xFF22343D, 0xFFBCE1F2),
  (0xFF3B351D, 0xFFF2E2A0),
];

({Color bg, Color ink}) faceToneFor(String id, {required bool dark}) {
  var hash = 0;
  for (final code in id.codeUnits) {
    hash = (hash * 31 + code) & 0x7FFFFFFF;
  }
  final palette = dark ? _darkFaceTones : _lightFaceTones;
  final pair = palette[hash % palette.length];
  return (bg: Color(pair.$1), ink: Color(pair.$2));
}

/// Round face circle with initials. Supports dashed waiting outline and green
/// selection ring without using `Border.all`.
class FamilyCodeFaceCircle extends StatelessWidget {
  const FamilyCodeFaceCircle({
    super.key,
    required this.name,
    required this.toneKey,
    this.size = 60,
    this.waiting = false,
    this.selected = false,
    this.initialsOverride,
  });

  final String name;
  final String toneKey;
  final double size;
  final bool waiting;
  final bool selected;
  final String? initialsOverride;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.colors;
    final tone = waiting
        ? (bg: colors.marigoldSoft, ink: colors.marigoldInk)
        : faceToneFor(toneKey, dark: dark);
    final label = initialsOverride ?? faceInitials(name);
    final fontSize = math.max(13.0, size * 0.30);

    Widget circle = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tone.bg,
        shape: BoxShape.circle,
        boxShadow: waiting
            ? null
            : [
                BoxShadow(
                  color: colors.shadow.withValues(alpha: dark ? 0.3 : 0.08),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          color: tone.ink,
          height: 1.0,
        ),
      ),
    );

    if (waiting) {
      circle = CustomPaint(
        foregroundPainter: _DashedRingPainter(
          color: treeGold(context),
          strokeWidth: 2.2,
          gap: 5.5,
          dash: 5.5,
        ),
        child: circle,
      );
    }

    if (selected) {
      circle = CustomPaint(
        foregroundPainter: _SolidRingPainter(
          outerColor: colors.green,
          gapColor: colors.background,
          strokeWidth: 2.8,
        ),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: circle,
        ),
      );
    }

    return ExcludeSemantics(child: circle);
  }
}

class _DashedRingPainter extends CustomPainter {
  const _DashedRingPainter({
    required this.color,
    required this.strokeWidth,
    required this.dash,
    required this.gap,
  });

  final Color color;
  final double strokeWidth, dash, gap;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) / 2 - strokeWidth / 2;
    final path = Path()
      ..addOval(Rect.fromCircle(
        center: Offset(size.width / 2, size.height / 2),
        radius: radius,
      ));
    final dashes = Path();
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += dash + gap) {
        dashes.addPath(
          metric.extractPath(d, math.min(d + dash, metric.length)),
          Offset.zero,
        );
      }
    }
    canvas.drawPath(
      dashes,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_DashedRingPainter old) =>
      old.color != color ||
      old.strokeWidth != strokeWidth ||
      old.dash != dash ||
      old.gap != gap;
}

class _SolidRingPainter extends CustomPainter {
  const _SolidRingPainter({
    required this.outerColor,
    required this.gapColor,
    required this.strokeWidth,
  });

  final Color outerColor, gapColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = math.min(size.width, size.height) / 2 - strokeWidth / 2;
    canvas.drawCircle(
      center,
      outerRadius - 2.0,
      Paint()
        ..color = gapColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );
    canvas.drawCircle(
      center,
      outerRadius,
      Paint()
        ..color = outerColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(_SolidRingPainter old) =>
      old.outerColor != outerColor ||
      old.gapColor != gapColor ||
      old.strokeWidth != strokeWidth;
}

/// Small soft pill: Joined / Free / Waiting.
class FamilyCodeStatusPill extends StatelessWidget {
  const FamilyCodeStatusPill({
    super.key,
    required this.state,
  });

  final FamilyCodeTreeNodeState state;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final copy = context.launchText;
    final colors = context.colors;
    final (label, bg, fg) = switch (state) {
      FamilyCodeTreeNodeState.joined => (
          copy(ne: 'जोडिनुभएको', en: 'Joined'),
          dark ? const Color(0xFF332C2A) : const Color(0xFFEEE8E4),
          dark ? const Color(0xFFC7BBB8) : const Color(0xFF5E5458),
        ),
      FamilyCodeTreeNodeState.free => (
          copy(ne: 'खाली', en: 'Free'),
          dark ? const Color(0xFF233623) : const Color(0xFFE6F1E2),
          dark ? const Color(0xFFA9DCA6) : const Color(0xFF2C5A2A),
        ),
      FamilyCodeTreeNodeState.waiting => (
          copy(ne: 'प्रतीक्षामा', en: 'Waiting'),
          colors.marigoldSoft,
          colors.marigoldInk,
        ),
      FamilyCodeTreeNodeState.closedBranch => (
          copy(ne: 'निजी शाखा', en: 'Private'),
          colors.field,
          colors.muted,
        ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: fg,
              height: 1.35,
            ),
          ),
        ),
      ),
    );
  }
}

/// Dotted horizontal gold connector used on the admin review card.
class DottedHorizontalLine extends StatelessWidget {
  const DottedHorizontalLine({super.key, this.width = 72});

  final double width;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          width: width,
          height: 6,
          child: CustomPaint(
            painter: _DottedLinePainter(color: treeGold(context)),
          ),
        ),
      );
}

class _DottedLinePainter extends CustomPainter {
  const _DottedLinePainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    for (var x = 2.0; x < size.width - 1; x += 7.0) {
      canvas.drawLine(Offset(x, y), Offset(math.min(x + 2.5, size.width), y), paint);
    }
  }

  @override
  bool shouldRepaint(_DottedLinePainter old) => old.color != color;
}

/// Converts a flat list of [FamilyCodeTreeNode]s into a [TreeSpot] graph so we
/// reuse [TreeCanvas] and [layoutTree] with real gold rings and bands.
({TreeSpot root, Map<String, FamilyCodeTreeNode> byId, Map<String, double> faces})
    buildFamilyCodeTreeGraph(List<FamilyCodeTreeNode> nodes) {
  final byId = <String, FamilyCodeTreeNode>{
    for (final n in nodes) n.id: n,
  };
  final childrenOf = <String, List<FamilyCodeTreeNode>>{};
  for (final n in nodes) {
    for (final pid in n.parentIds) {
      if (byId.containsKey(pid)) {
        (childrenOf[pid] ??= []).add(n);
      }
    }
  }

  // Pick the oldest node (lowest generation, then most descendants) as anchor.
  final sorted = [...nodes]..sort((a, b) {
      final ga = a.generation ?? 0;
      final gb = b.generation ?? 0;
      if (ga != gb) return ga.compareTo(gb);
      final ca = (childrenOf[a.id]?.length ?? 0);
      final cb = (childrenOf[b.id]?.length ?? 0);
      if (ca != cb) return cb.compareTo(ca);
      return a.name.compareTo(b.name);
    });

  final placed = <String>{};
  final faces = <String, double>{};

  TreeSpot visit(FamilyCodeTreeNode node) {
    placed.add(node.id);
    faces[node.id] = node.state == FamilyCodeTreeNodeState.closedBranch ? 54 : 60;

    final mates = <TreeMate>[];
    final mateIds = <String>[];
    for (final sid in node.spouseIds) {
      final spouse = byId[sid];
      if (spouse == null || placed.contains(sid)) continue;
      placed.add(sid);
      faces[sid] = spouse.state == FamilyCodeTreeNodeState.closedBranch ? 54 : 60;
      mates.add(TreeMate(
        sid,
        waiting: spouse.state == FamilyCodeTreeNodeState.waiting,
      ));
      mateIds.add(sid);
    }

    // Gather children attached to this node or any placed spouse.
    final rawKids = <FamilyCodeTreeNode>[];
    final seenKids = <String>{};
    for (final owner in [node.id, ...mateIds]) {
      for (final c in childrenOf[owner] ?? const <FamilyCodeTreeNode>[]) {
        if (!placed.contains(c.id) && seenKids.add(c.id)) {
          rawKids.add(c);
        }
      }
    }
    // Keep waiting proposals on the right side for visual clarity.
    rawKids.sort((a, b) {
      final aw = a.state == FamilyCodeTreeNodeState.waiting ? 1 : 0;
      final bw = b.state == FamilyCodeTreeNodeState.waiting ? 1 : 0;
      if (aw != bw) return aw.compareTo(bw);
      return 0;
    });

    final kids = <TreeKid>[];
    for (final kid in rawKids) {
      int? mateIndex;
      for (var i = 0; i < mateIds.length; i++) {
        if (kid.parentIds.contains(mateIds[i])) {
          mateIndex = i;
          break;
        }
      }
      kids.add(TreeKid(visit(kid), mate: mateIndex));
    }

    return TreeSpot(
      node.id,
      mates: mates,
      kids: kids,
      waiting: node.state == FamilyCodeTreeNodeState.waiting,
    );
  }

  final rootNode = sorted.first;
  final root = visit(rootNode);

  // Any disconnected nodes (e.g. from sparse graphs or private branches with no
  // visible parent) are shown as separate children beneath a virtual root only if
  // needed, or attached to the root cleanly so nobody is silently dropped.
  final orphans = [
    for (final n in sorted)
      if (!placed.contains(n.id)) n,
  ];
  if (orphans.isNotEmpty) {
    final extraKids = [
      ...root.kids,
      for (final orphan in orphans)
        if (!placed.contains(orphan.id)) TreeKid(visit(orphan)),
    ];
    return (
      root: TreeSpot(
        root.id,
        mates: root.mates,
        kids: extraKids,
        waiting: root.waiting,
      ),
      byId: byId,
      faces: faces,
    );
  }

  return (root: root, byId: byId, faces: faces);
}

/// Interactive names-only tree matching the approved `code-2-tree.png` and
/// `code-5-waiting.png` screens. Shows a search bar when there are > 20 nodes.
class FamilyCodeNamesTreeView extends StatefulWidget {
  const FamilyCodeNamesTreeView({
    super.key,
    required this.nodes,
    required this.onNodeTap,
    this.selectedId,
    this.highlightWaitingId,
    this.suggestedId,
    this.bottomPadding = 24,
    this.searchHint,
  });

  final List<FamilyCodeTreeNode> nodes;
  final ValueChanged<FamilyCodeTreeNode> onNodeTap;
  final String? selectedId;
  final String? highlightWaitingId;

  /// A place gently marked and brought to the middle, never chosen.
  final String? suggestedId;
  final double bottomPadding;
  final String? searchHint;

  @override
  State<FamilyCodeNamesTreeView> createState() =>
      _FamilyCodeNamesTreeViewState();
}

class _FamilyCodeNamesTreeViewState extends State<FamilyCodeNamesTreeView> {
  final _search = TextEditingController();
  final _transform = TransformationController();
  final _viewerKey = GlobalKey();
  final _contentKey = GlobalKey();
  final _waitingNodeKey = GlobalKey();
  String _query = '';
  String? _centeredForId;
  Size? _centeredViewport;
  bool _userPanned = false;

  bool get _showSearch => widget.nodes.length > 20;

  @override
  void didUpdateWidget(covariant FamilyCodeNamesTreeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlightWaitingId != widget.highlightWaitingId ||
        oldWidget.suggestedId != widget.suggestedId) {
      _centeredForId = null;
      _userPanned = false;
    }
  }

  void _scheduleCenterOnWaiting(Size viewport) {
    final targetId = widget.highlightWaitingId ?? widget.suggestedId;
    if (targetId == null || _userPanned) return;
    if (_centeredForId == targetId && _centeredViewport == viewport) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _userPanned) return;
      final waitingBox =
          _waitingNodeKey.currentContext?.findRenderObject() as RenderBox?;
      final contentBox =
          _contentKey.currentContext?.findRenderObject() as RenderBox?;
      if (waitingBox == null ||
          contentBox == null ||
          !waitingBox.hasSize ||
          !contentBox.hasSize) {
        return;
      }
      final nodeTopLeft =
          waitingBox.localToGlobal(Offset.zero, ancestor: contentBox);
      final nodeCenter = nodeTopLeft +
          Offset(waitingBox.size.width / 2, waitingBox.size.height / 2);
      final contentSize = contentBox.size;

      // Put the waiting person horizontally centred and low enough that the
      // dotted line from their parent above is clearly visible above the sheet.
      final targetX = viewport.width / 2;
      // A suggested place has no line from above to keep in sight.
      final low = widget.highlightWaitingId == null ? 0.5 : 0.62;
      final targetY = (viewport.height * low).clamp(
        waitingBox.size.height / 2 + 56,
        math.max(waitingBox.size.height / 2 + 56, viewport.height - 64),
      );
      var tx = targetX - nodeCenter.dx;
      var ty = targetY - nodeCenter.dy;

      // Keep the tree inside comfortable bounds when smaller than viewport.
      if (contentSize.width <= viewport.width) {
        tx = (viewport.width - contentSize.width) / 2;
      } else {
        tx = tx.clamp(viewport.width - contentSize.width - 24, 24.0);
      }
      if (contentSize.height <= viewport.height) {
        ty = (viewport.height - contentSize.height) / 2;
      } else {
        ty = ty.clamp(viewport.height - contentSize.height - 16, 16.0);
      }

      _centeredForId = targetId;
      _centeredViewport = viewport;
      _transform.value = Matrix4.translationValues(tx, ty, 0);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _transform.dispose();
    super.dispose();
  }

  List<FamilyCodeTreeNode> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return [
      for (final n in widget.nodes)
        if (n.name.toLowerCase().contains(q)) n,
    ];
  }

  /// With large letters the cards grow until first names and the word under
  /// them stand whole.
  double _cardWidth(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    if (!treeLargeWords(scaler)) return treeCardWidth;
    final theme = Theme.of(context).textTheme;
    var need = treeCardWidth;
    void fit(String text, double size, [double beside = 0]) {
      final painter = TextPainter(
          text: TextSpan(
              text: text,
              style: theme.titleSmall
                  ?.copyWith(fontSize: size, fontWeight: FontWeight.w700)),
          textDirection: TextDirection.ltr,
          textScaler: scaler)
        ..layout();
      need = math.max(need, painter.width + beside);
      painter.dispose();
    }

    for (final node in widget.nodes) {
      fit(node.firstName().isNotEmpty ? node.firstName() : node.name, 15, 4);
    }
    // The longest word under a name.
    fit(context.launchText(ne: 'जोडिनुभएको', en: 'Waiting'), 13, 20);
    return math.min(need.ceilToDouble(), treeCardWidthMost);
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.colors;

    if (widget.nodes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            copy(
              ne: 'यो वृक्षमा अहिले कोही पनि देखाइएको छैन।',
              en: 'No one is shown in this tree yet.',
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
      );
    }

    final searchField = _showSearch
        ? Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              key: const Key('fcjoin-tree-search'),
              controller: _search,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: widget.searchHint ??
                    copy(ne: 'नाम खोज्नुहोस्', en: 'Search by name'),
                prefixIcon: const AppIcon(AppGlyph.search),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: copy(ne: 'मेटाउनुहोस्', en: 'Clear'),
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                        icon: const AppIcon(AppGlyph.close),
                      ),
              ),
            ),
          )
        : null;

    if (_showSearch && _query.trim().isNotEmpty) {
      final results = _filtered;
      return Column(
        children: [
          if (searchField != null) searchField,
          Expanded(
            child: results.isEmpty
                ? Center(
                    child: Text(
                      copy(
                        ne: 'यो नाम भेटिएन।',
                        en: 'No one with that name was found.',
                      ),
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      4,
                      16,
                      widget.bottomPadding,
                    ),
                    itemCount: results.length,
                    itemBuilder: (context, index) {
                      final node = results[index];
                      return _SearchRow(
                        node: node,
                        selected: node.id == widget.selectedId,
                        onTap: () => widget.onNodeTap(node),
                      );
                    },
                  ),
          ),
        ],
      );
    }

    final graph = buildFamilyCodeTreeGraph(widget.nodes);
    final ids = treeOrder(graph.root);
    bool isWaitingTarget(FamilyCodeTreeNode node) =>
        widget.highlightWaitingId != null &&
        (node.id == widget.highlightWaitingId ||
            (node.state == FamilyCodeTreeNodeState.waiting &&
                node.requestId == widget.highlightWaitingId));

    final slots = <TreeSlot>[
      for (final id in ids)
        if (graph.byId[id] case final node?)
          TreeSlot(
            id: id,
            part: TreePart.card,
            child: node.state == FamilyCodeTreeNodeState.closedBranch
                ? _ClosedBranchCard(
                    node: node,
                    onTap: () => widget.onNodeTap(node),
                  )
                : _PersonFaceNode(
                    key: isWaitingTarget(node) || node.id == widget.suggestedId
                        ? _waitingNodeKey
                        : null,
                    suggested: node.id == widget.suggestedId,
                    node: node,
                    selected: node.id == widget.selectedId,
                    isSelfWaiting: isWaitingTarget(node),
                    onTap: () => widget.onNodeTap(node),
                  ),
          ),
    ];

    final nepali = context.usesNepali;
    final canvas = Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, widget.bottomPadding + 16),
      child: Center(
        child: TreeCanvas(
          root: graph.root,
          line: treeGold(context),
          ringGround: colors.background,
          ringStroke: treeRingGold(context),
          gap: 14,
          cardWidth: _cardWidth(context),
          bandHead: treeBandLabelHeight *
              treeLabelScale(MediaQuery.textScalerOf(context)),
          faces: graph.faces,
          bandStyle: TreeBandStyle(
            sideways: false,
            dark: dark,
            nepali: nepali,
            isSelf: false,
            focusName: '',
            numberedBands: true,
            labelStyle: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontFamily: 'Mukta',
                  fontFamilyFallback: const ['NotoSansDevanagari'],
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(generationBandColors(0, dark: dark).label),
                ),
          ),
          slots: slots,
        ),
      ),
    );

    return Column(
      children: [
        if (searchField != null) searchField,
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _scheduleCenterOnWaiting(constraints.biggest);
              return InteractiveViewer(
                key: const Key('fcjoin-tree-viewer'),
                transformationController: _transform,
                constrained: false,
                minScale: 0.45,
                maxScale: 2.6,
                boundaryMargin: const EdgeInsets.all(120),
                onInteractionStart: (_) => _userPanned = true,
                child: Container(
                  key: _viewerKey,
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: KeyedSubtree(
                    key: _contentKey,
                    child: _BandLabelOverlay(
                      graph: graph,
                      child: canvas,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Renders soft rounded generation bands behind the tree matching the approved
/// pictures while keeping `TreeCanvas` responsible for exact layout and lines.
class _BandLabelOverlay extends StatelessWidget {
  const _BandLabelOverlay({
    required this.graph,
    required this.child,
  });

  final ({TreeSpot root, Map<String, FamilyCodeTreeNode> byId, Map<String, double> faces}) graph;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // TreeCanvas paints bands directly from TreeBandStyle using the exact
    // layout coordinates so bands and nodes never drift out of sync.
    return child;
  }
}

class _PersonFaceNode extends StatelessWidget {
  const _PersonFaceNode({
    super.key,
    required this.node,
    required this.selected,
    required this.isSelfWaiting,
    required this.suggested,
    required this.onTap,
  });

  final bool suggested;

  final FamilyCodeTreeNode node;
  final bool selected;
  final bool isSelfWaiting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final waiting = node.state == FamilyCodeTreeNodeState.waiting;
    final stateLabel = switch (node.state) {
      FamilyCodeTreeNodeState.joined =>
        context.launchText(ne: 'जोडिनुभएको', en: 'Joined'),
      FamilyCodeTreeNodeState.free =>
        context.launchText(ne: 'खाली', en: 'Free'),
      FamilyCodeTreeNodeState.waiting =>
        context.launchText(ne: 'प्रतीक्षामा', en: 'Waiting'),
      FamilyCodeTreeNodeState.closedBranch =>
        context.launchText(ne: 'निजी शाखा', en: 'Private branch'),
    };
    final shortName = node.firstName().isNotEmpty ? node.firstName() : node.name;
    final faceSize = selected ? 66.0 : 60.0;

    return Semantics(
      button: true,
      selected: selected,
      label: suggested
          ? '${node.name}, $stateLabel, ${context.launchText(ne: 'तपाईंको नामसँग मिल्छ', en: 'same name as yours')}'
          : '${node.name}, $stateLabel',
      child: Material(
        key: suggested ? const Key('fcjoin-suggested') : null,
        type: suggested ? MaterialType.canvas : MaterialType.transparency,
        color: suggested ? context.colors.marigoldSoft : null,
        borderRadius: suggested ? BorderRadius.circular(18) : null,
        child: InkWell(
          key: Key('fcjoin-node-${node.id}'),
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: SizedBox(
            // The card's width, which large letters make wider.
            width: treeLargeWords(MediaQuery.textScalerOf(context))
                ? double.infinity
                : 96,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                FamilyCodeFaceCircle(
                  name: node.name,
                  toneKey: node.id,
                  size: faceSize,
                  waiting: waiting,
                  selected: selected,
                ),
                const SizedBox(height: 5),
                LayoutBuilder(builder: (context, box) {
                  final style =
                      Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: context.colors.text,
                          );
                  return Text(
                    shortName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: style,
                    // A very long name takes smaller letters, not a cut.
                    textScaler: style == null
                        ? null
                        : treeWholeWords(shortName, style,
                            MediaQuery.textScalerOf(context), box.maxWidth),
                  );
                }),
                const SizedBox(height: 3),
                FamilyCodeStatusPill(state: node.state),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ClosedBranchCard extends StatelessWidget {
  const _ClosedBranchCard({
    required this.node,
    required this.onTap,
  });

  final FamilyCodeTreeNode node;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final label = node.branchName(nepali: context.usesNepali);
    return Semantics(
      button: true,
      label: '$label, ${copy(ne: 'निजी शाखा', en: 'Private branch')}',
      child: Material(
        color: colors.field,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: Key('fcjoin-node-${node.id}'),
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            width: 100,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(AppGlyph.lock, size: 22, color: colors.muted),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontSize: 13,
                        color: colors.text,
                      ),
                ),
                const SizedBox(height: 2),
                Text(
                  copy(ne: 'निजी', en: 'Private'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontSize: 13,
                        color: colors.muted,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchRow extends StatelessWidget {
  const _SearchRow({
    required this.node,
    required this.selected,
    required this.onTap,
  });

  final FamilyCodeTreeNode node;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isClosed = node.state == FamilyCodeTreeNodeState.closedBranch;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? colors.softPeach : colors.stone,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: Key('fcjoin-search-node-${node.id}'),
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                if (isClosed)
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.field,
                      shape: BoxShape.circle,
                    ),
                    child: AppIcon(AppGlyph.lock,
                        size: 20, color: colors.muted),
                  )
                else
                  FamilyCodeFaceCircle(
                    name: node.name,
                    toneKey: node.id,
                    size: 44,
                    waiting: node.state == FamilyCodeTreeNodeState.waiting,
                    selected: selected,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isClosed
                            ? node.branchName(nepali: context.usesNepali)
                            : node.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      FamilyCodeStatusPill(state: node.state),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Human-friendly relation description for a node inside the "This is me" sheet
/// (e.g. "Child of Hari and Kamala"), built strictly from known parent edges.
String nodeRelationLine(
  FamilyCodeTreeNode node,
  List<FamilyCodeTreeNode> allNodes, {
  required bool nepali,
}) {
  final byId = {for (final n in allNodes) n.id: n};
  final parents = [
    for (final pid in node.parentIds)
      if (byId[pid] case final p?)
        if (p.state != FamilyCodeTreeNodeState.closedBranch) p.firstName(),
  ].where((name) => name.isNotEmpty).toList();
  if (parents.isEmpty) {
    return nepali ? 'यो परिवारमा हुनुहुन्छ' : 'In this family tree';
  }
  if (parents.length == 1) {
    return nepali
        ? '${parents.first}को सन्तान'
        : 'Child of ${parents.first}';
  }
  final joined = parents.take(2).join(nepali ? ' र ' : ' and ');
  return nepali ? '$joinedको सन्तान' : 'Child of $joined';
}
