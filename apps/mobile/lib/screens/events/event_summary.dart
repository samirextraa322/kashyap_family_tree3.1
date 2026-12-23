import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import 'event_text.dart';

/// The top of the event page: what, when, how soon and where.
class EventSummary extends StatelessWidget {
  const EventSummary({super.key, required this.event});

  final Map<String, dynamic> event;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final cancelled = event['lifecycleState'] == 'CANCELLED';
    final countdown = cancelled
        ? null
        : eventCountdown(event['startsAt'], nepali: context.usesNepali);
    final location = event['location'];
    final device = event['deviceLocal'];
    final label = device is Map ? device['label'] : null;
    final deviceTime = event['startsAt'] is String &&
            event['isAllDay'] != true &&
            label is String &&
            label.trim().isNotEmpty
        ? label.trim()
        : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (cancelled) ...[
        Container(
          key: const ValueKey('detail-cancelled'),
          padding: const EdgeInsets.all(12),
          color: AppTheme.softPeach,
          child: Row(children: [
            const Icon(Icons.event_busy_outlined),
            const SizedBox(width: 12),
            Expanded(
                child: Text(
                    copy(
                        ne: 'यो कार्यक्रम रद्द भयो',
                        en: 'This event is cancelled'),
                    style: theme.textTheme.titleMedium)),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      Text(event['title'] as String, style: theme.textTheme.headlineSmall),
      const SizedBox(height: 12),
      _line(
          Icons.event_outlined,
          Text(eventDateText(context, event),
              style: theme.textTheme.titleMedium)),
      if (deviceTime != null)
        Padding(
          padding: const EdgeInsets.only(left: 32, top: 4),
          child: Text(deviceTime,
              key: const ValueKey('detail-device-local-time'),
              style: const TextStyle(fontSize: 14)),
        ),
      if (countdown != null)
        Padding(
          padding: const EdgeInsets.only(left: 32, top: 4),
          child: Text(countdown,
              key: const ValueKey('detail-countdown'),
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.saffron)),
        ),
      if (location is String && location.isNotEmpty) ...[
        const SizedBox(height: 8),
        _line(
            Icons.place_outlined,
            Text('${copy(ne: 'स्थान', en: 'Venue')}: $location',
                style: const TextStyle(fontSize: 16))),
      ],
    ]);
  }

  Widget _line(IconData icon, Widget child) =>
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: AppTheme.textMuted),
        const SizedBox(width: 12),
        Expanded(child: child),
      ]);
}

/// The three replies, with the member's own answer ticked.
class EventReplyButtons extends StatelessWidget {
  const EventReplyButtons(
      {super.key, required this.selected, required this.onSelected});

  final Object? selected;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final select = onSelected;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final option in {
        'GOING': copy(ne: 'जानेछु', en: 'Going'),
        'MAYBE': copy(ne: 'सम्भवतः', en: 'Maybe'),
        'DECLINED': copy(ne: 'जान सक्दिन', en: 'Can’t go'),
      }.entries)
        ChoiceChip(
          key: ValueKey('detail-rsvp-${option.key}'),
          label: Text(option.value),
          labelStyle: TextStyle(
              fontSize: 16,
              color: AppTheme.textDark,
              fontWeight:
                  selected == option.key ? FontWeight.bold : FontWeight.normal),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          showCheckmark: true,
          selected: selected == option.key,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: select == null ? null : (_) => select(option.key),
        ),
    ]);
  }
}
