import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import 'family_page_parts.dart';
import 'family_pages_models.dart';

/// Screen 18: calm landing screen for someone who joined a family without a
/// known place in the tree yet (also fits a mit or close friend).
class PlaceNotKnownScreen extends StatefulWidget {
  const PlaceNotKnownScreen({
    super.key,
    this.info,
    this.isLoading = false,
    this.errorMessage,
    this.onChat,
    this.onViewInvites,
    this.onRetry,
  });

  final PlaceNotKnownInfo? info;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function()? onChat;
  final Future<void> Function()? onViewInvites;
  final Future<void> Function()? onRetry;

  @override
  State<PlaceNotKnownScreen> createState() => _PlaceNotKnownScreenState();
}

class _PlaceNotKnownScreenState extends State<PlaceNotKnownScreen> {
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

  void _showHelp(BuildContext context) {
    final copy = context.launchText;
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(
          copy(
            ne: 'स्थान थाहा छैन',
            en: 'Place not known yet',
          ),
        ),
        content: Text(
          copy(
            ne: 'परिवार वृक्ष अहिले लुकाइएको छ। ज्येष्ठ सदस्य वा व्यवस्थापकले स्थान सुझाएपछि खबर आउनेछ। मित वा नजिकको साथी स्थान नराखी नै जोडिएर बस्न सक्नुहुन्छ।',
            en: 'The family tree is hidden for now. You will get a message when an elder or admin suggests a place. A mit, godparent, or close friend may stay without a tree place.',
          ),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.pop(dialog),
            child: Text(copy(ne: 'ठीक छ', en: 'OK')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final info = widget.info;

    final inviterName = cleanTextOrNull(info?.inviterName);
    final canChatInviter = info != null &&
        info.inviterAvailable &&
        inviterName != null;
    final chatTitle = canChatInviter
        ? copy(
            ne: '$inviterNameसँग कुरा गर्नुहोस्',
            en: 'Chat with $inviterName',
          )
        : copy(
            ne: 'व्यवस्थापकलाई सन्देश पठाउनुहोस्',
            en: 'Message a family admin',
          );

    return Scaffold(
      body: SingleChildScrollView(
        padding: pageInsets(context, const EdgeInsets.only(bottom: 24)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              actions: [
                IconButton(
                  key: const Key('place-not-known-help'),
                  tooltip: copy(ne: 'सहयोग', en: 'Help'),
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: () => _showHelp(context),
                  icon: Icon(
                    Icons.help_outline,
                    size: 24,
                    color: colors.text,
                  ),
                ),
              ],
              child: PageTitle(
                info == null
                    ? copy(ne: 'स्वागत छ', en: 'Welcome')
                    : copy(
                        ne: 'स्वागत छ, ${info.viewerName}',
                        en: 'Welcome, ${info.viewerName}',
                      ),
                subtitle: info?.familyName,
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
                      key: const Key('place-not-known-error'),
                      message: widget.errorMessage!,
                      busy: _busy,
                      retryKey: const Key('place-not-known-retry'),
                      onRetry: widget.onRetry == null
                          ? null
                          : () => _run(widget.onRetry),
                    )
                  else if (info == null)
                    HeritageEmpty(
                      key: const Key('place-not-known-empty'),
                      icon: Icons.person_outline,
                      message: copy(
                        ne: 'अहिले विवरण उपलब्ध छैन।',
                        en: 'No details are available right now.',
                      ),
                    )
                  else ...[
                    SoftCard(
                      margin: EdgeInsets.zero,
                      color: colors.marigoldSoft,
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!usesLargeFamilyText(context)) ...[
                              HeritageAvatar(name: info.viewerName, size: 54),
                              const SizedBox(width: 14),
                            ],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    info.viewerName,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 8),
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
                                        AppIcon(
                                          AppGlyph.clock,
                                          size: 16,
                                          color: colors.marigoldInk,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            copy(
                                              ne: 'स्थान थाहा छैन',
                                              en: 'Place not known yet',
                                            ),
                                            style: theme.textTheme.labelMedium
                                                ?.copyWith(
                                              color: colors.marigoldInk,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (inviterName != null) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      copy(
                                        ne: 'निम्ता पठाउने: $inviterName',
                                        en: 'Invited by $inviterName',
                                      ),
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!info.inviterAvailable) ...[
                      const SizedBox(height: 14),
                      SoftCard(
                        key: const Key('place-not-known-inviter-unavailable'),
                        margin: EdgeInsets.zero,
                        color: colors.softPeach,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: FamilyInfoNote(
                            icon: Icons.info_outline,
                            text: inviterName == null
                                ? copy(
                                    ne: 'निम्ता पठाउने व्यक्ति अहिले उपलब्ध हुनुहुन्न। मद्दतका लागि परिवारका व्यवस्थापकलाई सन्देश पठाउनुहोस्।',
                                    en: 'The person who invited you is not available right now. Message a family admin for help.',
                                  )
                                : copy(
                                    ne: '$inviterName अहिले उपलब्ध हुनुहुन्न। मद्दतका लागि परिवारका व्यवस्थापकलाई सन्देश पठाउनुहोस्।',
                                    en: '$inviterName is not available right now. Message a family admin for help.',
                                  ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    SoftCard(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              copy(
                                ne: 'यसबीचमा के गर्न सकिन्छ',
                                en: 'What you can do meanwhile',
                              ),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 14),
                            _ActivityRow(
                              glyph: AppGlyph.chat,
                              title: chatTitle,
                              subtitle: copy(
                                ne: 'प्रश्न सोध्न वा स्थान खोज्न मिल्ने नाम बाँड्न सकिन्छ।',
                                en: 'Ask questions or share helpful names.',
                              ),
                            ),
                            const SizedBox(height: 14),
                            _ActivityRow(
                              glyph: AppGlyph.event,
                              title: copy(
                                ne: 'निम्ता गरिएका पोस्ट र कार्यक्रम',
                                en: 'Join invited posts and events',
                              ),
                              subtitle: info.inviteCount == 0
                                  ? copy(
                                      ne: 'अहिले नाम तोकेर निम्ता गरिएका पोस्ट वा कार्यक्रम छैनन्।',
                                      en: 'No posts or events invited by name yet.',
                                    )
                                  : copy(
                                      ne: 'नाम तोकेर निम्ता गरिएका पोस्ट र कार्यक्रम मात्र देखिन्छ।',
                                      en: 'See posts and events only when invited by name.',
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
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FamilyIconCircle(
                              child: Icon(
                                Icons.visibility_off_outlined,
                                size: 22,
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
                                      ne: 'परिवार वृक्ष अहिले लुकाइएको छ',
                                      en: 'Family tree stays hidden for now',
                                    ),
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    copy(
                                      ne: 'ज्येष्ठ वा व्यवस्थापकले पछि स्थान खोज्नुहुनेछ। मित, धर्मबाबा/धर्मआमा वा नजिकको साथी स्थान नराखी नै जोडिएर बस्न सक्नुहुन्छ।',
                                      en: 'An elder or admin can find a place later. A mit, godparent, or close friend may stay without a tree place too.',
                                    ),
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
                    const SizedBox(height: 16),
                    FamilyInfoNote(
                      glyph: AppGlyph.bell,
                      text: copy(
                        ne: 'ज्येष्ठ वा व्यवस्थापकले स्थान सुझाएपछि खबर आउनेछ।',
                        en: 'You will get a message when an elder or admin suggests a place in the tree.',
                      ),
                    ),
                    if (_actionFailed) ...[
                      const SizedBox(height: 16),
                      FamilyErrorCard(
                        key: const Key('place-not-known-action-error'),
                        message: copy(
                          ne: 'अहिले खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।',
                          en: 'Could not open right now. Please try again.',
                        ),
                        busy: _busy,
                        retryKey: const Key('place-not-known-action-retry'),
                        onRetry: _lastAction == null
                            ? null
                            : () => _run(_lastAction),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FamilyPrimaryButton(
                      buttonKey: const Key('place-not-known-chat'),
                      icon: AppIcon(
                        AppGlyph.chat,
                        size: 20,
                        color: colors.background,
                      ),
                      label: chatTitle,
                      onPressed: _busy || widget.onChat == null
                          ? null
                          : () => _run(widget.onChat),
                    ),
                    const SizedBox(height: 10),
                    FamilySecondaryButton(
                      buttonKey: const Key('place-not-known-invites'),
                      label: copy(
                        ne: 'मेरा निम्ता हेर्नुहोस्',
                        en: 'View my invites',
                      ),
                      onPressed: _busy || widget.onViewInvites == null
                          ? null
                          : () => _run(widget.onViewInvites),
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

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.glyph,
    required this.title,
    required this.subtitle,
  });

  final AppGlyph glyph;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FamilyIconCircle(
          child: AppIcon(glyph, size: 20, color: colors.accent),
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
              const SizedBox(height: 2),
              Text(subtitle, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}
