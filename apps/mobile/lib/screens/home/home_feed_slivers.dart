import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_dates.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../home_cards.dart';
import 'home_feed_cards.dart';
import 'home_feed_controller.dart';
import 'home_feed_models.dart';
import '../../widgets/look/quiet_loading.dart';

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
    required this.onInviteFamily,
  });

  final VoidCallback onCompose;
  final ValueChanged<Map<String, dynamic>> onOpenComments;
  final ValueChanged<FamilyDateItem> onOpenEvent;
  final void Function(FamilyDateItem item, String response) onRsvpEvent;
  final VoidCallback onOpenNotices;
  final ValueChanged<String?> onOpenTree;
  final VoidCallback onOpenLinkRequests;
  final ValueChanged<CultureArticle> onReadArticle;
  final void Function(HomeFeedItem item, {bool someoneElse}) onAskElder;
  final VoidCallback onInviteFamily;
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
        api: api,
        article: item.cultureArticle!,
        onRead: () => callbacks.onReadArticle(item.cultureArticle!),
      ),
    HomeFeedItemKind.elderQuestion => HomeElderQuestionCard(
        key: ValueKey('feed-item-${item.keyId}'),
        questionId: item.elderQuestionId!,
        questionEn: item.elderQuestionEn!,
        questionNe: item.elderQuestionNe!,
        personName: item.elder?.name(context) ?? item.elderPersonName,
        story: item.tellsStory,
        atHome: item.asksAtHome,
        onInvite: callbacks.onInviteFamily,
        onAsk: () => callbacks.onAskElder(item),
        onSomeoneElse:
            item.tellsStory || item.asksAtHome || item.elderChoices == null
            ? null
            : () => callbacks.onAskElder(item, someoneElse: true),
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
          ne: 'तपाईंका आमाबुबा मध्ये एकको रूपमा पक्का भयो',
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
    this.personId,
    this.photoVersion,
    required this.controller,
    required this.onCompose,
    required this.onRetry,
    this.showComposer = true,
    this.showShareButton = false,
  });

  final String authorName;
  final String? personId;
  final String? photoVersion;
  final HomeFeedController controller;
  final VoidCallback onCompose;
  final VoidCallback onRetry;
  final bool showComposer;
  final bool showShareButton;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final inlineError = controller.inlineError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionTitle(
          copy(ne: 'पारिवारिक समाचार', en: 'Family news'),
          action: showShareButton
              ? TextButton.icon(
                  key: const ValueKey('home-news-share'),
                  style: TextButton.styleFrom(
                    backgroundColor: colors.softPeach,
                    foregroundColor: colors.accent,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: onCompose,
                  icon: AppIcon(AppGlyph.plus, size: 16, color: colors.accent),
                  label: Text(copy(ne: 'साझा गर्नुहोस्', en: 'Share')),
                )
              : null,
        ),
        if (showComposer) ...[
          const SizedBox(height: 8),
          HomeComposerBar(
            authorName: authorName,
            personId: personId,
            photoVersion: photoVersion,
            onCompose: onCompose,
            api: controller.api,
          ),
        ],
        if (inlineError != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: colors.softPeach,
              borderRadius: BorderRadius.circular(16),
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
                  _ => copy(
                      ne: 'अहिले लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not load right now. Please try again.',
                    ),
                },
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.accent,
                ),
              ),
            ),
          ),
        ],
        if (controller.feedLoading)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LoadingCard(),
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

/// News that waits while somebody reads further down. It lies over the page,
/// so nothing moves.
class NewFamilyNewsButton extends StatelessWidget {
  const NewFamilyNewsButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Positioned(
        top: 8,
        left: 20,
        right: 20,
        child: Center(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              backgroundColor: context.colors.softPeach,
              foregroundColor: context.colors.accent,
              side: BorderSide.none,
            ),
            onPressed: onPressed,
            icon: const Icon(Icons.arrow_upward, size: 18),
            label: Text(context.launchText(
              ne: 'नयाँ समाचार',
              en: 'New family news',
            )),
          ),
        ),
      );
}
