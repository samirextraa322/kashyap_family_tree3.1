import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../localization/member_name.dart';
import '../../theme/app_theme.dart';
import '../../services/genealogy_api_service.dart';
import '../../widgets/person_avatar.dart';
import '../../widgets/look/app_icon.dart';
import 'community_format.dart';
import 'community_photo.dart';

enum CommunityPostMenuAction {
  appeal,
  report,
  review,
  reportEvidence,
  escalate,
  edit,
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
    required this.post,
    required this.busy,
    required this.showReels,
    required this.onLike,
    required this.onComments,
    required this.onMenuSelected,
    required this.onPlayReel,
    this.now,
    this.photoCache,
  });

  final GenealogyApiService api;
  final Map post;
  final bool busy;
  final bool showReels;
  final VoidCallback onLike;
  final VoidCallback onComments;
  final ValueChanged<CommunityPostMenuAction> onMenuSelected;
  final VoidCallback onPlayReel;
  final DateTime? now;
  final Map<String, Uint8List>? photoCache;

  List<PopupMenuEntry<CommunityPostMenuAction>> _buildMenuItems(
    BuildContext context,
  ) {
    final copy = context.launchText;
    final status = post['moderationStatus'];
    final isPublished = status == 'PUBLISHED';
    return [
      if (post['canAppeal'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.appeal,
          child: Text(copy(ne: 'अपिल', en: 'Appeal')),
        ),
      if (isPublished)
        PopupMenuItem(
          value: CommunityPostMenuAction.report,
          child: Text(copy(ne: 'रिपोर्ट', en: 'Report')),
        ),
      if (post['canModerate'] == true && status == 'PENDING')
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
      if (post['canViewRevisions'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.revisions,
          child: Text(copy(ne: 'संस्करण इतिहास', en: 'Revision history')),
        ),
      if (post['canViewRevisions'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.moderationHistory,
          child: Text(copy(ne: 'समीक्षा इतिहास', en: 'Moderation history')),
        ),
      if (post['media'] != null)
        PopupMenuItem(
          value: CommunityPostMenuAction.downloadImage,
          child: Text(copy(ne: 'तस्बिर डाउनलोड', en: 'Download image')),
        ),
      if (post['media'] != null && post['canViewRevisions'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.originalImage,
          child: Text(copy(ne: 'मूल तस्बिर', en: 'Original image')),
        ),
      if (post['media'] != null && post['canEdit'] == true) ...[
        PopupMenuItem(
          value: CommunityPostMenuAction.removeImage,
          child: Text(copy(ne: 'तस्बिर हटाउनुहोस्', en: 'Remove image')),
        ),
        PopupMenuItem(
          value: CommunityPostMenuAction.retryImage,
          child: Text(
            copy(
              ne: 'तस्बिर प्रशोधन पुनः प्रयास',
              en: 'Retry image processing',
            ),
          ),
        ),
      ],
      if (post['reel'] == null &&
          post['media'] == null &&
          post['canEdit'] == true)
        PopupMenuItem(
          value: CommunityPostMenuAction.addImage,
          child: Text(copy(ne: 'तस्बिर थप्नुहोस्', en: 'Add image')),
        ),
      if (post['canEdit'] == true)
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

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final status = post['moderationStatus'] as String?;
    final isPublished = status == 'PUBLISHED';
    final menuItems = _buildMenuItems(context);
    final authorDisplay = communityAuthorName(
      memberName(post, 'authorName', nepali: usesNepali),
      nepali: usesNepali,
    );
    final authorTime = communityAuthorAndTime(
      authorName: memberName(post, 'authorName', nepali: usesNepali),
      createdAt: post['createdAt'],
      nepali: usesNepali,
      now: now,
    );
    final liked = post['isLiked'] == true;
    final likesCount = (post['likesCount'] as num?)?.toInt() ?? 0;
    final commentsCount = (post['commentsCount'] as num?)?.toInt() ?? 0;
    final likesText = communityNumber(likesCount, nepali: usesNepali);
    final commentsText = communityNumber(commentsCount, nepali: usesNepali);

    return ColoredBox(
      color: context.colors.background,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                MemberAvatar(
                  api: api,
                  photo: post['authorPhoto'],
                  name: authorDisplay,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        authorTime,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: context.colors.muted,
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                      if (communityShowsTitle(post)) ...[
                        const SizedBox(height: 2),
                        Text(
                          post['title'].toString(),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ],
                    ],
                  ),
                ),
                if (menuItems.isNotEmpty)
                  PopupMenuButton<CommunityPostMenuAction>(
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
                  ),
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
            const SizedBox(height: 10),
            Text(
              post['content']?.toString() ?? '',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            if (post['media'] is Map && post['media']['assetId'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: CommunityPostPhoto(
                  api: api,
                  postId: post['id'].toString(),
                  assetId: post['media']['assetId'].toString(),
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
                                backgroundColor: context.colors.stone,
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
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Semantics(
                    button: true,
                    toggled: liked,
                    label: copy(
                      ne: 'मन पर्‍यो, $likesText',
                      en: 'Like, $likesText',
                    ),
                    child: TextButton.icon(
                      key: ValueKey('post-like-${post['id']}'),
                      style: TextButton.styleFrom(
                        foregroundColor: liked
                            ? context.colors.accent
                            : context.colors.muted,
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: busy ? null : onLike,
                      icon: Icon(
                        liked ? Icons.favorite : Icons.favorite_border,
                        size: 21,
                        color: liked
                            ? context.colors.accent
                            : context.colors.muted,
                      ),
                      label: Text(likesText),
                    ),
                  ),
                  if (post['commentsEnabled'] != false)
                    Semantics(
                      button: true,
                      label: copy(
                        ne: 'टिप्पणी, $commentsText',
                        en: 'Comments, $commentsText',
                      ),
                      child: TextButton.icon(
                        key: ValueKey('post-comments-${post['id']}'),
                        style: TextButton.styleFrom(
                          foregroundColor: context.colors.muted,
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: onComments,
                        icon: AppIcon(
                          AppGlyph.chat,
                          size: 21,
                          color: context.colors.muted,
                        ),
                        label: Text(commentsText),
                      ),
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
