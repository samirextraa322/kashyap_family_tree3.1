import 'package:flutter/material.dart';

/// One short question with every answer in sight. Nothing is chosen until the
/// member taps an answer.
class FamilyChoice<T> extends StatelessWidget {
  const FamilyChoice(
      {super.key,
      required this.label,
      required this.options,
      required this.value,
      required this.onChanged});

  final String label;
  final Map<T, String> options;
  final T? value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final option in options.entries)
                  ChoiceChip(
                    // A long name goes on to a second line, never out of sight.
                    label: Text(option.value, softWrap: true, maxLines: 4),
                    selected: option.key == value,
                    onSelected: onChanged == null
                        ? null
                        : (_) => onChanged!(option.key),
                  ),
              ],
            ),
          ],
        ),
      );
}
