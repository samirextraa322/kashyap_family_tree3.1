import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../community/community_photo.dart';
import '../../services/genealogy_api_service.dart';
import '../../widgets/look/app_icon.dart';

bool isChatPhoto(Object? mime) =>
    const ['image/png', 'image/jpeg', 'image/webp'].contains(mime);
bool isPhotoPlaceholder(String text) =>
    text.trim().isEmpty ||
    const ['Attachment', 'संलग्न फाइल'].contains(text.trim());

class ChatPhotoData {
  ChatPhotoData(this.bytes, this.ratio);
  final Uint8List bytes;
  final double ratio;
}

/// Owned by one conversation screen. No disk cache, and no global byte cache.
class ChatPhotos extends ChangeNotifier {
  ChatPhotos({required this.load, required this.current});
  final Future<Uint8List> Function(String) load;
  final bool Function() current;
  final _ready = <String, ChatPhotoData>{};
  final _waiting = <String>{};
  final _running = <String, Object>{};
  final failures = <String, bool>{}; // true means permanently unavailable
  int _size = 0;
  bool _closed = false;
  bool _notifyScheduled = false;
  ChatPhotoData? peek(String id) {
    final data = _ready.remove(id);
    if (data != null) _ready[id] = data;
    return data;
  }

  void request(String id, {bool retry = false}) {
    if (_closed ||
        !current() ||
        _ready.containsKey(id) ||
        _running.containsKey(id)) {
      return;
    }
    if (retry) failures.remove(id);
    if (failures.containsKey(id)) return;
    _waiting.add(id);
    _pump();
  }

  void retain(Set<String> ids) {
    final changed = _ready.keys.any((id) => !ids.contains(id));
    for (final id in _ready.keys.toList()) {
      if (!ids.contains(id)) _drop(id);
    }
    _waiting.removeWhere((id) => !ids.contains(id));
    failures.removeWhere((id, _) => !ids.contains(id));
    // Keep running slots occupied until their requests finish, but discard results.
    for (final id in _running.keys.toList()) {
      if (!ids.contains(id)) _running[id] = Object();
    }
    if (changed) _notifyAfterBuild();
  }

  void _notifyAfterBuild() {
    if (_notifyScheduled || _closed) return;
    _notifyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _notifyScheduled = false;
      if (!_closed) notifyListeners();
    });
  }

  void _drop(String id) {
    final old = _ready.remove(id);
    if (old != null) {
      _size -= old.bytes.length;
      MemoryImage(old.bytes).evict();
    }
  }

  void _pump() {
    while (
        !_closed && current() && _running.length < 2 && _waiting.isNotEmpty) {
      final id = _waiting.first;
      _waiting.remove(id);
      final token = Object();
      _running[id] = token;
      unawaited(_fetch(id, token));
    }
  }

  Future<void> _fetch(String id, Object token) async {
    try {
      final bytes = await load(id);
      if (_closed || !current() || _running[id] != token) return;
      const limit = 24 * 1024 * 1024;
      if (bytes.length > limit) throw const FormatException('Photo too large');
      // A tiny copy tells the shape as it is shown, turned photos included.
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(bytes),
        getTargetSize: (width, height) => width > height
            ? const ui.TargetImageSize(height: 32)
            : const ui.TargetImageSize(width: 32),
      );
      late final double ratio;
      try {
        final image = (await codec.getNextFrame()).image;
        ratio = image.width / image.height;
        image.dispose();
      } finally {
        codec.dispose();
      }
      if (_closed || !current() || _running[id] != token) return;
      while (_size + bytes.length > limit && _ready.isNotEmpty) {
        _drop(_ready.keys.first);
      }
      _ready[id] = ChatPhotoData(bytes, ratio);
      _size += bytes.length;
    } catch (error) {
      if (!_closed && current() && _running[id] == token) {
        failures[id] = error is ApiRequestException &&
            const [403, 404, 410].contains(error.statusCode);
      }
    } finally {
      _running.remove(id);
      if (!_closed) {
        notifyListeners();
        _pump();
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    for (final id in _ready.keys.toList()) {
      _drop(id);
    }
    _waiting.clear();
    failures.clear();
    super.dispose();
  }
}

class ChatPhoto extends StatefulWidget {
  const ChatPhoto(
      {super.key,
      required this.photos,
      required this.id,
      required this.sender,
      required this.onOpen,
      required this.onLongPress});
  final ChatPhotos photos;
  final String id, sender;
  final void Function(ChatPhotoData) onOpen;
  final VoidCallback onLongPress;
  @override
  State<ChatPhoto> createState() => _ChatPhotoState();
}

class _ChatPhotoState extends State<ChatPhoto> {
  ImageProvider? _provider;
  @override
  void initState() {
    super.initState();
    widget.photos.addListener(_changed);
    // Fetch only when this message's widget is mounted.
    widget.photos.request(widget.id);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.photos.removeListener(_changed);
    _provider?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.photos.current()) return const SizedBox.shrink();
    final data = widget.photos.peek(widget.id);
    final failed = widget.photos.failures[widget.id];
    final copy = context.launchText;
    if (data == null) {
      _provider?.evict();
      _provider = null;
      if (failed == true) {
        return Text(copy(ne: 'फोटो उपलब्ध छैन', en: 'Photo not available'));
      }
      if (failed == false) {
        return TextButton(
            style: TextButton.styleFrom(foregroundColor: context.colors.accent, minimumSize: const Size(48, 48)),
            onPressed: () {
              setState(() {
                widget.photos.request(widget.id, retry: true);
              });
            },
            child: Text(copy(
                ne: 'फोटो आएन · फेरि हेर्नुहोस्',
                en: 'Photo did not load · Try again')));
      }
      return Container(
          height: 180,
          width: double.infinity,
          color: context.colors.stone,
          child: const AppIcon(AppGlyph.photo));
    }
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final provider = ResizeImage(MemoryImage(data.bytes),
          width: (width * MediaQuery.devicePixelRatioOf(context))
              .round()
              .clamp(1, 8192));
      if (_provider != provider) {
        _provider?.evict();
        _provider = provider;
      }
      return Semantics(
          container: true,
          button: true,
          label: copy(
              ne: 'फोटो, ${widget.sender} ले पठाउनुभएको',
              en: 'Photo from ${widget.sender}'),
          child: GestureDetector(
              onTap: () => widget.onOpen(data),
              onLongPress: widget.onLongPress,
              child: ExcludeSemantics(
                  child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image(
                    image: provider,
                    width: width,
                    height: (width / data.ratio).clamp(1, 280),
                    fit: BoxFit.cover),
              ))));
    });
  }
}

/// Uses the existing bytes viewer; adds the chat's original-file save action.
class ChatPhotoViewer extends StatelessWidget {
  const ChatPhotoViewer(
      {super.key,
      required this.bytes,
      required this.onSave,
      required this.api,
      required this.family,
      required this.changes,
      required this.current});
  final Uint8List bytes;
  final VoidCallback onSave;
  final GenealogyApiService api;
  final FamilyOperation family;
  final Listenable changes;
  final bool Function() current;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: changes,
      builder: (context, _) => Scaffold(
          body: current()
              ? Column(children: [
                  Expanded(
                      child: CommunityPhotoViewer(
                          api: api, family: family, bytes: bytes)),
                  SafeArea(
                      top: false,
                      child: TextButton(
                          style: TextButton.styleFrom(foregroundColor: context.colors.accent, 
                              minimumSize: const Size(48, 48)),
                          onPressed: current() ? onSave : null,
                          child: Text(context.launchText(
                              ne: 'फोनमा राख्नुहोस्', en: 'Save to phone')))),
                ])
              : SafeArea(
                  child: Align(
                      alignment: Alignment.topLeft,
                      child: BackButton(
                          onPressed: () => Navigator.of(context).pop())))));
}

/// Keeps a local preview's decoded bytes stable while the composer rebuilds.
/// Evicts the engine's image entry when the preview leaves this screen.
class ChatLocalPhoto extends StatefulWidget {
  const ChatLocalPhoto(
      {super.key, required this.dataBase64, this.width, required this.height});
  final String dataBase64;
  final double? width;
  final double height;
  @override
  State<ChatLocalPhoto> createState() => _ChatLocalPhotoState();
}

class _ChatLocalPhotoState extends State<ChatLocalPhoto> {
  Uint8List? _bytes;
  ImageProvider? _provider;
  void _decode() {
    try {
      _bytes = base64Decode(widget.dataBase64);
    } on FormatException {
      _bytes = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(ChatLocalPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dataBase64 != widget.dataBase64) {
      _provider?.evict();
      _provider = null;
      _decode();
    }
  }

  @override
  void dispose() {
    _provider?.evict();
    _bytes = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
      width: widget.width ?? double.infinity,
      height: widget.height,
      child: LayoutBuilder(builder: (context, constraints) {
        final bytes = _bytes;
        if (bytes == null) return const AppIcon(AppGlyph.photo);
        final width = constraints.maxWidth;
        final provider = ResizeImage(MemoryImage(bytes),
            width: (width * MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(1, 8192));
        if (_provider != provider) {
          _provider?.evict();
          _provider = provider;
        }
        return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image(
                image: provider,
                width: width,
                height: widget.height,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const AppIcon(AppGlyph.photo)));
      }));
}
