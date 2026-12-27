import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../widgets/qr_camera.dart';
import 'family_code_join.dart';

/// QR payloads are deliberately stricter than pasted messages. In particular,
/// links (including the five-minute in-person invitation) are never codes.
String? familyCodeQrPayload(String text) {
  final value = text.trim();
  if (!RegExp(r'^[2-9A-HJ-NP-Za-hj-np-z]{4}[\s-]?[2-9A-HJ-NP-Za-hj-np-z]{4}$')
      .hasMatch(value)) {
    return null;
  }
  return normalizeFamilyCodeInput(value);
}

/// Uses the existing single-photo picker. No upload, file or persistent cache.
Future<String?> pickFamilyCodePhoto() async {
  final file = await const MethodChannel('kashyap/chat_attachments')
      .invokeMapMethod<String, String>('pickPhoto');
  if (file == null) return null;
  final data = file['dataBase64'];
  if (data == null || data.length > 6990508) {
    throw const FormatException('Photo too large');
  }
  return decodeFamilyCodePhoto(base64Decode(data));
}

/// Native image decoding is asynchronous and bounded before raster allocation;
/// zxing runs in a disposable isolate with a hard deadline.
Future<String> decodeFamilyCodePhoto(Uint8List bytes) async {
  if (bytes.length > 5 * 1024 * 1024) {
    throw const FormatException('Photo too large');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  Isolate? worker;
  final port = ReceivePort();
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (descriptor.width <= 0 ||
        descriptor.height <= 0 ||
        descriptor.width * descriptor.height > 40000000 ||
        descriptor.width > 16000 ||
        descriptor.height > 16000) {
      throw const FormatException('Photo too large');
    }
    final scale = 1024 /
        (descriptor.width > descriptor.height
            ? descriptor.width
            : descriptor.height);
    codec = await descriptor.instantiateCodec(
      targetWidth:
          scale < 1 ? (descriptor.width * scale).round() : descriptor.width,
      targetHeight:
          scale < 1 ? (descriptor.height * scale).round() : descriptor.height,
    );
    image = (await codec.getNextFrame()).image;
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels == null) return '';
    worker = await Isolate.spawn(_decode, (
      port.sendPort,
      pixels.buffer.asUint8List(),
      image.width,
      image.height
    ));
    return await port.first.timeout(const Duration(seconds: 3)) as String;
  } finally {
    worker?.kill(priority: Isolate.immediate);
    port.close();
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

void _decode((SendPort, Uint8List, int, int) input) {
  final (port, rgba, width, height) = input;
  for (final step in [1, 2, 4]) {
    final w = width ~/ step, h = height ~/ step;
    if (w < 32 || h < 32) continue;
    var grey = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = ((y * step) * width + x * step) * 4;
        grey[y * w + x] =
            (rgba[i] * 299 + rgba[i + 1] * 587 + rgba[i + 2] * 114) ~/ 1000;
      }
    }
    var rw = w, rh = h;
    for (var turn = 0; turn < 4; turn++) {
      final result = readQr((bytes: grey, width: rw, height: rh, stride: rw));
      if (result != null) {
        port.send(result);
        return;
      }
      final rotated = Uint8List(grey.length);
      for (var y = 0; y < rh; y++) {
        for (var x = 0; x < rw; x++) {
          rotated[x * rh + rh - 1 - y] = grey[y * rw + x];
        }
      }
      grey = rotated;
      final old = rw;
      rw = rh;
      rh = old;
    }
  }
  port.send('');
}
