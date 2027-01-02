import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';

/// Minimum and maximum people allowed from one house, including the guest.
const int minPartySize = 1;
const int maxPartySize = 20;

String _num(BuildContext context, int value) =>
    localDigits('$value', nepali: context.usesNepali);

/// Organizer switch in event create/edit forms ("Ask how many are coming").
class EventPartySizeToggle extends StatelessWidget {
  const EventPartySizeToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return SwitchListTile(
      key: const ValueKey('calendar-ask-party-size'),
      contentPadding: EdgeInsets.zero,
      title: Text(
        copy(
          ne: 'कति जना आउँदै हुनुहुन्छ सोध्ने',
          en: 'Ask how many are coming',
        ),
      ),
      subtitle: Text(
        copy(
          ne: 'आउने भन्नेहरूले आफ्नो घरबाट १ देखि २० जना छान्न सक्छन्।',
          en: 'Guests who answer Going can pick 1 to 20 from their house.',
        ),
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}

/// Guest picker shown after answering Going when the event asks for a headcount.
/// Allows 1 to 20 (including the guest) or leaving it empty.
class EventPartySizePicker extends StatelessWidget {
  const EventPartySizePicker({
    super.key,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final int? value;
  final bool enabled;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final current = value;
    return Container(
      key: const ValueKey('event-party-size-picker'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            copy(
              ne: 'तपाईं समेत घरबाट कति जना आउँदै हुनुहुन्छ?',
              en: 'How many are coming from your house, including you?',
            ),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton.outlined(
                key: const ValueKey('party-size-dec'),
                tooltip: copy(ne: 'एक घटाउनुहोस्', en: 'Decrease'),
                onPressed: !enabled || current == null || current <= minPartySize
                    ? null
                    : () => onChanged(current - 1),
                icon: const AppIcon(AppGlyph.minus),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44),
                child: Text(
                  current == null ? '—' : _num(context, current),
                  key: const ValueKey('party-size-value'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              IconButton.outlined(
                key: const ValueKey('party-size-inc'),
                tooltip: copy(ne: 'एक बढाउनुहोस्', en: 'Increase'),
                onPressed: !enabled || (current != null && current >= maxPartySize)
                    ? null
                    : () => onChanged(current == null ? 1 : current + 1),
                icon: const AppIcon(AppGlyph.plus),
              ),
              if (current != null)
                TextButton(
                  key: const ValueKey('party-size-clear'),
                  onPressed: enabled ? () => onChanged(null) : null,
                  child: Text(copy(ne: 'खाली छोड्नुहोस्', en: 'Leave empty')),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            copy(
              ne: '१ देखि २० सम्म। खाली छोड्न पनि सकिन्छ।',
              en: '1 to 20. You can also leave it empty.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.colors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

/// Organizer-only summary line: "People coming: 34 (from 12 replies)"
/// plus a plain warning when two people from one house answered.
class EventPartyTotalBanner extends StatelessWidget {
  const EventPartyTotalBanner({
    super.key,
    required this.peopleComing,
    required this.partyReplies,
    required this.possibleDoubleCount,
  });

  final int peopleComing;
  final int partyReplies;
  final bool possibleDoubleCount;

  static String formatTotalLine(
    BuildContext context, {
    required int peopleComing,
    required int partyReplies,
  }) {
    final copy = context.launchText;
    final total = _num(context, peopleComing);
    final replies = _num(context, partyReplies);
    return copy(
      ne: 'आउने संख्या: $total ($replies जवाफबाट)',
      en: partyReplies == 1
          ? 'People coming: $total (from $replies reply)'
          : 'People coming: $total (from $replies replies)',
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          formatTotalLine(
            context,
            peopleComing: peopleComing,
            partyReplies: partyReplies,
          ),
          key: const ValueKey('roster-people-coming'),
          style: theme.textTheme.titleSmall?.copyWith(
            color: context.colors.accent,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (possibleDoubleCount) ...[
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('roster-double-count-warning'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: context.colors.softPeach,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppIcon(AppGlyph.info,
                    size: 18, color: context.colors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    copy(
                      ne: 'एउटै घरबाट दुई जनाले जवाफ दिनुभएको छ। यो संख्यामा कोही दोहोरिएको हुन सक्छ।',
                      en: 'Two people from one house answered. This total may count someone twice.',
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Small label shown beside a Going reply on the organizer's guest list.
class EventPartyCountChip extends StatelessWidget {
  const EventPartyCountChip({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final n = _num(context, count);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: context.colors.softPeach,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        n,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: context.colors.accent,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}
