import 'package:flutter/material.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/bs_calendar.dart';
import '../services/calendar_time.dart';
import '../services/event_days.dart';
import '../services/event_names.dart';
import '../services/family_dates.dart' show rsvpStatusLabel;
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/page_action_button.dart';
import 'events/days/day_words.dart';

/// Who can see an event, in words. Unknown values are never shown as codes.
String calendarAudienceText(BuildContext context, Object? scope) {
  final copy = context.launchText;
  return switch (scope) {
    'COMMUNITY' || 'PUBLIC' => copy(
        ne: 'परिवारका सबै जनाले देख्छन्', en: 'Everyone in the family'),
    'PRIVATE' => copy(ne: 'तपाईं मात्र', en: 'Only you'),
    'INVITED_ONLY' =>
      copy(ne: 'निम्तो पाएकाहरू मात्र', en: 'Invited people only'),
    // The organizer's parents, spouse and children see these uninvited too.
    'FAMILY' || 'IMMEDIATE_FAMILY' => copy(
        ne: 'नजिकको परिवार र निम्तो पाएकाहरू मात्र',
        en: 'Close family and invited people only'),
    'BRANCH' =>
      copy(ne: 'शाखाका सबैले देख्छन्', en: 'Everyone in the branch'),
    _ => copy(ne: 'सबैले देख्दैनन्', en: 'Not everyone can see this'),
  };
}

/// The recorded BS date first when the event has one, then the human AD date
/// and time (appending "Nepal time" only when the phone is outside UTC+05:45).
/// No calendar conversion happens here.
String calendarEventDateLine(
  BuildContext context,
  Map<dynamic, dynamic> event, {
  Duration? deviceOffset,
}) {
  // An event of several days: the first and last of the reader's own.
  final schedule = EventSchedule.of(event);
  if (schedule != null) return daySpan(context, schedule);
  final nepali = context.usesNepali;
  final copy = context.launchText;
  final solar = event['solarDate'];
  final bs = solar is String ? BsDay.parse(solar) : null;
  final start = event['startsAt'];
  final ad = start is String
      ? friendlyEventDateTime(
          start,
          nepali: nepali,
          includeYear: true,
          dateOnly: event['isAllDay'] == true,
          deviceOffset: deviceOffset,
        )
      : null;
  // The BS day beside every AD date the calendar table covers.
  final instant = start is String ? DateTime.tryParse(start) : null;
  final shownBs = bs ??
      (instant != null && instant.isUtc
          ? BsDay.fromAd(nepalWallClock(instant))
          : null);
  final parts = <String>[];
  if (shownBs != null) parts.add(context.bsDate(shownBs));
  if (ad != null) parts.add(ad);
  if (parts.isNotEmpty) return parts.join(' · ');
  return copy(
      ne: 'तिथिमा आधारित · मिति रूपान्तरण उपलब्ध छैन',
      en: 'Tithi date');
}

String invitedByText(BuildContext context, String name) => context.launchText(
    ne: '$nameले बोलाउनुभएको', en: 'Invited by $name');

/// True once the event's Nepal day is over. Unknown dates are never "over".
bool calendarEventIsOver(Map<dynamic, dynamic> event, {DateTime? now}) {
  final schedule = EventSchedule.of(event);
  if (schedule != null) return schedule.isOver(now);
  final start = event['startsAt'];
  final instant = start is String ? DateTime.tryParse(start) : null;
  final solar = event['solarDate'];
  // The event's own BS day comes first; a Tithi-only event has no day to judge.
  final day = (solar is String ? BsDay.parse(solar)?.ad : null) ??
      (instant != null && instant.isUtc ? nepalWallClock(instant) : null);
  if (day == null) return false;
  final today = nepalWallClock(now ?? DateTime.now());
  return DateTime.utc(day.year, day.month, day.day)
      .isBefore(DateTime.utc(today.year, today.month, today.day));
}

class CalendarRsvpChoices extends StatelessWidget {
  const CalendarRsvpChoices(
      {super.key,
      required this.keyPrefix,
      required this.selected,
      required this.onSelected});

  final String keyPrefix;
  final Object? selected;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final select = onSelected;
    return Wrap(spacing: 8, runSpacing: 4, children: [
      for (final option in {
        'GOING': copy(ne: 'जानेछु', en: 'Going'),
        'MAYBE': copy(ne: 'सायद', en: 'Maybe'),
        'DECLINED': copy(ne: 'जान सक्दिन', en: 'Can’t go'),
      }.entries)
        ChoiceChip(
          key: ValueKey('$keyPrefix-${option.key}'),
          label: Text(option.value),
          selected: selected == option.key,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: select == null ? null : (_) => select(option.key),
        ),
    ]);
  }
}

enum CalendarEventAction { edit, cancel }

class CalendarEventCard extends StatelessWidget {
  const CalendarEventCard({
    super.key,
    required this.event,
    required this.onOpen,
    required this.onRsvp,
    required this.onAction,
    required this.blocked,
    required this.showReplies,
    this.isOwnEvent = false,
  });

  final Map<dynamic, dynamic> event;
  final VoidCallback onOpen;
  final ValueChanged<String>? onRsvp;
  final ValueChanged<CalendarEventAction> onAction;
  final bool blocked, showReplies, isOwnEvent;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final labels = calendarLabels(nepali: context.usesNepali);
    final theme = Theme.of(context);
    final cancelled = event['lifecycleState'] == 'CANCELLED';
    final private = event['audienceScope'] == 'PRIVATE';
    final over = calendarEventIsOver(event);
    final ordinary =
        ['GENERAL_EVENT', 'COMMUNITY_MEETING'].contains(event['eventType']);
    final manage = event['canManage'] == true && !cancelled;
    final description = event['description'];
    final schedule = EventSchedule.of(event);
    final location = schedule == null
        ? event['location']
        : schedule.upcoming()?.place;
    // Counts over several days would not say who comes to which.
    final counts = schedule == null ? event['rsvpCounts'] : null;
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: InkWell(
        key: ValueKey('calendar-event-${event['id']}'),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      event['title'] as String? ??
                          copy(ne: 'कार्यक्रम', en: 'Event'),
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                if (manage)
                  _clear(PopupMenuButton<CalendarEventAction>(
                    key: ValueKey('event-actions-${event['id']}'),
                    tooltip:
                        copy(ne: 'कार्यक्रमका विकल्प', en: 'Event actions'),
                    icon: const AppIcon(AppGlyph.more),
                    onSelected: onAction,
                    itemBuilder: (_) => [
                      PopupMenuItem(
                          value: CalendarEventAction.edit,
                          enabled: !blocked,
                          child: Text(labels['edit']!)),
                      PopupMenuItem(
                          value: CalendarEventAction.cancel,
                          enabled: !blocked,
                          child: Text(labels['cancel']!)),
                    ],
                  )),
              ]),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    _line(AppIcon(AppGlyph.clock, size: 18, color: context.colors.accent),
                        _clear(Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(calendarEventDateLine(context, event)),
                              if (schedule != null)
                                if (nextProgramLine(context, schedule)
                                    case final next?)
                                  Text(next,
                                      key: ValueKey('next-program-${event['id']}'),
                                      style: theme.textTheme.titleSmall),
                              if (schedule == null)
                                if (yourTimeLine(event['startsAt'],
                                      nepali: context.usesNepali,
                                      allDay: event['isAllDay'] == true)
                                  case final mine?)
                                Text(mine,
                                    key: ValueKey('your-time-${event['id']}'),
                                    style: theme.textTheme.bodySmall),
                            ]))),
                    if (location is String && location.isNotEmpty)
                      _line(AppIcon(AppGlyph.pin, size: 18, color: context.colors.accent),
                          Text('${labels['location']}: $location')),
                    if (personNameIn(event['invitedBy'] as Map?, context.usesNepali)
                        case final host?)
                      _line(AppIcon(AppGlyph.user, size: 18, color: context.colors.muted),
                          Text(invitedByText(context, host))),
                    _line(
                        AppIcon(
                            private
                                ? AppGlyph.lock
                                : AppGlyph.eye,
                            size: 18,
                            color: context.colors.muted),
                        Text(calendarAudienceText(
                            context, event['audienceScope']))),
                    if (cancelled)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(labels['cancelled']!,
                            style: TextStyle(
                                color: context.colors.accent,
                                fontWeight: FontWeight.bold)),
                      ),
                    if (ordinary && event['eventType'] == 'COMMUNITY_MEETING')
                      Text(labels['communityMeeting']!,
                          style: theme.textTheme.bodySmall),
                    if (description is String && description.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(description,
                            maxLines: 3, overflow: TextOverflow.ellipsis),
                      ),
                    if (blocked) Text(labels['reloadRequired']!),
                    if (over && !cancelled)
                      Text(copy(ne: 'यो कार्यक्रम सकियो', en: 'This event is over'),
                          style: theme.textTheme.bodySmall),
                    if (showReplies && !private && !over && schedule == null) ...[
                      const SizedBox(height: 8),
                      _clear(CalendarRsvpChoices(
                          keyPrefix: 'rsvp-${event['id']}',
                          selected: event['myRsvp'],
                          onSelected: cancelled ? null : onRsvp)),
                    ] else if (isOwnEvent && !private) ...[
                      const SizedBox(height: 8),
                      _clear(SoftPill(
                        const {'GOING', 'MAYBE', 'DECLINED'}
                                .contains(event['myRsvp'])
                            ? rsvpStatusLabel(
                                context, event['myRsvp'] as String?)
                            : copy(
                                ne: 'तपाईंको कार्यक्रम', en: 'Your event'),
                        background: context.colors.field,
                        foreground: context.colors.muted,
                      )),
                    ],
                    if (!private && counts is Map)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          copy(
                              ne: localDigits('${labels['attendance']}: ${counts['going'] ?? 0} जानेछु · ${counts['maybe'] ?? 0} सायद', nepali: true),
                              en: '${labels['attendance']}: ${counts['going'] ?? 0} Going · ${counts['maybe'] ?? 0} Maybe'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _clear(Widget child) =>
      MetaData(metaData: keepClearOfPageButton, child: child);

  Widget _line(Widget icon, Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: icon),
          const SizedBox(width: 8),
          Expanded(child: child),
        ]),
      );
}
