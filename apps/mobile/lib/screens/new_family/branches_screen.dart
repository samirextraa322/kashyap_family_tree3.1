import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'branch_pages_models.dart';
import 'family_page_parts.dart';

/// Screen 11: shows all branches of a family with their ancestor, admins, and
/// privacy pill. Private branches whose details are hidden from the viewer
/// omit member count and admin names.
class BranchesScreen extends StatefulWidget {
  const BranchesScreen({
    super.key,
    this.info,
    this.branchWord = const BranchWord(),
    this.isLoading = false,
    this.errorMessage,
    this.onSelectBranch,
    this.onCreateBranch,
    this.onViewMainTree,
    this.onHelp,
    this.onRetry,
    this.onBack,
  });

  final BranchesListInfo? info;
  final BranchWord branchWord;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function(BranchSummary branch)? onSelectBranch;
  final Future<void> Function()? onCreateBranch;
  final Future<void> Function()? onViewMainTree;
  final VoidCallback? onHelp;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<BranchesScreen> createState() => _BranchesScreenState();
}

class _BranchesScreenState extends State<BranchesScreen> {
  bool _busy = false;
  bool _actionFailed = false;
  Future<void> Function()? _lastAction;

  Future<void> _run(Future<void> Function()? action) async {
    if (_busy || action == null) return;
    _lastAction = action;
    setState(() {
      _busy = true;
      _actionFailed = false;
    });
    try {
      await action();
    } catch (_) {
      if (!mounted) return;
      setState(() => _actionFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final info = widget.info;
    final word = widget.branchWord.singular(nepali: nepali);
    final words = widget.branchWord.plural(nepali: nepali);

    final helpButton = widget.onHelp == null
        ? null
        : Semantics(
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
                  onTap: _busy ? null : widget.onHelp,
                  child: Center(
                    child: Icon(
                      Icons.help_outline,
                      size: 22,
                      color: colors.text,
                    ),
                  ),
                ),
              ),
            ),
          );

    final titleText = cleanTextOrNull(info?.familyName) ??
        copy(ne: 'परिवारका $words', en: 'Family $words');

    return Scaffold(
      body: DecoratedBox(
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
          child: SingleChildScrollView(
            padding: pageInsets(
              context,
              const EdgeInsets.fromLTRB(20, 8, 20, 24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FamilyPageTopBar(
                  title: titleText,
                  onBack: widget.onBack,
                  backKey: const Key('branches-back'),
                  trailing: helpButton,
                ),
                const SizedBox(height: 4),
                Text(
                  copy(
                    ne: 'परिवारका $words',
                    en: 'Family $words',
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
                const SizedBox(height: 18),
                if (widget.isLoading)
                  const FamilyLoadingBody(cardCount: 3)
                else if (widget.errorMessage != null)
                  FamilyErrorCard(
                    key: const Key('branches-error'),
                    message: widget.errorMessage!,
                    busy: _busy,
                    retryKey: const Key('branches-retry'),
                    onRetry: widget.onRetry == null
                        ? null
                        : () => _run(widget.onRetry),
                  )
                else if (info == null || info.branches.isEmpty) ...[
                  HeritageEmpty(
                    key: const Key('branches-empty'),
                    icon: Icons.account_tree_outlined,
                    message: copy(
                      ne: 'अहिले कुनै $word छैन। सानो परिवारलाई $word चाहिँदैन। परिवार ठूलो भएपछि पुर्खाबाट $word बनाउन सकिन्छ।',
                      en: 'No $words yet. Small families do not need $words. When the family grows, make one from an ancestor.',
                    ),
                    action: info != null &&
                            info.canCreateBranch &&
                            widget.onCreateBranch != null
                        ? FamilyPrimaryButton(
                            buttonKey: const Key('branches-create-first'),
                            icon: const AppIcon(
                              AppGlyph.plus,
                              size: 20,
                              color: AppTheme.onSindoor,
                            ),
                            label: copy(
                              ne: 'पहिलो $word बनाउनुहोस्',
                              en: 'Create first $word',
                            ),
                            onPressed: _busy
                                ? null
                                : () => _run(widget.onCreateBranch),
                          )
                        : null,
                  ),
                  if (widget.onViewMainTree != null) ...[
                    const SizedBox(height: 10),
                    FamilySecondaryButton(
                      buttonKey: const Key('branches-view-main-tree'),
                      label: copy(
                        ne: 'मुख्य परिवार वृक्ष हेर्नुहोस्',
                        en: 'View main family tree',
                      ),
                      onPressed: _busy
                          ? null
                          : () => _run(widget.onViewMainTree),
                    ),
                  ],
                ] else ...[
                  _SummaryBanner(
                    branchCount: info.branches.length,
                    totalPeopleCount: info.totalPeopleCount,
                    branchWord: widget.branchWord,
                  ),
                  const SizedBox(height: 16),
                  for (var i = 0; i < info.branches.length; i++) ...[
                    if (i > 0) const SizedBox(height: 12),
                    _BranchCard(
                      key: Key('branches-item-${info.branches[i].id}'),
                      branch: info.branches[i],
                      busy: _busy,
                      onTap: widget.onSelectBranch == null
                          ? null
                          : () => _run(
                                () => widget.onSelectBranch!(info.branches[i]),
                              ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FamilyInfoNote(
                    icon: Icons.info_outline,
                    text: copy(
                      ne: 'प्रत्येक $wordमा दुई जना व्यवस्थापक राख्न राम्रो हुन्छ। निजी $word भए पनि जोडिएका नातेदारहरू एकअर्कालाई देख्छन्।',
                      en: 'Two admins per $word works best. Connected relatives still see each other even when a $word is private.',
                    ),
                  ),
                  if (!info.canCreateBranch) ...[
                    const SizedBox(height: 12),
                    FamilyInfoNote(
                      key: const Key('branches-owner-only-note'),
                      glyph: AppGlyph.lock,
                      text: copy(
                        ne: 'परिवारका मुख्य व्यवस्थापकले मात्र $word बनाउन वा टुक्र्याउन सक्नुहुन्छ।',
                        en: 'Only the family owner can create or split $words.',
                      ),
                    ),
                  ],
                  if (_actionFailed) ...[
                    const SizedBox(height: 16),
                    FamilyErrorCard(
                      key: const Key('branches-action-error'),
                      message: copy(
                        ne: 'अहिले पूरा गर्न सकिएन। फेरि प्रयास गर्नुहोस्।',
                        en: 'Could not finish that step. Please try again.',
                      ),
                      busy: _busy,
                      retryKey: const Key('branches-action-retry'),
                      onRetry: _lastAction == null
                          ? null
                          : () => _run(_lastAction),
                    ),
                  ],
                  const SizedBox(height: 24),
                  if (info.canCreateBranch) ...[
                    FamilyPrimaryButton(
                      buttonKey: const Key('branches-create'),
                      icon: const AppIcon(
                        AppGlyph.plus,
                        size: 20,
                        color: AppTheme.onSindoor,
                      ),
                      label: copy(
                        ne: 'नयाँ $word बनाउनुहोस्',
                        en: 'New $word',
                      ),
                      onPressed: _busy || widget.onCreateBranch == null
                          ? null
                          : () => _run(widget.onCreateBranch),
                    ),
                    const SizedBox(height: 10),
                  ],
                  FamilySecondaryButton(
                    buttonKey: const Key('branches-view-main-tree'),
                    label: copy(
                      ne: 'मुख्य परिवार वृक्ष हेर्नुहोस्',
                      en: 'View main family tree',
                    ),
                    onPressed: _busy || widget.onViewMainTree == null
                        ? null
                        : () => _run(widget.onViewMainTree),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryBanner extends StatelessWidget {
  const _SummaryBanner({
    required this.branchCount,
    required this.totalPeopleCount,
    required this.branchWord,
  });

  final int branchCount;
  final int? totalPeopleCount;
  final BranchWord branchWord;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final word = branchWord.singular(nepali: nepali);
    final words = branchWord.plural(nepali: nepali);
    final wordsEn = branchWord.plural(nepali: false);
    final wordsEnCap = wordsEn.isEmpty
        ? wordsEn
        : '${wordsEn[0].toUpperCase()}${wordsEn.substring(1)}';
    final countText = localDigits('$branchCount', nepali: nepali);
    final peopleText = totalPeopleCount == null
        ? null
        : localDigits('$totalPeopleCount', nepali: nepali);

    final heading = peopleText == null
        ? copy(
            ne: 'जम्मा $countText $word',
            en: branchCount == 1
                ? '1 $word'
                : '$countText $words',
          )
        : copy(
            ne: 'जम्मा $countText $word · $peopleText जना',
            en: branchCount == 1
                ? '1 $word · $peopleText ${totalPeopleCount == 1 ? 'person' : 'people'}'
                : '$countText $words · $peopleText ${totalPeopleCount == 1 ? 'person' : 'people'}',
          );

    return SoftCard(
      margin: EdgeInsets.zero,
      color: colors.softPeach,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            FamilyIconCircle(
              background: colors.raised,
              child: Icon(
                Icons.account_tree_outlined,
                size: 22,
                color: colors.accent,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    heading,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    copy(
                      ne: '$words पहिले सबैका लागि खुला हुन्छन्।',
                      en: '$wordsEnCap are open to everyone at first.',
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BranchCard extends StatelessWidget {
  const _BranchCard({
    super.key,
    required this.branch,
    required this.busy,
    this.onTap,
  });

  final BranchSummary branch;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);

    final showDetails = branch.canViewDetails;
    final ancestorName = cleanTextOrNull(branch.firstAncestorName);
    final admins = branch.adminNames
        .map(cleanTextOrNull)
        .whereType<String>()
        .toList();
    final personCount = branch.personCount;

    final countPill = showDetails && personCount != null
        ? SoftPill(
            copy(
              ne: '${localDigits('$personCount', nepali: true)} जना',
              en: personCount == 1 ? '1 person' : '$personCount people',
            ),
            background: colors.raised,
            foreground: colors.text,
          )
        : null;

    final privatePill = branch.isPrivate
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: colors.softPeach,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 15,
                  color: colors.accent,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    copy(ne: 'निजी', en: 'Private'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.accent,
                    ),
                  ),
                ),
              ],
            ),
          )
        : null;

    final avatar = HeritageAvatar(
      name: branch.name,
      photo: branch.firstAncestorPhoto,
      size: 48,
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              branch.name,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (privatePill != null) privatePill,
            if (countPill != null) countPill,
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
        if (showDetails && admins.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            copy(
              ne: 'व्यवस्थापक: ${admins.join(', ')}',
              en: 'Admins: ${admins.join(', ')}',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.text,
            ),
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
                      content,
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      avatar,
                      const SizedBox(width: 14),
                      Expanded(child: content),
                      if (onTap != null) ...[
                        const SizedBox(width: 8),
                        AppIcon(
                          AppGlyph.next,
                          size: 20,
                          color: colors.muted,
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
