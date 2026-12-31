import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../services/community_media_cache.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';

const _pickerChannel = MethodChannel('kashyap/chat_attachments');

/// A photo chosen on the phone and not yet sent.
class CommunityPickedPhoto {
  CommunityPickedPhoto._(this.mimeType, this.dataBase64, this.bytes);

  final String mimeType;
  final String dataBase64;
  final Uint8List bytes;

  /// Null when nothing was chosen. Throws [FormatException] for a file the
  /// server would refuse.
  static Future<CommunityPickedPhoto?> pick() async {
    final file = await _pickerChannel.invokeMapMethod<String, String>(
      'pickPhoto',
    );
    if (file == null) return null;
    final mimeType = file['mimeType'];
    final data = file['dataBase64'];
    if (!const ['image/png', 'image/jpeg', 'image/webp'].contains(mimeType) ||
        data == null ||
        data.isEmpty ||
        data.length > 6990508) {
      throw const FormatException('Choose a photo up to 5 MB');
    }
    return CommunityPickedPhoto._(mimeType!, data, base64Decode(data));
  }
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
  });

  final GenealogyApiService api;
  final FamilyOperation? family;
  final String postId;
  final String assetId;

  /// Photos this phone has just sent, shown before the server has them.
  final Map<String, Uint8List>? cache;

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
                  onTap: () => Navigator.push(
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
                        child: Icon(Icons.broken_image_outlined, size: 32),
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
                              TextButton(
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
  });

  final GenealogyApiService api;
  final FamilyOperation? family;
  final Uint8List bytes;
  final String? postId;
  final String? assetId;

  @override
  State<CommunityPhotoViewer> createState() => _CommunityPhotoViewerState();
}

class _CommunityPhotoViewerState extends State<CommunityPhotoViewer> {
  late final String? _owner = widget.api.chatAccountId;
  late Uint8List _bytes = widget.bytes;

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
    final assetId = widget.assetId;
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
      setState(() => _bytes = loaded);
    }
  }

  void _sessionChanged() {
    if (mounted && widget.api.chatAccountId != _owner) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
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
        body: InteractiveViewer(
          minScale: 1,
          maxScale: 4,
          child: Center(
              child: Image.memory(_bytes,
                  fit: BoxFit.contain, gaplessPlayback: true)),
        ),
      );
}
