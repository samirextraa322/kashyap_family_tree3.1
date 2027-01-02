import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'app_icon.dart';

/// The margin of a page that scrolls to the very bottom: its last line ends
/// above the phone's own gesture bar.
EdgeInsets pageInsets(BuildContext context, EdgeInsets base) =>
    base + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom);

/// Horizontal insets balanced to the larger side cut-out so sideways pages
/// stay clear of the camera while remaining centred on screen.
EdgeInsets balancedPageInsets(BuildContext context, EdgeInsets base) {
  final pad = MediaQuery.paddingOf(context);
  final side = math.max(pad.left, pad.right);
  return base +
      EdgeInsets.symmetric(horizontal: side) +
      EdgeInsets.only(bottom: pad.bottom);
}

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
        decoration: BoxDecoration(
            color: color ?? context.colors.marigoldSoft,
            borderRadius: BorderRadius.circular(16)),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(day,
                  style: Theme.of(context)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(height: 1.15)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(month,
                    maxLines: 1,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(height: 1.25, color: context.colors.text)),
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
              borderRadius: BorderRadius.circular(12)),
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
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(color: foreground ?? context.colors.text)),
      );
}

/// Buttons, fields and chips inside [child] get the lighter ground they need
/// when they lie on a card.
class OnCard extends StatelessWidget {
  const OnCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Theme(data: AppTheme.onCard(Theme.of(context)), child: child);
}

/// The app's card: a soft fill, no edge, and buttons that stand out on it.
class SoftCard extends StatelessWidget {
  const SoftCard(
      {super.key, this.child, this.margin, this.color, this.clipBehavior});

  final Widget? child;
  final EdgeInsetsGeometry? margin;
  final Color? color;
  final Clip? clipBehavior;

  @override
  Widget build(BuildContext context) => Card(
      margin: margin,
      color: color,
      clipBehavior: clipBehavior,
      child: child == null ? null : OnCard(child: child!));
}

/// Two equal buttons beside each other when both labels fit on one line,
/// otherwise under each other at the full width.
class ButtonPair extends StatelessWidget {
  const ButtonPair(
      {super.key,
      required this.labels,
      required this.children,
      this.iconSpace = 32});

  /// The words on the buttons, to measure them.
  final List<String> labels;
  final List<Widget> children;

  /// What an icon and its gap take.
  final double iconSpace;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final style = Theme.of(context).textTheme.labelLarge;
        final each = (box.maxWidth - 8 * (children.length - 1)) /
                children.length -
            iconSpace -
            32;
        final fits = labels.every((label) {
          final words = TextPainter(
              text: TextSpan(text: label, style: style),
              textScaler: MediaQuery.textScalerOf(context),
              textDirection: TextDirection.ltr,
              maxLines: 1)
            ..layout();
          final width = words.width;
          words.dispose();
          return width <= each;
        });
        final tight = OutlinedButtonTheme(
            data: OutlinedButtonThemeData(
                style: Theme.of(context).outlinedButtonTheme.style?.copyWith(
                    padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 12, vertical: 10)))),
            child: fits
                ? Row(children: [
                    for (var i = 0; i < children.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(child: children[i]),
                    ]
                  ])
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                        for (var i = 0; i < children.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          children[i],
                        ]
                      ]));
        return tight;
      });
}

/// Rows of one kind under one short title, in one card.
class RowsCard extends StatelessWidget {
  const RowsCard({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(
                  header: true,
                  child: Text(title!,
                      style: Theme.of(context).textTheme.titleLarge)),
            ),
          Semantics(
            container: true,
            explicitChildNodes: true,
            child: SoftCard(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: _IconSlot(
                        width: children.any(
                                (row) => row is LinkRow && row.leading != null)
                            ? 44
                            : null,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: children)))),
          ),
        ]),
      );
}

/// When one row of a card carries a small picture, the icons of the others
/// stand in a place as wide, so that every row's words begin on one line.
class _IconSlot extends InheritedWidget {
  const _IconSlot({required this.width, required super.child});

  final double? width;

  @override
  bool updateShouldNotify(_IconSlot old) => old.width != width;
}

/// The arrow at the end of a row that leads onward: one size everywhere.
class RowArrow extends StatelessWidget {
  const RowArrow({super.key});

  @override
  Widget build(BuildContext context) =>
      AppIcon(AppGlyph.next, size: 20, color: context.colors.muted);
}

/// One way onward: an icon, the words and an arrow, never less than 56 high.
class LinkRow extends StatelessWidget {
  const LinkRow(
      {super.key,
      this.glyph,
      this.leading,
      required this.title,
      this.subtitle,
      required this.onTap,
      this.trailing,
      this.arrow = true});

  final AppGlyph? glyph;

  /// A small picture in the icon's place; it stays beside large words too.
  final Widget? leading;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool arrow;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final large = MediaQuery.textScalerOf(context).scale(16) > 21;
    final glyph = this.glyph;
    final slot = context.dependOnInheritedWidgetOfExactType<_IconSlot>()?.width;
    Widget? drawn = large || glyph == null
        ? null
        : AppIcon(glyph, size: 24, color: colors.text);
    if (drawn != null && slot != null) {
      drawn = SizedBox(width: slot, child: Center(child: drawn));
    }
    return ListTile(
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      // Large words need the whole width; the icon makes way for them.
      leading: leading ?? drawn,
      title: Text(title, style: Theme.of(context).textTheme.bodyLarge),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: colors.muted)),
      trailing: trailing ?? (arrow ? const RowArrow() : null),
      onTap: onTap,
    );
  }
}

/// A page title that takes a smaller step of letters instead of being cut.
class BarTitle extends StatelessWidget {
  const BarTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(16) <= 21
          ? Text(text)
          : FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(text));
}
