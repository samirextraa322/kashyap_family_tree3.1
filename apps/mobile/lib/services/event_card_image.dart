import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../widgets/look/event_share_card.dart';

/// Maximum PNG size accepted by the native share channel (5 MB).
const int eventCardMaxPngBytes = 5 * 1024 * 1024;

const List<int> _pngSignature = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
];

/// Returns true only when [bytes] starts with the 8-byte PNG file signature.
bool hasValidPngSignature(Uint8List bytes) {
  if (bytes.length < _pngSignature.length) {
    return false;
  }
  for (var i = 0; i < _pngSignature.length; i++) {
    if (bytes[i] != _pngSignature[i]) {
      return false;
    }
  }
  return true;
}

/// Waits until the card's carved-window asset photo is decoded into the image
/// cache. Returns false if decoding fails or times out.
Future<bool> waitForEventCardPhoto(
  BuildContext context, {
  ImageProvider? image,
  Duration timeout = const Duration(seconds: 5),
}) async {
  var failed = false;
  try {
    await precacheImage(
      image ?? const AssetImage(eventCardHeroAsset),
      context,
      onError: (_, __) {
        failed = true;
      },
    ).timeout(timeout);
    return !failed;
  } catch (_) {
    return false;
  }
}

/// Captures the [RenderRepaintBoundary] attached to [boundaryKey] as PNG
/// bytes. Always disposes the rasterized [ui.Image] and returns null on any
/// error or when the result is empty, invalid, or larger than
/// [eventCardMaxPngBytes].
Future<Uint8List?> captureBoundaryPng(
  GlobalKey boundaryKey, {
  double pixelRatio = EventShareCard.exportPixelRatio,
}) async {
  final renderObject = boundaryKey.currentContext?.findRenderObject();
  if (renderObject is! RenderRepaintBoundary) {
    return null;
  }
  ui.Image? image;
  try {
    image = await renderObject.toImage(pixelRatio: pixelRatio);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null || byteData.lengthInBytes == 0) {
      return null;
    }
    final bytes = byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
    if (bytes.length > eventCardMaxPngBytes || !hasValidPngSignature(bytes)) {
      return null;
    }
    return bytes;
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
  }
}
