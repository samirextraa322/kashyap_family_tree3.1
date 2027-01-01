import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// One day in a month: the number, the other calendar's day under it and a dot
/// when something happens. The chosen day is a red circle, today a red number.
/// The calendar and the date picker both draw their days with it.
class CalendarDay extends StatelessWidget {
  const CalendarDay(
      {super.key,
      required this.number,
      required this.label,
      this.other,
      this.otherKey,
      this.selected = false,
      this.today = false,
      this.marked = false,
      this.enabled = true,
      this.onTap});

  final String number;

  /// The whole day in words, for a screen reader.
  final String label;

  /// The same day in the other calendar.
  final String? other;
  final Key? otherKey;
  final bool selected, today, marked, enabled;
  final VoidCallback? onTap;

  /// With large text seven columns have no room for two numbers; the other
  /// date is then read in the line below the month.
  static bool showsOther(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(10) <= 13;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final colors = context.colors;
    final (ink, quiet) = switch ((selected, enabled)) {
      (true, _) => (Colors.white, Colors.white),
      (_, false) => (
          colors.muted.withValues(alpha: .45),
          colors.muted.withValues(alpha: .45)
        ),
      _ => (today ? colors.accent : colors.text, colors.muted),
    };
    final second = other;
    return Semantics(
      selected: selected,
      enabled: enabled,
      button: enabled,
      label: label,
      onTap: enabled ? onTap : null,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: enabled ? onTap : null,
            child: SizedBox(
              height: 54,
              child: Center(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color:
                            selected ? AppTheme.sindoor : Colors.transparent),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(number,
                              style: theme.titleMedium?.copyWith(
                                  fontSize: 18, height: 1.05, color: ink)),
                          if (second != null && showsOther(context))
                            Text(second,
                                key: otherKey,
                                maxLines: 1,
                                style: theme.bodySmall?.copyWith(
                                    fontSize: 13, height: 1.0, color: quiet)),
                          const SizedBox(height: 1),
                          SizedBox(
                            height: 6,
                            child: marked
                                ? Center(
                                    child: Container(
                                        width: 5,
                                        height: 5,
                                        decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: selected
                                                ? Colors.white
                                                : colors.accent)))
                                : null,
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The names of the days above a month.
class CalendarWeekdays extends StatelessWidget {
  const CalendarWeekdays(this.names, {super.key});

  final List<String> names;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(children: [
          for (final name in names)
            Expanded(
              child: Center(
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(name,
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(color: context.colors.muted))),
              ),
            ),
        ]),
      );
}
