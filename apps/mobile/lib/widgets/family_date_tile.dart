import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/family_dates.dart';
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';
import 'heritage.dart';
import 'look/look_parts.dart';

/// One birthday or event, shared by Home and the Events tab. Heights follow the
/// text, so long names and large text wrap instead of overflowing.
class FamilyDateTile extends StatelessWidget {
  const FamilyDateTile({
    super.key,
    required this.item,
    this.showRelativeDay = false,
    this.onOpen,
    this.onSendWishes,
    this.showReply = false,
  });

  final FamilyDateItem item;

  /// "Today · Fri, 25 Dec" for lists without day headings.
  final bool showRelativeDay;
  final VoidCallback? onOpen;

  /// Adds a "Send wishes" button to a birthday.
  final VoidCallback? onSendWishes;

  /// Shows the member's own reply on an event.
  final bool showReply;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final date = showRelativeDay
        ? '${item.relativeDayLabel(context)} · ${item.formattedDate(context)}'
        : item.formattedDate(context);
    final venue = item.venue;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(item.displayTitle(context), style: theme.textTheme.titleMedium),
        if (item.isBirthday)
          Text(copy(ne: 'जन्मदिन', en: 'Birthday'),
              style: theme.textTheme.bodySmall),
        Text(date, style: theme.textTheme.bodySmall),
        if (venue != null) Text(venue, style: theme.textTheme.bodySmall),
      ],
    );
    final trailing = _trailing(context);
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
                        _dateTile(context),
                        const SizedBox(width: 14),
                        Expanded(child: words),
                      ]),
                      const SizedBox(height: 10),
                      trailing,
                    ],
                  )
                : Row(children: [
                    _dateTile(context),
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

  Widget _dateTile(BuildContext context) {
    final date = parseIsoDateOnly(item.nepalDateYmd)!;
    // "24 Dec 2026" in the chosen language; only the day and month are shown.
    final parts =
        friendlyDate(date, nepali: context.usesNepali).split(' ');
    return DateTile(
        day: parts[0],
        month: parts[1],
        color: item.daysAway <= 1 ? context.colors.softPeach : context.colors.marigoldSoft);
  }

  Widget? _trailing(BuildContext context) {
    final copy = context.launchText;
    if (item.isBirthday) {
      if (onSendWishes == null) {
        return ExcludeSemantics(
            child: HeritageAvatar(name: item.displayTitle(context), size: 44));
      }
      return OutlinedButton(
        key: ValueKey('send-wishes-${item.id}'),
        style: OutlinedButton.styleFrom(
            backgroundColor: context.colors.softPeach,
            foregroundColor: context.colors.accent,
            side: BorderSide.none,
            minimumSize: const Size(48, 48)),
        onPressed: onSendWishes,
        child:
            Text(copy(ne: 'शुभकामना दिनुहोस्', en: 'Send wishes')),
      );
    }
    if (!showReply || item.isPrivate) return null;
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
