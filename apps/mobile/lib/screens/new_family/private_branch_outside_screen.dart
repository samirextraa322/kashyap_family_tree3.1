import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'branch_pages_models.dart';
import 'family_page_parts.dart';

/// Screen 15: a private branch seen from outside. Shows only the branch name,
/// its first ancestor, who to ask, and connected households passed in by the
/// caller — never a count of hidden people or their names.
class PrivateBranchOutsideScreen extends StatefulWidget {
  const PrivateBranchOutsideScreen({
    super.key,
    this.info,
    this.branchWord = const BranchWord(),
    this.isLoading = false,
    this.errorMessage,
    this.onAsk,
    this.onBackToViewerBranch,
    this.onRetry,
    this.onBack,
  });

  final PrivateBranchOutsideInfo? info;
  final BranchWord branchWord;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function()? onAsk;
  final Future<void> Function()? onBackToViewerBranch;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<PrivateBranchOutsideScreen> createState() =>
      _PrivateBranchOutsideScreenState();
}

class _PrivateBranchOutsideScreenState
    extends State<PrivateBranchOutsideScreen> {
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

    final viewerBranch = cleanTextOrNull(info?.viewerBranchName);
    final askLabel = cleanTextOrNull(info?.askContactLabel) ??
        copy(
          ne: 'यस $wordका व्यवस्थापक वा परिवारका मुख्य व्यवस्थापकलाई सोध्न सक्नुहुन्छ।',
          en: 'Ask a $word admin or the family owner.',
        );

    final backAction = widget.onBackToViewerBranch != null
        ? () => _run(widget.onBackToViewerBranch)
        : widget.onBack;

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
                title: info?.branchName ??
                    copy(ne: 'निजी $word', en: 'Private $word'),
                badge: copy(ne: 'बाहिरी दृश्य', en: 'Outside view'),
                onBack: widget.onBack,
                backKey: const Key('outside-branch-back'),
              ),
              if (viewerBranch != null) ...[
                const SizedBox(height: 6),
                Text(
                  copy(
                    ne: '$viewerBranchबाट देखिएको दृश्य',
                    en: 'Viewed from $viewerBranch',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 18),
              if (widget.isLoading)
                const FamilyLoadingBody(cardCount: 3)
              else if (widget.errorMessage != null)
                FamilyErrorCard(
                  key: const Key('outside-branch-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('outside-branch-retry'),
                  onRetry: widget.onRetry == null
                      ? null
                      : () => _run(widget.onRetry),
                )
              else if (info == null)
                HeritageEmpty(
                  key: const Key('outside-branch-empty'),
                  icon: Icons.lock_outline,
                  message: copy(
                    ne: 'यो $word अहिले उपलब्ध छैन।',
                    en: 'This $word is not available right now.',
                  ),
                )
              else if (!info.isActive)
                HeritageEmpty(
                  key: const Key('outside-branch-inactive'),
                  icon: Icons.info_outline,
                  message: copy(
                    ne: 'यो $word अहिले सक्रिय छैन।',
                    en: 'This $word is no longer active.',
                  ),
                  action: backAction == null
                      ? null
                      : FamilySecondaryButton(
                          buttonKey: const Key('outside-branch-return'),
                          label: viewerBranch != null
                              ? copy(
                                  ne: '$viewerBranchमा फर्कनुहोस्',
                                  en: 'Back to $viewerBranch',
                                )
                              : copy(ne: 'फर्कनुहोस्', en: 'Go back'),
                          onPressed: _busy ? null : backAction,
                        ),
                )
              else ...[
                if (info.justBecamePrivate) ...[
                  Semantics(
                    liveRegion: true,
                    child: SoftCard(
                      key: const Key('outside-branch-just-private'),
                      margin: EdgeInsets.zero,
                      color: colors.marigoldSoft,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: FamilyInfoNote(
                          icon: Icons.info_outline,
                          text: copy(
                            ne: '${info.branchName} भर्खरै निजी भयो। अब नाम, पहिलो पुर्खा र जोडिएका नातेदार मात्र देखाइन्छ।',
                            en: '${info.branchName} just became private. Only the $word name, first ancestor, and connected relatives are shown.',
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                SoftCard(
                  margin: EdgeInsets.zero,
                  color: colors.softPeach,
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      children: [
                        FamilyIconCircle(
                          size: 60,
                          background: colors.raised,
                          child: AppIcon(
                            AppGlyph.lock,
                            size: 26,
                            color: colors.accent,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          info.branchName,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: colors.raised,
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
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  copy(ne: 'निजी $word', en: 'Private $word'),
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.accent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          copy(
                            ne: 'यो $word निजी राखिएको छ। अरू $wordsले ${info.branchName}को नाम र पहिलो पुर्खा मात्र देख्छन्।',
                            en: 'This $word is kept private. Other $words see only the ${info.branchName} name and first ancestor.',
                          ),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Semantics(
                  header: true,
                  child: Text(
                    copy(ne: 'पहिलो पुर्खा', en: 'First ancestor'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SoftCard(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        HeritageAvatar(
                          name: info.firstAncestorName,
                          photo: info.firstAncestorPhoto,
                          size: 48,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                info.firstAncestorName,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                copy(
                                  ne: 'साझा पुर्खा सबै $wordsलाई देखिन्छ',
                                  en: 'Shared ancestor visible to all $words',
                                ),
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SoftCard(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FamilyIconCircle(
                          size: 42,
                          background: colors.raised,
                          child: Icon(
                            Icons.visibility_off_outlined,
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
                                  ne: 'अरू विवरण लुकाइएको छ',
                                  en: 'Other details are hidden',
                                ),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                copy(
                                  ne: '${info.branchName}का अरू जीवित सदस्य, पोस्ट र कार्यक्रम यहाँ देखाइँदैनन्।',
                                  en: 'Other living people, posts, and events of ${info.branchName} are not shown here.',
                                ),
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SoftCard(
                  key: const Key('outside-branch-who-to-ask'),
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FamilyIconCircle(
                              size: 42,
                              background: colors.raised,
                              child: Icon(
                                Icons.help_outline,
                                size: 20,
                                color: colors.text,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    copy(
                                      ne: 'कसलाई सोध्ने',
                                      en: 'Who to ask',
                                    ),
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    askLabel,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.text,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (widget.onAsk != null) ...[
                          const SizedBox(height: 12),
                          FilledButton(
                            key: const Key('outside-branch-ask'),
                            style: FilledButton.styleFrom(
                              backgroundColor: colors.raised,
                              foregroundColor: colors.text,
                              disabledBackgroundColor: colors.field,
                              disabledForegroundColor: colors.muted,
                              minimumSize: const Size.fromHeight(48),
                            ),
                            onPressed: _busy ? null : () => _run(widget.onAsk),
                            child: Text(
                              copy(ne: 'सोध्नुहोस्', en: 'Ask'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SoftCard(
                  key: const Key('outside-branch-connected'),
                  margin: EdgeInsets.zero,
                  color: colors.green.withValues(alpha: 0.12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            FamilyLinkGlyph(color: colors.green, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                copy(
                                  ne: 'जोडिएका नातेदारहरू',
                                  en: 'Connected relatives',
                                ),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (info.connectedHouseholds.isEmpty)
                          Text(
                            viewerBranch != null
                                ? copy(
                                    ne: '$viewerBranch र ${info.branchName}बीच अहिले कुनै जोडिएका नातेदार छैनन्।',
                                    en: 'No connected relatives between $viewerBranch and ${info.branchName} yet.',
                                  )
                                : copy(
                                    ne: '${info.branchName}सँग अहिले कुनै जोडिएका नातेदार छैनन्।',
                                    en: 'No connected relatives in ${info.branchName} yet.',
                                  ),
                            key: const Key('outside-branch-no-connected'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.text,
                            ),
                          )
                        else ...[
                          for (var i = 0;
                              i < info.connectedHouseholds.length;
                              i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _ConnectedHouseholdTile(
                              link: info.connectedHouseholds[i],
                            ),
                          ],
                          const SizedBox(height: 12),
                          Text(
                            copy(
                              ne: 'जोडिएका नातेदारहरू एकअर्कासँग कुरा गर्न र कार्यक्रममा निम्ता पठाउन सक्छन्।',
                              en: 'Connected relatives can chat and invite each other to events.',
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_actionFailed) ...[
                  const SizedBox(height: 14),
                  FamilyErrorCard(
                    key: const Key('outside-branch-action-error'),
                    message: copy(
                      ne: 'अहिले पूरा गर्न सकिएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not finish that step. Please try again.',
                    ),
                    busy: _busy,
                    retryKey: const Key('outside-branch-action-retry'),
                    onRetry: _lastAction == null
                        ? null
                        : () => _run(_lastAction),
                  ),
                ],
                const SizedBox(height: 24),
                FamilySecondaryButton(
                  buttonKey: const Key('outside-branch-return'),
                  label: viewerBranch != null
                      ? copy(
                          ne: '$viewerBranchमा फर्कनुहोस्',
                          en: 'Back to $viewerBranch',
                        )
                      : copy(ne: 'फर्कनुहोस्', en: 'Go back'),
                  onPressed: _busy ? null : backAction,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectedHouseholdTile extends StatelessWidget {
  const _ConnectedHouseholdTile({required this.link});

  final ConnectedHouseholdLink link;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);
    final note = cleanTextOrNull(link.relationNote);

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${link.firstPersonName} ↔ ${link.secondPersonName}',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (note != null) ...[
          const SizedBox(height: 2),
          Text(
            note,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );

    final avatar = HeritageAvatar(
      name: link.firstPersonName,
      photo: link.photo,
      size: 44,
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(16),
      ),
      child: large
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                avatar,
                const SizedBox(height: 10),
                details,
              ],
            )
          : Row(
              children: [
                avatar,
                const SizedBox(width: 12),
                Expanded(child: details),
              ],
            ),
    );
  }
}
