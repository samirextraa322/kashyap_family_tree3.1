import 'dart:async';
import 'dart:typed_data';
import 'package:kashyap_mobile/services/voice_audio.dart';

/// Stands in for the phone's recorder and player.
class FakeVoiceAudio implements VoiceAudio {
  final controller = StreamController<VoiceEvent>.broadcast(sync: true);
  final calls = <String>[];
  VoiceStart startResult = VoiceStart.recording;
  VoiceRecording? recording = VoiceRecording(Uint8List.fromList([1, 2, 3, 4]), 4200);
  bool playResult = true;
  Duration at = Duration.zero;

  @override
  Stream<VoiceEvent> get events => controller.stream;
  void emit(VoiceEventType type, [VoiceRecording? value]) => controller.add(VoiceEvent(type, value));

  @override
  Future<VoiceStart> start() async {
    calls.add('start');
    return startResult;
  }

  @override
  Future<VoiceRecording?> stop() async {
    calls.add('stop');
    return recording;
  }

  @override
  Future<void> cancel() async => calls.add('cancel');
  @override
  Future<bool> play(Uint8List bytes) async {
    calls.add('play ${bytes.length}');
    return playResult;
  }

  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<bool> resume() async {
    calls.add('resume');
    return true;
  }

  @override
  Future<void> stopPlayback() async => calls.add('stopPlayback');
  @override
  Future<Duration?> position() async => at;
  @override
  Future<void> openSettings() async => calls.add('openSettings');
}
