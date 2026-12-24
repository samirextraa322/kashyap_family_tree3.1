import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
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
    required this.postId,
    required this.assetId,
    this.cache,
  });

  final GenealogyApiService api;
  final String postId;
  final String assetId;

  /// Kept by the feed, so scrolling back does not download again.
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
    if (oldWidget.assetId != widget.assetId) _load();
  }

  Future<void> _load() async {
    final serial = ++_serial;
    final cached = widget.cache?[widget.assetId];
    final owner = widget.api.chatAccountId;
    setState(() {
      _bytes = cached;
      _failed = cached == null && owner == null;
    });
    if (cached != null || owner == null) return;
    try {
      final response = await widget.api.communityMedia(
        '/posts/${widget.postId}/media/${widget.assetId}?variant=display',
        owner,
      );
      if (!mounted || serial != _serial || widget.api.chatAccountId != owner) {
        return;
      }
      widget.cache?[widget.assetId] = response.bodyBytes;
      setState(() => _bytes = response.bodyBytes);
    } catch (_) {
      if (mounted && serial == _serial) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final bytes = _bytes;
    final width = MediaQuery.sizeOf(context).width;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Material(
        color: context.colors.stone,
        child: bytes != null
            ? Semantics(
                button: true,
                label: copy(
                  ne: 'तस्बिर। ठूलो पारेर हेर्न थिच्नुहोस्',
                  en: 'Photo. Tap to see it full screen',
                ),
                child: InkWell(
                  key: ValueKey('post-photo-${widget.postId}'),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          CommunityPhotoViewer(api: widget.api, bytes: bytes),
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
                                  ne: 'तस्बिर अहिले देखाउन सकिएन।',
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
                      : const CircularProgressIndicator(),
                ),
              ),
      ),
    );
  }
}

/// One photo on black, with pinch to zoom.
class CommunityPhotoViewer extends StatefulWidget {
  const CommunityPhotoViewer({
    super.key,
    required this.api,
    required this.bytes,
  });

  final GenealogyApiService api;
  final Uint8List bytes;

  @override
  State<CommunityPhotoViewer> createState() => _CommunityPhotoViewerState();
}

class _CommunityPhotoViewerState extends State<CommunityPhotoViewer> {
  late final String? _owner = widget.api.chatAccountId;

  @override
  void initState() {
    super.initState();
    _owner;
    widget.api.sessionChanges.addListener(_sessionChanged);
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
          leading: IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: () => Navigator.of(context).pop(),
            icon: const AppIcon(AppGlyph.back, color: Colors.white),
          ),
        ),
        body: InteractiveViewer(
          minScale: 1,
          maxScale: 4,
          child: Center(child: Image.memory(widget.bytes, fit: BoxFit.contain)),
        ),
      );
}
