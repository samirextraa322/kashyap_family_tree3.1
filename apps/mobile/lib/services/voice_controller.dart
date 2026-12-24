import 'dart:async';
import 'package:flutter/foundation.dart';
import 'voice_audio.dart';

enum RecorderState { idle, starting, recording, stopping, review }

enum PlayState { idle, loading, playing, paused, failed }

/// Why a recording ended without anything to send.
enum VoiceHint { tooShort, failed }

/// One conversation's voice recording and playback. One clip plays at a time,
/// and nothing plays until asked.
class VoiceController extends ChangeNotifier {
  final VoiceAudio audio;
  VoiceController(this.audio) {
    _events = audio.events.listen(_onEvent);
  }

  late final StreamSubscription<VoiceEvent> _events;
  Timer? _clock, _progress;
  bool _disposed = false;

  RecorderState recorder = RecorderState.idle;
  int recordedSeconds = 0;
  VoiceRecording? held;
  VoiceHint? hint;

  String? playingId;
  PlayState _play = PlayState.idle;
  Duration playPosition = Duration.zero;
  // Downloaded clips stay in memory for replay while the page is open.
  final _clips = <String, Uint8List>{};

  PlayState playState(String id) => id == playingId ? _play : PlayState.idle;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<VoiceStart?> startRecording() async {
    if (recorder != RecorderState.idle) return null;
    // Claimed before the first await, so a double tap starts only once.
    recorder = RecorderState.starting;
    hint = null;
    _changed();
    await stopPlayback();
    final result = await audio.start();
    if (_disposed || recorder != RecorderState.starting) {
      // The page was left while the phone was asking for the microphone.
      unawaited(audio.cancel());
      return null;
    }
    if (result == VoiceStart.recording) {
      recorder = RecorderState.recording;
      recordedSeconds = 0;
      _clock = Timer.periodic(const Duration(seconds: 1), (_) {
        recordedSeconds++;
        if (recordedSeconds >= voiceMaxSeconds) {
          unawaited(_finish());
        }
        _changed();
      });
    } else {
      recorder = RecorderState.idle;
      if (result == VoiceStart.failed) hint = VoiceHint.failed;
    }
    _changed();
    return result;
  }

  Future<void> _finish() async {
    if (recorder != RecorderState.recording) return;
    _clock?.cancel();
    recorder = RecorderState.stopping;
    _changed();
    final result = await audio.stop();
    if (recorder == RecorderState.stopping) _keep(result);
  }

  void _keep(VoiceRecording? result) {
    _clock?.cancel();
    if (result == null || result.durationMs < 1000) {
      held = null;
      recorder = RecorderState.idle;
      hint = result == null && recordedSeconds > 0 ? VoiceHint.failed : VoiceHint.tooShort;
    } else {
      held = result;
      recordedSeconds = result.seconds;
      recorder = RecorderState.review;
    }
    _changed();
  }

  /// Stops if still recording and returns what can be sent. It stays held until
  /// [discard], so a failure to queue it loses nothing.
  Future<VoiceRecording?> takeForSending() async {
    await _finish();
    return recorder == RecorderState.review ? held : null;
  }

  Future<void> discard() async {
    if (recorder == RecorderState.idle) return;
    _clock?.cancel();
    recorder = RecorderState.idle;
    held = null;
    _changed();
    await audio.cancel();
  }

  Future<void> toggle(String id, Future<Uint8List> Function() download) async {
    if (recorder != RecorderState.idle) return;
    if (id == playingId) {
      switch (_play) {
        case PlayState.loading:
          return;
        case PlayState.playing:
          _progress?.cancel();
          _play = PlayState.paused;
          _changed();
          await audio.pause();
          return;
        case PlayState.paused:
          if (await audio.resume()) {
            _playing();
            return;
          }
        case PlayState.idle:
        case PlayState.failed:
          break;
      }
    }
    await stopPlayback();
    playingId = id;
    _play = PlayState.loading;
    _changed();
    try {
      final bytes = _clips[id] ?? await download();
      if (_disposed || playingId != id || _play != PlayState.loading) return;
      _clips[id] = bytes;
      if (_clips.length > 5) _clips.remove(_clips.keys.first);
      final started = await audio.play(bytes);
      if (_disposed || playingId != id || _play != PlayState.loading) {
        unawaited(audio.stopPlayback());
        return;
      }
      if (started) {
        _playing();
        return;
      }
    } catch (_) {
      if (_disposed || playingId != id) return;
    }
    _play = PlayState.failed;
    _changed();
  }

  void _playing() {
    _play = PlayState.playing;
    _progress?.cancel();
    _progress = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      final at = await audio.position();
      if (at != null && _play == PlayState.playing) {
        playPosition = at;
        _changed();
      }
    });
    _changed();
  }

  Future<void> stopPlayback() async {
    _progress?.cancel();
    if (playingId == null) return;
    playingId = null;
    _play = PlayState.idle;
    playPosition = Duration.zero;
    _changed();
    await audio.stopPlayback();
  }

  /// Leaving the page: nothing keeps recording or playing.
  Future<void> stopAll() async {
    await discard();
    await stopPlayback();
  }

  void _onEvent(VoiceEvent event) {
    switch (event.type) {
      case VoiceEventType.recordingStopped:
        if (recorder == RecorderState.recording || recorder == RecorderState.stopping) {
          _keep(event.recording);
        }
      case VoiceEventType.playbackPaused:
        if (_play == PlayState.playing) {
          _progress?.cancel();
          _play = PlayState.paused;
          _changed();
        }
      case VoiceEventType.playbackDone:
      case VoiceEventType.playbackStopped:
        _progress?.cancel();
        playingId = null;
        _play = PlayState.idle;
        playPosition = Duration.zero;
        _changed();
      case VoiceEventType.playbackFailed:
        _progress?.cancel();
        if (playingId != null) _play = PlayState.failed;
        _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _clock?.cancel();
    _progress?.cancel();
    unawaited(_events.cancel());
    if (recorder != RecorderState.idle) unawaited(audio.cancel());
    if (playingId != null) unawaited(audio.stopPlayback());
    _clips.clear();
    super.dispose();
  }
}
