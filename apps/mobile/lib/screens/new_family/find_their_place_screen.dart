import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/look_parts.dart';
import 'family_page_parts.dart';
import 'family_pages_models.dart';

/// Screen 19: admin queue of members who joined without a tree place yet,
/// separating people waiting to be placed from mit or close friends.
class FindTheirPlaceScreen extends StatefulWidget {
  const FindTheirPlaceScreen({
    super.key,
    required this.familyName,
    this.members = const [],
    this.isLoading = false,
    this.errorMessage,
    this.onPlaceInTree,
    this.onChat,
    this.onViewDetails,
    this.onAskElder,
    this.onRetry,
    this.onBack,
  });

  final String familyName;
  final List<WaitingMemberInfo> members;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function(WaitingMemberInfo member)? onPlaceInTree;
  final Future<void> Function(WaitingMemberInfo member)? onChat;
  final Future<void> Function(WaitingMemberInfo member)? onViewDetails;
  final Future<void> Function()? onAskElder;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<FindTheirPlaceScreen> createState() => _FindTheirPlaceScreenState();
}

class _FindTheirPlaceScreenState extends State<FindTheirPlaceScreen> {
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
    final members = widget.members;

    final needsPlaceCount = members
        .where((m) => m.status == WaitingMemberStatus.needsPlace)
        .length;
    final mitCount = members
        .where((m) => m.status == WaitingMemberStatus.mitOrFriend)
        .length;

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
                  ne: 'स्थान खोज्न बाँकी',
                  en: 'Waiting for a place',
                ),
                badge: copy(ne: 'व्यवस्थापक', en: 'Admin'),
                onBack: widget.onBack,
                backKey: const Key('find-place-back'),
              ),
              const SizedBox(height: 12),
              if (widget.isLoading)
                const FamilyLoadingBody(cardCount: 3)
              else if (widget.errorMessage != null)
                FamilyErrorCard(
                  key: const Key('find-place-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('find-place-retry'),
                  onRetry: widget.onRetry == null
                      ? null
                      : () => _run(widget.onRetry),
                )
              else if (members.isEmpty)
                HeritageEmpty(
                  key: const Key('find-place-empty'),
                  icon: Icons.check_circle_outline,
                  message: copy(
                    ne: 'सबै मिलिसक्यो। वृक्षमा स्थान खोज्न बाँकी कोही हुनुहुन्न।',
                    en: 'All caught up. No members are waiting for a place in the tree.',
                  ),
                )
              else ...[
                Text(
                  copy(
                    ne: '${widget.familyName}मा वृक्षमा स्थान नराखिएका सदस्यहरू।',
                    en: 'Members in the ${widget.familyName} without a tree place.',
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SoftPill(
                      copy(
                        ne: '${localDigits('${members.length}', nepali: true)} जना बाँकी',
                        en: '${members.length} waiting',
                      ),
                      background: colors.softPeach,
                      foreground: colors.accent,
                    ),
                    SoftPill(
                      copy(
                        ne: '${localDigits('$needsPlaceCount', nepali: true)} स्थान खोज्नुपर्ने',
                        en: '$needsPlaceCount need a place',
                      ),
                      background: colors.stone,
                      foreground: colors.text,
                    ),
                    SoftPill(
                      copy(
                        ne: '${localDigits('$mitCount', nepali: true)} मित / साथी',
                        en: '$mitCount mit / friend',
                      ),
                      background: colors.marigoldSoft,
                      foreground: colors.marigoldInk,
                    ),
                  ],
                ),
                if (_actionFailed) ...[
                  const SizedBox(height: 14),
                  FamilyErrorCard(
                    key: const Key('find-place-action-error'),
                    message: copy(
                      ne: 'अहिले पूरा गर्न सकिएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not finish that step. Please try again.',
                    ),
                    busy: _busy,
                    retryKey: const Key('find-place-action-retry'),
                    onRetry: _lastAction == null
                        ? null
                        : () => _run(_lastAction),
                  ),
                ],
                const SizedBox(height: 16),
                for (var i = 0; i < members.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _WaitingMemberCard(
                    key: Key('find-place-member-${members[i].id}'),
                    member: members[i],
                    busy: _busy,
                    onPlaceInTree: widget.onPlaceInTree == null
                        ? null
                        : () => _run(() => widget.onPlaceInTree!(members[i])),
                    onChat: widget.onChat == null
                        ? null
                        : () => _run(() => widget.onChat!(members[i])),
                    onViewDetails: widget.onViewDetails == null
                        ? null
                        : () => _run(() => widget.onViewDetails!(members[i])),
                  ),
                ],
                const SizedBox(height: 16),
                FamilyInfoNote(
                  icon: Icons.info_outline,
                  text: copy(
                    ne: 'मित, धर्मबाबा/धर्मआमा वा नजिकको साथी हुनुहुन्छ भने वृक्षमा स्थान नराखी नै जोडिएर बस्न सकिन्छ।',
                    en: 'A mit, godparent, or close friend can stay connected without a place in the tree.',
                  ),
                ),
                const SizedBox(height: 24),
                FamilySecondaryButton(
                  buttonKey: const Key('find-place-ask-elder'),
                  label: copy(
                    ne: 'ज्येष्ठ सदस्यलाई सोध्नुहोस्',
                    en: 'Ask an elder member',
                  ),
                  onPressed: _busy || widget.onAskElder == null
                      ? null
                      : () => _run(widget.onAskElder),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _WaitingMemberCard extends StatelessWidget {
  const _WaitingMemberCard({
    super.key,
    required this.member,
    required this.busy,
    this.onPlaceInTree,
    this.onChat,
    this.onViewDetails,
  });

  final WaitingMemberInfo member;
  final bool busy;
  final VoidCallback? onPlaceInTree;
  final VoidCallback? onChat;
  final VoidCallback? onViewDetails;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final isMit = member.status == WaitingMemberStatus.mitOrFriend;
    final large = usesLargeFamilyText(context);

    final metaParts = <String>[
      if (cleanTextOrNull(member.invitedByName) != null)
        copy(
          ne: 'निम्ता: ${member.invitedByName}',
          en: 'Invited by: ${member.invitedByName}',
        ),
      if (isMit)
        copy(ne: 'स्थान आवश्यक छैन', en: 'No place needed')
      else if (member.daysAgo != null)
        copy(
          ne: '${localDigits('${member.daysAgo}', nepali: true)} दिनअघि जोडिएको',
          en: member.daysAgo == 1
              ? 'Joined 1 day ago'
              : 'Joined ${member.daysAgo} days ago',
        ),
    ];

    return SoftCard(
      margin: EdgeInsets.zero,
      color: isMit ? colors.marigoldSoft : colors.stone,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!large) ...[
              HeritageAvatar(name: member.name, size: 48),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        member.name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (isMit)
                        SoftPill(
                          copy(ne: 'मित / साथी', en: 'Mit / friend'),
                          background: colors.raised,
                          foreground: colors.marigoldInk,
                        ),
                    ],
                  ),
                  if (metaParts.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      metaParts.join(' · '),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (isMit)
                        FilledButton(
                          key: Key('find-place-details-${member.id}'),
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.raised,
                            foregroundColor: colors.text,
                            disabledBackgroundColor: colors.field,
                            disabledForegroundColor: colors.muted,
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                          ),
                          onPressed: busy ? null : onViewDetails,
                          child: Text(
                            copy(
                              ne: 'विवरण हेर्नुहोस्',
                              en: 'View details',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        )
                      else ...[
                        FilledButton(
                          key: Key('find-place-place-${member.id}'),
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.softPeach,
                            foregroundColor: colors.accent,
                            disabledBackgroundColor: colors.field,
                            disabledForegroundColor: colors.muted,
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                          ),
                          onPressed: busy ? null : onPlaceInTree,
                          child: Text(
                            copy(
                              ne: 'स्थान राख्नुहोस्',
                              en: 'Place in tree',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        FilledButton(
                          key: Key('find-place-chat-${member.id}'),
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.raised,
                            foregroundColor: colors.text,
                            disabledBackgroundColor: colors.field,
                            disabledForegroundColor: colors.muted,
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                          ),
                          onPressed: busy ? null : onChat,
                          child: Text(
                            copy(
                              ne: 'कुरा गर्नुहोस्',
                              en: 'Chat',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ],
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
