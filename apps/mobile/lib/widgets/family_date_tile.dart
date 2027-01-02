import 'package:flutter/material.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/family_dates.dart';
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';
import '../services/genealogy_api_service.dart';
import 'birthday_wishes.dart';
import 'look/look_parts.dart';
import 'look/page_action_button.dart';
import 'person_avatar.dart';

/// The tile beside an event: the Nepali day, or the Western one where the
/// calendar table does not reach.
DateTile eventDateTile(BuildContext context, FamilyDateItem item,
    {Color? color}) {
  final bs = item.bsDay;
  if (bs != null) {
    return DateTile(
        day: context.bsNumber(bs.day),
        month: context.bsMonthName(bs.month),
        color: color);
  }
  // "24 Dec 2026" in the chosen language; only the day and month are shown.
  final parts = friendlyDate(parseIsoDateOnly(item.nepalDateYmd)!,
          nepali: context.usesNepali)
      .split(' ');
  return DateTile(day: parts[0], month: parts[1], color: color);
}

/// One birthday or event, shared by Home and the Events tab. Heights follow the
/// text, so long names and large text wrap instead of overflowing.
class FamilyDateTile extends StatelessWidget {
  const FamilyDateTile({
    super.key,
    required this.api,
    required this.item,
    required this.isCurrent,
    this.showRelativeDay = false,
    this.onOpen,
    this.showReply = false,
    this.showYear = false,
  });

  final GenealogyApiService api;
  final FamilyDateItem item;
  final bool Function() isCurrent;

  /// "Today · Fri, 25 Dec" for lists without day headings.
  final bool showRelativeDay;
  final VoidCallback? onOpen;

  /// Shows the member's own reply on an event.
  final bool showReply;

  /// For days that are not in the coming weeks.
  final bool showYear;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final date = showRelativeDay
        ? '${item.relativeDayLabel(context)} · ${item.formattedDate(context, besideTile: !item.isBirthday)}'
        : item.formattedDate(context,
            includeYear: showYear,
            // The year of an old day is read from the line, not the tile.
            besideTile: !item.isBirthday && !showYear);
    final venue = item.venue;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(item.displayTitle(context), style: theme.textTheme.titleMedium),
        if (item.programName(context.usesNepali) case final program?)
          Text(program, style: theme.textTheme.bodyMedium),
        _clear(Text(
            item.isBirthday
                ? '${copy(ne: 'जन्मदिन', en: 'Birthday')} · $date'
                : date,
            style: theme.textTheme.bodySmall)),
        if (item.yourTime(context) case final mine?)
          _clear(Text(mine, style: theme.textTheme.bodySmall)),
        if (venue != null) Text(venue, style: theme.textTheme.bodySmall),
      ],
    );
    final action = _trailing(context);
    final trailing = action == null ? null : _clear(action);
    final lead = _clear(_lead(context));
    final stackAction =
        item.isBirthday && MediaQuery.textScalerOf(context).scale(16) > 21;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: stackAction && trailing != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        lead,
                        const SizedBox(width: 14),
                        Expanded(child: words),
                      ]),
                      const SizedBox(height: 10),
                      trailing,
                    ],
                  )
                : Row(children: [
                    lead,
                    const SizedBox(width: 14),
                    Expanded(
                      // The pill or button moves under the words when it cannot fit.
                      child: SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [words, if (trailing != null) trailing],
                        ),
                      ),
                    ),
                  ]),
          ),
        ),
      ),
    );
  }

  /// A date or an answer button: the page's own button never rests on it.
  static Widget _clear(Widget child) =>
      MetaData(metaData: keepClearOfPageButton, child: child);

  /// A face for a birthday, the date for an event; both as wide.
  Widget _lead(BuildContext context) {
    if (item.isBirthday) {
      return SizedBox(
        width: 62,
        child: Center(
          child: PersonAvatar(
              api: api,
              personId: item.id,
              photoVersion: item.photoVersion,
              name: item.displayTitle(context),
              size: 48),
        ),
      );
    }
    // Red only for what is today or tomorrow.
    return eventDateTile(context, item,
        color: item.daysAway <= 1
            ? context.colors.softPeach
            : context.colors.field);
  }

  Widget? _trailing(BuildContext context) {
    final copy = context.launchText;
    if (item.isBirthday) {
      if (item.daysAway > 0) return null;
      return BirthdayAction(
          api: api,
          item: item,
          isCurrent: isCurrent,
          buttonKey: ValueKey('send-wishes-${item.id}'));
    }
    if (!showReply || item.isPrivate) return null;
    if (item.isOwnEvent(api.chatAccountId) &&
        !const {'GOING', 'MAYBE', 'DECLINED'}.contains(item.myRsvp)) {
      return SoftPill(
        copy(ne: 'तपाईंको कार्यक्रम', en: 'Your event'),
        background: context.colors.field,
        foreground: context.colors.muted,
      );
    }
    final reply = rsvpStatusLabel(context, item.myRsvp);
    final (text, background, foreground) = switch (item.myRsvp) {
      'GOING' => (reply, context.colors.softPeach, context.colors.accent),
      'MAYBE' || 'DECLINED' => (reply, context.colors.field, context.colors.muted),
      _ => (
          copy(ne: 'जवाफ दिनुहोस्', en: 'Reply'),
          context.colors.marigoldSoft,
          context.colors.marigoldInk
        ),
    };
    return Semantics(
      label: copy(ne: 'तपाईंको जवाफ: $reply', en: 'Your reply: $reply'),
      excludeSemantics: true,
      child: SoftPill(text, background: background, foreground: foreground),
    );
  }
}
