import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/calendar_time.dart';
import '../services/event_photo_cache.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/app_dialog.dart';
import '../widgets/content_report_dialog.dart';
import '../widgets/look/app_icon.dart';

/// Full-screen swipeable viewer for an event's photos.
class EventPhotoViewer extends StatefulWidget {
  const EventPhotoViewer({
    super.key,
    required this.api,
    this.family,
    required this.eventId,
    required this.photos,
    required this.initialIndex,
    required this.onRemoved,
  });

  final GenealogyApiService api;
  final FamilyOperation? family;
  final String eventId;
  final List<Map<String, dynamic>> photos;
  final int initialIndex;
  final void Function(String photoId) onRemoved;

  @override
  State<EventPhotoViewer> createState() => _EventPhotoViewerState();
}

class _EventPhotoViewerState extends State<EventPhotoViewer> {
  Future<T> _inFamily<T>(Future<T> Function() work) =>
      widget.family?.run(work) ?? work();
  late final PageController _controller;
  late final List<Map<String, dynamic>> _photos;
  late int _index;
  String? _owner;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _photos = List<Map<String, dynamic>>.from(widget.photos);
    _index = widget.initialIndex.clamp(0, _photos.isEmpty ? 0 : _photos.length - 1);
    _controller = PageController(initialPage: _index);
    _owner = widget.api.chatAccountId;
    widget.api.sessionChanges.addListener(_onSessionChange);
  }

  void _onSessionChange() {
    if (!mounted) return;
    if (widget.api.chatAccountId != _owner) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_onSessionChange);
    _controller.dispose();
    super.dispose();
  }

  String _uploaderLabel(BuildContext context, Map<String, dynamic> photo) {
    final ne = photo['uploaderNameNepali'];
    final en = photo['uploaderNameEnglish'];
    final fallback = photo['uploaderName'];
    final chosen = context.usesNepali ? (ne ?? en ?? fallback) : (en ?? ne ?? fallback);
    if (chosen is String && chosen.trim().isNotEmpty) {
      return chosen.trim();
    }
    return context.launchText(ne: 'परिवार सदस्य', en: 'Family member');
  }

  String _dateLabel(BuildContext context, Map<String, dynamic> photo) {
    final raw = photo['createdAt'];
    final parsed = raw is String ? DateTime.tryParse(raw) : null;
    if (parsed == null) return '';
    final wall = parsed.isUtc ? nepalWallClock(parsed) : parsed;
    return friendlyDate(wall, nepali: context.usesNepali);
  }

  Future<void> _confirmAndDelete() async {
    if (_busy || _photos.isEmpty) return;
    final photo = _photos[_index];
    final photoId = photo['id'];
    final owner = _owner;
    if (photo['canRemove'] != true || photoId is! String || owner == null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AppDialog(
        title: Text(
          dialogContext.launchText(
            ne: 'फोटो हटाउने हो?',
            en: 'Remove this photo?',
          ),
        ),
        content: Text(
          dialogContext.launchText(
            ne: 'यो फोटो कार्यक्रमबाट हटाइनेछ।',
            en: 'This photo will be removed from the event.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(dialogContext.launchText(ne: 'रद्द गर्नुहोस्', en: 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('event-photo-confirm-remove'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(dialogContext.launchText(ne: 'हटाउनुहोस्', en: 'Remove')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (widget.api.chatAccountId != owner) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _inFamily(() async {
        await widget.api.deleteEventPhoto(widget.eventId, photoId, owner);
        EventPhotoCache.of(widget.api).removePhoto(widget.eventId, photoId);
      });
      widget.onRemoved(photoId);
      if (!mounted) return;
      _photos.removeAt(_index);
      if (_photos.isEmpty) {
        await Navigator.of(context).maybePop();
        return;
      }
      final nextIndex = _index >= _photos.length ? _photos.length - 1 : _index;
      setState(() {
        _index = nextIndex;
        _busy = false;
      });
      _controller.jumpToPage(nextIndex);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _reportPhoto() async {
    if (_busy || _photos.isEmpty) return;
    final photo = _photos[_index];
    final photoId = photo['id'];
    final owner = _owner;
    if (photoId is! String || owner == null || widget.api.chatAccountId != owner) {
      return;
    }
    final reason = await askContentReportReason(
      context,
      titleNe: 'फोटो रिपोर्ट गर्नुहोस्',
      titleEn: 'Report photo',
      hintNe: 'के समस्या भयो छोटकरीमा लेख्नुहोस्। यो जिम्मेवार समीक्षकलाई पठाइनेछ।',
      hintEn: 'Briefly explain the problem. A moderator will review it.',
    );
    if (reason == null || !mounted || widget.api.chatAccountId != owner) return;
    final sentText = context.launchText(ne: 'रिपोर्ट पठाइयो।', en: 'Report sent.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _inFamily(() => widget.api.requestJson(
        '/calendar/events/${Uri.encodeComponent(widget.eventId)}/photos/${Uri.encodeComponent(photoId)}/report',
        method: 'POST',
        data: {'reason': reason},
      ));
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(sentText)));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(error, nepali: context.usesNepali);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final photo = _photos.isEmpty ? null : _photos[_index];
    final canRemove = photo?['canRemove'] == true;
    final counter = localDigits(
      '${_photos.isEmpty ? 0 : _index + 1} / ${_photos.length}',
      nepali: context.usesNepali,
    );
    final dateText = photo == null ? '' : _dateLabel(context, photo);
    final uploader = photo == null ? '' : _uploaderLabel(context, photo);
    final caption = dateText.isEmpty ? uploader : '$uploader · $dateText';

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          counter,
          style: const TextStyle(color: Colors.white),
        ),
        actions: [
          if (photo != null)
            IconButton(
              key: const ValueKey('event-photo-report'),
              tooltip: copy(ne: 'फोटो रिपोर्ट गर्नुहोस्', en: 'Report photo'),
              onPressed: _busy ? null : _reportPhoto,
              icon: const AppIcon(AppGlyph.flag, color: Colors.white),
            ),
          if (canRemove)
            IconButton(
              key: const ValueKey('event-photo-delete'),
              tooltip: copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove photo'),
              onPressed: _busy ? null : _confirmAndDelete,
              icon: const AppIcon(AppGlyph.bin, color: Colors.white),
            ),
        ],
      ),
      body: photo == null
          ? const SizedBox.shrink()
          : Column(
              children: [
                if (_busy)
                  const LinearProgressIndicator(
                    backgroundColor: Colors.black,
                    color: Colors.white,
                  ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: _photos.length,
                    onPageChanged: (next) {
                      setState(() {
                        _index = next;
                        _error = null;
                      });
                    },
                    itemBuilder: (context, index) {
                      final item = _photos[index];
                      final photoId = item['id'];
                      final status = item['status'];
                      if (photoId is! String || status != 'READY') {
                        return Center(
                          child: AppIcon(
                            status == 'FAILED'
                                ? AppGlyph.photoOff
                                : AppGlyph.clock,
                            color: Colors.white70,
                            size: 40,
                          ),
                        );
                      }
                      return _EventPhotoFullImage(
                        key: ValueKey('full-$photoId'),
                        api: widget.api,
                        family: widget.family,
                        eventId: widget.eventId,
                        photoId: photoId,
                      );
                    },
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_error != null) ...[
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                          const SizedBox(height: 8),
                        ],
                        Text(
                          caption,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _EventPhotoFullImage extends StatefulWidget {
  const _EventPhotoFullImage({
    super.key,
    required this.api,
    this.family,
    required this.eventId,
    required this.photoId,
  });

  final GenealogyApiService api;
  final FamilyOperation? family;
  final String eventId;
  final String photoId;

  @override
  State<_EventPhotoFullImage> createState() => _EventPhotoFullImageState();
}

class _EventPhotoFullImageState extends State<_EventPhotoFullImage> {
  Uint8List? _bytes;
  bool _failed = false;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_EventPhotoFullImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.family != widget.family ||
        oldWidget.eventId != widget.eventId ||
        oldWidget.photoId != widget.photoId ||
        !identical(oldWidget.api, widget.api)) {
      _load();
    }
  }

  void _load() {
    final serial = ++_serial;
    final owner = widget.api.chatAccountId;
    _failed = false;
    final cache = EventPhotoCache.of(widget.api);
    _bytes = widget.family == null
        ? cache.peek(widget.eventId, widget.photoId, 'display') : null;
    if (_bytes != null || owner == null) return;
    unawaited(
      (widget.family?.run(() => cache.load(widget.eventId, widget.photoId, 'display'))
          ?? cache.load(widget.eventId, widget.photoId, 'display')).catchError((Object _) => null).then((bytes) {
        if (!mounted || serial != _serial || widget.api.chatAccountId != owner) {
          return;
        }
        setState(() {
          _bytes = bytes;
          _failed = bytes == null;
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final width = MediaQuery.sizeOf(context).width;
    final pixels = (width * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(1, 4096);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return AnimatedSwitcher(
      duration: duration,
      child: bytes != null
          ? InteractiveViewer(
              key: ValueKey('loaded-${widget.photoId}'),
              minScale: 1,
              maxScale: 4,
              child: Center(
                child: Image(
                  image: ResizeImage(MemoryImage(bytes), width: pixels),
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
            )
          : Center(
              key: ValueKey('pending-${widget.photoId}'),
              child: _failed
                  ? const AppIcon(
                      AppGlyph.photoOff,
                      color: Colors.white70,
                      size: 40,
                    )
                  : const CircularProgressIndicator(color: Colors.white),
            ),
    );
  }
}
