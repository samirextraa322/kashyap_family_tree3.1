import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_branches.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../new_family/family_page_parts.dart';
import 'branches_shared.dart';

/// Screen 13: calm confirmation after creating a branch, with a 7-day undo card
/// wired to `POST /family-branch-changes/:id/undo`.
class BranchDoneScreen extends StatefulWidget {
  const BranchDoneScreen({
    super.key,
    required this.api,
    required this.branch,
    this.createChange,
    this.onViewBranch,
    this.onViewAllBranches,
  });

  final GenealogyApiService api;
  final FamilyBranchDetail branch;
  final FamilyBranchChange? createChange;
  final VoidCallback? onViewBranch;
  final VoidCallback? onViewAllBranches;

  @override
  State<BranchDoneScreen> createState() => _BranchDoneScreenState();
}

class _BranchDoneScreenState extends State<BranchDoneScreen> {
  late final int _session;
  bool _busy = false;
  bool _undone = false;
  bool _lostAnswer = false;
  String? _undoError;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _busy = false;
        _undoError = null;
      });
    }
  }

  Future<void> _undo() async {
    final change = widget.createChange;
    if (!_current || _busy || _undone || _lostAnswer || change == null || !change.canUndo) {
      return;
    }
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final name = widget.branch.name(nepali);
    final sure = await showBranchConfirmDialog(
      context,
      title: copy(ne: 'शाखा बनाउने काम फिर्ता लिने?', en: 'Undo making this branch?'),
      body: copy(
        ne: '$name बनाउने काम फिर्ता लिँदा सबै सदस्य पुरानै ठाउँमा फर्कनुहुन्छ।',
        en: 'Undoing $name returns everyone to their previous place.',
      ),
      yesLabel: copy(ne: 'फिर्ता लिनुहोस्', en: 'Undo'),
      yesKey: const Key('branch-done-undo-yes'),
    );
    if (!sure || !_current) return;
    setState(() {
      _busy = true;
      _undoError = null;
      _lostAnswer = false;
    });
    try {
      await undoFamilyBranchChange(widget.api, change.changeId);
      if (!_current) return;
      setState(() => _undone = true);
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _lostAnswer = isConnectionProblem(error) ||
            (failureStatus(error) ?? 0) >= 500 || error is FormatException;
        _undoError = _lostAnswer
            ? copy(
                ne: 'फिर्ता भयो कि भएन पुष्टि भएन।',
                en: 'Undo is not confirmed.',
              )
            : familyBranchError(error, nepali: nepali);
      });
    } finally {
      if (_current && (_undone || _lostAnswer)) {
        try {
          await loadFamilyBranches(widget.api, widget.branch.familyId);
        } catch (_) {
          // The undo result above stands; a failed read cannot confirm it.
        }
      }
      if (_current) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    if (_undone) {
      return Scaffold(body: SafeArea(child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          FamilyPageTopBar(title: copy(ne: 'फिर्ता लिइयो', en: 'Undone'),
            onBack: () => Navigator.maybePop(context), backKey: const Key('branch-done-back')),
          if (_busy) const BusyLine(),
          Semantics(liveRegion: true, child: Text(
            copy(ne: 'यो शाखा बनाउने काम फिर्ता लिइयो।', en: 'Making this branch was undone.'),
            key: const Key('branch-done-undone'))),
          TextButton(style: context.redWords, onPressed: widget.onViewAllBranches ?? () => Navigator.maybePop(context),
            child: Text(copy(ne: 'सबै शाखा हेर्नुहोस्', en: 'View all branches'))),
        ],
      )));
    }
    final branch = widget.branch;
    final name = branch.name(nepali);
    final ancestorName = branch.firstAncestor?.name(nepali);
    final count = branch.peopleCount;
    final countText = count == null ? null : branchCountText(context, count);
    final adminNames = [for (final a in branch.admins) a.name(nepali)];
    final change = widget.createChange;
    final deadline = branchDateText(context, change?.undoUntil);

    final heading = _undone
        ? copy(ne: 'सार्ने काम फिर्ता लिइयो', en: 'Move undone')
        : copy(ne: '$name बन्यो', en: '$name created');

    final subtitle = _undone
        ? (countText == null
            ? copy(
                ne: 'सदस्यहरू पुरानै ठाउँमा फर्कनुभयो।',
                en: 'Everyone is back in the previous place.',
              )
            : copy(
                ne: '$countText जना पुरानै ठाउँमा फर्कनुभयो।',
                en: count == 1
                    ? '1 person is back in the previous place.'
                    : 'All $countText people are back in the previous place.',
              ))
        : (ancestorName != null && countText != null
            ? copy(
                ne: '$ancestorNameभन्दा तलका $countText जनालाई $nameमा सारियो।',
                en: count == 1
                    ? '1 person below $ancestorName was moved to $name.'
                    : '$countText people below $ancestorName were moved to $name.',
              )
            : countText != null
                ? copy(
                    ne: '$countText जनालाई $nameमा सारियो।',
                    en: count == 1
                        ? '1 person was moved to $name.'
                        : '$countText people were moved to $name.',
                  )
                : copy(
                    ne: '$name तयार भयो।',
                    en: '$name is ready.',
                  ));

    return Scaffold(
      body: !_current
          ? const SafeArea(child: BranchSessionChangedView())
          : SafeArea(
              child: SingleChildScrollView(
                padding: pageInsets(
                  context,
                  const EdgeInsets.fromLTRB(20, 8, 20, 24),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FamilyPageTopBar(
                      title: _undone
                          ? copy(ne: 'फिर्ता लिइयो', en: 'Move undone')
                          : copy(ne: 'शाखा बन्यो', en: 'Branch created'),
                      onBack: () => Navigator.maybePop(context),
                      backKey: const Key('branch-done-back'),
                    ),
                    const SizedBox(height: 18),
                    if (_busy) ...[
                      const BusyLine(),
                      const SizedBox(height: 12),
                    ],
                    Center(
                      child: FamilyIconCircle(
                        size: 72,
                        background: _undone
                            ? colors.stone
                            : colors.green.withValues(alpha: 0.14),
                        child: _undone
                            ? AppIcon(AppGlyph.undo, size: 32, color: colors.text)
                            : AppIcon(
                                AppGlyph.check,
                                size: 34,
                                color: colors.green,
                              ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Semantics(
                      header: true,
                      child: Text(
                        heading,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineMedium,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (_undone)
                      Semantics(
                        liveRegion: true,
                        child: SoftCard(
                          key: const Key('branch-done-undone'),
                          margin: EdgeInsets.zero,
                          color: colors.green.withValues(alpha: 0.12),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                AppIcon(
                                  AppGlyph.check,
                                  size: 20,
                                  color: colors.green,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    subtitle,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else if (change != null && change.canUndo)
                      _UndoCard(
                        countText: countText,
                        deadline: deadline,
                        busy: _busy || _lostAnswer,
                        onUndo: _undo,
                      )
                    else
                      FamilyInfoNote(
                        key: const Key('branch-done-undo-later'),
                        icon: AppGlyph.undo,
                        text: copy(
                          ne: 'गल्ती भए ७ दिनभित्र शाखाको इतिहासबाट फिर्ता लिन सक्नुहुन्छ, त्यसबीच शाखा नफेरिएको भए।',
                          en: 'If something is wrong, undo it in branch history within 7 days, unless the branch has changed since.',
                        ),
                      ),
                    if (_undoError != null) ...[
                      const SizedBox(height: 14),
                      FamilyErrorCard(
                        key: const Key('branch-done-undo-error'),
                        message: _undoError!,
                        busy: _busy,
                        retryKey: _lostAnswer
                            ? null
                            : const Key('branch-done-undo-retry'),
                        onRetry: _lostAnswer ? null : _undo,
                      ),
                    ],
                    if (!_undone) ...[
                      const SizedBox(height: 16),
                      SoftCard(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                copy(ne: 'अब के भयो', en: 'What happened'),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 14),
                              _SummaryItem(
                                glyph: AppGlyph.tree,
                                title: countText == null
                                    ? name
                                    : '$name · ${branchPeopleLabel(context, count)}',
                                subtitle: ancestorName == null
                                    ? null
                                    : copy(
                                        ne: 'पहिलो पुर्खा: $ancestorName',
                                        en: 'First ancestor: $ancestorName',
                                      ),
                              ),
                              const SizedBox(height: 14),
                              _SummaryItem(
                                glyph: AppGlyph.people,
                                title: adminNames.isEmpty
                                    ? copy(
                                        ne: 'व्यवस्थापक पछि छान्न सकिन्छ',
                                        en: 'Admins can be chosen later',
                                      )
                                    : copy(
                                        ne: 'व्यवस्थापक छानियो',
                                        en: 'Admins chosen',
                                      ),
                                subtitle: adminNames.isEmpty
                                    ? copy(
                                        ne: 'दुई जना व्यवस्थापक राख्न राम्रो हुन्छ।',
                                        en: 'Two admins work best.',
                                      )
                                    : adminNames.join(', '),
                              ),
                              const SizedBox(height: 14),
                              _SummaryItem(
                                glyph: AppGlyph.bell,
                                title: copy(
                                  ne: 'पछि थपिने सन्तान आफैँ जोडिन्छन्',
                                  en: 'Future children join automatically',
                                ),
                                subtitle: copy(
                                  ne: 'यस पुर्खाभन्दा तल थपिने सन्तान यही शाखामा पर्नुहुन्छ।',
                                  en: 'Children added below this ancestor belong to this branch.',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      FamilyInfoNote(
                        icon: AppGlyph.info,
                        text: copy(
                          ne: 'यो शाखा अहिले सबै परिवारका लागि खुला छ। चाहिएमा शाखाका व्यवस्थापकले निजी बनाउन सक्नुहुन्छ।',
                          en: 'This branch is open to the whole family now. Branch admins can make it private later if needed.',
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    if (!_undone && widget.onViewBranch != null) ...[
                      FamilyPrimaryButton(
                        buttonKey: const Key('branch-done-view-branch'),
                        label: copy(
                          ne: '$name हेर्नुहोस्',
                          en: 'View $name',
                        ),
                        onPressed: _busy ? null : widget.onViewBranch,
                      ),
                      const SizedBox(height: 10),
                    ],
                    FamilySecondaryButton(
                      buttonKey: const Key('branch-done-view-all'),
                      label: copy(
                        ne: 'सबै शाखा हेर्नुहोस्',
                        en: 'View all branches',
                      ),
                      onPressed: _busy
                          ? null
                          : (widget.onViewAllBranches ??
                              () => Navigator.maybePop(context)),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _UndoCard extends StatelessWidget {
  const _UndoCard({
    required this.countText,
    required this.deadline,
    required this.busy,
    required this.onUndo,
  });

  final String? countText;
  final String? deadline;
  final bool busy;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);

    final undoNote = countText == null
        ? copy(
            ne: 'सदस्यहरू पुरानै ठाउँमा फर्कनुहुन्छ।',
            en: 'Everyone returns to the previous place.',
          )
        : copy(
            ne: '$countText जना पुरानै ठाउँमा फर्कनुहुन्छ।',
            en: '$countText people return to the previous place.',
          );

    final deadlineText = deadline == null
        ? copy(
            ne: '७ दिनभित्र फिर्ता लिन सकिन्छ।',
            en: 'Undo within 7 days.',
          )
        : copy(
            ne: '७ दिनभित्र फिर्ता लिन सकिन्छ · अन्तिम दिन: $deadline',
            en: 'Undo within 7 days · Last day: $deadline',
          );

    final button = FilledButton(
      key: const Key('branch-done-undo-button'),
      style: FilledButton.styleFrom(
        backgroundColor: colors.raised,
        foregroundColor: colors.accent,
        disabledBackgroundColor: colors.field,
        disabledForegroundColor: colors.muted,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      ),
      onPressed: busy ? null : onUndo,
      child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Undo')),
    );

    final textBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          copy(ne: 'गल्ती भए फिर्ता लिनुहोस्', en: 'Undo if there is a mistake'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          undoNote,
          style: theme.textTheme.bodySmall?.copyWith(color: colors.text),
        ),
        const SizedBox(height: 4),
        Text(
          deadlineText,
          key: const Key('branch-done-undo-deadline'),
          style: theme.textTheme.labelSmall?.copyWith(color: colors.accent),
        ),
      ],
    );

    return SoftCard(
      key: const Key('branch-done-undo-card'),
      margin: EdgeInsets.zero,
      color: colors.softPeach,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: large
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FamilyIconCircle(
                        background: colors.raised,
                        child: AppIcon(AppGlyph.undo, size: 20, color: colors.accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: textBlock),
                    ],
                  ),
                  const SizedBox(height: 12),
                  button,
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  FamilyIconCircle(
                    background: colors.raised,
                    child: AppIcon(AppGlyph.undo, size: 20, color: colors.accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: textBlock),
                  const SizedBox(width: 10),
                  button,
                ],
              ),
      ),
    );
  }
}

class _SummaryItem extends StatelessWidget {
  const _SummaryItem({
    required this.glyph,
    required this.title,
    this.subtitle,
  });

  final AppGlyph glyph;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FamilyIconCircle(
          size: 40,
          background: colors.raised,
          child: AppIcon(glyph, size: 19, color: colors.text),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
