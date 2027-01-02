import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../services/community_media_cache.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';

const _pickerChannel = MethodChannel('kashyap/chat_attachments');

/// A photo chosen on the phone and not yet sent.
class CommunityPickedPhoto {
  CommunityPickedPhoto._(this.mimeType, this.dataBase64, this.bytes);

  final String mimeType;
  final String dataBase64;
  final Uint8List bytes;

  static CommunityPickedPhoto _read(Map<String, String>? file) {
    final mime = file?['mimeType'];
    final data = file?['dataBase64'];
    if (!const ['image/png', 'image/jpeg', 'image/webp'].contains(mime) ||
        data == null ||
        data.isEmpty ||
        data.length > 6990508) {
      throw const FormatException('Choose a photo up to 5 MB');
    }
    final bytes = base64Decode(data);
    if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
      throw const FormatException('Choose a photo up to 5 MB');
    }
    return CommunityPickedPhoto._(mime!, data, bytes);
  }

  /// Read in gallery order, one file at a time. An unreadable file does not
  /// discard its neighbours. Files beyond the remaining room are not opened.
  static Future<CommunityPhotoChoice> pickMany(int room) async {
    List<Future<Map<String, String>?> Function()> readers;
    try {
      final ids = await _pickerChannel.invokeListMethod<String>('pickPhotos');
      readers = [
        for (final id in ids ?? <String>[])
          () => _pickerChannel.invokeMapMethod<String, String>('readPhoto', id)
      ];
    } on MissingPluginException {
      final file =
          await _pickerChannel.invokeMapMethod<String, String>('pickPhoto');
      readers = [if (file != null) () async => file];
    }
    final photos = <CommunityPickedPhoto>[];
    var unreadable = 0;
    for (final read in readers.take(room)) {
      try {
        photos.add(_read(await read()));
      } catch (_) {
        unreadable++;
      }
    }
    return CommunityPhotoChoice(
        photos, max(0, readers.length - room), unreadable);
  }

  /// Null when nothing was chosen. Throws [FormatException] for a file the
  /// server would refuse.
  static Future<CommunityPickedPhoto?> pick() async {
    final file = await _pickerChannel.invokeMapMethod<String, String>(
      'pickPhoto',
    );
    if (file == null) return null;
    return _read(file);
  }
}

class CommunityPhotoChoice {
  const CommunityPhotoChoice(this.photos, this.leftOut, this.unreadable);
  final List<CommunityPickedPhoto> photos;
  final int leftOut;
  final int unreadable;
  String? message(BuildContext context) {
    final parts = <String>[];
    if (leftOut > 0) {
      parts.add(context.launchText(
          ne: '${photoNumber(context, leftOut)} फोटोका लागि ठाउँ नभएकाले थपिएन।',
          en: '$leftOut ${leftOut == 1 ? 'photo was' : 'photos were'} left out because there was no room.'));
    }
    if (unreadable > 0) {
      parts.add(context.launchText(
          ne: '${photoNumber(context, unreadable)} फोटो खोल्न सकिएन। अरू छानिएका फोटो राखिएका छन्।',
          en: '$unreadable ${unreadable == 1 ? 'photo could' : 'photos could'} not be opened; the other chosen photos are kept.'));
    }
    return parts.isEmpty ? null : parts.join(' ');
  }
}

String photoNumber(BuildContext context, int value) => context.usesNepali
    ? '$value'.split('').map((n) => '०१२३४५६७८९'[int.parse(n)]).join()
    : '$value';

/// An explicit empty photos array is authoritative, even on transitional servers.
List<Map> communityPhotos(Map post) => post['photos'] is List
    ? (post['photos'] as List)
        .whereType<Map>()
        .where((p) => p['assetId'] is String)
        .toList()
    : [
        if (post['media'] is Map && post['media']['assetId'] is String)
          post['media'] as Map
      ];

/// Keeps each upload body unchanged across retries, including its original
/// version. A replay without a version is followed by a fresh post read.
class CommunityPhotoDelivery {
  CommunityPhotoDelivery(this.photos);
  final List<CommunityPickedPhoto> photos;
  final Map<int, Map<String, dynamic>> _bodies = {};
  final Map<int, String> sent = {};
  int? version;
  int get next => sent.length;
  bool _busy = false;
  Future<void> send(
      {required GenealogyApiService api,
      required String postId,
      required String owner,
      String? reason,
      VoidCallback? changed}) async {
    if (_busy) return;
    _busy = true;
    try {
      while (next < photos.length) {
        final index = next;
        final photo = photos[index];
        final body = _bodies.putIfAbsent(
            index,
            () => {
                  'mimeType': photo.mimeType,
                  'dataBase64': photo.dataBase64,
                  'version': version,
                  'clientUploadId': communityUploadId(),
                  if (reason != null) 'reason': reason,
                });
        changed?.call();
        final dynamic result;
        try {
          result = await api.communityMedia('/posts/$postId/media', owner,
              method: 'POST', data: body);
        } on ApiRequestException catch (error) {
          if (error.statusCode == 409) {
            // Surely not stored: the server looks for this upload id before it
            // compares versions. Trying again starts from the post as it is now.
            _bodies.remove(index);
            try {
              final now = await api.requestJson('/community/posts/$postId',
                  boundAccountId: owner);
              if (now is Map && now['version'] is int) {
                version = now['version'] as int;
              }
            } catch (_) {
              // The refusal itself is what the writer is told.
            }
          }
          rethrow;
        }
        if (result is! Map || result['assetId'] is! String) {
          throw const FormatException('Photo upload answer unavailable');
        }
        // Resolve the latest version before advancing, including lost answers.
        final latest = result['version'] is int
            ? result
            : await api.requestJson('/community/posts/$postId',
                boundAccountId: owner);
        if (latest is! Map || latest['version'] is! int) {
          throw const FormatException('Post version unavailable');
        }
        version = latest['version'] as int;
        sent[index] = result['assetId'] as String;
        changed?.call();
      }
    } finally {
      _busy = false;
    }
  }
}

class CommunityChosenPhotos extends StatelessWidget {
  const CommunityChosenPhotos(
      {super.key, required this.photos, required this.remove});
  final List<CommunityPickedPhoto> photos;
  final ValueChanged<int> remove;

  /// The long side; twice the square, so a wide photo still fills it sharply.
  static int previewPixels(BuildContext context) =>
      (176 * MediaQuery.devicePixelRatioOf(context)).ceil();

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < photos.length; i++)
            Padding(
                padding: const EdgeInsets.only(right: 8),
                child: SizedBox(
                    width: 88,
                    height: 88,
                    child: Stack(children: [
                      Positioned.fill(
                          child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image(
                                  // Small in memory, and in its own shape.
                                  image: ResizeImage(
                                      MemoryImage(photos[i].bytes),
                                      width: previewPixels(context),
                                      height: previewPixels(context),
                                      policy: ResizeImagePolicy.fit),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => ColoredBox(
                                      color: context.colors.stone)))),
                      Positioned(
                          top: 0,
                          right: 0,
                          // 48 to touch, 28 to see: the photo stays visible.
                          child: IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                  width: 48, height: 48),
                              tooltip: context.launchText(
                                  ne: 'फोटो ${photoNumber(context, i + 1)} हटाउनुहोस्',
                                  en: 'Remove photo ${i + 1}'),
                              onPressed: () => remove(i),
                              icon: const DecoratedBox(
                                  decoration: BoxDecoration(
                                      color: Colors.black87,
                                      shape: BoxShape.circle),
                                  child: Padding(
                                      padding: EdgeInsets.all(5),
                                      child: AppIcon(AppGlyph.close,
                                          size: 18, color: Colors.white))))),
                    ]))),
        ]),
      );
}

/// A random upload id, so a repeated send of one photo is stored once.
String communityUploadId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final h = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// The photo of a post, large and rounded; a tap opens it full screen.
class CommunityPostPhoto extends StatefulWidget {
  const CommunityPostPhoto({
    super.key,
    required this.api,
    this.family,
    required this.postId,
    required this.assetId,
    this.cache,
    this.onOpen,
  });

  final GenealogyApiService api;
  final FamilyOperation? family;
  final String postId;
  final String assetId;

  /// Photos this phone has just sent, shown before the server has them.
  final Map<String, Uint8List>? cache;
  final ValueChanged<Uint8List>? onOpen;

  @override
  State<CommunityPostPhoto> createState() => _CommunityPostPhotoState();
}

class _CommunityPostPhotoState extends State<CommunityPostPhoto> {
  Uint8List? _bytes;
  bool _failed = false;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CommunityPostPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId ||
        oldWidget.assetId != widget.assetId ||
        oldWidget.family?.familyId != widget.family?.familyId) {
      _load();
    }
  }

  /// Home and Community request the small thumbnail first so lists never
  /// download full-size images; the viewer loads the display copy on tap.
  Future<void> _load() async {
    final serial = ++_serial;
    final cache = CommunityPostMediaCache.of(widget.api);
    final family = widget.family;
    final familyId = family?.familyId;
    final ready = widget.cache?[widget.assetId] ??
        cache.peek(widget.postId, widget.assetId,
            variant: 'display', familyId: familyId) ??
        cache.peek(widget.postId, widget.assetId,
            variant: 'thumbnail', familyId: familyId);
    setState(() {
      _bytes = ready;
      _failed = false;
    });
    if (ready != null) return;
    Uint8List? bytes;
    try {
      bytes = await (family != null
          ? family.run(() => cache.load(widget.postId, widget.assetId,
              variant: 'thumbnail', familyId: familyId))
          : cache.load(widget.postId, widget.assetId, variant: 'thumbnail'));
    } catch (_) {
      bytes = null;
    }
    if (!mounted || serial != _serial) return;
    setState(() {
      _bytes = bytes;
      _failed = bytes == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final bytes = _bytes;
    final width = MediaQuery.sizeOf(context).width;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Material(
        color: context.colors.stone,
        child: bytes != null
            ? Semantics(
                button: true,
                label: copy(
                  ne: 'फोटो। ठूलो पारेर हेर्न थिच्नुहोस्',
                  en: 'Photo. Tap to see it full screen',
                ),
                child: InkWell(
                  key: ValueKey('post-photo-${widget.postId}'),
                  onTap: () => widget.onOpen != null
                      ? widget.onOpen!(bytes)
                      : Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => CommunityPhotoViewer(
                              api: widget.api,
                              family: widget.family,
                              bytes: bytes,
                              postId: widget.postId,
                              assetId: widget.assetId,
                            ),
                          ),
                        ),
                  child: AspectRatio(
                    aspectRatio: 4 / 3,
                    child: Image(
                      image: ResizeImage(
                        MemoryImage(bytes),
                        width: (width * MediaQuery.devicePixelRatioOf(context))
                            .round()
                            .clamp(1, 2048),
                      ),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => const Center(
                        child: AppIcon(AppGlyph.photoOff, size: 32),
                      ),
                    ),
                  ),
                ),
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 160),
                child: Center(
                  child: _failed
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                copy(
                                  ne: 'फोटो अहिले देखाउन सकिएन।',
                                  en: 'The photo is not ready yet.',
                                ),
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              TextButton(style: context.redWords, 
                                onPressed: _load,
                                child: Text(
                                  copy(
                                    ne: 'फेरि प्रयास गर्नुहोस्',
                                    en: 'Try again',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
      ),
    );
  }
}

/// Shares the single-photo layout; only the current page and its next page
/// are mounted. The next thumbnail is warmed without mounting distant pages.
class CommunityPostPhotos extends StatefulWidget {
  const CommunityPostPhotos(
      {super.key,
      required this.api,
      required this.postId,
      required this.photos,
      this.family,
      this.cache,
      this.onPageChanged});
  final GenealogyApiService api;
  final String postId;
  final List<Map> photos;
  final FamilyOperation? family;
  final Map<String, Uint8List>? cache;
  final ValueChanged<int>? onPageChanged;
  @override
  State<CommunityPostPhotos> createState() => _CommunityPostPhotosState();
}

class _CommunityPostPhotosState extends State<CommunityPostPhotos> {
  int _page = 0;
  late final _controller = PageController();
  @override
  void initState() {
    super.initState();
    _warmNext();
  }

  @override
  void didUpdateWidget(CommunityPostPhotos oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId ||
        oldWidget.photos.map((p) => p['assetId']).join() !=
            widget.photos.map((p) => p['assetId']).join()) {
      _page = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.hasClients) _controller.jumpToPage(0);
      });
      _warmNext();
    }
  }

  void _warmNext() {
    if (_page + 1 >= widget.photos.length) return;
    final id = '${widget.photos[_page + 1]['assetId']}';
    if (widget.cache?[id] != null) return;
    final cache = CommunityPostMediaCache.of(widget.api);
    final family = widget.family;
    final future = family != null
        ? family.run(() => cache.load(widget.postId, id,
            variant: 'thumbnail', familyId: family.familyId))
        : cache.load(widget.postId, id, variant: 'thumbnail');
    unawaited(future.then<void>((_) {}, onError: (Object _) {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.photos.isEmpty) return const SizedBox.shrink();
    Widget photo(int i) => CommunityPostPhoto(
          key: ValueKey(widget.photos[i]['assetId']),
          api: widget.api,
          family: widget.family,
          postId: widget.postId,
          assetId: '${widget.photos[i]['assetId']}',
          cache: widget.cache,
          onOpen: widget.photos.length == 1
              ? null
              : (bytes) => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => CommunityPhotoViewer(
                          api: widget.api,
                          family: widget.family,
                          bytes: bytes,
                          postId: widget.postId,
                          assetId: '${widget.photos[i]['assetId']}',
                          assetIds: widget.photos
                              .map((p) => '${p['assetId']}')
                              .toList(),
                          initialPage: i))),
        );
    if (widget.photos.length == 1) return photo(0);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: context.launchText(
          ne: '${photoNumber(context, widget.photos.length)} मध्ये फोटो ${photoNumber(context, _page + 1)}',
          en: 'Photo ${_page + 1} of ${widget.photos.length}'),
      onIncrease: _page + 1 < widget.photos.length
          ? () => _controller.jumpToPage(_page + 1)
          : null,
      onDecrease: _page > 0 ? () => _controller.jumpToPage(_page - 1) : null,
      child: AspectRatio(
          aspectRatio: 4 / 3,
          child: Stack(children: [
            Positioned.fill(
                child: PageView.builder(
                    controller: _controller,
                    itemCount: widget.photos.length,
                    onPageChanged: (i) {
                      setState(() => _page = i);
                      widget.onPageChanged?.call(i);
                      _warmNext();
                    },
                    // Only what is on the screen is built, also going back.
                    itemBuilder: (_, i) => photo(i))),
            Positioned(
                right: 12,
                bottom: 12,
                child: CommunityPhotoCounter(
                    page: _page, count: widget.photos.length)),
          ])),
    );
  }
}

class CommunityPhotoCounter extends StatelessWidget {
  const CommunityPhotoCounter(
      {super.key, required this.page, required this.count});
  final int page, count;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
          child: DecoratedBox(
        decoration: BoxDecoration(
            color: Colors.black87, borderRadius: BorderRadius.circular(8)),
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
                '${photoNumber(context, page + 1)}/${photoNumber(context, count)}',
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600))),
      ));
}

/// One photo on black, with pinch to zoom. Starts with the thumbnail bytes
/// already in memory and loads the larger display copy lazily.
class CommunityPhotoViewer extends StatefulWidget {
  const CommunityPhotoViewer({
    super.key,
    required this.api,
    this.family,
    required this.bytes,
    this.postId,
    this.assetId,
    this.assetIds,
    this.initialPage = 0,
  });

  final GenealogyApiService api;
  final FamilyOperation? family;
  final Uint8List bytes;
  final String? postId;
  final String? assetId;
  final List<String>? assetIds;
  final int initialPage;

  @override
  State<CommunityPhotoViewer> createState() => _CommunityPhotoViewerState();
}

class _CommunityPhotoViewerState extends State<CommunityPhotoViewer> {
  late final String? _owner = widget.api.chatAccountId;
  late Uint8List _bytes = widget.bytes;
  late int _page = widget.initialPage;
  late final _pages = PageController(initialPage: _page);
  final _loaded = <String, Uint8List>{};
  bool _zoomed = false;
  final _transform = TransformationController();
  List<String> get _ids =>
      widget.assetIds ?? [if (widget.assetId != null) widget.assetId!];

  @override
  void initState() {
    super.initState();
    widget.api.sessionChanges.addListener(_sessionChanged);
    unawaited(_loadDisplay());
  }

  static bool _looksLikeImage(Uint8List bytes) {
    if (bytes.length < 12) return false;
    final isPng = bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47;
    final isJpeg = bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    final isWebp = bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
        bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50;
    return isPng || isJpeg || isWebp;
  }

  Future<void> _loadDisplay() async {
    final postId = widget.postId;
    final assetId = _ids.isEmpty ? null : _ids[_page];
    if (postId == null || assetId == null || _owner == null) return;
    final cache = CommunityPostMediaCache.of(widget.api);
    final family = widget.family;
    final familyId = family?.familyId;
    Uint8List? display;
    try {
      display = await (family != null
          ? family.run(() => cache.load(postId, assetId,
              variant: 'display', familyId: familyId))
          : cache.load(postId, assetId, variant: 'display'));
    } catch (_) {
      display = null;
    }
    if (mounted &&
        display != null &&
        _looksLikeImage(display) &&
        widget.api.chatAccountId == _owner) {
      final loaded = display;
      _loaded[assetId] = loaded;
      if (_ids[_page] == assetId) setState(() => _bytes = loaded);
    }
  }

  void _sessionChanged() {
    if (mounted && widget.api.chatAccountId != _owner) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    _transform.dispose();
    widget.api.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
        ),
        body: _ids.length < 2
            ? _image(_bytes)
            : Semantics(
                container: true,
                explicitChildNodes: true,
                label: context.launchText(
                    ne: '${photoNumber(context, _ids.length)} मध्ये फोटो ${photoNumber(context, _page + 1)}',
                    en: 'Photo ${_page + 1} of ${_ids.length}'),
                onIncrease: !_zoomed && _page + 1 < _ids.length
                    ? () => _pages.jumpToPage(_page + 1)
                    : null,
                onDecrease: !_zoomed && _page > 0
                    ? () => _pages.jumpToPage(_page - 1)
                    : null,
                child: Stack(children: [
                  PageView.builder(
                      controller: _pages,
                      itemCount: _ids.length,
                      physics: _zoomed
                          ? const NeverScrollableScrollPhysics()
                          : const PageScrollPhysics(),
                      onPageChanged: (i) {
                        setState(() {
                          _page = i;
                          _zoomed = false;
                          _transform.value = Matrix4.identity();
                          _bytes = _small(i);
                        });
                        unawaited(_loadDisplay());
                      },
                      // A neighbour coming into view shows its small copy.
                      itemBuilder: (_, i) => i == _page
                          ? _image(_bytes)
                          : _still(_small(i))),
                  Positioned(
                      right: 12,
                      bottom: 24,
                      child: CommunityPhotoCounter(
                          page: _page, count: _ids.length)),
                ]),
              ),
      );

  Widget _image(Uint8List bytes) => InteractiveViewer(
        key: ValueKey(_page),
        transformationController: _transform,
        minScale: 1,
        maxScale: 4,
        onInteractionUpdate: (details) {
          final zoomed = _transform.value.getMaxScaleOnAxis() > 1.01;
          if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
        },
        // Until it is larger, a sideways drag turns the page.
        panEnabled: _ids.length < 2 || _zoomed,
        child: _still(bytes),
      );

  /// The best copy of a photo already on this phone; empty when there is none.
  Uint8List _small(int i) =>
      _loaded[_ids[i]] ??
      CommunityPostMediaCache.of(widget.api).peek(widget.postId!, _ids[i],
          variant: 'thumbnail', familyId: widget.family?.familyId) ??
      Uint8List(0);

  Widget _still(Uint8List bytes) => Center(
      child: bytes.isEmpty
          ? const SizedBox.shrink()
          : Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true));
}
