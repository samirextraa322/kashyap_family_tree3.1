import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/genealogy_api_service.dart';
import 'heritage.dart';

/// The signed-in account's own photo, fetched with the session header like the
/// profile photo editor does, never by a URL. Initials show until it is ready.
class OwnProfileAvatar extends StatefulWidget {
  const OwnProfileAvatar(
      {super.key,
      required this.api,
      required this.assetId,
      required this.name,
      this.colorKey,
      this.arch = false,
      this.size = 52});

  final GenealogyApiService api;
  final String? assetId;
  final String name;
  final double size;

  /// The member's person in the tree, so the colour is the same everywhere.
  final String? colorKey;
  final bool arch;

  @override
  State<OwnProfileAvatar> createState() => _OwnProfileAvatarState();
}

class _OwnProfileAvatarState extends State<OwnProfileAvatar> {
  String? _owner;
  Uint8List? _bytes;
  Timer? _timer;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(OwnProfileAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetId != widget.assetId ||
        !identical(oldWidget.api, widget.api)) {
      _start();
    }
  }

  void _start() {
    _serial++;
    _timer?.cancel();
    _bytes = null;
    _owner = widget.api.chatAccountId;
    unawaited(_load());
  }

  bool _current(int serial) =>
      mounted && serial == _serial && widget.api.chatAccountId == _owner;

  Future<void> _load() async {
    final serial = _serial, owner = _owner, asset = widget.assetId;
    if (owner == null || asset == null) return;
    try {
      final result = await widget.api
          .profilePhotoRequest('/media/$asset/processing', owner);
      if (!_current(serial)) return;
      if (result['status'] == 'READY') {
        final response = await widget.api.downloadProfilePhoto(asset, owner);
        if (_current(serial)) setState(() => _bytes = response.bodyBytes);
      } else if (result['status'] == 'PENDING') {
        _timer = Timer(const Duration(seconds: 3), () => unawaited(_load()));
      }
    } catch (_) {
      // Initials stay; a photo is never required.
    }
  }

  @override
  void dispose() {
    _serial++;
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.api.chatAccountId == _owner ? _bytes : null;
    return HeritageAvatar(
        name: widget.name,
        size: widget.size,
        arch: widget.arch,
        colorKey: widget.colorKey,
        photo: bytes == null ? null : MemoryImage(bytes));
  }
}
