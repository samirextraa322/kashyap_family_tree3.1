import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/look_parts.dart';
import 'branch_pages_models.dart';
import 'family_page_parts.dart';

/// Screen 12: lets the family owner pick an ancestor and name a new branch,
/// showing the exact descendant count before moving anyone.
class NewBranchFromAncestorScreen extends StatefulWidget {
  const NewBranchFromAncestorScreen({
    super.key,
    this.info,
    this.branchWord = const BranchWord(),
    this.isLoading = false,
    this.errorMessage,
    this.onChangeAncestor,
    this.onConfirmMove,
    this.onCancel,
    this.onRetry,
    this.onBack,
  });

  final NewBranchFromAncestorInfo? info;
  final BranchWord branchWord;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function()? onChangeAncestor;
  final Future<void> Function(String branchName)? onConfirmMove;
  final VoidCallback? onCancel;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<NewBranchFromAncestorScreen> createState() =>
      _NewBranchFromAncestorScreenState();
}

class _NewBranchFromAncestorScreenState
    extends State<NewBranchFromAncestorScreen> {
  late final TextEditingController _nameController;
  bool _busy = false;
  bool _actionFailed = false;
  bool _showNameError = false;
  bool _userEditedName = false;
  bool _syncingName = false;
  String? _lastAncestorId;

  @override
  void initState() {
    super.initState();
    _lastAncestorId = widget.info?.chosenAncestor?.id;
    _nameController = TextEditingController(
      text: widget.info?.suggestedBranchName ?? '',
    );
    _nameController.addListener(_onNameChanged);
  }

  @override
  void didUpdateWidget(covariant NewBranchFromAncestorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newAncestorId = widget.info?.chosenAncestor?.id;
    if (newAncestorId != _lastAncestorId ||
        widget.info?.suggestedBranchName !=
            oldWidget.info?.suggestedBranchName) {
      _lastAncestorId = newAncestorId;
      if (!_userEditedName) {
        _syncingName = true;
        _nameController.text = widget.info?.suggestedBranchName ?? '';
        _syncingName = false;
      }
    }
  }

  @override
  void dispose() {
    _nameController.removeListener(_onNameChanged);
    _nameController.dispose();
    super.dispose();
  }

  void _onNameChanged() {
    if (_syncingName) return;
    _userEditedName = true;
    setState(() {
      if (_showNameError && _isNameValid) {
        _showNameError = false;
      }
    });
  }

  bool get _isNameValid {
    final trimmed = _nameController.text.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    final existing = widget.info?.existingBranchNames ?? const [];
    return !existing.any((name) => name.trim().toLowerCase() == lower);
  }

  Future<void> _run(Future<void> Function()? action) async {
    if (_busy || action == null) return;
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

  Future<void> _submitMove() async {
    final info = widget.info;
    final ancestor = info?.chosenAncestor;
    final onConfirm = widget.onConfirmMove;
    if (info == null || ancestor == null || onConfirm == null) return;
    if (ancestor.totalPeopleToMove <= 0 || info.overlapsPrivateBranch) return;
    if (!_isNameValid) {
      setState(() => _showNameError = true);
      return;
    }
    final name = _nameController.text.trim();
    await _run(() => onConfirm(name));
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final info = widget.info;
    final ancestor = info?.chosenAncestor;
    final word = widget.branchWord.singular(nepali: nepali);
    final wordCap = widget.branchWord.capitalized(nepali: nepali);

    final typedName = _nameController.text.trim();
    final displayBranchName = typedName.isEmpty
        ? copy(ne: 'यो $word', en: 'this $word')
        : typedName;

    final moveCount = ancestor?.totalPeopleToMove ?? 0;
    final countText = localDigits('$moveCount', nepali: nepali);
    final canMove = ancestor != null &&
        moveCount > 0 &&
        !(info?.overlapsPrivateBranch ?? false) &&
        widget.onConfirmMove != null;

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: pageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 8, 20, 24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FamilyPageTopBar(
                title: copy(
                  ne: 'पुर्खाबाट नयाँ $word',
                  en: 'New $word from ancestor',
                ),
                onBack: widget.onBack ?? widget.onCancel,
                backKey: const Key('new-branch-back'),
              ),
              const SizedBox(height: 8),
              Text(
                copy(
                  ne: 'यस $wordको पहिलो व्यक्ति छान्नुहोस्। कुनै कोड चाहिँदैन।',
                  en: 'Pick the first person of this $word. No code is needed.',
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
                  key: const Key('new-branch-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('new-branch-retry'),
                  onRetry: widget.onRetry == null
                      ? null
                      : () => _run(widget.onRetry),
                )
              else if (info == null || ancestor == null)
                HeritageEmpty(
                  key: const Key('new-branch-empty'),
                  icon: Icons.account_tree_outlined,
                  message: copy(
                    ne: 'कति जना सरिन्छन् हेर्न वृक्षबाट पुर्खा छान्नुहोस्।',
                    en: 'Choose an ancestor from the tree to see how many people will move.',
                  ),
                  action: widget.onChangeAncestor == null
                      ? null
                      : FamilyPrimaryButton(
                          buttonKey: const Key('new-branch-choose-ancestor'),
                          label: copy(
                            ne: 'पुर्खा छान्नुहोस्',
                            en: 'Choose ancestor',
                          ),
                          onPressed: _busy
                              ? null
                              : () => _run(widget.onChangeAncestor),
                        ),
                )
              else ...[
                _ChosenAncestorCard(
                  ancestor: ancestor,
                  busy: _busy,
                  onChangeAncestor: widget.onChangeAncestor == null
                      ? null
                      : () => _run(widget.onChangeAncestor),
                ),
                const SizedBox(height: 20),
                Text(
                  copy(ne: '$wordCapको नाम', en: '$wordCap name'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('new-branch-name-input'),
                  controller: _nameController,
                  enabled: !_busy,
                  textInputAction: TextInputAction.done,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    hintText: copy(
                      ne: 'नयाँ $wordको नाम लेख्नुहोस्',
                      en: 'Enter a $word name',
                    ),
                  ),
                ),
                if (_showNameError) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      copy(
                        ne: 'पहिले प्रयोग नभएको $wordको नाम लेख्नुहोस्।',
                        en: 'Please enter a $word name not already used.',
                      ),
                      key: const Key('new-branch-name-error'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                if (info.overlapsPrivateBranch)
                  FamilyErrorCard(
                    key: const Key('new-branch-overlap-error'),
                    message: copy(
                      ne: 'यसले निजी $wordभित्रका सदस्यलाई सार्नेछ। पहिले त्यस $wordका व्यवस्थापकसँग सल्लाह गर्नुहोस्।',
                      en: 'This would move people inside a private $word. Coordinate with the $word admins first.',
                    ),
                  )
                else if (moveCount <= 0)
                  FamilyErrorCard(
                    key: const Key('new-branch-no-descendants'),
                    message: copy(
                      ne: '${ancestor.name}भन्दा तल कोही पनि छैनन्। अर्को पुर्खा छान्नुहोस् वा पहिले सदस्य थप्नुहोस्।',
                      en: 'No one is below ${ancestor.name} yet. Choose another ancestor or add people first.',
                    ),
                  )
                else ...[
                  SoftCard(
                    margin: EdgeInsets.zero,
                    color: colors.softPeach,
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            copy(
                              ne: '${ancestor.name}भन्दा तलका सबै जना $displayBranchName हुन्।',
                              en: 'Everyone below ${ancestor.name} is the $displayBranchName.',
                            ),
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: colors.raised,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.groups_outlined,
                                  size: 22,
                                  color: colors.accent,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    copy(
                                      ne: 'यसले $countText जनालाई सार्नेछ',
                                      en: moveCount == 1
                                          ? 'This moves 1 person'
                                          : 'This moves $countText people',
                                    ),
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      color: colors.accent,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            copy(
                              ne: '${ancestor.name}भन्दा तल पछि थपिने सन्तान आफैं यही $wordमा जोडिन्छन्।',
                              en: 'Children added later below ${ancestor.name} join this $word by themselves.',
                            ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  FamilyInfoNote(
                    icon: Icons.reply_outlined,
                    text: copy(
                      ne: 'केही गल्ती देखिए ७ दिनभित्र पूर्ववत् गर्न सकिन्छ।',
                      en: 'You can undo this move for 7 days if something looks wrong.',
                    ),
                  ),
                ],
                if (_actionFailed) ...[
                  const SizedBox(height: 16),
                  FamilyErrorCard(
                    key: const Key('new-branch-action-error'),
                    message: copy(
                      ne: 'कोही पनि सारिएको छैन। इन्टरनेट जाँचेर फेरि प्रयास गर्नुहोस्।',
                      en: 'Nothing was moved. Check the internet and try again.',
                    ),
                    busy: _busy,
                    retryKey: const Key('new-branch-action-retry'),
                    onRetry: canMove ? _submitMove : null,
                  ),
                ],
                const SizedBox(height: 24),
                FamilyPrimaryButton(
                  buttonKey: const Key('new-branch-confirm'),
                  label: moveCount > 0
                      ? copy(
                          ne: '$countText जनालाई $displayBranchNameमा सार्नुहोस्',
                          en: moveCount == 1
                              ? 'Move 1 person to $displayBranchName'
                              : 'Move $countText people to $displayBranchName',
                        )
                      : copy(
                          ne: '$wordCap बनाउनुहोस्',
                          en: 'Create $word',
                        ),
                  onPressed: _busy || !canMove ? null : _submitMove,
                ),
                const SizedBox(height: 6),
                FamilyTertiaryButton(
                  buttonKey: const Key('new-branch-cancel'),
                  label: copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'),
                  onPressed: _busy ? null : widget.onCancel,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ChosenAncestorCard extends StatelessWidget {
  const _ChosenAncestorCard({
    required this.ancestor,
    required this.busy,
    this.onChangeAncestor,
  });

  final BranchAncestorInfo ancestor;
  final bool busy;
  final VoidCallback? onChangeAncestor;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);

    final metaParts = [
      cleanTextOrNull(ancestor.place),
      cleanTextOrNull(ancestor.familyName),
    ].whereType<String>().toList();

    final changeButton = onChangeAncestor == null
        ? null
        : FilledButton(
            key: const Key('new-branch-change-ancestor'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.stone,
              foregroundColor: colors.text,
              disabledBackgroundColor: colors.field,
              disabledForegroundColor: colors.muted,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            ),
            onPressed: busy ? null : onChangeAncestor,
            child: Text(
              copy(ne: 'बदल्नुहोस्', en: 'Change'),
              textAlign: TextAlign.center,
            ),
          );

    final avatar = CustomPaint(
      painter: FamilyRingPainter(color: colors.accent, strokeWidth: 2),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: HeritageAvatar(
          name: ancestor.name,
          photo: ancestor.photo,
          size: 42,
        ),
      ),
    );

    final nameBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ancestor.name,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (metaParts.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            metaParts.join(' · '),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );

    return SoftCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              copy(ne: 'छानिएका पुर्खा', en: 'Chosen ancestor'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.muted,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.raised,
                borderRadius: BorderRadius.circular(16),
              ),
              child: large
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            avatar,
                            const SizedBox(width: 12),
                            Expanded(child: nameBlock),
                          ],
                        ),
                        if (changeButton != null) ...[
                          const SizedBox(height: 12),
                          changeButton,
                        ],
                      ],
                    )
                  : Row(
                      children: [
                        avatar,
                        const SizedBox(width: 12),
                        Expanded(child: nameBlock),
                        if (changeButton != null) ...[
                          const SizedBox(width: 8),
                          changeButton,
                        ],
                      ],
                    ),
            ),
            if (ancestor.directChildren.isNotEmpty) ...[
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: Center(
                  child: Container(
                    width: 2,
                    height: 14,
                    color: colors.accent,
                  ),
                ),
              ),
              if (large || ancestor.directChildren.length > 3)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < ancestor.directChildren.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      _ChildPreviewTile(
                        child: ancestor.directChildren[i],
                        nepali: nepali,
                      ),
                    ],
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (ancestor.directChildren.length > 1)
                      ExcludeSemantics(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Container(
                            height: 2,
                            color: colors.accent,
                          ),
                        ),
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0;
                            i < ancestor.directChildren.length;
                            i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              children: [
                                ExcludeSemantics(
                                  child: Container(
                                    width: 2,
                                    height: 10,
                                    color: colors.accent,
                                  ),
                                ),
                                _ChildPreviewTile(
                                  child: ancestor.directChildren[i],
                                  nepali: nepali,
                                  compact: true,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChildPreviewTile extends StatelessWidget {
  const _ChildPreviewTile({
    required this.child,
    required this.nepali,
    this.compact = false,
  });

  final DescendantPreviewChild child;
  final bool nepali;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final below = child.belowCount;
    final belowText = below == null
        ? null
        : copy(
            ne: '+${localDigits('$below', nepali: true)} तल',
            en: '+$below below',
          );

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 14,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment:
            compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Text(
            child.name,
            textAlign: compact ? TextAlign.center : TextAlign.start,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (belowText != null) ...[
            const SizedBox(height: 2),
            Text(
              belowText,
              textAlign: compact ? TextAlign.center : TextAlign.start,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.muted,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
