import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'family_page_parts.dart';
import 'family_pages_models.dart';

/// Screen 16: shows an indirect relation path step by step without inventing
/// missing names. Any step with a null or blank name reads "Name not known",
/// and "Not sure" is always possible.
class HowRelatedPathScreen extends StatefulWidget {
  const HowRelatedPathScreen({
    super.key,
    this.info,
    this.isLoading = false,
    this.errorMessage,
    this.onAddMissingPeople,
    this.onNextRelative,
    this.onNotSure,
    this.onSaveForLater,
    this.onRetry,
    this.onBack,
  });

  final HowRelatedPathInfo? info;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function()? onAddMissingPeople;
  final Future<void> Function()? onNextRelative;
  final Future<void> Function()? onNotSure;
  final Future<void> Function()? onSaveForLater;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<HowRelatedPathScreen> createState() => _HowRelatedPathScreenState();
}

class _HowRelatedPathScreenState extends State<HowRelatedPathScreen> {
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

    final stepBadge = info == null
        ? null
        : copy(
            ne: 'चरण ${localDigits('${info.currentStep}', nepali: true)} / ${localDigits('${info.totalSteps}', nepali: true)}',
            en: 'Step ${info.currentStep} of ${info.totalSteps}',
          );

    final targetName = cleanTextOrNull(info?.targetName);
    final existingText = info == null
        ? ''
        : localDigits('${info.existingCount}', nepali: nepali);
    final toAddText = info == null
        ? ''
        : localDigits('${info.toAddCount}', nepali: nepali);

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
                title: copy(
                  ne: 'तपाईंको नाता के पर्छ?',
                  en: 'How are you related?',
                ),
                badge: stepBadge,
                onBack: widget.onBack,
                backKey: const Key('how-related-back'),
              ),
              const SizedBox(height: 12),
              if (widget.isLoading)
                const FamilyLoadingBody(cardCount: 3)
              else if (widget.errorMessage != null)
                FamilyErrorCard(
                  key: const Key('how-related-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('how-related-retry'),
                  onRetry: widget.onRetry == null
                      ? null
                      : () => _run(widget.onRetry),
                )
              else if (info == null || info.steps.isEmpty) ...[
                HeritageEmpty(
                  key: const Key('how-related-empty'),
                  icon: Icons.account_tree_outlined,
                  message: copy(
                    ne: 'आफैंबाट सुरु गर्नुहोस्। नयाँ व्यक्तिसम्म पुग्न "अर्को आफन्त" थिच्नुहोस्।',
                    en: 'Start from yourself. Tap "Next relative" to trace the path to the new person.',
                  ),
                  action: widget.onNextRelative == null
                      ? null
                      : FamilyPrimaryButton(
                          buttonKey: const Key('how-related-next-relative'),
                          label: copy(
                            ne: 'अर्को आफन्त',
                            en: 'Next relative',
                          ),
                          onPressed: _busy
                              ? null
                              : () => _run(widget.onNextRelative),
                        ),
                ),
                const SizedBox(height: 10),
                FamilySecondaryButton(
                  buttonKey: const Key('how-related-not-sure'),
                  background: colors.field,
                  foreground: colors.muted,
                  label: copy(ne: 'निश्चित छैन', en: 'Not sure'),
                  onPressed: _busy || widget.onNotSure == null
                      ? null
                      : () => _run(widget.onNotSure),
                ),
              ] else ...[
                Text(
                  targetName == null
                      ? copy(
                          ne: 'चरणबद्ध रूपमा आफन्त थपिँदैछ। कुनै नाम आफैं बनाइँदैन।',
                          en: 'Adding a relative step by step. Nothing is invented.',
                        )
                      : copy(
                          ne: '$targetNameलाई चरणबद्ध रूपमा थपिँदैछ। कुनै नाम आफैं बनाइँदैन।',
                          en: 'Adding $targetName step by step. Nothing is invented.',
                        ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
                if (cleanTextOrNull(info.warningMessage) != null) ...[
                  const SizedBox(height: 14),
                  Semantics(
                    liveRegion: true,
                    child: SoftCard(
                      key: const Key('how-related-warning'),
                      margin: EdgeInsets.zero,
                      color: colors.softPeach,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: FamilyInfoNote(
                          icon: Icons.info_outline,
                          text: info.warningMessage!,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                for (var i = 0; i < info.steps.length; i++)
                  _PathStepTile(
                    key: Key('how-related-step-$i'),
                    step: info.steps[i],
                    isFirst: i == 0,
                    isLast: i == info.steps.length - 1,
                  ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: colors.green.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(AppGlyph.check, size: 15, color: colors.green),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              copy(
                                ne: '$existingText पहिले नै वृक्षमा',
                                en: '$existingText already in tree',
                              ),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.green,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: colors.stone,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(AppGlyph.plus, size: 15, color: colors.text),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              copy(
                                ne: '$toAddText थपिनेछन्',
                                en: '$toAddText will be added',
                              ),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.text,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FamilyInfoNote(
                  icon: Icons.info_outline,
                  text: copy(
                    ne: 'बिर्सिएको नाम कसैलाई थाहा नहुँदासम्म "नाम थाहा छैन" नै रहन्छ। नयाँ सदस्यलाई सामान्य स्वीकृति चाहिन्छ।',
                    en: 'Any forgotten name stays "Name not known" until someone knows. New people wait for normal approval.',
                  ),
                ),
                if (_actionFailed) ...[
                  const SizedBox(height: 16),
                  FamilyErrorCard(
                    key: const Key('how-related-action-error'),
                    message: copy(
                      ne: 'अहिले पठाउन सकिएन। इन्टरनेट जाँचेर फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not send right now. Check the internet and try again.',
                    ),
                    busy: _busy,
                    retryKey: const Key('how-related-action-retry'),
                    onRetry: _lastAction == null
                        ? null
                        : () => _run(_lastAction),
                  ),
                ],
                const SizedBox(height: 24),
                FamilyPrimaryButton(
                  buttonKey: const Key('how-related-add'),
                  label: info.toAddCount > 0
                      ? copy(
                          ne: 'यी $toAddText छुटेका सदस्य थप्नुहोस्',
                          en: info.toAddCount == 1
                              ? 'Add this missing person'
                              : 'Add these $toAddText missing people',
                        )
                      : copy(
                          ne: 'यो बाटो पक्का गर्नुहोस्',
                          en: 'Confirm this path',
                        ),
                  onPressed: _busy || widget.onAddMissingPeople == null
                      ? null
                      : () => _run(widget.onAddMissingPeople),
                ),
                const SizedBox(height: 10),
                FamilySecondaryButton(
                  buttonKey: const Key('how-related-not-sure'),
                  background: colors.field,
                  foreground: colors.muted,
                  label: copy(ne: 'निश्चित छैन', en: 'Not sure'),
                  onPressed: _busy || widget.onNotSure == null
                      ? null
                      : () => _run(widget.onNotSure),
                ),
                const SizedBox(height: 6),
                FamilyTertiaryButton(
                  buttonKey: const Key('how-related-save-later'),
                  label: copy(
                    ne: 'सुरक्षित गरेर पछि पूरा गर्नुहोस्',
                    en: 'Save and finish later',
                  ),
                  onPressed: _busy || widget.onSaveForLater == null
                      ? null
                      : () => _run(widget.onSaveForLater),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PathStepTile extends StatelessWidget {
  const _PathStepTile({
    super.key,
    required this.step,
    required this.isFirst,
    required this.isLast,
  });

  final RelationPathStep step;
  final bool isFirst;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);

    final knownName = cleanTextOrNull(step.name);
    final isUnknown = knownName == null;
    final displayName = knownName ??
        copy(ne: 'नाम थाहा छैन', en: 'Name not known');

    final baseRelation = cleanTextOrNull(step.relationLabel) ??
        (step.isViewer
            ? copy(ne: 'तपाईं', en: 'You')
            : copy(ne: 'आफन्त', en: 'Relative'));
    final subtitle = step.fillInLater || isUnknown
        ? '$baseRelation · ${copy(ne: 'पछि भर्न सकिने', en: 'Fill in later')}'
        : baseRelation;

    final cardColor = isUnknown
        ? colors.marigoldSoft
        : step.isTarget
            ? colors.softPeach
            : colors.stone;

    final statusPill = step.isInTree
        ? SoftPill(
            copy(ne: 'पहिले नै वृक्षमा', en: 'Already in tree'),
            background: colors.green.withValues(alpha: 0.14),
            foreground: colors.green,
          )
        : SoftPill(
            copy(ne: 'थपिनेछ', en: 'Will be added'),
            background: colors.raised,
            foreground: step.isTarget ? colors.accent : colors.text,
          );

    final card = SoftCard(
      margin: EdgeInsets.only(bottom: isLast ? 0 : 12),
      color: cardColor,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (large) ...[
              Text(
                displayName,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              statusPill,
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      displayName,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(child: statusPill),
                ],
              ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );

    if (large) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          card,
          if (!isLast)
            ExcludeSemantics(
              child: Center(
                child: Container(
                  width: 2,
                  height: 10,
                  color: colors.fieldOutline,
                ),
              ),
            ),
        ],
      );
    }

    Widget avatar;
    if (isUnknown) {
      avatar = CustomPaint(
        painter: FamilyDashedCirclePainter(
          color: colors.branch,
          fillColor: colors.raised,
          strokeWidth: 1.8,
          dashes: 14,
        ),
        child: SizedBox(
          width: 46,
          height: 46,
          child: Center(
            child: Text(
              '?',
              style: theme.textTheme.titleMedium?.copyWith(
                color: colors.marigoldInk,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      );
    } else if (step.isViewer || step.isTarget) {
      avatar = CustomPaint(
        painter: FamilyRingPainter(color: colors.accent, strokeWidth: 2),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: HeritageAvatar(name: knownName, size: 40),
        ),
      );
    } else {
      avatar = HeritageAvatar(name: knownName, size: 46);
    }

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 48,
            child: Column(
              children: [
                if (!isFirst)
                  Container(width: 2, height: 10, color: colors.fieldOutline)
                else
                  const SizedBox(height: 10),
                avatar,
                if (!isLast)
                  Expanded(
                    child: Container(width: 2, color: colors.fieldOutline),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: card),
        ],
      ),
    );
  }
}
