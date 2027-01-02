import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../localization/member_name.dart';
import '../../theme/app_theme.dart';
import '../../services/genealogy_api_service.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/person_avatar.dart';
import '../../services/post_audience.dart';
import '../../widgets/look/app_icon.dart';
import 'community_audience.dart';
import 'community_filters.dart';
import '../../widgets/look/page_action_button.dart';
import 'community_format.dart';
import 'community_photo.dart';

enum CommunityPostMenuAction {
  appeal,
  report,
  review,
  reportEvidence,
  escalate,
  edit,
  audience,
  revisions,
  moderationHistory,
  downloadImage,
  originalImage,
  removeImage,
  retryImage,
  addImage,
  sharing,
  block,
  remove,
}

class CommunityPostCard extends StatelessWidget {
  const CommunityPostCard({
    super.key,
    required this.api,
    this.family,
    required this.post,
    required this.busy,
    required this.showReels,
    required this.onLike,
    required this.onComments,
    this.onMenuSelected,
    this.onTap,
    this.headerExtra,
    required this.onPlayReel,
    this.now,
    this.photoCache,
    this.edge = 20,
    this.checksPosts = false,
  });

  /// The viewer checks posts for others, so the histories are of use.
  final bool checksPosts;

  /// The page's own margin, or 0 where the page already has it.
  final double edge;

  final GenealogyApiService api;
  final FamilyOperation? family;
  final Map post;
  final bool busy;
  final bool showReels;
  final VoidCallback onLike;
  final VoidCallback onComments;
  /// Without it the card has no menu.
  final ValueChanged<CommunityPostMenuAction>? onMenuSelected;
  final VoidCallback? onTap;
  final Widget? headerExtra;
  final VoidCallback onPlayReel;
  final DateTime? now;
  final Map<String, Uint8List>? photoCache;

  List<PopupMenuEntry<CommunityPostMenuAction>> _buildMenuItems(
    BuildContext context,
  ) {
    final copy = context.launchText;
    final status = post['moderationStatus'];
    final isPublished = status == 'PUBLISHED';
    final mine = post['canEdit'] == true;
    final history = post['canViewRevisions'] == true && (!mine || checksPosts);
    final sharing = post['sharing'];
    // Offered only to end what was shared before; nobody missed it otherwise.
    final sharesPlace = post['locality'] != null ||
        post['contactPhone'] != null ||
        sharing is Map &&
            (sharing['contactConsent'] == true ||
                sharing['localityVisibility'] == 'VERIFIED_COMMUNITY');
    return [
      if (post['canAppeal'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.appeal,
          child: Text(copy(ne: 'अपिल', en: 'Appeal')),
        ),
      if (isPublished && !mine)
        PopupMenuItem(
          value: CommunityPostMenuAction.report,
          child: Text(copy(ne: 'रिपोर्ट', en: 'Report')),
        ),
      if (post['canModerate'] == true &&
          (status == 'PENDING' ||
              isPublished && ((post['reportsCount'] as num?) ?? 0) > 0))
        PopupMenuItem(
          value: CommunityPostMenuAction.review,
          child: Text(copy(ne: 'समीक्षा', en: 'Review')),
        ),
      if (post['canViewReports'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.reportEvidence,
          child: Text(copy(ne: 'रिपोर्ट प्रमाण', en: 'Report evidence')),
        ),
      if (post['canEscalate'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.escalate,
          child: Text(copy(ne: 'केन्द्रीय समीक्षा', en: 'Escalate to central')),
        ),
      if (post['canEdit'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.edit,
          child: Text(copy(ne: 'सम्पादन', en: 'Edit')),
        ),
      if (post['reel'] == null && communityPhotos(post).length < 6 && mine)
        PopupMenuItem(
          value: CommunityPostMenuAction.addImage,
          child: Text(copy(ne: 'फोटो थप्नुहोस्', en: 'Add photo')),
        ),
      if (communityPhotos(post).isNotEmpty && mine)
        PopupMenuItem(
          value: CommunityPostMenuAction.removeImage,
          child: Text(copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove photo')),
        ),
      if (mine && PostAudience.of(post['audience']) != null)
        PopupMenuItem(
          value: CommunityPostMenuAction.audience,
          child: Text(copy(ne: 'कसले देख्ने', en: 'Who can see it')),
        ),
      if (history)
        PopupMenuItem(
          value: CommunityPostMenuAction.revisions,
          child: Text(copy(ne: 'संस्करण इतिहास', en: 'Revision history')),
        ),
      if (history)
        PopupMenuItem(
          value: CommunityPostMenuAction.moderationHistory,
          child: Text(copy(ne: 'समीक्षा इतिहास', en: 'Moderation history')),
        ),
      if (communityPhotos(post).isNotEmpty && !mine)
        PopupMenuItem(
          value: CommunityPostMenuAction.downloadImage,
          child: Text(copy(ne: 'फोटो फोनमा राख्नुहोस्', en: 'Save photo')),
        ),
      if (communityPhotos(post).isNotEmpty && history)
        PopupMenuItem(
          value: CommunityPostMenuAction.originalImage,
          child: Text(copy(ne: 'मूल फोटो', en: 'Original image')),
        ),
      if (mine && checksPosts && communityPhotos(post).isNotEmpty)
        PopupMenuItem(
          value: CommunityPostMenuAction.retryImage,
          child: Text(
            copy(
              ne: 'फोटो फेरि तयार गर्नुहोस्',
              en: 'Retry image processing',
            ),
          ),
        ),
      if (mine && sharesPlace)
        PopupMenuItem(
          value: CommunityPostMenuAction.sharing,
          child: Text(
            copy(ne: 'स्थान / सम्पर्क', en: 'Location/contact sharing'),
          ),
        ),
      if (post['canDelete'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.remove,
          child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove')),
        ),
      if (post['authorUserId'] is String &&
          (post['authorUserId'] as String).isNotEmpty &&
          post['authorUserId'] != api.chatAccountId)
        PopupMenuItem(
          value: CommunityPostMenuAction.block,
          child: Text(copy(ne: 'रोक्नुहोस्', en: 'Block')),
        ),
    ];
  }

  /// The icon stands at the edge of the words above it; the touch area is 48.
  static ButtonStyle _quietButton(Color color) => TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(56, 48),
        alignment: AlignmentDirectional.centerStart,
        padding: const EdgeInsetsDirectional.only(end: 8),
      );

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final status = post['moderationStatus'] as String?;
    final isPublished = status == 'PUBLISHED';
    final menuItems = onMenuSelected == null
        ? const <PopupMenuEntry<CommunityPostMenuAction>>[]
        : _buildMenuItems(context);
    // Only the author is told whom the post is for.
    final audience =
        post['canEdit'] == true ? PostAudience.of(post['audience']) : null;
    final authorDisplay = communityAuthorName(
      memberName(post, 'authorName', nepali: usesNepali),
      nepali: usesNepali,
    );
    final time = communityRelativeTime(post['createdAt'],
        nepali: usesNepali, now: now);
    // White space, not a grey band, keeps two posts apart.
    final text = Theme.of(context).textTheme;
    final liked = post['isLiked'] == true;
    final likesCount = (post['likesCount'] as num?)?.toInt() ?? 0;
    final commentsCount = (post['commentsCount'] as num?)?.toInt() ?? 0;
    final likesText = communityNumber(likesCount, nepali: usesNepali);
    final commentsText = communityNumber(commentsCount, nepali: usesNepali);

    // On the main tabs each post lies on a card of its own.
    final onCard = (Theme.of(context).cardTheme.elevation ?? 0) > 0;
    Widget frame(Widget child) => onCard
        ? Padding(
            // The card stands on the page's margin, as on Home and Events.
            padding: EdgeInsets.fromLTRB(edge, 0, edge, 14),
            child: SoftCard(
                margin: EdgeInsets.zero,
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                    child: child)))
        : ColoredBox(
            color: context.colors.background,
            child: Padding(
                padding: EdgeInsets.fromLTRB(edge, 0, edge, 24),
                child: child));

    return frame(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                MemberAvatar(
                  api: api,
                  family: family,
                  photo: post['authorPhoto'],
                  name: authorDisplay,
                  decorative: true,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(authorDisplay, style: text.titleMedium),
                      if (time.isNotEmpty || audience != null)
                        Text(
                            [
                              if (time.isNotEmpty) time,
                              if (audience != null)
                                audienceMark(audience, nepali: usesNepali),
                            ].join(' · '),
                            key: ValueKey('post-time-${post['id']}'),
                            style: text.bodySmall
                                ?.copyWith(color: context.colors.muted)),
                      if (communityTypeLabel(post['category'],
                              nepali: usesNepali)
                          case final type?)
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Container(
                              key: ValueKey('post-type-${post['id']}'),
                              margin: const EdgeInsets.only(top: 4),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 1),
                              decoration: BoxDecoration(
                                  color: context.colors.field,
                                  borderRadius: BorderRadius.circular(12)),
                              child: Text(type,
                                  style: text.labelSmall
                                      ?.copyWith(color: context.colors.muted)),
                            ),
                            if (post['fullMembersOnly'] == true)
                              Container(
                                key: ValueKey(
                                    'post-full-members-${post['id']}'),
                                margin: const EdgeInsets.only(top: 4),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 1),
                                decoration: BoxDecoration(
                                    color: context.colors.marigoldSoft,
                                    borderRadius: BorderRadius.circular(12)),
                                child: Text(
                                    copy(
                                        ne: 'पूर्ण सदस्य मात्र',
                                        en: 'Full members only'),
                                    style: text.labelSmall?.copyWith(
                                        color: context.colors.marigoldInk)),
                              ),
                          ],
                        )
                      else if (post['fullMembersOnly'] == true)
                        Container(
                          key: ValueKey('post-full-members-${post['id']}'),
                          margin: const EdgeInsets.only(top: 4),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 1),
                          decoration: BoxDecoration(
                              color: context.colors.marigoldSoft,
                              borderRadius: BorderRadius.circular(12)),
                          child: Text(
                              copy(
                                  ne: 'पूर्ण सदस्य मात्र',
                                  en: 'Full members only'),
                              style: text.labelSmall?.copyWith(
                                  color: context.colors.marigoldInk)),
                        ),
                      if (headerExtra != null) ...[
                        const SizedBox(height: 4),
                        headerExtra!,
                      ],
                    ],
                  ),
                ),
                if (menuItems.isNotEmpty)
                  MetaData(
                    metaData: keepClearOfPageButton,
                    child: PopupMenuButton<CommunityPostMenuAction>(
                    key: ValueKey('post-menu-${post['id']}'),
                    enabled: !busy,
                    tooltip: copy(ne: 'थप विकल्प', en: 'More options'),
                    icon: const AppIcon(AppGlyph.more, size: 22),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onSelected: onMenuSelected,
                    itemBuilder: (_) => menuItems,
                  )),
              ],
            ),
            if (!isPublished)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Chip(
                  backgroundColor: context.colors.marigoldSoft,
                  side: BorderSide.none,
                  label: Text(
                    communityStatusLabel(status, nepali: usesNepali),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.colors.marigoldInk,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (communityShowsTitle(post) ||
                (post['content']?.toString() ?? '').isNotEmpty)
              InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (communityShowsTitle(post))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(post['title'].toString(),
                            style: text.titleMedium),
                      ),
                    if ((post['content']?.toString() ?? '').isNotEmpty)
                      Text(
                        post['content']!.toString(),
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                  ],
                ),
              ),
            if (communityPhotos(post).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: CommunityPostPhotos(
                  api: api,
                  family: family,
                  postId: post['id'].toString(),
                  photos: communityPhotos(post),
                  cache: photoCache,
                ),
              ),
            if (post['moderationOutcome'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${copy(ne: 'समीक्षा', en: 'Moderation')}: ${post['moderationOutcome']['decision']} · ${post['moderationOutcome']['notes']}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (post['locality'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  "${copy(ne: 'स्थान', en: 'Approximate locality')}: ${post['locality']['district']} · ${post['locality']['municipality']}",
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (post['contactPhone'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  "${copy(ne: 'सम्पर्क', en: 'Shared contact')}: ${post['contactPhone']}",
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (post['escalated'] == true)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  copy(
                    ne: 'माथिल्लो समीक्षामा: स्वतन्त्र केन्द्रीय समीक्षाको पर्खाइमा।',
                    en: 'Escalated: awaiting independent central review.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (post['appealReason'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${copy(ne: 'अपिल', en: 'Appeal')}: ${post['appealReason']}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (showReels && post['reel'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: post['reel']['status'] == 'PROCESSING'
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: context.colors.stone,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.hourglass_top,
                              size: 18,
                              color: context.colors.muted,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                copy(
                                  ne: 'भिडियो तयार हुँदैछ',
                                  en: 'Processing',
                                ),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      )
                    : post['reel']['status'] == 'FAILED'
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: context.colors.softPeach,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.error_outline,
                                  size: 18,
                                  color: context.colors.accent,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    copy(
                                      ne: 'भिडियो प्रशोधन असफल भयो',
                                      en: 'Processing failed',
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                            color: context.colors.accent),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: OutlinedButton.icon(
                              onPressed: busy ? null : onPlayReel,
                              style: OutlinedButton.styleFrom(
                                backgroundColor: context.colors.field,
                                side: BorderSide.none,
                                minimumSize: const Size(48, 48),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                              icon: Icon(
                                Icons.play_arrow,
                                color: context.colors.accent,
                              ),
                              label: Text(
                                '${copy(ne: 'भिडियो चलाउनुहोस्', en: 'Play reel')} · ${((post['reel']['durationSeconds'] as num?) ?? 0).ceil()} s',
                              ),
                            ),
                          ),
              ),
            if (isPublished) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: 16,
                children: [
                  Semantics(
                    button: true,
                    toggled: liked,
                    enabled: !busy,
                    excludeSemantics: true,
                    onTap: busy
                        ? null
                        : () {
                            HapticFeedback.lightImpact();
                            onLike();
                          },
                    label: copy(
                      ne: 'मन पर्‍यो, $likesText',
                      en: 'Like, $likesText',
                    ),
                    child: MetaData(
                      metaData: keepClearOfPageButton,
                      child: TextButton.icon(
                      key: ValueKey('post-like-${post['id']}'),
                      style: _quietButton(
                          liked ? context.colors.accent : context.colors.muted),
                      onPressed: busy
                          ? null
                          : () {
                              HapticFeedback.lightImpact();
                              onLike();
                            },
                      icon: AppIcon(
                        AppGlyph.heart,
                        key: ValueKey(
                            'post-${liked ? 'liked' : 'not-liked'}-${post['id']}'),
                        size: 24,
                        filled: liked,
                        color: liked
                            ? context.colors.accent
                            : context.colors.muted,
                      ),
                      label: Text(copy(
                        ne: '${liked ? 'मन पर्‍यो' : 'मन पराउनुहोस्'} · $likesText',
                        en: '${liked ? 'Liked' : 'Like'} · $likesText',
                      )),
                    )),
                  ),
                  if (post['commentsEnabled'] != false)
                    Semantics(
                      button: true,
                      excludeSemantics: true,
                      onTap: onComments,
                      label: copy(
                        ne: 'टिप्पणी, $commentsText',
                        en: 'Comments, $commentsText',
                      ),
                      child: MetaData(
                      metaData: keepClearOfPageButton,
                      child: TextButton.icon(
                        key: ValueKey('post-comments-${post['id']}'),
                        style: _quietButton(context.colors.muted),
                        onPressed: onComments,
                        icon: AppIcon(
                          AppGlyph.chat,
                          size: 24,
                          color: context.colors.muted,
                        ),
                        label: Text(copy(
                          ne: 'टिप्पणी · $commentsText',
                          en: 'Comments · $commentsText',
                        )),
                      )),
                    ),
                ],
              ),
            ],
          ],
        ));
  }
}
