import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';

/// Both languages as visible choices, each written in its own script.
class LanguageChoice extends StatelessWidget {
  const LanguageChoice(
      {super.key, required this.onSelected, required this.keyPrefix});

  final ValueChanged<Locale> onSelected;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final nepali = context.usesNepali;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      ChoiceChip(
        key: ValueKey('$keyPrefix-language-ne'),
        label: const Text('नेपाली'),
        selected: nepali,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => onSelected(const Locale('ne')),
      ),
      ChoiceChip(
        key: ValueKey('$keyPrefix-language-en'),
        label: const Text('English'),
        selected: !nepali,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => onSelected(const Locale('en')),
      ),
    ]);
  }
}
