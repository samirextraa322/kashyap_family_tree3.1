import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';

/// A date-and-time picker that looks like the other form fields.
class CalendarDateTimeField extends StatelessWidget {
  const CalendarDateTimeField(
      {super.key,
      required this.label,
      required this.value,
      required this.placeholder,
      required this.onTap,
      this.errorText,
      this.helperText});

  final String label, placeholder;
  final String? value, errorText, helperText;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: onTap != null,
        child: InkWell(
          key: const ValueKey('calendar-datetime'),
          onTap: onTap,
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: label,
              errorText: errorText,
              errorMaxLines: 3,
              helperText: helperText,
              helperMaxLines: 3,
              enabled: onTap != null,
              prefixIcon: const AppIcon(AppGlyph.calendar),
            ),
            child: Text(value ?? placeholder),
          ),
        ),
      );
}

/// One option of the single "Who can see this?" choice.
class CalendarAudienceOption extends StatelessWidget {
  const CalendarAudienceOption(
      {super.key,
      required this.title,
      required this.subtitle,
      required this.selected,
      required this.onTap});

  final String title, subtitle;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          enabled: onTap != null,
          onTap: onTap,
          leading: AppIcon(
              selected
                  ? AppGlyph.ringChosen
                  : AppGlyph.ring,
              color: selected && onTap != null ? context.colors.accent : null),
          title: Text(title,
              style: selected
                  ? const TextStyle(fontWeight: FontWeight.w600)
                  : null),
          subtitle: Text(subtitle),
        ),
      );
}
