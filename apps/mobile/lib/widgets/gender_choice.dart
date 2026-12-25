import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';

/// Man, woman, or left unsaid. Only the person answers; nothing is read from a
/// name. [value] is 'MALE', 'FEMALE', 'UNKNOWN' (would rather not) or null.
class GenderChoice extends StatelessWidget {
  const GenderChoice(
      {super.key,
      required this.value,
      required this.onChanged,
      this.mayDecline = true});

  final String? value;
  final ValueChanged<String>? onChanged;
  final bool mayDecline;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(copy(ne: 'तपाईं पुरुष कि महिला?', en: 'Are you a man or a woman?'),
          style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 4),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final (code, ne, en) in [
          ('MALE', 'पुरुष', 'Man'),
          ('FEMALE', 'महिला', 'Woman'),
          if (mayDecline) ('UNKNOWN', 'भन्न चाहन्नँ', 'Prefer not to say'),
        ])
          ChoiceChip(
              key: Key('gender-$code'),
              label: FittedBox(
                  fit: BoxFit.scaleDown, child: Text(copy(ne: ne, en: en))),
              selected: value == code,
              onSelected: onChanged == null ? null : (_) => onChanged!(code)),
      ]),
    ]);
  }
}
