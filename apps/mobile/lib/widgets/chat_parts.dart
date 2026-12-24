import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/calendar_time.dart';
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';

/// A message's server time as a Nepal wall clock, or null when it has none.
DateTime? chatWallTime(Map<dynamic, dynamic> message) {
  final parsed = DateTime.tryParse(message['createdAt']?.toString() ?? '');
  return parsed == null ? null : nepalWallClock(parsed);
}

/// The Nepal calendar day of a message.
DateTime? chatDay(Map<dynamic, dynamic> message) {
  final wall = chatWallTime(message);
  return wall == null ? null : DateTime.utc(wall.year, wall.month, wall.day);
}

/// "Today", "Yesterday" or the date, between two days of messages.
class ChatDaySeparator extends StatelessWidget {
  const ChatDaySeparator(this.day, {super.key});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final now = nepalWallClock(DateTime.now());
    final age =
        DateTime.utc(now.year, now.month, now.day).difference(day).inDays;
    final label = age == 0
        ? context.launchText(ne: 'आज', en: 'Today')
        : age == 1
            ? context.launchText(ne: 'हिजो', en: 'Yesterday')
            : friendlyDate(day, nepali: context.usesNepali);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: Center(
        child: Semantics(
          header: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            decoration: BoxDecoration(
              color: context.colors.stone,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
        ),
      ),
    );
  }
}

/// Something the signed-in person may do with one message.
class ChatMessageAction {
  const ChatMessageAction({
    required this.label,
    required this.icon,
    required this.run,
  });

  final String label;
  final IconData icon;
  final VoidCallback run;
}

/// The long-press menu of a message.
Future<void> showChatMessageActions(
  BuildContext context,
  List<ChatMessageAction> actions,
) async {
  final chosen = await showModalBottomSheet<ChatMessageAction>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final action in actions)
              ListTile(
                minTileHeight: 56,
                leading: Icon(action.icon, color: context.colors.text),
                title: Text(action.label),
                onTap: () => Navigator.pop(sheetContext, action),
              ),
          ],
        ),
      ),
    ),
  );
  chosen?.run();
}
