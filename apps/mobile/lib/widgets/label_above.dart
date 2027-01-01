import 'package:flutter/material.dart';

/// [label] on its own line above [field]: nothing floats over the typed words
/// and large text wraps. The spoken reader hears it as the field's name.
class LabelAbove extends StatelessWidget {
  const LabelAbove({super.key, required this.label, required this.field});

  final String label;
  final Widget field;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: Text(label)),
          const SizedBox(height: 6),
          Semantics(label: label, child: field),
        ],
      );
}
