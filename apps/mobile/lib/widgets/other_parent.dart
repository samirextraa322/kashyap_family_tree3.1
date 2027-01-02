import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import 'family_choice.dart';

/// An explicit answer only. An empty answer never prevents adding a child.
class OtherParentQuestion extends StatelessWidget {
  const OtherParentQuestion({super.key, required this.spouses, required this.value, required this.onChanged});

  /// Recorded husbands and wives: person id to name.
  final Map<String, String> spouses;

  /// A spouse's id, `''` for "not recorded / somebody else", or nothing yet.
  /// An answer naming somebody no longer listed counts as nothing.
  final String? value;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (spouses.isEmpty) return const SizedBox.shrink();
    final chosen = value == '' || spouses.containsKey(value) ? value : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 8),
      FamilyChoice<String>(
        key: const ValueKey('other-parent'),
        label: context.launchText(ne: 'अर्को अभिभावक', en: 'Other parent'),
        options: {
          ...spouses,
          '': context.launchText(ne: 'अर्कै वा थाहा छैन', en: 'Not recorded / somebody else'),
        },
        value: chosen,
        onChanged: onChanged,
      ),
      if (chosen == null || chosen == '')
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Text(
              context.launchText(ne: 'अर्को अभिभावक पछि थप्न सकिन्छ।', en: 'The other parent can be added later.'),
              style: Theme.of(context).textTheme.bodySmall),
        ),
    ]);
  }
}
