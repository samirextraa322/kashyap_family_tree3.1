
import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/event_rsvp_outbox.dart';
import '../../services/family_dates.dart';
import '../../services/friendly_time.dart';
import '../../services/review_queue.dart';
import '../../widgets/article_sources.dart';
import '../../widgets/article_photo.dart';
import '../../widgets/family_date_tile.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/invite_relative.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/person_avatar.dart';
import '../community/community_audience.dart';
import '../community/community_post_card.dart';
import '../events/event_summary.dart';
import '../../widgets/look/event_face.dart';
import '../home_cards.dart';
import 'elder_question_source.dart';
import 'home_feed_models.dart';

/// Fixed "Needs your reply" block at the top of Home: at most 2 rows, then
/// "See all" when more are waiting.
class HomeNeedsReplySection extends StatelessWidget {
  const HomeNeedsReplySection({
    super.key,
    required this.items,
    required this.onTapItem,
    required this.onSeeAll,
    required this.api,
    required this.onAnswered,
    required this.onAnswerEvent,
  });

  final GenealogyApiService api;

  /// After a yes or no to someone who opened an invitation.
  final VoidCallback onAnswered;

  /// Sends Going, Maybe or Can't go; true once the server has it.
  final Future<bool> Function(FamilyDateItem, String) onAnswerEvent;

  final List<NeedsReplyItem> items;
  final ValueChanged<NeedsReplyItem> onTapItem;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final copy = context.launchText;
    final shown = items.take(2).toList(growable: false);
    final hasMore = items.length > 2;
    return Column(
      key: const ValueKey('home-needs-reply'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionTitle(
          copy(ne: 'तपाईंको जवाफ चाहिएको', en: 'Needs your reply'),
          action: hasMore
              ? TextButton(
                  key: const ValueKey('home-needs-reply-see-all'),
                  onPressed: onSeeAll,
                  child: Text(copy(ne: 'सबै हेर्नुहोस्', en: 'See all')),
                )
              : null,
        ),
        const SizedBox(height: 6),
        for (final item in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: item.joinReply != null
                ? JoinReplyCard(
                    api: api, reply: item.joinReply!, onAnswered: onAnswered)
                : _NeedsReplyRow(
                    key: ValueKey('needs-reply-${item.keyId}'),
                    api: api,
                    item: item,
                    onTap: () => onTapItem(item),
                    onAnswer: onAnswerEvent,
                    temple: identical(item, shown.first) &&
                        item.event != null &&
                        EventFace.fits(item.event!.displayTitle(context)),
                  ),
          ),
      ],
    );
  }
}

class _NeedsReplyRow extends StatelessWidget {
  const _NeedsReplyRow({
    super.key,
    required this.api,
    required this.item,
    required this.onTap,
    required this.onAnswer,
    this.temple = false,
  });

  /// The first card on Home carries the temple, when its event is a puja.
  final bool temple;

  final GenealogyApiService api;
  final NeedsReplyItem item;
  final VoidCallback onTap;
  final Future<bool> Function(FamilyDateItem, String) onAnswer;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final event = item.event;
    final isEvent = item.kind == NeedsReplyKind.eventInvite && event != null;
    final isProxy = item.kind == NeedsReplyKind.proxyInvite && event != null;
    final req = item.linkRequest;

    final String title;
    final String subtitle;
    final Widget leading;
    final String actionLabel;

    if (isEvent || isProxy) {
      leading = eventDateTile(context, event, color: context.colors.field);
      title = isProxy ? item.title : event.displayTitle(context);
      final venue = event.venue;
      final dateText = event.formattedDate(context, besideTile: true);
      subtitle = [
        venue != null ? '$dateText · $venue' : dateText,
        if (event.yourTime(context) case final mine?) mine,
      ].join('\n');
      actionLabel = copy(ne: 'जवाफ दिनुहोस्', en: 'Reply');
      // The member's own answer is given right here. Answering for someone
      // else still opens the event page.
      if (isEvent) {
        return _EventReplyCard(
            api: api,
            event: event,
            leading: leading,
            title: title,
            subtitle: subtitle,
            onTap: onTap,
            onAnswer: onAnswer,
            temple: temple);
      }
    } else if (item.kind == NeedsReplyKind.addition) {
      title = item.title;
      leading = HeritageAvatar(name: title, size: 48);
      subtitle = item.subtitle ?? '';
      actionLabel = copy(ne: 'जाँच्नुहोस्', en: 'Check');
    } else {
      final fallbackName =
          copy(ne: 'परिवारको सदस्य', en: 'Family member');
      title = item.title.trim().isNotEmpty ? item.title.trim() : fallbackName;
      leading = HeritageAvatar(
          name: title,
          size: 48);
      subtitle = req?.kind == 'spouse'
          ? copy(
              ne: 'तपाईंको जीवनसाथीको रूपमा जोडिन अनुरोध',
              en: 'Asks to be added as your spouse',
            )
          : req?.kind == 'sibling'
          ? copy(
              ne: 'तपाईंको दाजुभाइ वा दिदीबहिनीको रूपमा जोडिन अनुरोध',
              en: 'Asks to be added as your brother or sister',
            )
          : req?.viewerSide == 'parent'
          ? copy(
              ne: 'तपाईंको सन्तानको रूपमा जोडिन अनुरोध',
              en: 'Asks to be added as your child',
            )
          : copy(
              ne: 'तपाईंका आमाबुबा मध्ये एकको रूपमा जोडिन अनुरोध',
              en: 'Asks to be added as your parent',
            );
      actionLabel = copy(ne: 'जाँच्नुहोस्', en: 'Check');
    }

    return SoftCard(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow =
                  box.maxWidth / MediaQuery.textScalerOf(context).scale(1) <
                      230;
              final actionButton = OutlinedButton(
                onPressed: onTap,
                child: Text(actionLabel),
              );
              final textColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(subtitle, style: theme.textTheme.bodySmall),
                ],
              );
              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    leading,
                    const SizedBox(height: 8),
                    textColumn,
                    const SizedBox(height: 10),
                    actionButton,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(child: textColumn),
                  const SizedBox(width: 10),
                  actionButton,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// An invitation with Going, Maybe and Can't go on the card. The rest of the
/// card opens the event.
class _EventReplyCard extends StatelessWidget {
  const _EventReplyCard({
    required this.api,
    required this.event,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.onTap,
    required this.onAnswer,
    required this.temple,
  });

  final GenealogyApiService api;
  final FamilyDateItem event;
  final bool temple;
  final Widget leading;
  final String title, subtitle;
  final VoidCallback onTap;
  final Future<bool> Function(FamilyDateItem, String) onAnswer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(subtitle, style: theme.textTheme.bodySmall),
      ],
    );
    return SoftCard(
      margin: EdgeInsets.zero,
      child: InkWell(
        key: ValueKey('home-reply-open-${event.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              EventFace(date: leading, words: words, temple: temple),
              const SizedBox(height: 10),
              EventReplyBox(api: api, event: event, onAnswer: onAnswer),
            ],
          ),
        ),
      ),
    );
  }
}

/// Going, Maybe and Can't go, for one event. Once answered it says what was
/// sent, with "Change".
class EventReplyBox extends StatefulWidget {
  const EventReplyBox({
    super.key,
    required this.api,
    required this.event,
    required this.onAnswer,
  });

  final GenealogyApiService api;
  final FamilyDateItem event;

  /// Sends the answer; true once the server has it.
  final Future<bool> Function(FamilyDateItem, String) onAnswer;

  @override
  State<EventReplyBox> createState() => _EventReplyBoxState();
}

class _EventReplyBoxState extends State<EventReplyBox> {
  String? _sent;
  QueuedEventRsvp? _queued;
  bool _busy = false, _changing = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _syncQueued();
  }

  Future<void> _syncQueued() async {
    final q = await widget.api.eventRsvpOutbox.forEvent(widget.event.id);
    if (mounted) setState(() => _queued = q);
  }

  Future<void> _answer(String response) async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    // The event as it is on screen now: the server refuses an older one.
    final saved = await widget.onAnswer(widget.event, response);
    final queued = await widget.api.eventRsvpOutbox.forEvent(widget.event.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _queued = queued;
      _failed = !saved && queued?.isPending != true;
      if (saved || queued?.isPending == true) {
        _sent = response;
        _changing = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final known = widget.event.myRsvp;
    final answer = _sent ?? (known == 'INVITED' ? null : known);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
      if (answer != null && !_changing)
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                  switch (answer) {
                    'GOING' => copy(
                        ne: 'तपाईंको जवाफ: जानेछु',
                        en: 'Your reply: Going'),
                    'MAYBE' => copy(
                        ne: 'तपाईंको जवाफ: सायद',
                        en: 'Your reply: Maybe'),
                    _ => copy(
                        ne: 'तपाईंको जवाफ: जान सक्दिन',
                        en: 'Your reply: Can’t go'),
                  },
                  key: ValueKey('home-reply-sent-${widget.event.id}'),
                  style: theme.textTheme.titleSmall),
            ),
            TextButton(
              key: ValueKey('home-reply-change-${widget.event.id}'),
              onPressed: () => setState(() => _changing = true),
              child: Text(copy(ne: 'बदल्नुहोस्', en: 'Change')),
            ),
          ],
        )
      else
        EventReplyButtons(
          keyPrefix: 'home-rsvp-${widget.event.id}',
          compact: true,
          red: true,
          selected: answer,
          onSelected: _busy ? null : _answer,
        ),
      if (_queued?.isPending == true)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
              copy(ne: 'पठाइनेछ', en: 'Will be sent'),
              key: ValueKey('home-rsvp-queued-${widget.event.id}'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: context.colors.marigoldInk,
                fontWeight: FontWeight.w600,
              )),
        )
      else if (_queued?.needsConfirm == true)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
              copy(
                  ne: 'यो कार्यक्रम फेरियो। एक पटक हेरेर फेरि जवाफ दिनुहोस्।',
                  en: 'This event changed. Look again, then reply.'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: context.colors.accent)),
        )
      else if (_failed)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
              copy(
                  ne: 'जवाफ सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
                  en: 'Your reply was not saved. Please try again.'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: context.colors.accent)),
        ),
      ],
    );
  }
}

/// Bottom sheet listing all waiting items when more than 2 need a reply.
class HomeAllNeedsReplySheet extends StatelessWidget {
  const HomeAllNeedsReplySheet({
    super.key,
    required this.items,
    required this.onTapItem,
    required this.api,
    required this.onAnswered,
    required this.onAnswerEvent,
  });

  final GenealogyApiService api;
  final VoidCallback onAnswered;
  final Future<bool> Function(FamilyDateItem, String) onAnswerEvent;
  final List<NeedsReplyItem> items;
  final ValueChanged<NeedsReplyItem> onTapItem;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              copy(ne: 'तपाईंको जवाफ चाहिएको', en: 'Needs your reply'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) => items[index].joinReply != null
                    ? JoinReplyCard(
                        api: api,
                        reply: items[index].joinReply!,
                        onAnswered: () {
                          Navigator.pop(context);
                          onAnswered();
                        })
                    : _NeedsReplyRow(
                        key: ValueKey('sheet-reply-${items[index].keyId}'),
                        api: api,
                        item: items[index],
                        onTap: () {
                          Navigator.pop(context);
                          onTapItem(items[index]);
                        },
                        onAnswer: onAnswerEvent,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Writing box at the top of "Family news", clearly stating who will see posts.
class HomeComposerBar extends StatelessWidget {
  const HomeComposerBar({
    super.key,
    required this.authorName,
    required this.onCompose,
    required this.api,
    this.personId,
    this.photoVersion,
  });

  final String authorName;
  final VoidCallback onCompose;
  final GenealogyApiService api;
  final String? personId;
  final String? photoVersion;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Material(
          key: const ValueKey('home-composer'),
          color: context.colors.stone,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            onTap: onCompose,
            borderRadius: BorderRadius.circular(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 54),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    PersonAvatar(
                      api: api,
                      personId: personId ?? '',
                      photoVersion: personId == null ? null : photoVersion,
                      name: authorName.isEmpty
                          ? copy(ne: 'म', en: 'Me')
                          : authorName,
                      size: 36,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        copy(
                          ne: 'परिवारसँग साझा गर्नुहोस्',
                          en: 'Share with your family',
                        ),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: context.colors.muted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppIcon(
                      AppGlyph.photo,
                      size: 22,
                      color: context.colors.accent,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 14),
          child: NewPostAudienceLine(
            key: const ValueKey('home-composer-audience'),
            api: api,
          ),
        ),
      ],
    );
  }
}

/// "Sita joined", with one step: say hello.
class HomeNewlyJoinedCard extends StatelessWidget {
  const HomeNewlyJoinedCard({
    super.key,
    required this.api,
    required this.relative,
    required this.onGreet,
    required this.onClose,
  });

  final GenealogyApiService api;
  final NewlyJoinedRelative relative;
  final VoidCallback onGreet;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final name = relative.name(context.usesNepali);
    return SoftCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 4, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: PersonAvatar(
                    api: api,
                    personId: relative.personId,
                    photoVersion: relative.photoVersion,
                    name: name,
                    size: 44,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          copy(ne: '$name जोडिनुभयो', en: '$name joined'),
                          style: theme.titleMedium,
                        ),
                        Text(
                          copy(
                            ne: 'उहाँ अब एपमा हुनुहुन्छ',
                            en: 'They are in the app now',
                          ),
                          style: theme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('home-joined-close'),
                  tooltip: copy(ne: 'बन्द गर्नुहोस्', en: 'Close'),
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: onClose,
                  icon: AppIcon(AppGlyph.close,
                      size: 20, color: context.colors.muted),
                ),
              ],
            ),
            if (relative.canMessage)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 10, end: 10),
                child: OutlinedButton(
                  key: const ValueKey('home-joined-greet'),
                  onPressed: onGreet,
                  child: Text(copy(ne: 'नमस्ते भन्नुहोस्', en: 'Say namaste')),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Day heading inside the Home feed.
class HomeDayHeading extends StatelessWidget {
  const HomeDayHeading({
    super.key,
    required this.bucket,
    required this.nepalDateYmd,
  });

  final HomeDayBucket bucket;
  final String nepalDateYmd;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final label = switch (bucket) {
      HomeDayBucket.today => copy(ne: 'आज', en: 'Today'),
      HomeDayBucket.yesterday => copy(ne: 'हिजो', en: 'Yesterday'),
      HomeDayBucket.thisWeek => copy(ne: 'यो हप्ता', en: 'This week'),
      HomeDayBucket.older => friendlyDateOnly(
            nepalDateYmd,
            nepali: context.usesNepali,
            includeYear: true,
          ) ??
          nepalDateYmd,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: context.colors.muted,
              ),
        ),
      ),
    );
  }
}

/// The post as Community draws it, inside Home's own margin.
class HomePostCard extends StatelessWidget {
  const HomePostCard({
    super.key,
    required this.api,
    required this.post,
    required this.busy,
    required this.onLike,
    required this.onComments,
    this.now,
  });

  final GenealogyApiService api;
  final Map<String, dynamic> post;
  final bool busy;
  final VoidCallback onLike;
  final VoidCallback onComments;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    return CommunityPostCard(
      api: api,
      post: post,
      busy: busy,
      showReels: false,
      edge: 0,
      onLike: onLike,
      onComments: onComments,
      onPlayReel: () {},
      now: now,
    );
  }
}

/// New unanswered event inside the feed, answered in place with
/// Going / Maybe / Can't go.
class HomeNewEventCard extends StatelessWidget {
  const HomeNewEventCard({
    super.key,
    required this.item,
    required this.busy,
    required this.onOpen,
    required this.onRsvp,
  });

  final FamilyDateItem item;
  final bool busy;
  final VoidCallback onOpen;
  final ValueChanged<String> onRsvp;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final venue = item.venue;
    final dateLine = item.formattedDate(context, besideTile: true);
    final subtitle = venue != null
        ? '${copy(ne: 'नयाँ कार्यक्रम', en: 'New event')} · $dateLine · $venue'
        : '${copy(ne: 'नयाँ कार्यक्रम', en: 'New event')} · $dateLine';
    final mine = item.yourTime(context);

    return SoftCard(
      key: ValueKey('feed-event-${item.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: onOpen,
              borderRadius: BorderRadius.circular(16),
              child: LayoutBuilder(
                builder: (context, box) {
                  final tile = eventDateTile(context, item,
                      color: context.colors.field);
                  final textCol = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.displayTitle(context),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(subtitle, style: theme.textTheme.bodySmall),
                      if (mine != null)
                        Text(mine, style: theme.textTheme.bodySmall),
                    ],
                  );
                  final narrow =
                      box.maxWidth / MediaQuery.textScalerOf(context).scale(1) <
                          210;
                  if (narrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        tile,
                        const SizedBox(height: 8),
                        textCol,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      tile,
                      const SizedBox(width: 12),
                      Expanded(child: textCol),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: ValueKey('feed-rsvp-going-${item.id}'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: context.colors.raised,
                    foregroundColor: context.colors.text,
                    side: BorderSide.none,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                  ),
                  onPressed: busy ? null : () => onRsvp('GOING'),
                  icon: const AppIcon(AppGlyph.check, size: 16),
                  label: Text(copy(ne: 'जानेछु', en: 'Going')),
                ),
                OutlinedButton(
                  key: ValueKey('feed-rsvp-maybe-${item.id}'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: context.colors.raised,
                    foregroundColor: context.colors.text,
                    side: BorderSide.none,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                  ),
                  onPressed: busy ? null : () => onRsvp('MAYBE'),
                  child: Text(copy(ne: 'सायद', en: 'Maybe')),
                ),
                OutlinedButton(
                  key: ValueKey('feed-rsvp-declined-${item.id}'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: context.colors.raised,
                    foregroundColor: context.colors.text,
                    side: BorderSide.none,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                  ),
                  onPressed: busy ? null : () => onRsvp('DECLINED'),
                  child: Text(copy(ne: 'जान सक्दिन', en: "Can't go")),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One family notice or a joined count of notices from the same day.
class HomeNoticeCard extends StatelessWidget {
  const HomeNoticeCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.colors.softPeach,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: AppIcon(
                  AppGlyph.bell,
                  size: 22,
                  color: context.colors.accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(subtitle, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              AppIcon(AppGlyph.next, color: context.colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Your confirmed parent/child link(s), with "See in tree".
class HomeConfirmedLinkCard extends StatelessWidget {
  const HomeConfirmedLinkCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.avatarName,
    required this.onSeeInTree,
  });

  final String title;
  final String subtitle;
  final String avatarName;
  final VoidCallback onSeeInTree;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return SoftCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onSeeInTree,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HeritageAvatar(name: avatarName, size: 42),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleMedium),
                        Text(subtitle, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
              OutlinedButton(
                onPressed: onSeeInTree,
                child: Text(copy(ne: 'वृक्षमा हेर्नुहोस्', en: 'See in tree')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One tree gap prompt per week: "Who were <name>'s parents?" + Add + Not now.
class HomeTreeGapCard extends StatelessWidget {
  const HomeTreeGapCard({
    super.key,
    required this.gap,
    required this.onAdd,
    required this.onNotNow,
  });

  final TreeGapPrompt gap;
  final VoidCallback onAdd;
  final VoidCallback onNotNow;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final name = gap.displayName(nepali: context.usesNepali);
    return SoftCard(
      key: ValueKey('feed-tree-gap-${gap.gapId}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: context.colors.marigoldSoft,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: AppIcon(
                    AppGlyph.tree,
                    size: 22,
                    color: context.colors.marigoldInk,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        copy(
                          ne: '$name का आमाबुबा को हुनुहुन्थ्यो?',
                          en: 'Who were $name’s parents?',
                        ),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        copy(
                          ne: 'वंशावलीमा अझै राखिएको छैन',
                          en: 'They are not in the tree yet',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  key: ValueKey('feed-tree-gap-add-${gap.gapId}'),
                  onPressed: onAdd,
                  child: Text(copy(ne: 'थप्नुहोस्', en: 'Add')),
                ),
                TextButton(
                  key: ValueKey('feed-tree-gap-dismiss-${gap.gapId}'),
                  onPressed: onNotNow,
                  child: Text(copy(ne: 'अहिले होइन', en: 'Not now')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Culture story card shown only when at least one published story exists.
class HomeCultureCard extends StatelessWidget {
  const HomeCultureCard({
    super.key,
    required this.article,
    required this.onRead,
    this.api,
  });

  /// Loads the article's small picture; without it the card has words only.
  final GenealogyApiService? api;
  final CultureArticle article;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final usesNepali = context.usesNepali;
    final minutes = article.readMinutes(nepali: usesNepali);
    final minLabel = usesNepali
        ? '${friendlyNumber(minutes, nepali: true)} मिनेट पढाइ'
        : '$minutes minute read';
    return SoftCard(
      key: ValueKey('feed-culture-${article.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onRead,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      copy(ne: 'संस्कृति', en: 'Culture'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.colors.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      article.title(nepali: usesNepali),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$minLabel · ${copy(ne: 'कथा पढ्नुहोस्', en: 'Read story')}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (ArticleThumbnail.of(api, article, size: 74)
                  case final picture?) ...[
                const SizedBox(width: 14),
                picture,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Reader modal sheet for a single culture article, with its sources one tap away.
class HomeCultureArticleSheet extends StatelessWidget {
  const HomeCultureArticleSheet({
    super.key,
    required this.article,
    required this.api,
    this.onSeeAllCulture,
  });

  final CultureArticle article;
  final GenealogyApiService api;

  /// Null where the reader already comes from the list of all articles.
  final VoidCallback? onSeeAllCulture;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final usesNepali = context.usesNepali;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // As wide as the page, also for a very short article.
            const SizedBox(width: double.infinity),
            if (article.hasPicture) ArticlePicture(api: api, article: article),
            Text(
              copy(ne: 'संस्कृति', en: 'Culture'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: context.colors.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              article.title(nepali: usesNepali),
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            SelectableText(
              article.content(nepali: usesNepali),
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 14),
            ArticleSources(provenance: article.provenance),
            if (onSeeAllCulture case final seeAll?) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () {
                  Navigator.pop(context);
                  seeAll();
                },
                child:
                    Text(copy(ne: 'सबै लेख हेर्नुहोस्', en: 'See all stories')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Warm marigold "Ask an elder" card. Shown only when an [ElderQuestionSource]
/// returns a question.
class HomeElderQuestionCard extends StatelessWidget {
  const HomeElderQuestionCard({
    super.key,
    required this.questionId,
    required this.questionEn,
    required this.questionNe,
    required this.onAsk,
    this.personName,
    this.unlinked = false,
    this.story = false,
    this.onSomeoneElse,
    this.atHome = false,
    this.onInvite,
  });

  final String questionId;
  final String questionEn;
  final String questionNe;
  final String? personName;
  final bool unlinked;
  final VoidCallback? onAsk;

  /// The reader is the eldest: the card asks them to tell, not to ask.
  final bool story;
  final VoidCallback? onSomeoneElse;

  /// Nobody older can be messaged: ask them at home, and invite them.
  final bool atHome;
  final VoidCallback? onInvite;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final question = copy(ne: questionNe, en: questionEn);
    final targetName = personName?.trim();
    final buttonLabel = story
        ? copy(ne: 'कथा सुनाउनुहोस्', en: 'Tell a story')
        : targetName != null && targetName.isNotEmpty
            ? copy(ne: '$targetName सँग सोध्नुहोस्', en: 'Ask $targetName')
            : copy(ne: 'परिवारका जेष्ठसँग सोध्नुहोस्', en: 'Ask an elder');
    return Container(
      key: ValueKey('feed-elder-question-$questionId'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: context.colors.marigoldSoft,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            unlinked || atHome
                ? copy(ne: 'आज घरमा सोध्नुहोस्', en: 'Ask at home tonight')
                : story
                    ? copy(ne: 'कथा सुनाउनुहोस्', en: 'Tell a story')
                    : copy(ne: 'जेष्ठलाई सोध्नुहोस्', en: 'Ask an elder'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.colors.marigoldInk,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '“$question”',
            style: theme.textTheme.titleLarge?.copyWith(
              color: context.colors.text,
            ),
          ),
          if (unlinked || atHome) ...[
            const SizedBox(height: 6),
            Text(
              copy(
                ne: 'उत्तर टिपेर राख्नुहोस्। परिवारसँग जोडिएपछि साझा गर्न सक्नुहुन्छ।',
                en: 'Write the answer down. You can share it here once family joins.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: context.colors.marigoldInk,
              ),
            ),
          ] else if (onAsk != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  key: ValueKey('elder-ask-$questionId'),
                  style: TextButton.styleFrom(
                    backgroundColor: context.colors.surface,
                    foregroundColor: context.colors.text,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: onAsk,
                  icon: AppIcon(AppGlyph.chat,
                      size: 18, color: context.colors.text),
                  label: Text(buttonLabel),
                ),
                if (onSomeoneElse != null)
                  TextButton(
                    key: const ValueKey('elder-someone-else'),
                    style: TextButton.styleFrom(
                      foregroundColor: context.colors.muted,
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: onSomeoneElse,
                    child: Text(copy(ne: 'अरू कोही', en: 'Someone else')),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Footer at the end of this week's feed with "See older news".
class HomeFeedFooter extends StatelessWidget {
  const HomeFeedFooter({
    super.key,
    required this.hasOlder,
    required this.showingOlder,
    required this.loadingOlder,
    required this.onSeeOlder,
  });

  final bool hasOlder;
  final bool showingOlder;
  final bool loadingOlder;
  final VoidCallback onSeeOlder;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('home-feed-footer'),
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
      child: Column(
        children: [
          Text(
            copy(
              ne: 'यो हप्ताको समाचार हेरिसक्नुभयो',
              en: 'You have seen this week’s news',
            ),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          if (hasOlder || !showingOlder) ...[
            const SizedBox(height: 8),
            if (loadingOlder)
              const Padding(
                padding: EdgeInsets.all(8),
                child: CircularProgressIndicator(),
              )
            else if (hasOlder)
              TextButton(
                key: const ValueKey('home-see-older-news'),
                onPressed: onSeeOlder,
                child: Text(
                  copy(ne: 'पुरानो समाचार हेर्नुहोस्', en: 'See older news'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Brand-new / unlinked member view (no family posts requested or shown).
class HomeUnlinkedSection extends StatelessWidget {
  const HomeUnlinkedSection({
    super.key,
    required this.personName,
    required this.hasAvatar,
    required this.pending,
    required this.needsCorrection,
    this.api,
    required this.cultureArticles,
    required this.onFindFamily,
    required this.onAddPhoto,
    required this.onViewVerification,
    required this.onReadArticle,
    this.onTurnOnAlerts,
    this.alertsBusy = false,
    this.alertsOn = false,
    this.onRefresh,
    this.elderQuestion,
    this.onViewSentRequest,
    this.waitingFor,
    this.onStopWaiting,
    this.onDeclinedSeen,
    this.onExpiredSeen,
    this.newcomer,
  });

  /// What was asked and what there is to do meanwhile (`NewcomerHome`).
  final Widget? newcomer;

  /// The relative who was asked whether an opened invitation is right.
  final String? waitingFor;
  final VoidCallback? onStopWaiting;

  /// Set when that relative said no and the member has not closed the note.
  final VoidCallback? onDeclinedSeen;

  /// Set when they did not answer before the invitation ran out.
  final VoidCallback? onExpiredSeen;

  /// Set while a request to a relative is waiting for their answer.
  final VoidCallback? onViewSentRequest;

  final String personName;
  final bool hasAvatar;
  final bool pending;
  final bool needsCorrection;
  final List<CultureArticle> cultureArticles;
  final GenealogyApiService? api;
  final VoidCallback? onFindFamily;
  final VoidCallback onAddPhoto;
  final VoidCallback? onViewVerification;
  final ValueChanged<CultureArticle> onReadArticle;
  final VoidCallback? onTurnOnAlerts;
  final bool alertsBusy;
  final bool alertsOn;
  final VoidCallback? onRefresh;
  final ElderQuestion? elderQuestion;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final invited = waitingFor != null;
    final sent = !invited && !pending && onViewSentRequest != null;
    // One next step at a time: finding yourself comes first. While someone
    // else has to answer, there is one small thing to do meanwhile.
    final showWaitActions = (invited || pending || sent) &&
        (!hasAvatar || (onTurnOnAlerts != null && !alertsOn));
    final headline = invited
        ? copy(ne: 'हामीले $waitingForलाई सोध्यौं', en: 'We asked $waitingFor')
        : sent
        ? copy(
            ne: 'आफन्तको पुष्टि पर्खिँदै',
            en: 'Waiting for your relative to confirm')
        : pending
        ? (needsCorrection
            ? copy(
                ne: 'समीक्षकले थप जानकारी माग्नुभएको छ',
                en: 'Your reviewer asked for more information',
              )
            : copy(
                ne: 'तपाईंको परिवार जोड्ने अनुरोध समीक्षामा छ',
                en: 'Your request to join is under review',
              ))
        : copy(
            ne: 'वंशावलीमा आफूलाई खोज्नुहोस्',
            en: 'Find yourself in the family tree',
          );
    final body = invited
        ? copy(
            ne: 'उहाँले हो भनेपछि तपाईंको परिवार यहाँ खुल्छ।',
            en: 'Once they say yes, your family opens here.')
        : sent
        ? copy(
            ne: 'उहाँले पुष्टि गरेपछि आफन्त र पारिवारिक समाचार यहाँ देखिनेछन्।',
            en: 'Once they confirm, your relatives and family news will show here.')
        : pending
        ? copy(
            ne: 'समीक्षा सकिएपछि आफन्त र पारिवारिक समाचार यहाँ देखिनेछन्।',
            en: 'Once reviewed, your relatives and family news will show here.',
          )
        : copy(
            ne: 'त्यसपछि आफन्त, जन्मदिन र पारिवारिक समाचार यहाँ देखिनेछन्।',
            en: 'Then your relatives, their birthdays and their news will show here.',
          );
    final buttonLabel = sent
        ? copy(ne: 'अनुरोध हेर्नुहोस्', en: 'View request')
        : pending
        ? copy(ne: 'मेरो अनुरोध हेर्नुहोस्', en: 'Check my request')
        : copy(ne: 'परिवार खोज्नुहोस्', en: 'Find my family');
    final buttonAction = invited
        ? null
        : sent
        ? onViewSentRequest
        : pending
            ? onViewVerification
            : onFindFamily;

    return Column(
      key: const ValueKey('home-unlinked-view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onDeclinedSeen ?? onExpiredSeen case final seen?)
          Card(
            key: Key(onDeclinedSeen != null
                ? 'home-join-declined'
                : 'home-join-expired'),
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      onDeclinedSeen == null
                          ? copy(
                              ne: 'आफन्तले समयमै जवाफ दिनुभएन, त्यसैले निम्तोको म्याद सकियो। उहाँलाई फोन गरेर नयाँ निम्तो माग्नुहोस्।',
                              en: 'Your relative did not answer in time, so the invitation ran out. Call them and ask for a new one.')
                          : copy(
                          ne: 'निम्तोबाट जोडिन मिलेन। यो गल्ती जस्तो लागे आफन्तलाई फोन गर्नुहोस् र नयाँ निम्तो माग्नुहोस्।',
                          en: 'The invitation could not be confirmed. If that seems wrong, call your relative and ask for a new one.'),
                      style: theme.textTheme.bodyLarge),
                  TextButton(
                      onPressed: seen,
                      child: Text(copy(ne: 'ठीक छ', en: 'OK'))),
                ],
              ),
            ),
          ),
        Container(
          key: const ValueKey('home-guidance'),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: context.colors.stone,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(headline, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(body, style: theme.textTheme.bodyMedium),
              if (buttonAction != null) ...[
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: buttonAction,
                  child: Text(buttonLabel),
                ),
              ],
              if ((invited || pending || sent) && onRefresh != null) ...[
                const SizedBox(height: 6),
                TextButton(
                  onPressed: onRefresh,
                  child: Text(copy(
                    ne: 'फेरि हेर्नुहोस्',
                    en: 'Check again',
                  )),
                ),
              ],
              if (invited && onStopWaiting != null)
                TextButton(
                  key: const Key('home-stop-waiting'),
                  onPressed: onStopWaiting,
                  child: Text(copy(
                      ne: 'गल्ती भयो, नसोध्नुहोस्',
                      en: 'That was a mistake, do not ask')),
                ),
            ],
          ),
        ),
        if (newcomer case final panel?) panel,
        if (showWaitActions) ...[
          const SizedBox(height: 20),
          HomeSectionTitle(
            copy(ne: 'त्यसबेलासम्म', en: 'While you wait'),
          ),
          const SizedBox(height: 8),
          if (!hasAvatar)
            _UnlinkedActionCard(
              leading: HeritageAvatar(
                name: personName.isEmpty
                    ? copy(ne: 'म', en: 'Me')
                    : personName,
                size: 42,
              ),
              title: copy(ne: 'आफ्नो फोटो थप्नुहोस्', en: 'Add your photo'),
              subtitle: copy(
                ne: 'आफन्तले सजिलै चिन्नेछन्',
                en: 'So relatives know it is you',
              ),
              buttonLabel: copy(ne: 'थप्नुहोस्', en: 'Add'),
              onPressed: onAddPhoto,
            ),
          if (onTurnOnAlerts != null && !alertsOn)
            _UnlinkedActionCard(
              key: const Key('waiting-turn-on-alerts'),
              leading: Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.colors.softPeach,
                  borderRadius: BorderRadius.circular(21),
                ),
                child: AppIcon(
                  AppGlyph.bell,
                  size: 20,
                  color: context.colors.accent,
                ),
              ),
              title: copy(ne: 'सूचना खोल्नुहोस्', en: 'Turn on alerts'),
              subtitle: copy(
                ne: 'परिवारको जवाफ आउँदा थाहा पाउनुहोस्',
                en: 'Know when family replies',
              ),
              buttonLabel: alertsBusy
                  ? copy(ne: 'खोल्दैछ…', en: 'Turning on…')
                  : copy(ne: 'खोल्नुहोस्', en: 'Turn on'),
              onPressed: alertsBusy ? null : onTurnOnAlerts!,
            ),
        ],
        if (cultureArticles.isNotEmpty || elderQuestion != null) ...[
          const SizedBox(height: 20),
          HomeSectionTitle(
            copy(ne: 'कथा र संस्कृति', en: 'Stories and culture'),
          ),
          const SizedBox(height: 8),
          if (cultureArticles.isNotEmpty)
            HomeCultureCard(
              api: api,
              article: cultureArticles.first,
              onRead: () => onReadArticle(cultureArticles.first),
            ),
          if (elderQuestion != null)
            HomeElderQuestionCard(
              questionId: elderQuestion!.id,
              questionEn: elderQuestion!.questionEn,
              questionNe: elderQuestion!.questionNe,
              unlinked: true,
              onAsk: null,
            ),
          for (final article in cultureArticles.skip(1).take(2))
            HomeCultureCard(
              api: api,
              article: article,
              onRead: () => onReadArticle(article),
            ),
        ],
      ],
    );
  }
}

/// The one next thing for a member in the tree to do. Gone once done.
class HomeNextStep extends StatelessWidget {
  const HomeNextStep.photo(
      {super.key,
      required this.name,
      required this.onPressed,
      required this.onLater})
      : photo = true,
        invite = false;
  const HomeNextStep.parents(
      {super.key, required this.onPressed, required this.onLater})
      : photo = false,
        invite = false,
        name = '';
  const HomeNextStep.invite(
      {super.key,
      required this.name,
      required this.onPressed,
      required this.onLater})
      : photo = false,
        invite = true;

  final bool photo, invite;
  final String name;
  final VoidCallback onPressed, onLater;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return _UnlinkedActionCard(
      key: Key(photo
          ? 'home-next-photo'
          : invite
              ? 'home-next-invite'
              : 'home-next-parents'),
      leading: photo
          ? HeritageAvatar(
              name: name.isEmpty ? copy(ne: 'म', en: 'Me') : name, size: 42)
          : AppIcon(AppGlyph.family, size: 36, color: context.colors.accent),
      title: photo
          ? copy(ne: 'आफ्नो फोटो थप्नुहोस्', en: 'Add your photo')
          : invite
              ? copy(ne: '$nameलाई बोलाउनुहोस्', en: 'Invite $name')
              : copy(ne: 'आफ्ना आमाबुबा थप्नुहोस्', en: 'Add your parents'),
      subtitle: photo
          ? copy(
              ne: 'आफन्तले सजिलै चिन्नेछन्',
              en: 'So relatives know it is you')
          : invite
              ? copy(
                  ne: 'उहाँ अझै एपमा हुनुहुन्न',
                  en: 'They are not in the app yet')
              : copy(
              ne: 'तपाईंको परिवार वृक्ष यहीँबाट सुरु हुन्छ',
              en: 'Your family tree grows from here'),
      buttonLabel: invite
          ? copy(ne: 'निम्तो', en: 'Invite')
          : copy(ne: 'थप्नुहोस्', en: 'Add'),
      onPressed: onPressed,
      secondaryKey: const Key('home-next-later'),
      secondaryLabel: copy(ne: 'अहिले होइन', en: 'Not now'),
      onSecondary: onLater,
    );
  }
}

class _UnlinkedActionCard extends StatelessWidget {
  const _UnlinkedActionCard({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.buttonLabel,
    required this.onPressed,
    this.secondaryKey,
    this.secondaryLabel,
    this.onSecondary,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final String buttonLabel;
  final VoidCallback? onPressed;
  final Key? secondaryKey;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: LayoutBuilder(
          builder: (context, box) {
            final narrow =
                box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 230;
            final button = OutlinedButton(
              onPressed: onPressed,
              child: Text(buttonLabel),
            );
            final secondaryButton =
                secondaryLabel != null && onSecondary != null
                    ? TextButton(
                        key: secondaryKey,
                        style: TextButton.styleFrom(
                          foregroundColor: context.colors.muted,
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        onPressed: onSecondary,
                        child: Text(secondaryLabel!),
                      )
                    : null;
            final text = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                Text(subtitle, style: theme.textTheme.bodySmall),
              ],
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  leading,
                  const SizedBox(height: 8),
                  text,
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      button,
                      if (secondaryButton != null) secondaryButton,
                    ],
                  ),
                ],
              );
            }
            if (secondaryButton != null) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      leading,
                      const SizedBox(width: 12),
                      Expanded(child: text),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      secondaryButton,
                      button,
                    ],
                  ),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                leading,
                const SizedBox(width: 12),
                Expanded(child: text),
                const SizedBox(width: 10),
                button,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Helper formatting digits in Nepali or English without extra imports.
String friendlyNumber(int value, {required bool nepali}) {
  final text = value.toString();
  if (!nepali) return text;
  return text.replaceAllMapped(
    RegExp('[0-9]'),
    (m) => '०१२३४५६७८९'[int.parse(m[0]!)],
  );
}

/// Slim admin-only summary row at the top of Home when requests are waiting.
class HomeToReviewCard extends StatelessWidget {
  const HomeToReviewCard({
    super.key,
    required this.items,
    required this.onTap,
  });

  final List<ReviewItem> items;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final copy = context.launchText;
    final ne = context.usesNepali;
    final theme = Theme.of(context);
    final colors = context.colors;
    final total = items.length;
    final claims = items.where((item) => item.isClaim).length;
    final changes = total - claims;
    final parts = <String>[
      if (claims > 0)
        copy(
          ne: '${friendlyNumber(claims, nepali: true)} जोडिने अनुरोध',
          en: claims == 1 ? '1 join request' : '$claims join requests',
        ),
      if (changes > 0)
        copy(
          ne: '${friendlyNumber(changes, nepali: true)} नयाँ आफन्त वा सुधार',
          en: changes == 1 ? '1 relative update' : '$changes relative updates',
        ),
    ];
    return SoftCard(
      key: const ValueKey('home-to-review'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.marigoldSoft,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: AppIcon(
                    AppGlyph.shield,
                    size: 20,
                    color: colors.marigoldInk,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        copy(
                          ne: '${friendlyNumber(total, nepali: true)} हेर्न बाँकी',
                          en: '$total to review',
                        ),
                        style: theme.textTheme.titleMedium,
                      ),
                      if (parts.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Text(
                          parts.join(' · '),
                          maxLines: ne ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AppIcon(AppGlyph.next, size: 18, color: colors.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact second event or birthday strip shown under the hero card in
/// "Coming up". Events needing a reply show Going / Maybe / Can't go inline.
class HomeComingUpStrip extends StatelessWidget {
  const HomeComingUpStrip({
    super.key,
    required this.api,
    required this.item,
    required this.asksReply,
    required this.onOpen,
    required this.onAnswer,
  });

  final GenealogyApiService api;
  final FamilyDateItem item;
  final bool asksReply;
  final VoidCallback onOpen;
  final Future<bool> Function(FamilyDateItem, String) onAnswer;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final title = item.displayTitle(context);
    final dateText = item.formattedDate(context, besideTile: true);
    final venue = item.venue;
    final mine = item.yourTime(context);
    final subtitle = [
      if (item.isBirthday)
        '${item.relativeDayLabel(context)} · ${copy(ne: 'जन्मदिन', en: 'Birthday')}'
      else if (venue != null)
        '$dateText · $venue'
      else
        dateText,
      if (mine != null) mine,
    ].join('\n');

    return SoftCard(
      key: ValueKey('home-coming-up-strip-${item.id}'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, box) {
                  final tile = eventDateTile(context, item, color: colors.field);
                  final words = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(subtitle, style: theme.textTheme.bodySmall),
                    ],
                  );
                  final viewBtn = asksReply
                      ? null
                      : TextButton(
                          key: ValueKey('home-strip-view-${item.id}'),
                          style: TextButton.styleFrom(
                            backgroundColor: colors.field,
                            foregroundColor: colors.text,
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: onOpen,
                          child: Text(copy(ne: 'हेर्नुहोस्', en: 'View')),
                        );
                  final narrow =
                      box.maxWidth / MediaQuery.textScalerOf(context).scale(1) <
                          230;
                  if (narrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        tile,
                        const SizedBox(height: 8),
                        words,
                        if (viewBtn != null) ...[
                          const SizedBox(height: 10),
                          viewBtn,
                        ],
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      tile,
                      const SizedBox(width: 12),
                      Expanded(child: words),
                      if (viewBtn != null) ...[
                        const SizedBox(width: 10),
                        viewBtn,
                      ],
                    ],
                  );
                },
              ),
              if (asksReply) ...[
                const SizedBox(height: 10),
                EventReplyBox(
                  key: ValueKey('home-strip-reply-${item.id}'),
                  api: api,
                  event: item,
                  onAnswer: onAnswer,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Combined "Grow your tree" card of the day: optional invite row (soft peach
/// Invite button) + optional tree gap / next step row (dark Add, muted Not now).
class HomeGrowTreeCard extends StatelessWidget {
  const HomeGrowTreeCard({
    super.key,
    this.inviteName,
    this.onInvite,
    this.onInviteNotNow,
    this.stepTitle,
    this.stepSubtitle,
    this.stepGlyph = AppGlyph.tree,
    this.onAdd,
    this.onNotNow,
    this.addLabel,
  });

  final String? inviteName;
  final VoidCallback? onInvite;
  final VoidCallback? onInviteNotNow;
  final String? stepTitle;
  final String? stepSubtitle;
  final AppGlyph stepGlyph;
  final VoidCallback? onAdd;
  final VoidCallback? onNotNow;
  final String? addLabel;

  @override
  Widget build(BuildContext context) {
    final hasInvite = inviteName != null && onInvite != null;
    final hasStep = stepTitle != null && onAdd != null;
    if (!hasInvite && !hasStep) return const SizedBox.shrink();
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;

    return Column(
      key: const ValueKey('home-card-of-day-grow'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionTitle(
          copy(ne: 'वंशवृक्ष पूरा गर्नुहोस्', en: 'Grow your tree'),
        ),
        const SizedBox(height: 8),
        SoftCard(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasInvite)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final narrow = box.maxWidth /
                              MediaQuery.textScalerOf(context).scale(1) <
                          230;
                      final icon = Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colors.softPeach,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: AppIcon(
                          AppGlyph.addPerson,
                          size: 20,
                          color: colors.accent,
                        ),
                      );
                      final text = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            copy(
                              ne: '$inviteNameलाई बोलाउनुहोस्',
                              en: 'Invite $inviteName',
                            ),
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 1),
                          Text(
                            copy(
                              ne: 'उहाँ अझै एपमा हुनुहुन्न',
                              en: 'Not in the app yet',
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      );
                      final inviteBtn = TextButton(
                        key: const ValueKey('home-grow-invite'),
                        style: TextButton.styleFrom(
                          backgroundColor: colors.softPeach,
                          foregroundColor: colors.accent,
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: const StadiumBorder(),
                        ),
                        onPressed: onInvite,
                        child: Text(copy(ne: 'निम्तो', en: 'Invite')),
                      );
                      final inviteLaterBtn = !hasStep && onInviteNotNow != null
                          ? TextButton(
                              key: const ValueKey('home-grow-invite-not-now'),
                              style: TextButton.styleFrom(
                                foregroundColor: colors.muted,
                                minimumSize: const Size(48, 48),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                              ),
                              onPressed: onInviteNotNow,
                              child:
                                  Text(copy(ne: 'अहिले होइन', en: 'Not now')),
                            )
                          : null;
                      if (narrow || inviteLaterBtn != null) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                icon,
                                const SizedBox(width: 12),
                                Expanded(child: text),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                inviteBtn,
                                if (inviteLaterBtn != null) inviteLaterBtn,
                              ],
                            ),
                          ],
                        );
                      }
                      return Row(
                        children: [
                          icon,
                          const SizedBox(width: 12),
                          Expanded(child: text),
                          const SizedBox(width: 10),
                          inviteBtn,
                        ],
                      );
                    },
                  ),
                ),
              if (hasInvite && hasStep)
                Container(
                  height: 1,
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  color: AppTheme.gold.withValues(alpha: 0.28),
                ),
              if (hasStep)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colors.marigoldSoft,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: AppIcon(
                          stepGlyph,
                          size: 20,
                          color: colors.marigoldInk,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(stepTitle!, style: theme.textTheme.titleMedium),
                            if (stepSubtitle != null) ...[
                              const SizedBox(height: 1),
                              Text(stepSubtitle!,
                                  style: theme.textTheme.bodySmall),
                            ],
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 10,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                TextButton(
                                  key: const ValueKey('home-grow-add'),
                                  style: TextButton.styleFrom(
                                    backgroundColor: colors.text,
                                    foregroundColor: colors.background,
                                    minimumSize: const Size(48, 48),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 20),
                                    shape: const StadiumBorder(),
                                  ),
                                  onPressed: onAdd,
                                  child: Text(
                                    addLabel ?? copy(ne: 'थप्नुहोस्', en: 'Add'),
                                  ),
                                ),
                                if (onNotNow != null)
                                  TextButton(
                                    key: const ValueKey('home-grow-not-now'),
                                    style: TextButton.styleFrom(
                                      foregroundColor: colors.muted,
                                      minimumSize: const Size(48, 48),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12),
                                    ),
                                    onPressed: onNotNow,
                                    child: Text(
                                      copy(ne: 'अहिले होइन', en: 'Not now'),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
