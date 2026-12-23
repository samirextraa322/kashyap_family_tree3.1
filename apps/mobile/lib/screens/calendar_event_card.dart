import 'package:flutter/material.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/bs_calendar.dart';
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';

/// Who can see an event, in words. Unknown values are never shown as codes.
String calendarAudienceText(BuildContext context, Object? scope) {
  final copy = context.launchText;
  return switch (scope) {
    'COMMUNITY' =>
      copy(ne: 'समुदायका सबैले देख्छन्', en: 'Everyone in the community'),
    'PRIVATE' => copy(ne: 'तपाईं मात्र', en: 'Only you'),
    'INVITED_ONLY' =>
      copy(ne: 'निम्तो पाएकाहरू मात्र', en: 'Invited people only'),
    'PUBLIC' => copy(ne: 'सार्वजनिक', en: 'Anyone'),
    _ => copy(ne: 'सीमित समूह', en: 'A limited group'),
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
  final parts = <String>[];
  if (bs != null) parts.add(context.bsDate(bs));
  if (ad != null) parts.add(ad);
  if (parts.isNotEmpty) return parts.join(' · ');
  return copy(
      ne: 'तिथिमा आधारित · मिति रूपान्तरण उपलब्ध छैन',
      en: 'Tithi-based; date conversion unavailable');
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
        'MAYBE': copy(ne: 'सम्भवतः', en: 'Maybe'),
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

enum CalendarEventAction { edit, cancel, recurrence }

class CalendarEventCard extends StatelessWidget {
  const CalendarEventCard({
    super.key,
    required this.event,
    required this.onOpen,
    required this.onRsvp,
    required this.onAction,
    required this.blocked,
    required this.showReplies,
  });

  final Map<dynamic, dynamic> event;
  final VoidCallback onOpen;
  final ValueChanged<String>? onRsvp;
  final ValueChanged<CalendarEventAction> onAction;
  final bool blocked, showReplies;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final labels = calendarLabels(nepali: context.usesNepali);
    final theme = Theme.of(context);
    final cancelled = event['lifecycleState'] == 'CANCELLED';
    final private = event['audienceScope'] == 'PRIVATE';
    final ordinary =
        ['GENERAL_EVENT', 'COMMUNITY_MEETING'].contains(event['eventType']);
    final manage = event['canManage'] == true && !cancelled;
    final description = event['description'];
    final location = event['location'];
    final counts = event['rsvpCounts'];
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
                  PopupMenuButton<CalendarEventAction>(
                    key: ValueKey('event-actions-${event['id']}'),
                    tooltip:
                        copy(ne: 'कार्यक्रमका विकल्प', en: 'Event actions'),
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
                      if (ordinary &&
                          event['startsAt'] != null &&
                          event['recurrenceRuleId'] == null)
                        PopupMenuItem(
                            value: CalendarEventAction.recurrence,
                            child: Text(copy(
                                ne: 'वार्षिक सम्झना प्रस्ताव',
                                en: 'Propose annual reminder'))),
                    ],
                  ),
              ]),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    _line(const AppIcon(AppGlyph.clock, size: 18, color: AppTheme.sindoor),
                        Text(calendarEventDateLine(context, event))),
                    if (location is String && location.isNotEmpty)
                      _line(const AppIcon(AppGlyph.pin, size: 18, color: AppTheme.sindoor),
                          Text('${labels['location']}: $location')),
                    _line(
                        Icon(
                            private
                                ? Icons.lock_outline
                                : Icons.visibility_outlined,
                            size: 18,
                            color: AppTheme.textMuted),
                        Text(calendarAudienceText(
                            context, event['audienceScope']))),
                    if (cancelled)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(labels['cancelled']!,
                            style: const TextStyle(
                                color: AppTheme.sindoor,
                                fontWeight: FontWeight.bold)),
                      ),
                    if (ordinary)
                      Text(
                          labels[event['eventType'] == 'COMMUNITY_MEETING'
                              ? 'communityMeeting'
                              : 'generalEvent']!,
                          style: theme.textTheme.bodySmall),
                    if (description is String && description.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(description,
                            maxLines: 3, overflow: TextOverflow.ellipsis),
                      ),
                    if (blocked) Text(labels['reloadRequired']!),
                    if (showReplies && !private) ...[
                      const SizedBox(height: 8),
                      CalendarRsvpChoices(
                          keyPrefix: 'rsvp-${event['id']}',
                          selected: event['myRsvp'],
                          onSelected: cancelled ? null : onRsvp),
                    ],
                    if (!private && counts is Map)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          copy(
                              ne: localDigits('${labels['attendance']}: ${counts['going'] ?? 0} जानेछु · ${counts['maybe'] ?? 0} सम्भवतः', nepali: true),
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

  Widget _line(Widget icon, Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: icon),
          const SizedBox(width: 8),
          Expanded(child: child),
        ]),
      );
}
