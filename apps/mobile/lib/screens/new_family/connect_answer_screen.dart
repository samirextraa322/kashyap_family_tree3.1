import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import 'family_page_parts.dart';
import 'family_pages_models.dart';

/// Screen 8: equal, unhurried consent screen where each partner answers a
/// request to connect two families.
class ConnectAnswerScreen extends StatefulWidget {
  const ConnectAnswerScreen({
    super.key,
    this.info,
    this.isLoading = false,
    this.errorMessage,
    this.onYes,
    this.onNotNow,
    this.onAskFamilyFirst,
    this.onRetry,
    this.onBack,
  });

  final ConnectionAnswerInfo? info;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function()? onYes;
  final Future<void> Function()? onNotNow;
  final Future<void> Function()? onAskFamilyFirst;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<ConnectAnswerScreen> createState() => _ConnectAnswerScreenState();
}

class _ConnectAnswerScreenState extends State<ConnectAnswerScreen> {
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
    final colors = context.colors;
    final theme = Theme.of(context);
    final info = widget.info;

    return Scaffold(
      body: SingleChildScrollView(
        padding: pageInsets(context, const EdgeInsets.only(bottom: 24)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              leading: IconButton(
                key: const Key('connect-answer-back'),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: widget.onBack,
                icon: AppIcon(AppGlyph.back, size: 22, color: colors.text),
              ),
              child: PageTitle(
                copy(
                  ne: 'परिवार जोड्ने अनुरोध',
                  en: 'Family connection request',
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.isLoading)
                    const FamilyLoadingBody(cardCount: 3)
                  else if (widget.errorMessage != null)
                    FamilyErrorCard(
                      key: const Key('connect-answer-error'),
                      message: widget.errorMessage!,
                      busy: _busy,
                      retryKey: const Key('connect-answer-retry'),
                      onRetry: widget.onRetry == null
                          ? null
                          : () => _run(widget.onRetry),
                    )
                  else if (info == null || !info.isOpen)
                    HeritageEmpty(
                      key: const Key('connect-answer-empty'),
                      icon: Icons.family_restroom_outlined,
                      message: copy(
                        ne: 'यो अनुरोध अब सक्रिय छैन।',
                        en: 'This request is no longer open.',
                      ),
                    )
                  else ...[
                    SoftCard(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            _OverlappingAvatars(
                              firstName: info.firstFamilyName,
                              secondName: info.secondFamilyName,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              copy(
                                ne: '${info.firstFamilyName} र ${info.secondFamilyName} जोडौं?',
                                en: 'Connect ${info.firstFamilyName} and ${info.secondFamilyName}?',
                              ),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              copy(
                                ne: 'तपाईंहरू दुवैले सहमति दिएपछि मात्र यी दुई परिवार जोडिनेछन्।',
                                en: 'These two families will connect only after both of you say yes.',
                              ),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (info.otherPartnerNeedsAdmin) ...[
                      const SizedBox(height: 14),
                      SoftCard(
                        key: const Key('connect-answer-admin-note'),
                        margin: EdgeInsets.zero,
                        color: colors.softPeach,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: FamilyInfoNote(
                            icon: Icons.manage_accounts_outlined,
                            text: copy(
                              ne: 'उताबाट खाता नभएकाले व्यवस्थापकले सहमति दिनुहुनेछ।',
                              en: 'An admin of the other side will answer on their behalf.',
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    SoftCard(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              copy(
                                ne: 'सहमतिको अवस्था',
                                en: 'Where things stand',
                              ),
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _PartnerRow(partner: info.firstPartner),
                            const SizedBox(height: 10),
                            _PartnerRow(partner: info.secondPartner),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    SoftCard(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _SummaryLine(
                              glyph: AppGlyph.people,
                              accent: true,
                              text: copy(
                                ne: 'दुवैतिरबाट जीवनसाथी, आमाबुबा र दाजुभाइ-दिदीबहिनी मात्र देखिनेछन्।',
                                en: 'Each side will see only the spouse, parents, and brothers and sisters.',
                              ),
                            ),
                            const SizedBox(height: 12),
                            _SummaryLine(
                              glyph: AppGlyph.lock,
                              text: copy(
                                ne: 'अन्य पोस्ट, कार्यक्रम र सदस्यहरू पहिलेजस्तै निजी रहनेछन्।',
                                en: 'Other posts, events, and members stay private as before.',
                              ),
                            ),
                            const SizedBox(height: 12),
                            _SummaryLine(
                              glyph: AppGlyph.bell,
                              text: copy(
                                ne: 'सहमतिपछि दुवै परिवारका व्यवस्थापकलाई खबर जानेछ।',
                                en: 'After you both say yes, both family admins will get a notice.',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_actionFailed) ...[
                      const SizedBox(height: 16),
                      FamilyErrorCard(
                        key: const Key('connect-answer-action-error'),
                        message: copy(
                          ne: 'तपाईंको जवाफ सेभ भएन। फेरि प्रयास गर्नुहोस्।',
                          en: 'Your answer was not saved yet. Try again.',
                        ),
                        busy: _busy,
                        retryKey: const Key('connect-answer-action-retry'),
                        onRetry: _lastAction == null
                            ? null
                            : () => _run(_lastAction),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FamilyPrimaryButton(
                      buttonKey: const Key('connect-answer-yes'),
                      label: copy(
                        ne: 'हुन्छ, जोड्नुहोस्',
                        en: 'Yes, connect',
                      ),
                      onPressed: _busy || widget.onYes == null
                          ? null
                          : () => _run(widget.onYes),
                    ),
                    const SizedBox(height: 10),
                    FamilySecondaryButton(
                      buttonKey: const Key('connect-answer-not-now'),
                      label: copy(ne: 'अहिले होइन', en: 'Not now'),
                      onPressed: _busy || widget.onNotNow == null
                          ? null
                          : () => _run(widget.onNotNow),
                    ),
                    const SizedBox(height: 6),
                    FamilyTertiaryButton(
                      buttonKey: const Key('connect-answer-ask-family'),
                      label: copy(
                        ne: 'पहिला परिवारसँग सल्लाह गर्छु',
                        en: 'I want to ask my family first',
                      ),
                      onPressed: _busy || widget.onAskFamilyFirst == null
                          ? null
                          : () => _run(widget.onAskFamilyFirst),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverlappingAvatars extends StatelessWidget {
  const _OverlappingAvatars({
    required this.firstName,
    required this.secondName,
  });

  final String firstName;
  final String secondName;

  @override
  Widget build(BuildContext context) {
    final ringColor = context.colors.stone;
    return SizedBox(
      width: 96,
      height: 56,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 0,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: ringColor,
                shape: BoxShape.circle,
              ),
              child: HeritageAvatar(name: firstName, size: 50),
            ),
          ),
          Positioned(
            right: 0,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: ringColor,
                shape: BoxShape.circle,
              ),
              child: HeritageAvatar(name: secondName, size: 50),
            ),
          ),
        ],
      ),
    );
  }
}

class _PartnerRow extends StatelessWidget {
  const _PartnerRow({required this.partner});

  final ConnectionPartnerStatus partner;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);

    final Widget pill;
    if (partner.hasAgreed) {
      pill = Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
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
                copy(ne: 'सहमति भयो', en: 'Agreed'),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.green,
                ),
              ),
            ),
          ],
        ),
      );
    } else if (partner.isViewer) {
      pill = SoftPill(
        copy(ne: 'तपाईंको पालो', en: 'Your turn'),
        background: colors.softPeach,
        foreground: colors.accent,
      );
    } else {
      pill = SoftPill(
        copy(ne: 'प्रतीक्षामा', en: 'Waiting'),
        background: colors.field,
        foreground: colors.muted,
      );
    }

    final nameWidget = Text(
      partner.name,
      style: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    );

    if (large) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          nameWidget,
          const SizedBox(height: 6),
          pill,
        ],
      );
    }

    return Row(
      children: [
        Expanded(child: nameWidget),
        const SizedBox(width: 8),
        Flexible(child: Align(alignment: AlignmentDirectional.centerEnd, child: pill)),
      ],
    );
  }
}

class _SummaryLine extends StatelessWidget {
  const _SummaryLine({
    required this.glyph,
    required this.text,
    this.accent = false,
  });

  final AppGlyph glyph;
  final String text;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: AppIcon(
            glyph,
            size: 19,
            color: accent ? colors.accent : colors.muted,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.text),
          ),
        ),
      ],
    );
  }
}
