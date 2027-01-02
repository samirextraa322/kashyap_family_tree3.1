import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_branches.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../new_family/family_page_parts.dart';
import 'branch_detail_screen.dart';
import 'branch_done_screen.dart';
import 'branch_outside_screen.dart';
import 'branches_shared.dart';
import 'new_branch_screen.dart';

/// Screen 11: live list of a family's branches from an ancestor.
/// Shown only when the server capability `familyBranches` is true.
class FamilyBranchesListScreen extends StatefulWidget {
  const FamilyBranchesListScreen({
    super.key,
    required this.api,
    required this.family,
    this.onOpenBranch,
    this.onCreateBranch,
    this.onViewMainTree,
  });

  final GenealogyApiService api;
  final Family family;

  /// Optional overrides used in focused tests or before sub-screens are wired.
  final Future<void> Function(FamilyBranch branch)? onOpenBranch;
  final Future<void> Function(List<FamilyBranch> existing)? onCreateBranch;
  final VoidCallback? onViewMainTree;

  @override
  State<FamilyBranchesListScreen> createState() =>
      _FamilyBranchesListScreenState();
}

class _FamilyBranchesListScreenState extends State<FamilyBranchesListScreen> {
  late final int _session;
  FamilyBranchesList? _list;
  bool _loading = true;
  bool _busy = false;
  String? _problem;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _list = null;
        _problem = null;
        _loading = false;
        _busy = false;
      });
    }
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _problem = null;
    });
    try {
      final list = await loadFamilyBranches(widget.api, widget.family.id);
      if (!_current) return;
      setState(() {
        _list = list;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _problem = familyBranchError(error, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy || !_current) return;
    setState(() => _busy = true);
    try {
      await action();
      if (_current) await _load();
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _showHelp() async {
    final copy = context.launchText;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AppDialog(
        scrollable: true,
        title: Text(
          dialog.launchText(
            ne: 'परिवारका शाखा के हुन्?',
            en: 'What are family branches?',
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              dialog.launchText(
                ne: 'शाखा पुर्खाबाट सुरु हुन्छ। त्यस पुर्खाभन्दा तलका सबै सदस्य र जीवनसाथी एउटै शाखामा पर्नुहुन्छ। शाखाहरू पहिले सबैका लागि खुला हुन्छन्।',
                en: 'A branch starts from an ancestor. Everyone below that ancestor, with their spouses, belongs to it. Branches are open to everyone at first.',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              dialog.launchText(
                ne: 'शाखाका व्यवस्थापकले शाखालाई निजी बनाउन सक्नुहुन्छ। निजी शाखा भए पनि जोडिएका नातेदारहरू एकअर्कालाई देखिरहनुहुन्छ।',
                en: 'A branch admin can make the branch private. Even when a branch is private, connected relatives keep seeing each other.',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              dialog.launchText(
                ne: 'शाखा जोड्ने, हटाएर राख्ने र ठूला शाखा टुक्र्याउने काम व्यवस्थापक वेबसाइटबाट गरिन्छ।',
                en: 'Joining, archiving, and splitting large branches are done on the admin website.',
              ),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => Navigator.pop(dialog),
                child: Text(copy(ne: 'बुझेँ', en: 'Got it')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openBranch(FamilyBranch branch) async {
    if (widget.onOpenBranch != null) {
      await _runAction(() => widget.onOpenBranch!(branch));
      return;
    }
    await _runAction(() async {
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => branch.isOutsideView
              ? BranchOutsideScreen(
                  api: widget.api,
                  branchId: branch.branchId,
                  initial: branch,
                )
              : BranchDetailScreen(
                  api: widget.api,
                  branchId: branch.branchId,
                  initial: branch,
                ),
        ),
      );
    });
  }

  Future<void> _createBranch() async {
    if (widget.onCreateBranch != null) {
      await _runAction(
        () => widget.onCreateBranch!(_list?.branches ?? const []),
      );
      return;
    }
    await _runAction(() async {
      final result = await Navigator.push<NewBranchResult>(
        context,
        MaterialPageRoute<NewBranchResult>(
          builder: (_) => NewBranchScreen(
            api: widget.api,
            family: widget.family,
          ),
        ),
      );
      if (result == null || !mounted || !_current) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (doneContext) => BranchDoneScreen(
            api: widget.api,
            branch: result.branch,
            createChange: result.createChange,
            onViewBranch: () => Navigator.pushReplacement<void, void>(
              doneContext,
              MaterialPageRoute<void>(
                builder: (_) => BranchDetailScreen(
                  api: widget.api,
                  branchId: result.branch.branchId,
                  initial: result.branch,
                ),
              ),
            ),
            onViewAllBranches: () => Navigator.pop(doneContext),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final list = _list;
    final familyName = widget.family.name(nepali);

    final helpButton = Semantics(
      button: true,
      label: copy(ne: 'मद्दत', en: 'Help'),
      excludeSemantics: true,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Material(
          color: colors.stone,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('branches-help'),
            onTap: _showHelp,
            child: Center(
              child: AppIcon(AppGlyph.help, size: 22, color: colors.text),
            ),
          ),
        ),
      ),
    );

    return Scaffold(
      body: !_current
          ? const SafeArea(child: BranchSessionChangedView())
          : DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: const Alignment(0, -0.45),
                  colors: [
                    colors.stone.withValues(alpha: 0.7),
                    colors.background,
                  ],
                ),
              ),
              child: SafeArea(
                child: RefreshIndicator(
                  onRefresh: _load,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: pageInsets(
                      context,
                      const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FamilyPageTopBar(
                          title: familyName,
                          onBack: () => Navigator.maybePop(context),
                          backKey: const Key('branches-back'),
                          trailing: helpButton,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          copy(
                            ne: 'परिवारका शाखाहरू',
                            en: 'Family branches',
                          ),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                        const SizedBox(height: 18),
                        if (_busy) ...[
                          const BusyLine(),
                          const SizedBox(height: 12),
                        ],
                        if (_loading && list == null)
                          const FamilyLoadingBody(cardCount: 3)
                        else if (_problem != null && list == null)
                          FamilyErrorCard(
                            key: const Key('branches-error'),
                            message: _problem!,
                            busy: _loading,
                            retryKey: const Key('branches-retry'),
                            onRetry: _load,
                          )
                        else ...[
                          if (_problem != null) ...[
                            FamilyErrorCard(
                              key: const Key('branches-error'),
                              message: _problem!,
                              busy: _loading,
                              retryKey: const Key('branches-retry'),
                              onRetry: _load,
                            ),
                            const SizedBox(height: 14),
                          ],
                          if (list == null || list.branches.isEmpty)
                            _buildEmpty(context, list)
                          else
                            ..._buildList(context, list),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildEmpty(BuildContext context, FamilyBranchesList? list) {
    final copy = context.launchText;
    final canCreate = list?.canCreate == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HeritageEmpty(
          key: const Key('branches-empty'),
          icon: AppGlyph.tree,
          message: copy(
            ne: 'अहिले कुनै शाखा छैन। सानो परिवारलाई शाखा चाहिँदैन। परिवार ठूलो भएपछि पुर्खाबाट शाखा बनाउन सकिन्छ।',
            en: 'No branches yet. Small families do not need branches. When the family grows, make one from an ancestor.',
          ),
          action: canCreate
              ? FamilyPrimaryButton(
                  buttonKey: const Key('branches-create-first'),
                  icon: const AppIcon(
                    AppGlyph.plus,
                    size: 20,
                    color: AppTheme.onSindoor,
                  ),
                  label: copy(
                    ne: 'शाखा बनाउनुहोस्',
                    en: 'Make a branch',
                  ),
                  onPressed: _busy ? null : _createBranch,
                )
              : null,
        ),
        if (!canCreate) ...[
          const SizedBox(height: 8),
          FamilyInfoNote(
            key: const Key('branches-owner-only-note'),
            glyph: AppGlyph.lock,
            text: copy(
              ne: 'परिवार प्रमुखले मात्र शाखा बनाउन सक्नुहुन्छ।',
              en: 'Only the family owner can make a branch.',
            ),
          ),
        ],
        const SizedBox(height: 16),
        const BranchAdminWebsiteNote(),
        if (widget.onViewMainTree != null) ...[
          const SizedBox(height: 20),
          FamilySecondaryButton(
            buttonKey: const Key('branches-view-main-tree'),
            label: copy(
              ne: 'मुख्य परिवार वृक्ष हेर्नुहोस्',
              en: 'View main family tree',
            ),
            onPressed: _busy ? null : widget.onViewMainTree,
          ),
        ],
      ],
    );
  }

  List<Widget> _buildList(BuildContext context, FamilyBranchesList list) {
    final copy = context.launchText;
    final branches = list.branches;
    final allVisible = branches.every((b) => b.peopleCount != null);
    final totalPeople = allVisible
        ? branches.fold<int>(0, (sum, b) => sum + (b.peopleCount ?? 0))
        : null;
    final branchCount = branchCountText(context, branches.length);
    final peopleTotalText =
        totalPeople == null ? null : branchCountText(context, totalPeople);

    final summaryHeading = peopleTotalText == null
        ? copy(
            ne: 'जम्मा $branchCount शाखा',
            en: branches.length == 1 ? '1 branch' : '$branchCount branches',
          )
        : copy(
            ne: 'जम्मा $branchCount शाखा · $peopleTotalText जना',
            en: branches.length == 1
                ? '1 branch · $peopleTotalText ${totalPeople == 1 ? 'person' : 'people'}'
                : '$branchCount branches · $peopleTotalText ${totalPeople == 1 ? 'person' : 'people'}',
          );

    return [
      SoftCard(
        key: const Key('branches-summary'),
        margin: EdgeInsets.zero,
        color: context.colors.softPeach,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              FamilyIconCircle(
                background: context.colors.raised,
                child: AppIcon(
                  AppGlyph.tree,
                  size: 22,
                  color: context.colors.accent,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summaryHeading,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      copy(
                        ne: 'शाखाहरू पहिले सबैका लागि खुला हुन्छन्।',
                        en: 'Branches are open to everyone at first.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      for (var i = 0; i < branches.length; i++) ...[
        if (i > 0) const SizedBox(height: 12),
        _BranchRowCard(
          key: Key('branches-item-${branches[i].branchId}'),
          branch: branches[i],
          busy: _busy,
          onTap: () => _openBranch(branches[i]),
        ),
      ],
      const SizedBox(height: 16),
      FamilyInfoNote(
        icon: AppGlyph.info,
        text: copy(
          ne: 'प्रत्येक शाखामा दुई जना व्यवस्थापक राख्न राम्रो हुन्छ। निजी शाखा भए पनि जोडिएका नातेदारहरू एकअर्कालाई देखिरहनुहुन्छ।',
          en: 'Two admins per branch work best. Connected relatives still see each other even when a branch is private.',
        ),
      ),
      const SizedBox(height: 10),
      const BranchAdminWebsiteNote(),
      if (!list.canCreate) ...[
        const SizedBox(height: 10),
        FamilyInfoNote(
          key: const Key('branches-owner-only-note'),
          glyph: AppGlyph.lock,
          text: copy(
            ne: 'परिवार प्रमुखले मात्र शाखा बनाउन सक्नुहुन्छ।',
            en: 'Only the family owner can make a branch.',
          ),
        ),
      ],
      const SizedBox(height: 24),
      if (list.canCreate) ...[
        FamilyPrimaryButton(
          buttonKey: const Key('branches-create'),
          icon: const AppIcon(
            AppGlyph.plus,
            size: 20,
            color: AppTheme.onSindoor,
          ),
          label: copy(
            ne: 'नयाँ शाखा बनाउनुहोस्',
            en: 'New branch',
          ),
          onPressed: _busy ? null : _createBranch,
        ),
        const SizedBox(height: 10),
      ],
      if (widget.onViewMainTree != null)
        FamilySecondaryButton(
          buttonKey: const Key('branches-view-main-tree'),
          label: copy(
            ne: 'मुख्य परिवार वृक्ष हेर्नुहोस्',
            en: 'View main family tree',
          ),
          onPressed: _busy ? null : widget.onViewMainTree,
        ),
    ];
  }
}

class _BranchRowCard extends StatelessWidget {
  const _BranchRowCard({
    super.key,
    required this.branch,
    required this.busy,
    required this.onTap,
  });

  final FamilyBranch branch;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);

    final name = branch.name(nepali);
    final ancestorName = branch.firstAncestor?.name(nepali);
    final peopleLabel = branchPeopleLabel(context, branch.peopleCount);
    final adminNames = [
      for (final a in branch.admins) a.name(nepali),
    ];

    final avatar = HeritageAvatar(name: name, size: 48);

    final countPill = SoftPill(
      peopleLabel,
      background: colors.raised,
      foreground: branch.peopleCount == null ? colors.muted : colors.text,
    );

    final memberPill = branch.isMember
        ? SoftPill(
            copy(ne: 'तपाईं यहाँ हुनुहुन्छ', en: 'You belong here'),
            background: colors.green.withValues(alpha: 0.14),
            foreground: colors.green,
          )
        : null;

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              name,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (branch.isPrivate) const BranchPrivatePill(),
            countPill,
            if (memberPill != null) memberPill,
          ],
        ),
        if (ancestorName != null) ...[
          const SizedBox(height: 6),
          Text(
            copy(
              ne: 'पुर्खा: $ancestorName',
              en: 'Ancestor: $ancestorName',
            ),
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (adminNames.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            copy(
              ne: 'व्यवस्थापक: ${adminNames.join(', ')}',
              en: 'Admins: ${adminNames.join(', ')}',
            ),
            style: theme.textTheme.bodySmall?.copyWith(color: colors.text),
          ),
        ],
      ],
    );

    return SoftCard(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: large
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      avatar,
                      const SizedBox(height: 12),
                      details,
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      avatar,
                      const SizedBox(width: 14),
                      Expanded(child: details),
                      const SizedBox(width: 8),
                      AppIcon(AppGlyph.next, size: 20, color: colors.muted),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
