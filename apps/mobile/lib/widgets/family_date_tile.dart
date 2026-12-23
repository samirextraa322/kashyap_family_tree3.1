import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/family_dates.dart';
import '../theme/app_theme.dart';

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
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                item.isBirthday ? Icons.cake_outlined : Icons.event_outlined,
                color: AppTheme.saffron,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.displayTitle(context),
                        style: theme.textTheme.titleMedium),
                    if (item.isBirthday)
                      Text(copy(ne: 'जन्मदिन', en: 'Birthday'),
                          style: theme.textTheme.bodySmall),
                    Text(date, style: theme.textTheme.bodyMedium),
                    if (venue != null)
                      Text(venue, style: theme.textTheme.bodySmall),
                    if (showReply && !item.isBirthday && !item.isPrivate)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          copy(
                              ne: 'तपाईंको जवाफ: ${rsvpStatusLabel(context, item.myRsvp)}',
                              en: 'Your reply: ${rsvpStatusLabel(context, item.myRsvp)}'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    if (item.isBirthday && onSendWishes != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: OutlinedButton.icon(
                          key: ValueKey('send-wishes-${item.id}'),
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 48)),
                          onPressed: onSendWishes,
                          icon: const Icon(Icons.chat_bubble_outline),
                          label: Text(copy(
                              ne: 'शुभकामना पठाउनुहोस्', en: 'Send wishes')),
                        ),
                      ),
                  ],
                ),
              ),
              if (onOpen != null) const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}
