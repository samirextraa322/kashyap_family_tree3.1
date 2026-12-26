import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:zxing2/qrcode.dart';

enum QrCameraProblem { denied, unavailable }

/// Reads a QR code from the brightness plane of one camera picture, or null.
/// Nothing is saved and nothing leaves the phone.
String? readQr(({Uint8List bytes, int width, int height, int stride}) frame) {
  final (:bytes, :width, :height, :stride) = frame;
  if (width <= 0 || height <= 0 || stride < width) return null;
  final grey = Int32List(width * height);
  for (var y = 0; y < height; y++) {
    final row = y * stride;
    for (var x = 0; x < width; x++) {
      final v = row + x < bytes.length ? bytes[row + x] : 255;
      grey[y * width + x] = 0xFF000000 | (v << 16) | (v << 8) | v;
    }
  }
  try {
    final source = RGBLuminanceSource(width, height, grey);
    return QRCodeReader()
        .decode(BinaryBitmap(HybridBinarizer(source)))
        .text;
  } catch (_) {
    return null; // No code in this picture, or only part of one.
  }
}

/// The back camera, looking for a code. Android asks for the camera when this
/// first appears, which is only after the person tapped Scan.
class QrCamera extends StatefulWidget {
  const QrCamera({super.key, required this.onText, required this.onProblem});

  final ValueChanged<String> onText;
  final ValueChanged<QrCameraProblem> onProblem;

  @override
  State<QrCamera> createState() => _QrCameraState();
}

class _QrCameraState extends State<QrCamera> {
  CameraController? _camera;
  bool _reading = false;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    CameraController? camera;
    try {
      final all = await availableCameras();
      if (all.isEmpty) {
        if (mounted) widget.onProblem(QrCameraProblem.unavailable);
        return;
      }
      final back = all.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => all.first);
      camera = CameraController(back, ResolutionPreset.medium,
          enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
      await camera.initialize();
      if (!mounted) {
        await camera.dispose();
        return;
      }
      await camera.startImageStream(_frame);
      if (!mounted) {
        await camera.dispose();
        return;
      }
      setState(() => _camera = camera);
    } catch (error) {
      unawaited(camera?.dispose().catchError((Object _) {}));
      if (mounted) {
        widget.onProblem(error is CameraException &&
                (error.code.startsWith('CameraAccessDenied') ||
                    error.code == 'CameraAccessRestricted')
            ? QrCameraProblem.denied
            : QrCameraProblem.unavailable);
      }
    }
  }

  Future<void> _frame(CameraImage image) async {
    final now = DateTime.now();
    if (_reading || now.difference(_last).inMilliseconds < 250) return;
    _reading = true;
    _last = now;
    final plane = image.planes.first;
    final text = await compute(readQr, (
      bytes: Uint8List.fromList(plane.bytes),
      width: image.width,
      height: image.height,
      stride: plane.bytesPerRow,
    ));
    _reading = false;
    if (text != null && mounted) widget.onText(text);
  }

  @override
  void dispose() {
    unawaited(_camera?.dispose().catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    if (camera == null) return const ColoredBox(color: Colors.black);
    return CameraPreview(camera);
  }
}
