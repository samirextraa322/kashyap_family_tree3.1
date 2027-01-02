import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../services/event_days.dart';
import '../../services/event_names.dart';
import '../../services/friendly_time.dart';
import '../calendar_event_card.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'event_text.dart';
import '../access_invite_screen.dart' show inviteShareChannel;

/// The top of the event page: what, how soon, when and where.
class EventSummary extends StatelessWidget {
  const EventSummary({super.key, required this.event, this.afterTitle});

  final Map<String, dynamic> event;

  /// Optional widget (such as RSVP buttons) placed directly below the title
  /// and countdown so elders can reply immediately at large text.
  final Widget? afterTitle;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final cancelled = event['lifecycleState'] == 'CANCELLED';
    final schedule = EventSchedule.of(event);
    final countdown = cancelled
        ? null
        : eventCountdown(
            schedule == null ? event['startsAt'] : schedule.upcoming()?.startsAt,
            nepali: context.usesNepali);
    // With days, each has its own place.
    final location = schedule == null ? event['location'] : null;
    final description = event['description'];
    final deviceTime = schedule != null
        ? null
        : yourTimeLine(event['startsAt'],
            nepali: context.usesNepali, allDay: event['isAllDay'] == true);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (cancelled) ...[
        Container(
          key: const ValueKey('detail-cancelled'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: context.colors.softPeach,
              borderRadius: BorderRadius.circular(16)),
          child: Row(children: [
            AppIcon(AppGlyph.eventOff, color: context.colors.accent),
            const SizedBox(width: 12),
            Expanded(
                child: Text(
                    copy(
                        ne: 'यो कार्यक्रम रद्द भयो',
                        en: 'This event is cancelled'),
                    style: theme.textTheme.titleMedium)),
          ]),
        ),
        if (event['cancellationReason'] case final String reason
            when reason.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(copy(ne: 'कारण: $reason', en: 'Reason: $reason'),
              key: const ValueKey('detail-cancel-reason'),
              style: theme.textTheme.titleMedium),
        ],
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
      if (afterTitle != null) ...[
        const SizedBox(height: 14),
        afterTitle!,
      ],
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
        InkWell(
            key: const Key('event-venue'),
            onTap: () => _openMap(context, location),
            child: InfoLine(
                glyph: AppGlyph.pin,
                title: '${copy(ne: 'स्थान', en: 'Venue')}: $location',
                subtitle: copy(ne: 'नक्सामा हेर्नुहोस्', en: 'See on a map'))),
      ],
      if (!cancelled && schedule == null)
        for (final changed in eventChangeLines(context, event)) ...[
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            AppIcon(AppGlyph.history, size: 20, color: context.colors.marigoldInk),
            const SizedBox(width: 10),
            Expanded(
                child: Text(changed,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600))),
          ]),
        ],
      if (personNameIn(event['invitedBy'] as Map?, context.usesNepali)
          case final host?) ...[
        const SizedBox(height: 10),
        Text(invitedByText(context, host),
            key: const ValueKey('detail-invited-by'),
            style: theme.textTheme.bodyMedium),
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
    this.red = false,
  });

  /// The answer given is filled red, as on Home.
  final bool red;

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
        'MAYBE': copy(ne: 'सायद', en: 'Maybe'),
        'DECLINED': copy(ne: 'जान सक्दिन', en: 'Can’t go'),
      }.entries)
        ChoiceChip(
          key: ValueKey('$keyPrefix-${option.key}'),
          label: Text(option.value),
          // Before an answer all three look the same.
          selectedColor: red ? AppTheme.sindoor : null,
          labelStyle: style?.copyWith(
              color: selected != option.key
                  ? context.colors.text
                  : red
                      ? AppTheme.onSindoor
                      : context.colors.accent),
          padding: compact
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
              : const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          showCheckmark: true,
          checkmarkColor:
              red ? AppTheme.onSindoor : context.colors.accent,
          selected: selected == option.key,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: select == null ? null : (_) => select(option.key),
        ),
    ]);
  }
}

/// The phone's own map or browser searches for the venue's words.
Future<void> _openMap(BuildContext context, String venue) async {
  final url = Uri.https(
      'www.google.com', '/maps/search/', {'api': '1', 'query': venue});
  final messenger = ScaffoldMessenger.of(context);
  final copied = context.launchText(
      ne: 'नक्सा खोल्न सकिएन। ठेगाना कपी भयो।',
      en: 'The map did not open. The venue is copied.');
  try {
    await inviteShareChannel
        .invokeMethod<bool>('openWeb', {'url': url.toString()});
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: venue));
    messenger.showSnackBar(SnackBar(content: Text(copied)));
  }
}
