import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'event_text.dart';

/// The top of the event page: what, how soon, when and where.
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
    final description = event['description'];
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
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: context.colors.softPeach,
              borderRadius: BorderRadius.circular(16)),
          child: Row(children: [
            AppIcon(AppGlyph.event, color: context.colors.accent),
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
      // The pill moves under a long title.
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Text(event['title'] as String,
              style: theme.textTheme.headlineMedium),
          if (countdown != null)
            SoftPill(countdown,
                key: const ValueKey('detail-countdown'),
                foreground: context.colors.marigoldInk),
        ],
      ),
      if (description is String && description.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(description,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: context.colors.muted)),
      ],
      const SizedBox(height: 16),
      _whenLine(context, deviceTime),
      if (location is String && location.isNotEmpty) ...[
        const SizedBox(height: 12),
        InfoLine(
            glyph: AppGlyph.pin,
            title: '${copy(ne: 'स्थान', en: 'Venue')}: $location'),
      ],
    ]);
  }

  /// Like [InfoLine], with a key on the reader's own local time.
  Widget _whenLine(BuildContext context, String? deviceTime) {
    final theme = Theme.of(context);
    return Row(children: [
      Container(
        width: 46,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: context.colors.softPeach, borderRadius: BorderRadius.circular(15)),
        child:
            AppIcon(AppGlyph.clock, size: 24, color: context.colors.accent),
      ),
      const SizedBox(width: 14),
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(eventDateText(context, event), style: theme.textTheme.titleMedium),
        if (deviceTime != null)
          Text(deviceTime,
              key: const ValueKey('detail-device-local-time'),
              style: theme.textTheme.bodySmall),
      ])),
    ]);
  }
}

/// The three replies, with the member's own answer ticked.
class EventReplyButtons extends StatelessWidget {
  const EventReplyButtons({
    super.key,
    required this.selected,
    required this.onSelected,
    this.keyPrefix = 'detail-rsvp',
    this.compact = false,
  });

  final Object? selected;
  final ValueChanged<String>? onSelected;
  final String keyPrefix;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final select = onSelected;
    final style = compact
        ? Theme.of(context).textTheme.bodyMedium
        : Theme.of(context).textTheme.titleMedium;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final option in {
        'GOING': copy(ne: 'जानेछु', en: 'Going'),
        'MAYBE': copy(ne: 'सम्भवतः', en: 'Maybe'),
        'DECLINED': copy(ne: 'जान सक्दिन', en: 'Can’t go'),
      }.entries)
        ChoiceChip(
          key: ValueKey('$keyPrefix-${option.key}'),
          label: Text(option.value),
          labelStyle: style?.copyWith(
              color: selected == option.key
                  ? context.colors.accent
                  : context.colors.text),
          side: BorderSide(
              color: selected == option.key
                  ? context.colors.accent
                  : context.colors.outline,
              width: 1.5),
          padding: compact
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
              : const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          showCheckmark: true,
          checkmarkColor: context.colors.accent,
          selected: selected == option.key,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: select == null ? null : (_) => select(option.key),
        ),
    ]);
  }
}
