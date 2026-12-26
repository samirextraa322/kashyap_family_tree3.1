import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'branch_pages_models.dart';
import 'family_page_parts.dart';

/// Screen 13: calm confirmation after moving a person or group into a branch,
/// with a 7-day undo card showing the caller's last day. After the window ends,
/// the Undo button disappears and the card says who can help.
class MoveDoneUndoScreen extends StatefulWidget {
  const MoveDoneUndoScreen({
    super.key,
    this.info,
    this.branchWord = const BranchWord(),
    this.isLoading = false,
    this.errorMessage,
    this.onUndo,
    this.onViewBranch,
    this.onViewAllBranches,
    this.onRetry,
    this.onBack,
  });

  final MoveDoneUndoInfo? info;
  final BranchWord branchWord;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function()? onUndo;
  final Future<void> Function()? onViewBranch;
  final Future<void> Function()? onViewAllBranches;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<MoveDoneUndoScreen> createState() => _MoveDoneUndoScreenState();
}

class _MoveDoneUndoScreenState extends State<MoveDoneUndoScreen> {
  bool _busy = false;
  bool _actionFailed = false;
  bool _undone = false;
  Future<void> Function()? _lastAction;
  bool _lastMarksUndone = false;

  Future<void> _run(
    Future<void> Function()? action, {
    bool marksUndone = false,
  }) async {
    if (_busy || action == null) return;
    _lastAction = action;
    _lastMarksUndone = marksUndone;
    setState(() {
      _busy = true;
      _actionFailed = false;
    });
    try {
      await action();
      if (!mounted) return;
      if (marksUndone) setState(() => _undone = true);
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
    final wordCap = widget.branchWord.capitalized(nepali: nepali);

    final isUndone = _undone || (info?.hasBeenUndone ?? false);
    final personName = cleanTextOrNull(info?.movedPersonName);
    final ancestorName = cleanTextOrNull(info?.firstAncestorName);
    final countText = info == null
        ? ''
        : localDigits('${info.movedCount}', nepali: nepali);
    final deadlineText = info?.undoDeadline == null
        ? null
        : friendlyDate(info!.undoDeadline!, nepali: nepali);
    final helpLabel = cleanTextOrNull(info?.helpContactLabel) ??
        copy(
          ne: 'परिवारका मुख्य व्यवस्थापक वा सहयोग टोली',
          en: 'the family owner or support',
        );

    final heading = info == null
        ? ''
        : isUndone
            ? copy(ne: 'सार्ने काम फिर्ता लिइयो', en: 'Move undone')
            : personName != null
                ? copy(
                    ne: '$personNameलाई सारियो',
                    en: '$personName was moved',
                  )
                : copy(
                    ne: '${info.branchName} बन्यो',
                    en: '${info.branchName} created',
                  );

    final subtitle = info == null
        ? ''
        : isUndone
            ? (personName != null
                ? copy(
                    ne: '$personName पुरानै ठाउँमा फर्कनुभयो।',
                    en: '$personName is back in the previous place.',
                  )
                : copy(
                    ne: '$countText जना पुरानै $wordमा फर्कनुभयो।',
                    en: info.movedCount == 1
                        ? '1 person is back in the previous $word.'
                        : 'All $countText people are back in the previous $word.',
                  ))
            : personName != null
                ? copy(
                    ne: '$personNameलाई ${info.branchName}मा सारियो।',
                    en: '$personName was moved to ${info.branchName}.',
                  )
                : ancestorName != null
                    ? copy(
                        ne: '$ancestorNameभन्दा तलका $countText जनालाई ${info.branchName}मा सारियो।',
                        en: info.movedCount == 1
                            ? '1 person below $ancestorName was moved to ${info.branchName}.'
                            : '$countText people below $ancestorName were moved to ${info.branchName}.',
                      )
                    : copy(
                        ne: '$countText जनालाई ${info.branchName}मा सारियो।',
                        en: info.movedCount == 1
                            ? '1 person was moved to ${info.branchName}.'
                            : '$countText people were moved to ${info.branchName}.',
                      );

    final admins = info == null
        ? const <String>[]
        : info.adminNames.map(cleanTextOrNull).whereType<String>().toList();

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: pageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 8, 20, 24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FamilyPageTopBar(
                title: isUndone
                    ? copy(ne: 'फिर्ता लिइयो', en: 'Move undone')
                    : copy(ne: '$wordCap सारियो', en: '$wordCap moved'),
                onBack: widget.onBack,
                backKey: const Key('move-done-back'),
              ),
              const SizedBox(height: 18),
              if (widget.isLoading)
                const FamilyLoadingBody(cardCount: 3)
              else if (widget.errorMessage != null)
                FamilyErrorCard(
                  key: const Key('move-done-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('move-done-retry'),
                  onRetry: widget.onRetry == null
                      ? null
                      : () => _run(widget.onRetry),
                )
              else if (info == null)
                HeritageEmpty(
                  key: const Key('move-done-empty'),
                  icon: Icons.check_circle_outline,
                  message: copy(
                    ne: 'अहिले देखाउन कुनै सार्ने विवरण छैन।',
                    en: 'There is no move summary to show right now.',
                  ),
                )
              else ...[
                Center(
                  child: FamilyIconCircle(
                    size: 72,
                    background: isUndone
                        ? colors.stone
                        : colors.green.withValues(alpha: 0.14),
                    child: isUndone
                        ? Icon(
                            Icons.reply_outlined,
                            size: 32,
                            color: colors.text,
                          )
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
                if (!isUndone) ...[
                  const SizedBox(height: 6),
                  Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                if (isUndone)
                  Semantics(
                    liveRegion: true,
                    child: SoftCard(
                      key: const Key('move-done-undone-card'),
                      margin: EdgeInsets.zero,
                      color: colors.green.withValues(alpha: 0.12),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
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
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.text,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else if (info.undoAvailable)
                  _UndoActiveCard(
                    personName: personName,
                    movedCount: info.movedCount,
                    deadlineText: deadlineText,
                    busy: _busy,
                    onUndo: widget.onUndo == null
                        ? null
                        : () => _run(widget.onUndo, marksUndone: true),
                  )
                else
                  _UndoExpiredCard(
                    changedSinceMove: info.changedSinceMove,
                    deadlineText: deadlineText,
                    helpLabel: helpLabel,
                  ),
                if (!isUndone) ...[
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
                          _SummaryRow(
                            icon: Icons.account_tree_outlined,
                            title: personName != null
                                ? '${info.branchName} · $personName'
                                : copy(
                                    ne: '${info.branchName} · $countText जना',
                                    en: info.movedCount == 1
                                        ? '${info.branchName} · 1 person'
                                        : '${info.branchName} · $countText people',
                                  ),
                            subtitle: ancestorName == null
                                ? null
                                : copy(
                                    ne: 'पहिलो पुर्खा: $ancestorName',
                                    en: 'First ancestor: $ancestorName',
                                  ),
                          ),
                          if (admins.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            _SummaryRow(
                              icon: Icons.groups_outlined,
                              title: copy(
                                ne: 'व्यवस्थापक छानियो',
                                en: 'Admins chosen',
                              ),
                              subtitle: admins.join(', '),
                            ),
                          ],
                          if (info.membersNotified) ...[
                            const SizedBox(height: 14),
                            _SummaryRow(
                              glyph: AppGlyph.bell,
                              title: copy(
                                ne: 'सदस्यलाई खबर गयो',
                                en: 'Members notified',
                              ),
                              subtitle: copy(
                                ne: 'पछि थपिने सन्तान आफैं ${info.branchName}मा जोडिन्छन्।',
                                en: 'Children added later join ${info.branchName} automatically.',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (cleanTextOrNull(info.notificationWarning) != null) ...[
                    const SizedBox(height: 14),
                    SoftCard(
                      key: const Key('move-done-notification-warning'),
                      margin: EdgeInsets.zero,
                      color: colors.marigoldSoft,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: FamilyInfoNote(
                          icon: Icons.info_outline,
                          text: info.notificationWarning!,
                        ),
                      ),
                    ),
                  ],
                  if (!info.isPrivateBranch) ...[
                    const SizedBox(height: 14),
                    FamilyInfoNote(
                      icon: Icons.info_outline,
                      text: copy(
                        ne: 'यो $word अहिले सबै परिवारका लागि खुला छ। चाहिएमा $wordका व्यवस्थापकले निजी बनाउन सक्नुहुन्छ।',
                        en: 'This $word is open to the whole family now. $wordCap admins can make this $word private later if needed.',
                      ),
                    ),
                  ],
                ],
                if (_actionFailed) ...[
                  const SizedBox(height: 16),
                  FamilyErrorCard(
                    key: const Key('move-done-action-error'),
                    message: copy(
                      ne: 'अहिले पूर्ववत् गर्न सकिएन। कुनै विवरण हराएको छैन; फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not undo yet. No changes were lost; try again.',
                    ),
                    busy: _busy,
                    retryKey: const Key('move-done-action-retry'),
                    onRetry: _lastAction == null
                        ? null
                        : () => _run(
                              _lastAction,
                              marksUndone: _lastMarksUndone,
                            ),
                  ),
                ],
                const SizedBox(height: 24),
                FamilyPrimaryButton(
                  buttonKey: const Key('move-done-view-branch'),
                  label: copy(
                    ne: '${info.branchName} हेर्नुहोस्',
                    en: 'View ${info.branchName}',
                  ),
                  onPressed: _busy || widget.onViewBranch == null
                      ? null
                      : () => _run(widget.onViewBranch),
                ),
                const SizedBox(height: 10),
                FamilySecondaryButton(
                  buttonKey: const Key('move-done-view-all'),
                  label: copy(
                    ne: 'सबै $words हेर्नुहोस्',
                    en: 'View all $words',
                  ),
                  onPressed: _busy || widget.onViewAllBranches == null
                      ? null
                      : () => _run(widget.onViewAllBranches),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UndoActiveCard extends StatelessWidget {
  const _UndoActiveCard({
    required this.personName,
    required this.movedCount,
    required this.deadlineText,
    required this.busy,
    this.onUndo,
  });

  final String? personName;
  final int movedCount;
  final String? deadlineText;
  final bool busy;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);
    final countText = localDigits('$movedCount', nepali: nepali);

    final undoNote = personName != null
        ? copy(
            ne: '$personName पुरानै ठाउँमा फर्कनुहुन्छ।',
            en: '$personName returns to the previous place.',
          )
        : copy(
            ne: '$countText जना पुरानै ठाउँमा फर्कन्छन्।',
            en: movedCount == 1
                ? '1 person returns to the previous place.'
                : 'All $countText people return to the previous place.',
          );

    final deadlineNote = deadlineText == null
        ? copy(
            ne: '७ दिनभित्र फिर्ता लिन सकिन्छ।',
            en: 'Undo is possible for 7 days.',
          )
        : copy(
            ne: '७ दिनभित्र फिर्ता लिन सकिन्छ · अन्तिम दिन: $deadlineText',
            en: 'Undo is possible for 7 days · Last day: $deadlineText',
          );

    final undoButton = FilledButton(
      key: const Key('move-done-undo-button'),
      style: FilledButton.styleFrom(
        backgroundColor: colors.raised,
        foregroundColor: colors.accent,
        disabledBackgroundColor: colors.field,
        disabledForegroundColor: colors.muted,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      ),
      onPressed: busy ? null : onUndo,
      child: Text(
        copy(ne: 'पूर्ववत्', en: 'Undo'),
        textAlign: TextAlign.center,
      ),
    );

    final textBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          copy(
            ne: 'गल्ती भए फिर्ता लिनुहोस्',
            en: 'Undo if there is a mistake',
          ),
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
          deadlineNote,
          key: const Key('move-done-undo-deadline'),
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.accent,
          ),
        ),
      ],
    );

    return SoftCard(
      key: const Key('move-done-undo-card'),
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
                        child: Icon(
                          Icons.reply_outlined,
                          size: 20,
                          color: colors.accent,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: textBlock),
                    ],
                  ),
                  if (onUndo != null) ...[
                    const SizedBox(height: 12),
                    undoButton,
                  ],
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  FamilyIconCircle(
                    background: colors.raised,
                    child: Icon(
                      Icons.reply_outlined,
                      size: 20,
                      color: colors.accent,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: textBlock),
                  if (onUndo != null) ...[
                    const SizedBox(width: 10),
                    undoButton,
                  ],
                ],
              ),
      ),
    );
  }
}

class _UndoExpiredCard extends StatelessWidget {
  const _UndoExpiredCard({
    required this.changedSinceMove,
    required this.deadlineText,
    required this.helpLabel,
  });

  final bool changedSinceMove;
  final String? deadlineText;
  final String helpLabel;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);

    final message = changedSinceMove
        ? copy(
            ne: 'सारेपछि केही विवरण परिवर्तन भएकोले एकै थिचाइमा फिर्ता लिन मिल्दैन। मद्दतका लागि $helpLabelलाई भन्न सक्नुहुन्छ।',
            en: 'Some details changed after this move, so one-tap undo is off. Ask $helpLabel for help.',
          )
        : deadlineText != null
            ? copy(
                ne: '७ दिनको फिर्ता लिने समय ($deadlineText) सकियो। अब मिलाउन $helpLabelले मद्दत गर्न सक्नुहुन्छ।',
                en: 'The 7-day undo window ended on $deadlineText. Ask $helpLabel for help.',
              )
            : copy(
                ne: '७ दिनको फिर्ता लिने समय सकियो। अब मिलाउन $helpLabelले मद्दत गर्न सक्नुहुन्छ।',
                en: 'The 7-day undo window has ended. Ask $helpLabel for help.',
              );

    return Semantics(
      liveRegion: true,
      child: SoftCard(
        key: const Key('move-done-undo-expired'),
        margin: EdgeInsets.zero,
        color: colors.stone,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FamilyIconCircle(
                size: 40,
                background: colors.raised,
                child: Icon(
                  Icons.info_outline,
                  size: 20,
                  color: colors.muted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      copy(
                        ne: 'फिर्ता लिने समय सकियो',
                        en: 'Undo is no longer available',
                      ),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.text,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    this.glyph,
    this.icon,
    required this.title,
    this.subtitle,
  });

  final AppGlyph? glyph;
  final IconData? icon;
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
          child: glyph != null
              ? AppIcon(glyph!, size: 19, color: colors.text)
              : Icon(
                  icon ?? Icons.info_outline,
                  size: 19,
                  color: colors.text,
                ),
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
                Text(
                  subtitle!,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
