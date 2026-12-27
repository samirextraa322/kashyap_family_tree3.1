import 'package:flutter/material.dart';


/// The top of an event's card: the day, the words and, where there is room
/// beside them, a temple.
class EventFace extends StatelessWidget {
  const EventFace(
      {super.key,
      required this.date,
      required this.words,
      this.temple = false});

  static const picture = 'assets/heritage/temple_cut.webp';

  /// Not every family goes to a temple: only an event that calls itself a
  /// puja, as the app's own "Puja" choice does, gets the picture.
  static bool fits(String title) =>
      title.contains('पूजा') ||
      RegExp(r'\bpuja\b', caseSensitive: false).hasMatch(title);

  final Widget date, words;
  final bool temple;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) {
        final room = box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
        // Narrow screens and large words: the date over the words.
        if (room < 210) {
          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [date, const SizedBox(height: 8), words]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          date,
          const SizedBox(width: 14),
          Expanded(child: words),
          if (temple && room >= 270) ...[
            const SizedBox(width: 4),
            ExcludeSemantics(
                child: Image.asset(picture,
                    key: const ValueKey('event-temple'),
                    width: 72,
                    height: 84,
                    fit: BoxFit.contain,
                    alignment: Alignment.bottomRight,
                    cacheHeight:
                        (84 * MediaQuery.devicePixelRatioOf(context)).round(),
                    // The evening light is in the picture already.
                    opacity: AlwaysStoppedAnimation(
                        Theme.of(context).brightness == Brightness.dark
                            ? 1
                            : .9))),
          ],
        ]);
      });
}

