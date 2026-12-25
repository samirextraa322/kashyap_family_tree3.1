import 'package:flutter/material.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';

/// The icons at the top of a page: no ground of their own, except over a photo
/// or the tree.
ButtonStyle roundIconStyle(BuildContext context, [Color? background]) =>
    IconButton.styleFrom(
        backgroundColor: background ?? Colors.transparent,
        foregroundColor: context.colors.text,
        minimumSize: const Size(48, 48));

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
    final button = IconButton(
      key: const ValueKey('appbar-messages-button'),
      tooltip: label,
      style: roundIconStyle(context),
      onPressed: onPressed,
      icon: AppIcon(AppGlyph.chat, size: 24, color: context.colors.text),
    );
    return Semantics(
      // Its own item for a screen reader, not part of the text around it.
      container: true,
      label: semanticsLabel,
      button: true,
      onTap: onPressed,
      child: ExcludeSemantics(
        // On the corner of the button, clear of the picture in it.
        child: unreadCount > 0
            ? Badge(
                key: const ValueKey('messages-unread-badge'),
                backgroundColor: AppTheme.sindoor,
                textStyle: Theme.of(context)
                    .textTheme
                    .labelSmall
                    ?.copyWith(height: 1.2),
                offset: const Offset(2, -4),
                label: MediaQuery.withNoTextScaling(
                    child: Text(context.bsNumber(unreadCount))),
                child: button,
              )
            : button,
      ),
    );
  }
}
