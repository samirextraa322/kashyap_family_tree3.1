import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../services/event_card_image.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/event_share_card.dart';
import 'access_invite_screen.dart';
import 'events/event_text.dart';

/// Optional renderer override for rendering the event card to PNG bytes.
typedef EventCardImageRenderer = Future<Uint8List?> Function(
  GlobalKey cardKey,
  BuildContext context,
);

/// Opens a preview sheet showing the [EventShareCard] and the exact message
/// that will be sent. Nothing is shared until the member taps a button.
///
/// Reuses the event page's existing date, venue and share-text formatters.
/// Pass [link] only when an approved public link exists; when null, no link is
/// shown on the card or in the text.
Future<void> showEventCardPreview(
  BuildContext context, {
  required Map<dynamic, dynamic> event,
  bool justSaved = false,
  String? link,
  MethodChannel shareChannel = inviteShareChannel,
  EventCardImageRenderer? imageRenderer,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: context.colors.sheet,
    builder: (_) => EventCardPreviewSheet(
      event: event,
      justSaved: justSaved,
      link: link,
      shareChannel: shareChannel,
      imageRenderer: imageRenderer,
    ),
  );
}

/// Bottom-sheet body showing the shareable event picture, the exact message
/// sent with it, one primary Share button and a quiet text-only option.
class EventCardPreviewSheet extends StatefulWidget {
  const EventCardPreviewSheet({
    super.key,
    required this.event,
    this.justSaved = false,
    this.link,
    this.shareChannel = inviteShareChannel,
    this.imageRenderer,
  });

  final Map<dynamic, dynamic> event;

  /// Shown right after the member saved a new event.
  final bool justSaved;
  final String? link;
  final MethodChannel shareChannel;
  final EventCardImageRenderer? imageRenderer;

  @override
  State<EventCardPreviewSheet> createState() => _EventCardPreviewSheetState();
}

enum _ShareStatus { imageFallback, shareFailed }

class _EventCardPreviewSheetState extends State<EventCardPreviewSheet> {
  final GlobalKey _cardKey = GlobalKey();
  bool _busy = false;
  _ShareStatus? _status;

  String? _cleanLink() {
    final raw = widget.link;
    if (raw == null) {
      return null;
    }
    return normalizedInviteDownloadUrl(raw);
  }

  String? _cleanVenue() {
    final raw = widget.event['location'];
    if (raw is! String) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String _eventTitle(BuildContext context) {
    final raw = widget.event['title'];
    if (raw is String && raw.trim().isNotEmpty) {
      return raw.trim();
    }
    return context.launchText(ne: 'कार्यक्रम', en: 'Event');
  }

  String _shareText(BuildContext context) {
    return buildEventShareText(
      context,
      widget.event,
      downloadUrl: _cleanLink() ?? '',
    );
  }

  Future<bool> _invokeTextShare({
    required String shareText,
    required String chooserTitle,
  }) async {
    try {
      await widget.shareChannel.invokeMethod<Object?>('shareText', {
        'text': shareText,
        'chooserTitle': chooserTitle,
      });
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<Uint8List?> _renderCardPng(BuildContext context) async {
    try {
      final renderer = widget.imageRenderer;
      if (renderer != null) {
        return await renderer(_cardKey, context);
      }
      final photoReady = await waitForEventCardPhoto(context);
      if (!photoReady || !mounted) {
        return null;
      }
      return await captureBoundaryPng(_cardKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> _shareCard() async {
    if (_busy) {
      return;
    }
    final copy = context.launchText;
    final shareText = _shareText(context);
    final chooserTitle = copy(ne: 'कार्यक्रम पठाउनुहोस्', en: 'Share event');
    setState(() {
      _busy = true;
      _status = null;
    });

    final bytes = await _renderCardPng(context);
    if (!mounted) {
      return;
    }

    final validPng = bytes != null &&
        bytes.length <= eventCardMaxPngBytes &&
        hasValidPngSignature(bytes);

    if (validPng) {
      try {
        await widget.shareChannel.invokeMethod<Object?>('shareImage', {
          'bytes': bytes,
          'text': shareText,
          'chooserTitle': chooserTitle,
        });
        if (mounted) {
          setState(() => _busy = false);
          Navigator.of(context).pop();
        }
        return;
      } on PlatformException {
        // Fall through to text-only share with a clear message.
      } on MissingPluginException {
        // Fall through to text-only share with a clear message.
      }
    }

    final textShared = await _invokeTextShare(
      shareText: shareText,
      chooserTitle: chooserTitle,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = false;
      _status =
          textShared ? _ShareStatus.imageFallback : _ShareStatus.shareFailed;
    });
  }

  Future<void> _shareTextOnly() async {
    if (_busy) {
      return;
    }
    final copy = context.launchText;
    final shareText = _shareText(context);
    final chooserTitle = copy(ne: 'कार्यक्रम पठाउनुहोस्', en: 'Share event');
    setState(() {
      _busy = true;
      _status = null;
    });

    final textShared = await _invokeTextShare(
      shareText: shareText,
      chooserTitle: chooserTitle,
    );
    if (!mounted) {
      return;
    }
    if (textShared) {
      setState(() => _busy = false);
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _status = _ShareStatus.shareFailed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final shareText = _shareText(context);
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context, theme),
          const SizedBox(height: 4),
          Text(
            copy(
              ne: 'यो सन्देश पाउने जोसुकैले मिति र ठाउँ पढ्न सक्छन्।',
              en: 'Anyone who gets this message can read the date and place.',
            ),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          Center(child: _buildCardPreview(context)),
          const SizedBox(height: 16),
          _buildMessageBox(context, theme, shareText),
          if (_status != null) ...[
            const SizedBox(height: 12),
            _buildStatusBanner(context, theme, _status!),
          ],
          const SizedBox(height: 16),
          _buildActions(context),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ThemeData theme) {
    final copy = context.launchText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            widget.justSaved
                ? switch (widget.event['invitedCount']) {
                    final num count when count > 0 => copy(
                        ne: 'निम्तो पठाइयो। एप नचलाउनेलाई यो कार्ड पठाउनुहोस्।',
                        en: 'Invitations sent. Send this card to those without the app.'),
                    _ => copy(
                        ne: 'कार्यक्रम बन्यो। परिवारलाई खबर गर्नुहोस्।',
                        en: 'Event saved. Tell your family.'),
                  }
                : copy(ne: 'कार्यक्रम कार्ड पठाउनुहोस्', en: 'Share event card'),
            style: theme.textTheme.titleLarge,
          ),
        ),
        IconButton(
          key: const ValueKey('event-card-close'),
          tooltip: copy(ne: 'बन्द गर्नुहोस्', en: 'Close'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: AppIcon(AppGlyph.close, color: context.colors.text),
        ),
      ],
    );
  }

  Widget _buildCardPreview(BuildContext context) {
    final copy = context.launchText;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: context.colors.text.withValues(alpha: 0.08),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          // One layer, or the covered strip shows through at the corners.
          clipBehavior: Clip.antiAliasWithSaveLayer,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Stack(
              children: [
                RepaintBoundary(
                  key: _cardKey,
                  child: EventShareCard(
                    title: _eventTitle(context),
                    dateLine: eventDateText(context, widget.event),
                    venue: _cleanVenue(),
                    brandName:
                        copy(ne: 'वंशज', en: 'Bansaj'),
                    link: _cleanLink(),
                  ),
                ),
                // The woven strip belongs to the picture that is sent, not to
                // the app's own screens: covered here, outside the picture.
                const Positioned(
                  key: ValueKey('event-card-strip-cover'),
                  top: 0,
                  left: 0,
                  right: 0,
                  // One more, so no hair of it shows when the card is made smaller.
                  height: EventShareCard.ribbonHeight + 1,
                  child: ColoredBox(color: EventShareCard.paper),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMessageBox(
    BuildContext context,
    ThemeData theme,
    String shareText,
  ) {
    final copy = context.launchText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          copy(
            ne: 'साथै पठाइने सन्देश',
            en: 'Message sent with the picture',
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.colors.stone,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            shareText,
            key: const ValueKey('event-card-share-text'),
            style: theme.textTheme.bodyMedium,
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBanner(
    BuildContext context,
    ThemeData theme,
    _ShareStatus status,
  ) {
    final copy = context.launchText;
    final isFallback = status == _ShareStatus.imageFallback;
    final message = isFallback
        ? copy(
            ne: 'फोटो तयार भएन। सन्देश मात्र पठाउन खोलियो।',
            en: 'Could not share the picture. Opened as text instead.',
          )
        : copy(
            ne: 'पठाउने विकल्प खुल्न सकेन। फेरि प्रयास गर्नुहोस्।',
            en: 'Could not open sharing. Please try again.',
          );
    return Container(
      key: const ValueKey('event-card-status'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isFallback ? context.colors.marigoldSoft : context.colors.softPeach,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        message,
        style: theme.textTheme.bodySmall?.copyWith(
          color: isFallback ? context.colors.marigoldInk : context.colors.accent,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildActions(BuildContext context) {
    final copy = context.launchText;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton(
          key: const ValueKey('event-card-share-button'),
          onPressed: _busy ? null : _shareCard,
          style: FilledButton.styleFrom(
            disabledBackgroundColor: AppTheme.sindoor.withValues(alpha: 0.78),
            disabledForegroundColor: Colors.white,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_busy && !reduceMotion)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              else if (!_busy)
                const AppIcon(
                  AppGlyph.share,
                  size: 20,
                  color: Colors.white,
                ),
              if (!(_busy && reduceMotion)) const SizedBox(width: 8),
              Flexible(
                child: Text(
                  _busy
                      ? copy(ne: 'तयार हुँदैछ…', en: 'Preparing…')
                      : copy(ne: 'पठाउनुहोस्', en: 'Share'),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        TextButton(
          key: const ValueKey('event-card-share-text-only'),
          onPressed: _busy ? null : _shareTextOnly,
          style: TextButton.styleFrom(
            foregroundColor: context.colors.muted,
          ),
          child: Text(
            copy(
              ne: 'सन्देश मात्र पठाउनुहोस्',
              en: 'Send as text only',
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}
