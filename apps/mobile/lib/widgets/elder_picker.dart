import 'package:flutter/material.dart';

import '../services/elder_answers.dart';
import 'look/app_icon.dart';

/// Choose who to ask, or who to tell a story to.
Future<ElderChoice?> pickElder(
        BuildContext context, String title, List<ElderChoice> choices) =>
    showModalBottomSheet<ElderChoice>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * 0.75),
          child: ListView(shrinkWrap: true, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child:
                  Text(title, style: Theme.of(sheet).textTheme.titleLarge),
            ),
            for (final choice in choices)
              ListTile(
                key: ValueKey('elder-choice-${choice.personId}'),
                title: Text(choice.name(sheet)),
                trailing: const AppIcon(AppGlyph.next),
                onTap: () => Navigator.pop(sheet, choice),
              ),
          ]),
        ),
      ),
    );
