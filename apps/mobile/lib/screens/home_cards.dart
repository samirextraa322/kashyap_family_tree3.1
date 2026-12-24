import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/arch_frame.dart';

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
/// birthday, the person in the window arch.
class HomeHeroCard extends StatelessWidget {
  const HomeHeroCard(
      {super.key,
      required this.label,
      required this.title,
      required this.lines,
      required this.button,
      this.archName});

  final String label, title;
  final List<String> lines;
  final Widget button;

  /// The birthday person; null draws no arch.
  final String? archName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final person = archName;
    final words = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: theme.textTheme.titleMedium
                  ?.copyWith(color: context.colors.accent)),
          const SizedBox(height: 6),
          Text(title, style: theme.textTheme.headlineMedium),
          const SizedBox(height: 4),
          for (final line in lines)
            Text(line, style: theme.textTheme.bodySmall),
          const SizedBox(height: 18),
          button,
        ]);
    return Container(
      decoration: BoxDecoration(
          color: context.colors.stone, borderRadius: BorderRadius.circular(26)),
      clipBehavior: Clip.antiAlias,
      padding: EdgeInsets.fromLTRB(20, 18, 16, person == null ? 20 : 0),
      child: person == null
          ? Align(alignment: Alignment.centerLeft, child: words)
          : _withArch(context, words, person),
    );
  }

  Widget _withArch(BuildContext context, Widget words, String person) {
    final arch = ArchFrame(
        width: 112,
        height: 156,
        child: HeritageAvatar(name: person, size: 112, arch: true));
    return LayoutBuilder(builder: (context, box) {
      final room = box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
      // Narrow screens and large text: the arch sits under the words.
      if (room < 290) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          words,
          const SizedBox(height: 16),
          Align(alignment: Alignment.center, child: arch),
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
            child: Padding(
                padding: const EdgeInsets.only(bottom: 20), child: words)),
        const SizedBox(width: 12),
        arch,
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
