import 'package:flutter/material.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';

/// Top-right Messages icon button (48 dp target) with optional unread badge.
/// Shows no badge when signed out, not admitted, or unread count is 0.
class MessagesIconButton extends StatelessWidget {
  const MessagesIconButton({
    super.key,
    required this.unreadCount,
    required this.onPressed,
  });

  final int unreadCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final label = copy(ne: 'सन्देश', en: 'Messages');
    final semanticsLabel = unreadCount > 0
        ? copy(
            ne: 'सन्देश, ${context.bsNumber(unreadCount)} नपढिएका',
            en: 'Messages, $unreadCount unread',
          )
        : label;
    final iconWidget = unreadCount > 0
        ? Badge(
            key: const ValueKey('messages-unread-badge'),
            label: Text(context.bsNumber(unreadCount)),
            child: const Icon(Icons.chat_bubble_outline),
          )
        : const Icon(Icons.chat_bubble_outline);
    return Semantics(
      label: semanticsLabel,
      button: true,
      onTap: onPressed,
      child: ExcludeSemantics(
        child: IconButton(
          key: const ValueKey('appbar-messages-button'),
          tooltip: label,
          onPressed: onPressed,
          icon: iconWidget,
        ),
      ),
    );
  }
}
