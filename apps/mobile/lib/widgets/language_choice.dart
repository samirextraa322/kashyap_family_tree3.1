import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';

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
        label: Text(
          'नेपाली',
          style: TextStyle(
            color: nepali ? Colors.white : context.colors.text,
            fontWeight: nepali ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        selected: nepali,
        selectedColor: AppTheme.sindoor,
        backgroundColor: context.colors.surface,
        side: BorderSide(color: nepali ? AppTheme.sindoor : context.colors.outline),
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => onSelected(const Locale('ne')),
      ),
      ChoiceChip(
        key: ValueKey('$keyPrefix-language-en'),
        label: Text(
          'English',
          style: TextStyle(
            color: !nepali ? Colors.white : context.colors.text,
            fontWeight: !nepali ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        selected: !nepali,
        selectedColor: AppTheme.sindoor,
        backgroundColor: context.colors.surface,
        side: BorderSide(color: !nepali ? AppTheme.sindoor : context.colors.outline),
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => onSelected(const Locale('en')),
      ),
    ]);
  }
}
