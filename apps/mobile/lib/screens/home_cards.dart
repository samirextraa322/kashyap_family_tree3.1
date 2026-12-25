import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/look/arch_frame.dart';
import '../widgets/look/look_parts.dart';

/// The greeting with the round buttons beside it. With large text the buttons
/// move above the greeting so names keep the whole width.
class HomeHeader extends StatelessWidget {
  const HomeHeader(
      {super.key, required this.greeting, this.leading, this.actions});

  final Widget greeting;
  final Widget? leading;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final start = leading;
    final end = actions ?? const <Widget>[];
    if (start == null && end.isEmpty) return greeting;
    final buttons = [
      for (final action in end)
        Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Semantics(container: true, child: action)),
    ];
    if (MediaQuery.textScalerOf(context).scale(10) > 12) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (start != null) Semantics(container: true, child: start),
          const Spacer(),
          ...buttons,
        ]),
        greeting,
      ]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (start != null)
        Padding(padding: const EdgeInsets.only(right: 6), child: start),
      Expanded(child: greeting),
      ...buttons,
    ]);
  }
}

/// The big card at the top of Home: a few words, one button and, for a
/// birthday, the person's round photo.
class HomeHeroCard extends StatelessWidget {
  const HomeHeroCard(
      {super.key,
      required this.label,
      required this.title,
      required this.lines,
      required this.button,
      this.ask,
      this.photo});

  final String label, title;
  final List<String> lines;
  final Widget button;

  /// The question with its answers. Large words put it right under the title,
  /// so it is seen without scrolling on a small phone.
  final Widget? ask;

  /// The birthday person's picture, 112 wide; null draws none.
  final Widget? photo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final person = photo;
    final ask = this.ask;
    final large = MediaQuery.textScalerOf(context).scale(16) > 21;
    final facts = [
      for (final line in lines) Text(line, style: theme.textTheme.bodySmall),
    ];
    final words = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: context.colors.accent)),
          const SizedBox(height: 4),
          Text(title,
              style: large && ask != null
                  ? theme.textTheme.titleLarge
                  : theme.textTheme.headlineMedium),
          if (large && ask != null) ...[
            const SizedBox(height: 8),
            ask,
            const SizedBox(height: 12),
            ...facts,
            const SizedBox(height: 4),
          ] else ...[
            const SizedBox(height: 4),
            ...facts,
            const SizedBox(height: 16),
            if (ask != null) ask,
          ],
          button,
        ]);
    return OnCard(
        child: Container(
      decoration: BoxDecoration(
          color: context.colors.stone, borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      padding: EdgeInsets.fromLTRB(20, 18, 16, person == null ? 20 : 0),
      child: person == null
          ? Align(alignment: Alignment.centerLeft, child: words)
          : _withPhoto(context, words, person),
    ));
  }

  Widget _withPhoto(BuildContext context, Widget words, Widget person) {
    final frame = RoundFrame(
        size: 112,
        child: person);
    return LayoutBuilder(builder: (context, box) {
      final room = box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
      // Narrow screens and large text: the photo sits under the words.
      if (room < 290) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          words,
          const SizedBox(height: 16),
          Align(alignment: Alignment.center, child: frame),
          const SizedBox(height: 18),
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
            child: Padding(
                padding: const EdgeInsets.only(bottom: 20), child: words)),
        const SizedBox(width: 12),
        Padding(padding: const EdgeInsets.only(bottom: 16), child: frame),
      ]);
    });
  }
}

/// A section title with one quiet action at its end.
class HomeSectionTitle extends StatelessWidget {
  const HomeSectionTitle(this.title, {super.key, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (title.isNotEmpty)
              Semantics(
                header: true,
                child: Text(title,
                    style: Theme.of(context).textTheme.titleLarge)),
            if (action != null) action!,
          ],
        ),
      );
}
