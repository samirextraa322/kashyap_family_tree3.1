import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const voiceMimeType = 'audio/mp4';
const voiceMaxSeconds = 300;

/// What is written as the message text of a voice message, so older app builds
/// still say what arrived. Newer builds show the player instead.
bool isVoicePlaceholder(Object? text) =>
    text == 'Voice message' || text == 'आवाज सन्देश';

enum VoiceStart { recording, denied, failed }

class VoiceRecording {
  final Uint8List bytes;
  final int durationMs;
  const VoiceRecording(this.bytes, this.durationMs);

  /// Whole seconds as the server accepts them.
  int get seconds => (durationMs / 1000).round().clamp(1, voiceMaxSeconds);
}

enum VoiceEventType { recordingStopped, playbackDone, playbackPaused, playbackStopped, playbackFailed }

class VoiceEvent {
  final VoiceEventType type;
  final VoiceRecording? recording;
  const VoiceEvent(this.type, [this.recording]);
}

/// The phone's recorder and player, behind an interface so widget tests can fake it.
abstract class VoiceAudio {
  /// Things the phone does by itself: a call, the background, the end of a clip.
  Stream<VoiceEvent> get events;
  Future<VoiceStart> start();
  Future<VoiceRecording?> stop();
  Future<void> cancel();
  Future<bool> play(Uint8List bytes);
  Future<void> pause();
  Future<bool> resume();
  Future<void> stopPlayback();
  Future<Duration?> position();
  Future<void> openSettings();
}

/// Android only (channel `kashyap/voice`, see VoiceAudio.kt).
class NativeVoiceAudio implements VoiceAudio {
  static const _channel = MethodChannel('kashyap/voice');
  static final _events = StreamController<VoiceEvent>.broadcast();

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  NativeVoiceAudio() {
    if (supported) _channel.setMethodCallHandler(_fromPhone);
  }

  static VoiceRecording? _recording(Object? value) {
    if (value is! Map) return null;
    final bytes = value['bytes'], millis = value['durationMs'];
    return bytes is Uint8List && millis is int ? VoiceRecording(bytes, millis) : null;
  }

  static Future<void> _fromPhone(MethodCall call) async {
    final type = VoiceEventType.values.asNameMap()[call.method];
    if (type != null) _events.add(VoiceEvent(type, _recording(call.arguments)));
  }

  /// Stops everything and deletes cached audio. Safe to call anywhere, such as at sign-out.
  static Future<void> releaseAll() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('releaseAll');
    } catch (_) {
      // No phone side to release (tests), or it is already gone.
    }
  }

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Stream<VoiceEvent> get events => _events.stream;
  @override
  Future<VoiceStart> start() async => switch (await _call<String>('start')) {
        'recording' => VoiceStart.recording,
        'denied' => VoiceStart.denied,
        _ => VoiceStart.failed,
      };
  @override
  Future<VoiceRecording?> stop() async => _recording(await _call<Object>('stop'));
  @override
  Future<void> cancel() => _call<void>('cancel');
  @override
  Future<bool> play(Uint8List bytes) async => await _call<bool>('play', bytes) ?? false;
  @override
  Future<void> pause() => _call<void>('pause');
  @override
  Future<bool> resume() async => await _call<bool>('resume') ?? false;
  @override
  Future<void> stopPlayback() => _call<void>('stopPlayback');
  @override
  Future<Duration?> position() async {
    final value = await _call<Object>('position');
    final millis = value is Map ? value['position'] : null;
    return millis is int ? Duration(milliseconds: millis) : null;
  }

  @override
  Future<void> openSettings() => _call<Object>('openSettings');
}
