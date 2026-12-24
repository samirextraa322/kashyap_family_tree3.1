import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_dates.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../home_cards.dart';
import 'home_feed_cards.dart';
import 'home_feed_controller.dart';
import 'home_feed_models.dart';

/// Flattened row used so [SliverList.builder] builds every heading and card lazily.
sealed class HomeFeedRow {
  const HomeFeedRow();
}

class HomeFeedHeadingRow extends HomeFeedRow {
  const HomeFeedHeadingRow(this.bucket, this.nepalDateYmd);
  final HomeDayBucket bucket;
  final String nepalDateYmd;
}

class HomeFeedItemRow extends HomeFeedRow {
  const HomeFeedItemRow(this.item);
  final HomeFeedItem item;
}

List<HomeFeedRow> flattenFeedGroups(
  BuiltHomeFeed feed, {
  required bool showOlder,
}) {
  final rows = <HomeFeedRow>[];
  for (final group in feed.thisWeekGroups) {
    rows.add(HomeFeedHeadingRow(group.bucket, group.nepalDateYmd));
    for (final item in group.items) {
      rows.add(HomeFeedItemRow(item));
    }
  }
  if (showOlder) {
    for (final group in feed.olderGroups) {
      rows.add(HomeFeedHeadingRow(group.bucket, group.nepalDateYmd));
      for (final item in group.items) {
        rows.add(HomeFeedItemRow(item));
      }
    }
  }
  return rows;
}

/// Action callbacks used when rendering individual feed rows.
class HomeFeedCallbacks {
  const HomeFeedCallbacks({
    required this.onCompose,
    required this.onOpenComments,
    required this.onOpenEvent,
    required this.onRsvpEvent,
    required this.onOpenNotices,
    required this.onOpenTree,
    required this.onOpenLinkRequests,
    required this.onReadArticle,
    required this.onAskElder,
  });

  final VoidCallback onCompose;
  final ValueChanged<Map<String, dynamic>> onOpenComments;
  final ValueChanged<FamilyDateItem> onOpenEvent;
  final void Function(FamilyDateItem item, String response) onRsvpEvent;
  final VoidCallback onOpenNotices;
  final ValueChanged<String?> onOpenTree;
  final VoidCallback onOpenLinkRequests;
  final ValueChanged<CultureArticle> onReadArticle;
  final void Function(HomeFeedItem item) onAskElder;
}

/// Renders one [HomeFeedRow] using the shared card widgets.
Widget buildHomeFeedRowWidget({
  required BuildContext context,
  required HomeFeedRow row,
  required GenealogyApiService api,
  required HomeFeedController controller,
  required HomeFeedCallbacks callbacks,
  required String? myPersonId,
  DateTime? now,
}) {
  final copy = context.launchText;
  final usesNepali = context.usesNepali;
  if (row is HomeFeedHeadingRow) {
    return HomeDayHeading(
      key: ValueKey('feed-day-${row.bucket.name}-${row.nepalDateYmd}'),
      bucket: row.bucket,
      nepalDateYmd: row.nepalDateYmd,
    );
  }
  final item = (row as HomeFeedItemRow).item;
  return switch (item.kind) {
    HomeFeedItemKind.post => HomePostCard(
        key: ValueKey('feed-item-${item.keyId}'),
        api: api,
        post: item.post!,
        busy: controller.isPostLikeBusy(item.id),
        onLike: () => controller.togglePostLike(item.id),
        onComments: () => callbacks.onOpenComments(item.post!),
        now: now,
      ),
    HomeFeedItemKind.newEvent => HomeNewEventCard(
        key: ValueKey('feed-item-${item.keyId}'),
        item: item.event!,
        busy: controller.isEventRsvpBusy(item.id),
        onOpen: () => callbacks.onOpenEvent(item.event!),
        onRsvp: (response) => callbacks.onRsvpEvent(item.event!, response),
      ),
    HomeFeedItemKind.notice => HomeNoticeCard(
        key: ValueKey('feed-item-${item.keyId}'),
        title: item.notice!.title,
        subtitle: item.notice!.createdAt != null
            ? '${copy(ne: 'पारिवारिक सूचना', en: 'Family notice')} · ${friendlyDateTime(item.notice!.createdAt!.toIso8601String(), nepali: usesNepali)}'
            : copy(ne: 'पारिवारिक सूचना', en: 'Family notice'),
        onTap: callbacks.onOpenNotices,
      ),
    HomeFeedItemKind.noticeGroup => HomeNoticeCard(
        key: ValueKey('feed-item-${item.keyId}'),
        title: copy(
          ne: '${friendlyNumber(item.notices!.length, nepali: true)} वटा पारिवारिक सूचना',
          en: '${item.notices!.length} family notices',
        ),
        subtitle: copy(ne: 'सबै सूचना हेर्नुहोस्', en: 'Read all notices'),
        onTap: callbacks.onOpenNotices,
      ),
    HomeFeedItemKind.confirmedLink => _confirmedLinkCard(
        context: context,
        link: item.confirmedLink!,
        key: ValueKey('feed-item-${item.keyId}'),
        onSeeInTree: () => callbacks.onOpenTree(
          item.confirmedLink!.linkRequest.otherPersonId ?? myPersonId,
        ),
      ),
    HomeFeedItemKind.confirmedLinkGroup => HomeConfirmedLinkCard(
        key: ValueKey('feed-item-${item.keyId}'),
        title: copy(
          ne: '${friendlyNumber(item.confirmedLinks!.length, nepali: true)} वटा सम्बन्ध पक्का भए',
          en: '${item.confirmedLinks!.length} family links confirmed',
        ),
        subtitle: copy(
          ne: 'तपाईंको वंशावलीमा जोडिए',
          en: 'Added to your family tree',
        ),
        avatarName: item.confirmedLinks!.first.displayName(nepali: usesNepali),
        onSeeInTree: () => callbacks.onOpenTree(myPersonId),
      ),
    HomeFeedItemKind.treeGap => HomeTreeGapCard(
        key: ValueKey('feed-item-${item.keyId}'),
        gap: item.treeGap!,
        onAdd: callbacks.onOpenLinkRequests,
        onNotNow: () => controller.dismissTreeGap(item.treeGap!.gapId),
      ),
    HomeFeedItemKind.culture => HomeCultureCard(
        key: ValueKey('feed-item-${item.keyId}'),
        article: item.cultureArticle!,
        onRead: () => callbacks.onReadArticle(item.cultureArticle!),
      ),
    HomeFeedItemKind.elderQuestion => HomeElderQuestionCard(
        key: ValueKey('feed-item-${item.keyId}'),
        questionId: item.elderQuestionId!,
        questionEn: item.elderQuestionEn!,
        questionNe: item.elderQuestionNe!,
        personName: item.elderPersonName,
        onAsk: () => callbacks.onAskElder(item),
      ),
  };
}

Widget _confirmedLinkCard({
  required BuildContext context,
  required ConfirmedLinkItem link,
  required Key key,
  required VoidCallback onSeeInTree,
}) {
  final copy = context.launchText;
  final usesNepali = context.usesNepali;
  final name = link.displayName(nepali: usesNepali);
  final displayName = name.isNotEmpty
      ? name
      : copy(ne: 'परिवारको सदस्य', en: 'Family member');
  final subtitle = link.linkRequest.kind == 'spouse'
      ? copy(
          ne: 'तपाईंको जीवनसाथीको रूपमा पक्का भयो',
          en: 'Confirmed as your spouse',
        )
      : link.linkRequest.kind == 'sibling'
      ? copy(
          ne: 'तपाईंको दाजुभाइ वा दिदीबहिनीको रूपमा पक्का भयो',
          en: 'Confirmed as your brother or sister',
        )
      : link.linkRequest.viewerSide == 'parent'
      ? copy(
          ne: 'तपाईंको सन्तानको रूपमा पक्का भयो',
          en: 'Confirmed as your child',
        )
      : copy(
          ne: 'तपाईंको अभिभावकको रूपमा पक्का भयो',
          en: 'Confirmed as your parent',
        );
  return HomeConfirmedLinkCard(
    key: key,
    title: displayName,
    subtitle: subtitle,
    avatarName: displayName,
    onSeeInTree: onSeeInTree,
  );
}

/// Top-of-feed header + composer + error/notice banners + pending-update pill.
class HomeFeedTopBlock extends StatelessWidget {
  const HomeFeedTopBlock({
    super.key,
    required this.authorName,
    required this.controller,
    required this.onCompose,
    required this.onRetry,
  });

  final String authorName;
  final HomeFeedController controller;
  final VoidCallback onCompose;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final noticeKey = controller.postNoticeKey;
    final inlineError = controller.inlineError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionTitle(
          copy(ne: 'पारिवारिक समाचार', en: 'Family news'),
        ),
        const SizedBox(height: 10),
        HomeComposerBar(
          authorName: authorName,
          onCompose: onCompose,
        ),
        if (controller.hasPendingUpdates) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.center,
            child: OutlinedButton.icon(
              key: const ValueKey('home-feed-new-updates'),
              style: OutlinedButton.styleFrom(
                backgroundColor: context.colors.softPeach,
                foregroundColor: context.colors.accent,
                side: BorderSide.none,
              ),
              onPressed: controller.applyPendingUpdates,
              icon: const Icon(Icons.arrow_upward, size: 18),
              label: Text(
                copy(ne: 'नयाँ समाचार देखाउनुहोस्', en: 'Show new family news'),
              ),
            ),
          ),
        ],
        if (noticeKey != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: context.colors.softPeach,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    noticeKey == 'posted'
                        ? copy(ne: 'पोस्ट भयो।', en: 'Posted.')
                        : copy(
                            ne: 'समीक्षामा पठाइयो। स्वीकृत भएपछि देखिनेछ।',
                            en: 'Sent for review. It will appear once approved.',
                          ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: context.colors.accent,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: copy(ne: 'बन्द गर्नुहोस्', en: 'Dismiss'),
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: controller.clearPostNotice,
                ),
              ],
            ),
          ),
        ],
        if (inlineError != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: context.colors.softPeach,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(
                switch (inlineError) {
                  'rsvp_failed' => copy(
                      ne: 'जवाफ सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not save your reply. Please try again.',
                    ),
                  'like_failed' => copy(
                      ne: 'मन पर्‍यो सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not update like. Please try again.',
                    ),
                  'post_failed' => copy(
                      ne: 'पोस्ट पठाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not share your post. Please try again.',
                    ),
                  _ => copy(
                      ne: 'अहिले लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not load right now. Please try again.',
                    ),
                },
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.colors.accent,
                ),
              ),
            ),
          ),
        ],
        if (controller.feedLoading)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          ),
        if (!controller.feedLoading && controller.postsFailed)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    copy(
                      ne: 'पारिवारिक पोस्ट अहिले लोड भएन।',
                      en: 'Family posts could not load right now.',
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: onRetry,
                  child: Text(copy(ne: 'फेरि प्रयास', en: 'Retry')),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
