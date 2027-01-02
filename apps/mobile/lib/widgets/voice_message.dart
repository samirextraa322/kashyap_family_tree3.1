import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/voice_audio.dart';
import '../services/voice_controller.dart';
import '../theme/app_theme.dart';
import 'app_dialog.dart';
import 'look/app_icon.dart';

/// "0:42", in the reader's digits.
String voiceClock(BuildContext context, int seconds) {
  final text = '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  return localDigits(text, nepali: context.usesNepali);
}

/// A voice message in the conversation: play or pause, progress and length.
class VoiceBubble extends StatelessWidget {
  final VoiceController voice;
  final String id;
  final int? durationSeconds;
  final Future<void> Function() onToggle;
  const VoiceBubble({super.key, required this.voice, required this.id, required this.durationSeconds, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return ListenableBuilder(
      listenable: voice,
      builder: (context, _) {
        final state = voice.playState(id);
        final active = state == PlayState.playing || state == PlayState.paused;
        final total = durationSeconds;
        final at = voice.playPosition;
        final label = switch (state) {
          PlayState.playing => copy(ne: 'रोक्नुहोस्', en: 'Pause'),
          PlayState.failed => copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'),
          _ => copy(ne: 'आवाज सन्देश सुन्नुहोस्', en: 'Play voice message'),
        };
        final time = [
          if (active) voiceClock(context, at.inSeconds),
          if (total != null) voiceClock(context, total),
        ].join(' / ');
        return SizedBox(
          width: 240,
          child: Row(children: [
            IconButton(
              key: ValueKey('voice-play-$id'),
              tooltip: label,
              onPressed: state == PlayState.loading ? null : onToggle,
              style: IconButton.styleFrom(
                backgroundColor: AppTheme.sindoor,
                disabledBackgroundColor: AppTheme.sindoor,
                foregroundColor: Colors.white,
                minimumSize: const Size(48, 48),
              ),
              icon: state == PlayState.loading
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                  : AppIcon(switch (state) {
                      PlayState.playing => AppGlyph.pause,
                      PlayState.failed => AppGlyph.refresh,
                      _ => AppGlyph.play,
                    }),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (state == PlayState.failed)
                    Text(
                      copy(ne: 'बजाउन सकिएन', en: 'Could not play'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.colors.accent),
                    )
                  else ...[
                    Text(copy(ne: 'आवाज सन्देश', en: 'Voice message'), style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: context.colors.text)),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        minHeight: 5,
                        color: context.colors.accent,
                        backgroundColor: context.colors.outline,
                        value: !active || total == null || total == 0 ? 0 : (at.inMilliseconds / (total * 1000)).clamp(0.0, 1.0),
                      ),
                    ),
                  ],
                  if (time.isNotEmpty) Text(time, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// Takes the place of the message box while recording, and afterwards until the
/// person sends or deletes.
class VoiceRecorderBar extends StatelessWidget {
  final VoiceController voice;
  final bool sending;
  final VoidCallback onSend;
  const VoiceRecorderBar({super.key, required this.voice, required this.sending, required this.onSend});

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final recording = voice.recorder == RecorderState.recording || voice.recorder == RecorderState.starting;
    final ready = voice.recorder == RecorderState.recording || voice.recorder == RecorderState.review;
    final time = voiceClock(context, voice.recordedSeconds);
    final title = recording ? copy(ne: 'रेकर्ड हुँदैछ', en: 'Recording') : copy(ne: 'पठाउन तयार', en: 'Ready to send');
    const size = Size(48, 56);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Semantics(
        liveRegion: true,
        label: title,
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            AppIcon(recording ? AppGlyph.record : AppGlyph.mic, size: 18, color: context.colors.accent),
            ExcludeSemantics(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
            Text(time, style: Theme.of(context).textTheme.titleLarge),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: OutlinedButton(
            key: const Key('voice-delete'),
            style: context.refusal.copyWith(
                minimumSize: const WidgetStatePropertyAll(size),
                padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8, vertical: 8))),
            onPressed: sending ? null : voice.discard,
            child: _label(AppGlyph.bin, copy(ne: 'हटाउनुहोस्', en: 'Delete')),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton(
            key: const Key('voice-send'),
            style: FilledButton.styleFrom(minimumSize: size, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8), backgroundColor: AppTheme.sindoor),
            onPressed: sending || !ready ? null : onSend,
            child: _label(AppGlyph.send, copy(ne: 'पठाउनुहोस्', en: 'Send')),
          ),
        ),
      ]),
    ]);
  }

  // Wraps under the icon instead of overflowing with large text on a narrow phone.
  Widget _label(AppGlyph icon, String text) => Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: [AppIcon(icon, size: 20), Text(text, textAlign: TextAlign.center)],
      );
}

const _micNoticeKey = 'microphone_notice_shown';

Future<bool> _micAlreadyAsked() async =>
    await SharedPreferencesAsync().getBool(_micNoticeKey) ?? false;

Future<void> _rememberMicAsked() =>
    SharedPreferencesAsync().setBool(_micNoticeKey, true);

/// Explains why the microphone is needed in one plain sentence before Android asks.
Future<bool> confirmMicrophoneOnce(
  BuildContext context, {
  Future<bool> Function() alreadyAsked = _micAlreadyAsked,
  Future<void> Function() rememberAsked = _rememberMicAsked,
}) async {
  try {
    if (await alreadyAsked()) return true;
  } on MissingPluginException {
    return true;
  } catch (_) {
    // Show the notice when saved preference cannot be read.
  }
  if (!context.mounted) return false;
  final copy = context.launchText;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AppDialog(
      scrollable: true,
      title: Text(copy(ne: 'माइक्रोफोन प्रयोग', en: 'Use microphone')),
      content: Text(copy(
        ne: 'आवाज सन्देश रेकर्ड गर्न मात्र यो एपले माइक्रोफोन प्रयोग गर्छ।',
        en: 'This app uses the microphone only to record your voice message.',
      )),
      actions: [
        TextButton(
          key: const Key('mic-notice-cancel'),
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(copy(ne: 'रद्द', en: 'Cancel')),
        ),
        FilledButton(
          key: const Key('mic-notice-continue'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(copy(ne: 'अगाडि बढ्नुहोस्', en: 'Continue')),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    await rememberAsked();
  } catch (_) {
    // Continuing once is still safe if saving the flag fails.
  }
  return true;
}

/// Asked after a refusal: says plainly what to do and opens the app's settings.
Future<void> showMicrophoneRefused(BuildContext context, VoiceAudio audio) async {
  final copy = context.launchText;
  final open = await showDialog<bool>(
    context: context,
    builder: (ctx) => AppDialog(
      scrollable: true,
      title: Text(copy(ne: 'माइक्रोफोन अनुमति चाहियो', en: 'Allow the microphone')),
      content: Text(copy(
        ne: 'आवाज सन्देश पठाउन यो एपलाई माइक्रोफोन प्रयोग गर्न दिनुपर्छ। तपाईं सेटिङमा गएर अनुमति दिन सक्नुहुन्छ।',
        en: 'To send a voice message, this app needs to use the microphone. You can allow it in settings.',
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(copy(ne: 'बन्द गर्नुहोस्', en: 'Close'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(copy(ne: 'सेटिङ खोल्नुहोस्', en: 'Open settings'))),
      ],
    ),
  );
  if (open == true) await audio.openSettings();
}
