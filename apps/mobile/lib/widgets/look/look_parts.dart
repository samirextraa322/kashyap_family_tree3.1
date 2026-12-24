import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'app_icon.dart';

/// Day over month in a soft tile, for a list of dates. The caller passes words
/// already in the chosen language; nothing is converted here.
class DateTile extends StatelessWidget {
  const DateTile(
      {super.key,
      required this.day,
      required this.month,
      this.color});

  final String day, month;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 62, minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration:
            BoxDecoration(
            color: color ?? context.colors.marigoldSoft,
            borderRadius: BorderRadius.circular(16)),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(day,
                  style: TextStyle(
                      fontSize: 21,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                      color: context.colors.text)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(month,
                    maxLines: 1,
                    style: TextStyle(
                        fontSize: 14, height: 1.25, color: context.colors.text)),
              ),
            ]),
      );
}

/// An icon in a soft square with a main line and a quieter second line.
class InfoLine extends StatelessWidget {
  const InfoLine(
      {super.key, required this.glyph, required this.title, this.subtitle});

  final AppGlyph glyph;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Row(children: [
        Container(
          width: 46,
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: context.colors.softPeach,
              borderRadius: BorderRadius.circular(15)),
          child: AppIcon(glyph, size: 24, color: context.colors.accent),
        ),
        const SizedBox(width: 14),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (subtitle != null)
            Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
        ])),
      ]);
}

/// A short status such as "Tomorrow" or "In 9 days".
class SoftPill extends StatelessWidget {
  const SoftPill(this.text,
      {super.key,
      this.background,
      this.foreground});

  final String text;
  final Color? background, foreground;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
            color: background ?? context.colors.marigoldSoft,
            borderRadius: BorderRadius.circular(16)),
        child: Text(text,
            style: TextStyle(
                fontSize: 15,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: foreground ?? context.colors.text)),
      );
}
