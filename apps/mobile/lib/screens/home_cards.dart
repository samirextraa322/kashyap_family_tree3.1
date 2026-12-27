import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/look/arch_frame.dart';
import '../widgets/look/event_face.dart';
import '../widgets/look/look_parts.dart';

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
      this.photo,
      this.date,
      this.onTap});

  /// Optional action when tapping the card body outside its buttons.
  final VoidCallback? onTap;

  /// An event's day, beside the words.
  final Widget? date;

  final String label, title;
  final List<String> lines;
  final Widget button;

  /// The question with its answers. Large words put it right under the title,
  /// so it is seen without scrolling on a small phone.
  final Widget? ask;

  /// The birthday person's picture, [faceSize] wide; null draws none.
  final Widget? photo;

  /// Small enough for the name to lead the card, with one thin ring.
  static const faceSize = 68.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final person = photo;
    final ask = this.ask;
    final large = MediaQuery.textScalerOf(context).scale(16) > 21;
    final facts = [
      for (final line in lines) Text(line, style: theme.textTheme.bodySmall),
    ];
    final day = date;
    final head = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: context.colors.accent)),
          const SizedBox(height: 4),
          Text(title,
              style: day != null || large && ask != null
                  ? theme.textTheme.titleLarge
                  : theme.textTheme.headlineMedium),
          if (!(large && ask != null)) ...[
            const SizedBox(height: 4),
            ...facts,
          ],
        ]);
    final words = Column(
        crossAxisAlignment: day == null
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          day == null
              ? head
              // Large words: the answers come first, so no temple and no tile
              // above them would help.
              : large
                  ? head
                  : EventFace(
                      date: day, words: head, temple: EventFace.fits(title)),
          if (large && ask != null) ...[
            const SizedBox(height: 4),
            ask,
            const SizedBox(height: 12),
            ...facts,
            const SizedBox(height: 4),
          ] else ...[
            const SizedBox(height: 14),
            if (ask != null) ask,
          ],
          Align(alignment: AlignmentDirectional.centerStart, child: button),
        ]);
    final inner = Padding(
      padding: EdgeInsets.fromLTRB(
          16, large ? 10 : 16, 16, person == null ? 14 : 0),
      child: person == null ? words : _withPhoto(context, words, person),
    );
    return SoftCard(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? inner
            : InkWell(
                onTap: onTap,
                child: inner,
              ));
  }

  Widget _withPhoto(BuildContext context, Widget words, Widget person) {
    final frame = RoundFrame(size: faceSize, child: person);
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
