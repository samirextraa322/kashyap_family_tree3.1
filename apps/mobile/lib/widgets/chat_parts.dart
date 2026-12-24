import 'look/app_icon.dart';
import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';

/// A message's server time on this phone's clock, or null when it has none.
/// Family abroad reads chats in their own time; events stay in Nepal time.
DateTime? chatWallTime(Map<dynamic, dynamic> message) {
  final parsed = DateTime.tryParse(message['createdAt']?.toString() ?? '');
  return parsed?.toLocal();
}

/// The calendar day of a message on this phone.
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
    final now = DateTime.now();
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

/// Derives the neutral message kind from a loaded message map.
String chatMessageKind(Map<dynamic, dynamic> message) {
  if (message['eventCard'] is Map) return 'EVENT';
  final attachment = message['attachment'];
  if (attachment is Map) {
    final mime = attachment['mimeType']?.toString() ?? '';
    if (mime == 'audio/mp4') return 'VOICE';
    if (mime.startsWith('image/')) return 'PHOTO';
    return 'FILE';
  }
  return 'TEXT';
}

/// Single-line preview text for a quoted message or search item.
String chatQuotePreview(
  BuildContext context, {
  required String kind,
  String? content,
}) {
  final copy = context.launchText;
  return switch (kind) {
    'PHOTO' => copy(ne: 'फोटो', en: 'Photo'),
    'VOICE' => copy(ne: 'आवाज सन्देश', en: 'Voice message'),
    'EVENT' => copy(ne: 'कार्यक्रम', en: 'Event'),
    'FILE' => copy(ne: 'फाइल', en: 'File'),
    _ => () {
        final cleaned =
            (content ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
        return cleaned.isEmpty
            ? copy(ne: 'सन्देश', en: 'Message')
            : cleaned;
      }(),
  };
}

/// Calm divider marking the first unread message when opening a conversation.
class ChatNewMessagesLine extends StatelessWidget {
  const ChatNewMessagesLine({super.key});

  @override
  Widget build(BuildContext context) {
    final label = context.launchText(ne: 'नयाँ सन्देशहरू', en: 'New messages');
    return Padding(
      key: const ValueKey('chat-new-messages-line'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Semantics(
        header: true,
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              Expanded(
                  child: Divider(color: context.colors.accent, thickness: 1)),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints:
                    BoxConstraints(maxWidth: constraints.maxWidth * 0.72),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                  decoration: BoxDecoration(
                    color: context.colors.softPeach,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.colors.accent,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                  child: Divider(color: context.colors.accent, thickness: 1)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Quoted message shown inside a sent reply bubble.
class ChatReplyQuoteCard extends StatelessWidget {
  const ChatReplyQuoteCard({
    super.key,
    required this.available,
    this.senderLabel,
    this.previewText,
    this.onTap,
  });

  final bool available;
  final String? senderLabel;
  final String? previewText;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final body = available
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (senderLabel != null && senderLabel!.isNotEmpty)
                Text(
                  senderLabel!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.colors.accent,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              if (previewText != null && previewText!.isNotEmpty)
                Text(
                  previewText!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.colors.text,
                      ),
                ),
            ],
          )
        : Text(
            copy(ne: 'सन्देश उपलब्ध छैन', en: 'Message not available'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.colors.muted,
                  fontStyle: FontStyle.italic,
                ),
          );

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: context.colors.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: available ? onTap : null,
          child: IntrinsicHeight(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 3.5,
                  color: available
                      ? context.colors.accent
                      : context.colors.muted,
                ),
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 36),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                      child: body,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reply preview bar shown directly above the message composer.
class ChatReplyComposerBar extends StatelessWidget {
  const ChatReplyComposerBar({
    super.key,
    required this.senderLabel,
    required this.previewText,
    required this.onCancel,
  });

  final String senderLabel;
  final String previewText;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Padding(
      key: const ValueKey('chat-reply-composer-bar'),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: context.colors.stone,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 3.5, color: context.colors.accent),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          senderLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: context.colors.accent,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        Text(
                          previewText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: context.colors.text,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
                Center(
                  child: IconButton(
                    key: const Key('chat-reply-cancel'),
                    tooltip: copy(ne: 'जवाफ रद्द गर्नुहोस्', en: 'Cancel reply'),
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: onCancel,
                    icon: Icon(Icons.close,
                        size: 20, color: context.colors.muted),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lets sighted touch users swipe right gently on a bubble to reply without
/// deleting or moving it. Screen readers use the custom semantic action instead.
class ChatSwipeToReply extends StatefulWidget {
  const ChatSwipeToReply({
    super.key,
    required this.enabled,
    required this.onReply,
    required this.child,
  });

  final bool enabled;
  final VoidCallback onReply;
  final Widget child;

  @override
  State<ChatSwipeToReply> createState() => _ChatSwipeToReplyState();
}

class _ChatSwipeToReplyState extends State<ChatSwipeToReply> {
  static const double _triggerOffset = 48;
  static const double _maxOffset = 64;
  double _offset = 0;
  bool _triggered = false;

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    final next = (_offset + details.delta.dx).clamp(0.0, _maxOffset);
    if (next == _offset) return;
    setState(() {
      _offset = next;
      if (!_triggered && _offset >= _triggerOffset) {
        _triggered = true;
      }
    });
  }

  void _onDragEnd(DragEndDetails details) {
    if (!widget.enabled) return;
    final shouldReply = _offset >= _triggerOffset;
    setState(() {
      _offset = 0;
      _triggered = false;
    });
    if (shouldReply) widget.onReply();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final progress = (_offset / _triggerOffset).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: () => setState(() {
        _offset = 0;
        _triggered = false;
      }),
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (_offset > 4)
            Positioned(
              left: 4,
              child: Opacity(
                opacity: progress,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: _triggered
                        ? context.colors.softPeach
                        : context.colors.stone,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.reply_outlined,
                    size: 18,
                    color: _triggered
                        ? context.colors.accent
                        : context.colors.muted,
                  ),
                ),
              ),
            ),
          AnimatedContainer(
            duration:
                _offset == 0 ? const Duration(milliseconds: 140) : Duration.zero,
            curve: Curves.easeOut,
            transform: Matrix4.translationValues(_offset, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

/// Plain bottom sheet for choosing how long to mute a conversation.
Future<String?> showChatMuteSheet(
  BuildContext context, {
  required bool isMuted,
}) {
  final copy = context.launchText;
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                copy(ne: 'सूचना बन्द गर्नुहोस्', en: 'Mute notifications'),
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
            ),
            ListTile(
              minTileHeight: 56,
              leading: Icon(Icons.notifications_off_outlined,
                  color: sheetContext.colors.text),
              title: Text(copy(ne: '८ घण्टा', en: '8 hours')),
              onTap: () => Navigator.pop(sheetContext, '8h'),
            ),
            ListTile(
              minTileHeight: 56,
              leading: Icon(Icons.notifications_off_outlined,
                  color: sheetContext.colors.text),
              title: Text(copy(ne: '१ हप्ता', en: '1 week')),
              onTap: () => Navigator.pop(sheetContext, '1w'),
            ),
            ListTile(
              minTileHeight: 56,
              leading: Icon(Icons.notifications_off_outlined,
                  color: sheetContext.colors.text),
              title: Text(
                copy(ne: 'मैले नखोलेसम्म', en: 'Until I turn it on'),
              ),
              onTap: () => Navigator.pop(sheetContext, 'forever'),
            ),
            if (isMuted) ...[
              Divider(height: 1, color: sheetContext.colors.outline),
              ListTile(
                minTileHeight: 56,
                leading: Icon(Icons.notifications_outlined,
                    color: sheetContext.colors.accent),
                title: Text(
                  copy(
                    ne: 'सूचना फेरि खोल्नुहोस्',
                    en: 'Turn notifications back on',
                  ),
                ),
                onTap: () => Navigator.pop(sheetContext, 'off'),
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
}

/// Round button shown when scrolled up in a chat, with the count of new messages.
class ChatJumpToNewestButton extends StatelessWidget {
  const ChatJumpToNewestButton({
    super.key,
    required this.count,
    required this.onPressed,
  });

  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final tooltip = copy(ne: 'नयाँ सन्देशमा जानुहोस्', en: 'Jump to newest');
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Material(
          color: context.colors.surface,
          elevation: 2,
          shape: CircleBorder(
            side: BorderSide(color: context.colors.outline),
          ),
          child: IconButton(
            key: const Key('chat-jump-to-newest'),
            tooltip: tooltip,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onPressed,
            icon: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: context.colors.text,
              size: 26,
            ),
          ),
        ),
        if (count > 0)
          Positioned(
            right: -2,
            top: -6,
            child: IgnorePointer(
              child: Container(
                constraints:
                    const BoxConstraints(minWidth: 22, minHeight: 22),
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.sindoor,
                  borderRadius: BorderRadius.circular(11),
                ),
                alignment: Alignment.center,
                child: Text(
                  localDigits('$count', nepali: context.usesNepali),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The one back arrow of the chat pages; null where there is no page to go back to.
Widget? chatBackButton(BuildContext context) =>
    Navigator.maybeOf(context)?.canPop() == true
        ? IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => Navigator.maybeOf(context)?.pop(),
            icon: const AppIcon(AppGlyph.back, size: 24),
          )
        : null;

/// Text boxes filled like the search on Messages, without an outline until used.
class SoftFields extends StatelessWidget {
  final Widget child;
  const SoftFields({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final none = OutlineInputBorder(
        borderRadius: BorderRadius.circular(25), borderSide: BorderSide.none);
    return Theme(
      data: theme.copyWith(
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          fillColor: context.colors.stone,
          border: none,
          enabledBorder: none,
          focusedBorder: none.copyWith(
              borderSide: BorderSide(color: context.colors.accent, width: 1.5)),
        ),
      ),
      child: child,
    );
  }
}
