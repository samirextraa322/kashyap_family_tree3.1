import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../screens/event_photo_viewer.dart';
import '../services/event_photo_cache.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';

/// The "Photos" / "फोटो" section on an event detail page.
class EventPhotosSection extends StatefulWidget {
  const EventPhotosSection({
    super.key,
    required this.api,
    this.family,
    required this.eventId,
    required this.canAdd,
    this.pickerChannel = defaultPickerChannel,
  });

  static const defaultPickerChannel = MethodChannel('kashyap/chat_attachments');
  static const _maxBase64Length = 6990508;
  static const _maxBytes = 5 * 1024 * 1024;
  static const _allowedMimeTypes = ['image/png', 'image/jpeg', 'image/webp'];
  static const _maxPollAttempts = 6;
  static const _maxBatch = 20;
  static const _pollInterval = Duration(seconds: 5);

  final GenealogyApiService api;
  final FamilyOperation? family;
  final String eventId;
  final bool canAdd;
  final MethodChannel pickerChannel;

  @override
  State<EventPhotosSection> createState() => _EventPhotosSectionState();
}

class _EventPhotosSectionState extends State<EventPhotosSection> {
  Future<T> _inFamily<T>(Future<T> Function() work) =>
      widget.family?.run(work) ?? work();
  String? _owner;
  bool _loaded = false;
  bool _hidden = false;
  bool _loadingMore = false;
  int _uploadingCount = 0;
  int _pollAttempts = 0;
  int _epoch = 0;
  String? _nextBefore;
  String? _error;
  Timer? _pollTimer;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _owner = widget.api.chatAccountId;
    widget.api.sessionChanges.addListener(_onSessionChange);
    _loadInitial();
  }

  @override
  void didUpdateWidget(EventPhotosSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.api, widget.api)) {
      oldWidget.api.sessionChanges.removeListener(_onSessionChange);
      widget.api.sessionChanges.addListener(_onSessionChange);
      _resetAndReload();
    } else if (oldWidget.family != widget.family ||
        oldWidget.eventId != widget.eventId) {
      _resetAndReload();
    }
  }

  @override
  void dispose() {
    _epoch++;
    _pollTimer?.cancel();
    widget.api.sessionChanges.removeListener(_onSessionChange);
    super.dispose();
  }

  void _onSessionChange() {
    if (!mounted) return;
    if (widget.api.chatAccountId != _owner) {
      _resetAndReload();
    }
  }

  void _resetAndReload() {
    _epoch++;
    _pollTimer?.cancel();
    _owner = widget.api.chatAccountId;
    _loaded = false;
    _hidden = false;
    _loadingMore = false;
    _uploadingCount = 0;
    _pollAttempts = 0;
    _nextBefore = null;
    _error = null;
    _items = [];
    if (mounted) {
      setState(() {});
    }
    _loadInitial();
  }

  bool _isCurrent(int epoch, String owner) =>
      mounted && epoch == _epoch && widget.api.chatAccountId == owner;

  List<Map<String, dynamic>> _parseItems(Object? raw) {
    if (raw is! List) return [];
    final out = <Map<String, dynamic>>[];
    for (final entry in raw) {
      if (entry is Map && entry['id'] is String && entry['status'] is String) {
        out.add(Map<String, dynamic>.from(entry));
      }
    }
    return out;
  }

  Future<void> _loadInitial({bool isPoll = false}) async {
    final owner = _owner;
    if (owner == null) {
      if (mounted) {
        setState(() {
          _hidden = true;
          _loaded = true;
        });
      }
      return;
    }
    final epoch = isPoll ? _epoch : ++_epoch;
    try {
      final response = await _inFamily(() => widget.api.listEventPhotos(widget.eventId, owner));
      if (!_isCurrent(epoch, owner)) return;
      final refreshed = _parseItems(response['items']);
      final nextBefore = response['nextBefore'] is String
          ? response['nextBefore'] as String
          : null;
      setState(() {
        if (isPoll && _items.length > refreshed.length) {
          final seen = <String>{
            for (final item in refreshed) item['id'] as String,
          };
          _items = [
            ...refreshed,
            ..._items.where((item) => !seen.contains(item['id'])),
          ];
        } else {
          _items = refreshed;
          _nextBefore = nextBefore;
        }
        _loaded = true;
        _hidden = false;
        if (!isPoll) _pollAttempts = 0;
      });
      _schedulePollIfNeeded();
    } catch (_) {
      if (!_isCurrent(epoch, owner)) return;
      if (!_loaded) {
        setState(() {
          _hidden = true;
          _loaded = true;
        });
      } else if (isPoll) {
        _schedulePollIfNeeded();
      }
    }
  }

  void _schedulePollIfNeeded() {
    _pollTimer?.cancel();
    final hasProcessing = _items.any((item) => item['status'] == 'PROCESSING');
    if (!hasProcessing) {
      _pollAttempts = 0;
      return;
    }
    if (_pollAttempts >= EventPhotosSection._maxPollAttempts) {
      return;
    }
    _pollTimer = Timer(EventPhotosSection._pollInterval, () {
      if (!mounted || _owner == null || widget.api.chatAccountId != _owner) {
        return;
      }
      _pollAttempts++;
      unawaited(_loadInitial(isPoll: true));
    });
  }

  Future<void> _loadMore() async {
    final owner = _owner;
    final before = _nextBefore;
    if (_loadingMore || owner == null || before == null) return;
    final epoch = _epoch;
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      final response = await _inFamily(() => widget.api.listEventPhotos(
        widget.eventId,
        owner,
        before: before,
      ));
      if (!_isCurrent(epoch, owner)) return;
      final extra = _parseItems(response['items']);
      final seen = <String>{for (final item in _items) item['id'] as String};
      setState(() {
        _items = [
          ..._items,
          ...extra.where((item) => !seen.contains(item['id'])),
        ];
        _nextBefore = response['nextBefore'] is String
            ? response['nextBefore'] as String
            : null;
        _loadingMore = false;
      });
      _schedulePollIfNeeded();
    } catch (error) {
      if (!mounted || !_isCurrent(epoch, owner)) return;
      setState(() {
        _loadingMore = false;
        _error = friendlyError(error, nepali: context.usesNepali);
      });
    }
  }

  String _generateUuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  /// Opens the phone's photo picker. Returns one reader per chosen photo, so
  /// large photos are opened one at a time instead of all being held in memory.
  Future<List<Future<Map<String, String>?> Function()>> _choosePhotos() async {
    final channel = widget.pickerChannel;
    try {
      final chosen = await channel.invokeListMethod<String>('pickPhotos');
      return [
        for (final id in chosen ?? const <String>[])
          () => channel.invokeMapMethod<String, String>('readPhoto', id),
      ];
    } on MissingPluginException {
      // iPhones still pick one photo at a time.
      final file =
          await channel.invokeMapMethod<String, String>('pickPhoto');
      return [if (file != null) () async => file];
    }
  }

  static bool _usable(Map<String, String>? file) {
    final data = file?['dataBase64'];
    if (data == null ||
        data.isEmpty ||
        data.length > EventPhotosSection._maxBase64Length ||
        !EventPhotosSection._allowedMimeTypes.contains(file!['mimeType'])) {
      return false;
    }
    try {
      final bytes = base64Decode(data);
      return bytes.isNotEmpty && bytes.length <= EventPhotosSection._maxBytes;
    } on FormatException {
      return false;
    }
  }

  Future<void> _addPhotos() async {
    final owner = _owner;
    if (!widget.canAdd ||
        _uploadingCount > 0 ||
        owner == null ||
        widget.api.chatAccountId != owner) {
      return;
    }
    final epoch = _epoch;
    setState(() => _error = null);
    final List<Future<Map<String, String>?> Function()> chosen;
    try {
      chosen = await _choosePhotos();
    } catch (error) {
      if (!mounted || !_isCurrent(epoch, owner)) return;
      setState(() => _error = friendlyError(error, nepali: context.usesNepali));
      return;
    }
    if (!mounted || !_isCurrent(epoch, owner) || chosen.isEmpty) return;

    final batch = chosen.take(EventPhotosSection._maxBatch).toList();
    var added = 0;
    var unreadable = 0;
    Object? stopped;
    setState(() => _uploadingCount = batch.length);
    for (final read in batch) {
      Map<String, String>? file;
      try {
        file = await read();
      } catch (_) {
        file = null;
      }
      if (!_isCurrent(epoch, owner)) return;
      if (!_usable(file)) {
        unreadable++;
        setState(() => _uploadingCount--);
        continue;
      }
      try {
        await _inFamily(() => widget.api.uploadEventPhoto(
          widget.eventId,
          owner,
          clientUploadId: _generateUuidV4(),
          mimeType: file!['mimeType']!,
          dataBase64: file['dataBase64']!,
        ));
      } catch (error) {
        // No connection or a full album would fail the rest as well.
        stopped = error;
        break;
      }
      if (!_isCurrent(epoch, owner)) return;
      added++;
      setState(() => _uploadingCount--);
      _pollAttempts = 0;
      await _loadInitial(isPoll: true);
      if (!_isCurrent(epoch, owner)) return;
    }
    if (!mounted || !_isCurrent(epoch, owner)) return;
    final nepali = context.usesNepali;
    final notes = <String>[
      if (added < batch.length && batch.length > 1)
        nepali
            ? '${_digits(batch.length)} मध्ये ${_digits(added)} फोटो थपियो।'
            : '$added of ${batch.length} photos added.',
      if (unreadable > 0)
        nepali
            ? '५ एमबी सम्मको PNG, JPEG वा WebP फोटो छान्नुहोस्।'
            : 'Choose PNG, JPEG or WebP up to 5 MB.',
      if (stopped != null) friendlyError(stopped, nepali: nepali),
      if (chosen.length > batch.length)
        nepali
            ? 'एक पटकमा ${_digits(batch.length)} वटा फोटो मात्र थप्न सकिन्छ।'
            : 'You can add ${batch.length} photos at a time.',
    ];
    setState(() {
      _uploadingCount = 0;
      _error = notes.isEmpty ? null : notes.join(' ');
    });
  }

  static String _digits(int value) => String.fromCharCodes(
      value.toString().codeUnits.map((unit) => unit - 0x30 + 0x966));

  void _openViewer(int index) {
    final owner = _owner;
    if (owner == null || widget.api.chatAccountId != owner) return;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => EventPhotoViewer(
            api: widget.api,
                        family: widget.family,
            eventId: widget.eventId,
            photos: _items,
            initialIndex: index,
            onRemoved: (photoId) {
              if (!mounted) return;
              setState(() {
                _items = _items
                    .where((item) => item['id'] != photoId)
                    .toList();
              });
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || _hidden) {
      return const SizedBox.shrink();
    }
    final isEmpty = _items.isEmpty && _uploadingCount == 0;
    if (isEmpty && !widget.canAdd) {
      return const SizedBox.shrink();
    }

    final copy = context.launchText;
    final theme = Theme.of(context);
    final totalTiles = _uploadingCount + _items.length;

    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                copy(ne: 'फोटो', en: 'Photos'),
                style: theme.textTheme.titleMedium,
              ),
              if (widget.canAdd)
                TextButton.icon(
                  key: const ValueKey('event-photos-add'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: context.colors.accent,
                  ),
                  onPressed: _uploadingCount > 0 ? null : _addPhotos,
                  icon: AppIcon(
                    AppGlyph.plus,
                    size: 20,
                    color: context.colors.accent,
                  ),
                  label: Text(copy(ne: 'फोटो थप्नुहोस्', en: 'Add photos')),
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(color: context.colors.accent),
            ),
          ],
          const SizedBox(height: 8),
          if (isEmpty)
            Text(
              copy(
                ne: 'यस दिनको पहिलो फोटो थप्नुहोस्।',
                en: 'Add the first photo of this day.',
              ),
              style: theme.textTheme.bodySmall,
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final tileWidth = ((constraints.maxWidth - 16) / 3).clamp(48.0, 400.0);
                final pixels = (tileWidth * MediaQuery.devicePixelRatioOf(context))
                    .round()
                    .clamp(1, 1024);
                return GridView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: totalTiles,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemBuilder: (context, index) {
                    if (index < _uploadingCount) {
                      return ClipRRect(
                        key: ValueKey('event-photo-uploading-$index'),
                        borderRadius: BorderRadius.circular(12),
                        child: ColoredBox(
                          color: context.colors.stone,
                          child: Center(
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: context.colors.muted,
                              ),
                            ),
                          ),
                        ),
                      );
                    }
                    final itemIndex = index - _uploadingCount;
                    final item = _items[itemIndex];
                    final photoId = item['id'] as String;
                    final status = item['status'] as String;
                    return _EventPhotoTile(
                      key: ValueKey('event-photo-tile-$photoId'),
                      api: widget.api,
                        family: widget.family,
                      eventId: widget.eventId,
                      photoId: photoId,
                      status: status,
                      decodeWidth: pixels,
                      onTap: () => _openViewer(itemIndex),
                    );
                  },
                );
              },
            ),
          if (_nextBefore != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.center,
              child: TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: context.colors.text,
                ),
                onPressed: _loadingMore ? null : _loadMore,
                child: Text(copy(ne: 'थप देखाउनुहोस्', en: 'Show more')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EventPhotoTile extends StatefulWidget {
  const _EventPhotoTile({
    super.key,
    required this.api,
    this.family,
    required this.eventId,
    required this.photoId,
    required this.status,
    required this.decodeWidth,
    required this.onTap,
  });

  final GenealogyApiService api;
  final FamilyOperation? family;
  final String eventId;
  final String photoId;
  final String status;
  final int decodeWidth;
  final VoidCallback onTap;

  @override
  State<_EventPhotoTile> createState() => _EventPhotoTileState();
}

class _EventPhotoTileState extends State<_EventPhotoTile> {
  Uint8List? _bytes;
  bool _failed = false;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_EventPhotoTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.family != widget.family ||
        oldWidget.eventId != widget.eventId ||
        oldWidget.photoId != widget.photoId ||
        oldWidget.status != widget.status ||
        !identical(oldWidget.api, widget.api)) {
      _load();
    }
  }

  void _load() {
    final serial = ++_serial;
    _failed = false;
    if (widget.status != 'READY') {
      _bytes = null;
      return;
    }
    final owner = widget.api.chatAccountId;
    final cache = EventPhotoCache.of(widget.api);
    _bytes = widget.family == null
        ? cache.peek(widget.eventId, widget.photoId, 'thumbnail') : null;
    if (_bytes != null || owner == null) return;
    unawaited(
      (widget.family?.run(() => cache.load(widget.eventId, widget.photoId, 'thumbnail'))
          ?? cache.load(widget.eventId, widget.photoId, 'thumbnail')).catchError((Object _) => null).then((bytes) {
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
    final copy = context.launchText;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);
    final bytes = _bytes;

    Widget content;
    Key contentKey;
    if (widget.status == 'PROCESSING') {
      contentKey = const ValueKey('processing');
      content = ColoredBox(
        color: context.colors.stone,
        child: Center(
          child: Semantics(
            label: copy(ne: 'फोटो तयार हुँदैछ', en: 'Photo processing'),
            child: Icon(
              Icons.hourglass_empty_rounded,
              size: 22,
              color: context.colors.muted,
            ),
          ),
        ),
      );
    } else if (widget.status == 'FAILED' || _failed) {
      contentKey = const ValueKey('failed');
      content = ColoredBox(
        color: context.colors.stone,
        child: Center(
          child: Icon(
            Icons.broken_image_outlined,
            size: 22,
            color: context.colors.muted,
          ),
        ),
      );
    } else if (bytes != null) {
      contentKey = ValueKey('img-${widget.photoId}');
      content = Image(
        image: ResizeImage(MemoryImage(bytes), width: widget.decodeWidth),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
      );
    } else {
      contentKey = const ValueKey('loading');
      content = ColoredBox(
        color: context.colors.stone,
      );
    }

    return Semantics(
      button: true,
      label: copy(ne: 'फोटो खोल्नुहोस्', en: 'Open photo'),
      child: Material(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: AnimatedSwitcher(
            duration: duration,
            child: SizedBox.expand(key: contentKey, child: content),
          ),
        ),
      ),
    );
  }
}
