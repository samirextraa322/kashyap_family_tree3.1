import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../screens/person_detail_screen.dart';
import '../services/elder_answers.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/home_preloader.dart';
import '../services/voice_audio.dart';
import '../services/voice_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/content_report_dialog.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/voice_message.dart';
import 'app_dialog.dart';

/// Shown in a direct chat when the elder receives a weekly family question.
/// Large plain words, one big "Answer by voice" button, and a smaller "Write".
class ElderQuestionChatCard extends StatelessWidget {
  const ElderQuestionChatCard({
    super.key,
    required this.messageId,
    required this.questionText,
    required this.answeredByMe,
    required this.voiceAvailable,
    required this.onAnswerByVoice,
    required this.onWrite,
  });

  final String messageId;
  final String questionText;
  final bool answeredByMe;
  final bool voiceAvailable;
  final VoidCallback onAnswerByVoice;
  final VoidCallback onWrite;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return Container(
      key: ValueKey('elder-question-card-$messageId'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: context.colors.marigoldSoft,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AppIcon(
                AppGlyph.chat,
                size: 18,
                color: context.colors.marigoldInk,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  copy(ne: 'पारिवारिक प्रश्न', en: 'Family question'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.colors.marigoldInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            questionText,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: context.colors.text,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 16),
          if (answeredByMe)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                copy(ne: 'तपाईंले जवाफ दिइसक्नुभयो', en: 'You have answered this'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.colors.marigoldInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (answeredByMe)
            Wrap(spacing: 8, children: [
              if (voiceAvailable)
                TextButton(style: context.redWords, 
                  key: ValueKey('elder-answer-voice-$messageId'),
                  onPressed: onAnswerByVoice,
                  child: Text(copy(ne: 'अझै बोल्नुहोस्', en: 'Say more')),
                ),
              TextButton(style: context.redWords, 
                key: ValueKey('elder-answer-write-$messageId'),
                onPressed: onWrite,
                child: Text(copy(ne: 'अझै लेख्नुहोस्', en: 'Write more')),
              ),
            ]),
          if (!answeredByMe && voiceAvailable) ...[
            FilledButton.icon(
              key: ValueKey('elder-answer-voice-$messageId'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              onPressed: onAnswerByVoice,
              icon: const AppIcon(AppGlyph.mic, size: 24),
              label: Text(
                copy(ne: 'आवाजमा जवाफ दिनुहोस्', en: 'Answer by voice'),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (!answeredByMe) OnCard(
            child: OutlinedButton(
              key: ValueKey('elder-answer-write-$messageId'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                foregroundColor: context.colors.text,
              ),
              onPressed: onWrite,
              child: Text(
                copy(ne: 'लेख्नुहोस्', en: 'Write'),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asked once after the elder sends an answer: "Keep this for the family?"
/// Nothing is shared by default or by closing this sheet.
Future<String?> showElderKeepAnswerSheet({
  required BuildContext context,
  required GenealogyApiService api,
  required String answerMessageId,
  required String? askerName,
  required String? boundAccountId,
  String? storyQuestionId,
  String? questionText,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ElderKeepAnswerSheet(
      api: api,
      answerMessageId: answerMessageId,
      askerName: askerName,
      boundAccountId: boundAccountId,
      storyQuestionId: storyQuestionId,
      questionText: questionText,
    ),
  );
}

class _ElderKeepAnswerSheet extends StatefulWidget {
  const _ElderKeepAnswerSheet({
    required this.api,
    required this.answerMessageId,
    required this.askerName,
    required this.boundAccountId,
    this.storyQuestionId,
    this.questionText,
  });

  final GenealogyApiService api;
  final String? storyQuestionId;

  /// Said when the message was not sent from the question's own buttons.
  final String? questionText;
  final String answerMessageId;
  final String? askerName;
  final String? boundAccountId;

  @override
  State<_ElderKeepAnswerSheet> createState() => _ElderKeepAnswerSheetState();
}

class _ElderKeepAnswerSheetState extends State<_ElderKeepAnswerSheet> {
  bool _saving = false;
  String? _errorText;
  String? _kept;

  Future<void> _choose(String audience) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errorText = null;
    });
    final copy = context.launchText;
    try {
      await decideElderAnswer(
        widget.api,
        widget.answerMessageId,
        audience,
        boundAccountId: widget.boundAccountId,
        storyQuestionId: widget.storyQuestionId,
      );
      if (!mounted) return;
      if (audience == elderAudiencePrivate) {
        Navigator.pop(context, audience);
      } else {
        setState(() {
          _saving = false;
          _kept = audience;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = isMinorAnswerRefusal(error)
            ? copy(
                ne: '१८ वर्ष पुगेपछि मात्र जवाफ राख्न सकिन्छ। उमेर पुगेको भए पहिले प्रोफाइलमा जन्म मिति थप्नुहोस्।',
                en: 'You can keep answers from age 18. If you are older, add your birth date to your profile first.',
              )
            : copy(
                ne: 'सुरक्षित गर्न सकिएन। तपाईंको जवाफ सुरक्षित नै छ। फेरि प्रयास गर्नुहोस्।',
                en: 'Could not save your choice. Your answer is safe. Please try again.',
              );
      });
    }
  }

  /// That it is kept, for whom, and where to find it again.
  Widget _keptPage(BuildContext context, String audience) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final close = audience == elderAudienceClose;
    return SafeArea(
      child: SingleChildScrollView(
        key: const Key('elder-kept'),
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                close
                    ? copy(
                        ne: 'नजिकको परिवारका लागि राखियो',
                        en: 'Kept for your close family')
                    : copy(
                        ne: 'पूरै परिवारका लागि राखियो',
                        en: 'Kept for your whole family'),
                style: theme.headlineSmall,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              copy(
                ne: 'यो तपाईंको प्रोफाइलमा “मेरा कथाहरू” मा छ। त्यहीँबाट फिर्ता लिन सकिन्छ।',
                en: 'You find it in your Profile, under “My stories”. You can take it back there.',
              ),
              style: theme.bodyLarge,
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('elder-kept-done'),
              onPressed: () => Navigator.pop(context, audience),
              child: Text(copy(ne: 'हुन्छ', en: 'OK')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_kept case final kept?) return _keptPage(context, kept);
    final copy = context.launchText;
    final theme = Theme.of(context);
    final name = widget.askerName?.trim();
    final privateLabel = name != null && name.isNotEmpty
        ? copy(ne: 'होइन, $name का लागि मात्र', en: 'No, only for $name')
        : copy(ne: 'होइन, यही कुराकानीमा मात्र', en: 'No, only in this chat');

    Widget option({
      required Key key,
      required String title,
      required String subtitle,
      required AppGlyph glyph,
      required String audience,
      bool primary = false,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: primary ? context.colors.softPeach : context.colors.surface,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(18),
            onTap: _saving ? null : () => _choose(audience),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: AppIcon(
                      glyph,
                      size: 22,
                      color: primary ? context.colors.accent : context.colors.text,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleMedium),
                        const SizedBox(height: 2),
                        Text(subtitle, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              copy(ne: 'यो परिवारका लागि राख्ने?', en: 'Keep this for the family?'),
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 6),
            Text(
              copy(
                ne: 'तपाईंले नछान्दासम्म यो कसैसँग साझा हुँदैन।',
                en: 'Nothing is shared unless you choose yes.',
              ),
              style: theme.textTheme.bodySmall,
            ),
            if (widget.questionText case final asked?) ...[
              const SizedBox(height: 10),
              Text(
                copy(
                  ne: 'यदि यो “$asked” को जवाफ हो भने।',
                  en: 'If this is your answer to “$asked”',
                ),
                style: theme.textTheme.bodyMedium,
              ),
            ],
            const SizedBox(height: 16),
            if (_errorText != null)
              Container(
                key: const Key('elder-keep-error'),
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: context.colors.softPeach,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _errorText!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: context.colors.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            option(
              key: const Key('elder-keep-close'),
              title: copy(ne: 'हुन्छ, नजिकको परिवार', en: 'Yes, close family'),
              subtitle: elderAudienceMeaning(context, elderAudienceClose),
              glyph: AppGlyph.people,
              audience: elderAudienceClose,
              primary: true,
            ),
            option(
              key: const Key('elder-keep-relatives'),
              title: copy(ne: 'हुन्छ, पूरै परिवार', en: 'Yes, whole family'),
              subtitle: elderAudienceMeaning(context, elderAudienceRelatives),
              glyph: AppGlyph.tree,
              audience: elderAudienceRelatives,
            ),
            option(
              key: const Key('elder-keep-private'),
              title: privateLabel,
              subtitle: elderAudienceMeaning(context, elderAudiencePrivate),
              glyph: AppGlyph.lock,
              audience: elderAudiencePrivate,
            ),
            if (_saving)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: LinearProgressIndicator(minHeight: 2),
              ),
          ],
        ),
      ),
    );
  }
}

/// One kept story card, shared by the person page ("Stories") and Home.
class ElderStoryCard extends StatelessWidget {
  const ElderStoryCard({
    super.key,
    required this.answer,
    required this.voice,
    required this.voiceSupported,
    required this.onPlay,
    this.showAuthor = false,
    this.onOpenAuthor,
    this.onChangeAudience,
    this.onWithdraw,
    this.onReport,
    this.busy = false,
  });

  final ElderAnswer answer;
  final VoiceController voice;
  final bool voiceSupported;
  final Future<void> Function() onPlay;
  final bool showAuthor;
  final VoidCallback? onOpenAuthor;
  final VoidCallback? onChangeAudience;
  final VoidCallback? onWithdraw;
  final VoidCallback? onReport;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final author = answer.displayName(context);
    final dateText = friendlyDateTime(answer.keptAt, nepali: context.usesNepali);

    return SoftCard(
      key: ValueKey('elder-story-${answer.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showAuthor) ...[
              InkWell(
                onTap: onOpenAuthor,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      AppIcon(
                        AppGlyph.chat,
                        size: 16,
                        color: context.colors.accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          author.isNotEmpty
                              ? copy(
                                  ne: '$author को कथा',
                                  en: 'Story from $author',
                                )
                              : copy(ne: 'परिवारको कथा', en: 'Family story'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: context.colors.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (onOpenAuthor != null)
                        AppIcon(AppGlyph.next,
                            size: 18, color: context.colors.muted),
                    ],
                  ),
                ),
              ),
            ],
            Text(
              answer.question(context),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            if (answer.isVoice)
              voiceSupported
                  ? VoiceBubble(
                      voice: voice,
                      id: answer.id,
                      durationSeconds: answer.audioDurationSeconds,
                      onToggle: onPlay,
                    )
                  : Text(
                      copy(
                        ne: 'यो आवाज कथा सुन्न एन्ड्रोइड फोन चाहिन्छ।',
                        en: 'Voice playback is available on Android phones.',
                      ),
                      style: theme.textTheme.bodySmall,
                    )
            else if (answer.text != null && answer.text!.trim().isNotEmpty)
              Text(
                answer.text!.trim(),
                style: theme.textTheme.bodyLarge,
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(dateText, style: theme.textTheme.bodySmall),
                if (answer.canManage)
                  SoftPill(
                    elderAudienceTitle(context, answer.audience),
                    background: context.colors.softPeach,
                    foreground: context.colors.accent,
                  ),
              ],
            ),
            if (answer.canManage && (onChangeAudience != null || onWithdraw != null)) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (onChangeAudience != null)
                    OutlinedButton(
                      key: ValueKey('elder-story-audience-${answer.id}'),
                      onPressed: busy ? null : onChangeAudience,
                      child: Text(copy(
                        ne: 'कसले देख्ने बदल्नुहोस्',
                        en: 'Change who sees this',
                      )),
                    ),
                  if (onWithdraw != null)
                    TextButton(
                      key: ValueKey('elder-story-withdraw-${answer.id}'),
                      onPressed: busy ? null : onWithdraw,
                      child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Take back')),
                    ),
                ],
              ),
            ] else if (onReport != null) ...[
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(style: context.redWords, 
                  key: ValueKey('elder-story-report-${answer.id}'),
                  onPressed: busy ? null : onReport,
                  icon: const AppIcon(AppGlyph.flag, size: 16),
                  label: Text(copy(ne: 'उजुरी', en: 'Report')),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Stories" section shown on a person's page for kept answers the viewer may see.
class PersonStoriesSection extends StatefulWidget {
  const PersonStoriesSection({
    super.key,
    required this.api,
    required this.personId,
    this.voiceAudio,
    this.own = false,
  });

  final GenealogyApiService api;
  final String personId;

  /// On the teller's own Profile.
  final bool own;
  final VoiceAudio? voiceAudio;

  @override
  State<PersonStoriesSection> createState() => _PersonStoriesSectionState();
}

class _PersonStoriesSectionState extends State<PersonStoriesSection> {
  late final int _session = widget.api.pushSessionGeneration;
  late final VoiceController _voice =
      VoiceController(widget.voiceAudio ?? NativeVoiceAudio());
  List<ElderAnswer> _items = const [];
  bool _loaded = false;
  bool _busy = false;
  String? _errorText;

  bool get _current =>
      mounted && widget.api.pushSessionGeneration == _session;
  bool get _voiceSupported =>
      NativeVoiceAudio.supported || widget.voiceAudio != null;

  @override
  void initState() {
    super.initState();
    widget.api.sessionChanges.addListener(_onSession);
    _load();
  }

  void _onSession() {
    if (mounted && !_current) {
      unawaited(_voice.stopPlayback());
      setState(() {
        _items = const [];
        _loaded = true;
      });
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_onSession);
    _voice.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (widget.api.authToken == null) return;
    try {
      final result = await fetchPersonElderAnswers(widget.api, widget.personId);
      if (!_current) return;
      setState(() {
        _items = result.items;
        _loaded = true;
        _errorText = null;
      });
    } catch (_) {
      if (_current) setState(() => _loaded = true);
    }
  }

  Future<void> _play(ElderAnswer answer) {
    final owner = widget.api.chatAccountId;
    if (owner == null) return Future.value();
    return _voice.toggle(answer.id, () async {
      final response = await downloadStoryAudioWithFreshUrl(
        widget.api,
        answer.id,
        owner,
      );
      return response.bodyBytes;
    });
  }

  Future<void> _changeAudience(ElderAnswer answer) async {
    final copy = context.launchText;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                copy(ne: 'यो कसले देख्न सक्छ?', en: 'Who can see this story?'),
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              for (final aud in [elderAudienceClose, elderAudienceRelatives])
                ListTile(
                  key: ValueKey('elder-audience-option-$aud'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(elderAudienceTitle(ctx, aud)),
                  subtitle: Text(elderAudienceMeaning(ctx, aud)),
                  trailing: answer.audience == aud
                      ? AppIcon(AppGlyph.check, color: ctx.colors.accent)
                      : null,
                  onTap: () => Navigator.pop(ctx, aud),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || chosen == answer.audience || !_current) return;
    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      await updateElderAnswerAudience(widget.api, answer.id, chosen);
      if (_current) await _load();
    } catch (_) {
      if (_current) {
        setState(() => _errorText = copy(
              ne: 'परिवर्तन सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
              en: 'Could not update who sees this. Please try again.',
            ));
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _withdraw(ElderAnswer answer) async {
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppDialog(
        title: Text(copy(ne: 'यो कथा फिर्ता लिने?', en: 'Take this story back?')),
        content: Text(answer.isVoice
            ? copy(
                ne: 'यो तपाईंको पृष्ठ र होमबाट हट्नेछ, र अरूले सुन्न सक्ने छैनन्।',
                en: 'It will leave your page and Home, and others will no longer be able to listen.',
              )
            : copy(
                ne: 'यो तपाईंको पृष्ठ र होमबाट हट्नेछ, र अरूले पढ्न सक्ने छैनन्।',
                en: 'It will leave your page and Home, and others will no longer be able to read it.',
              )),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(copy(ne: 'रद्द', en: 'Cancel')),
          ),
          FilledButton(
            key: const Key('elder-withdraw-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Take back')),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current) return;
    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      await withdrawElderAnswer(widget.api, answer.id);
      if (_voice.playingId == answer.id) await _voice.stopPlayback();
      if (_current) await _load();
    } catch (_) {
      if (_current) {
        setState(() => _errorText = copy(
              ne: 'फिर्ता लिन सकिएन। फेरि प्रयास गर्नुहोस्।',
              en: 'Could not take this story back. Please try again.',
            ));
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _report(ElderAnswer answer) async {
    final copy = context.launchText;
    final submitted = await askContentReportReason(
      context,
      titleNe: 'यो कथा रिपोर्ट गर्ने?',
      titleEn: 'Report this story?',
      hintNe: 'व्यवस्थापकले यो हेर्नुहुनेछ।',
      hintEn: 'An admin will look at it.',
    );
    if (submitted == null || !_current) return;
    try {
      await reportElderAnswer(widget.api, answer.id, submitted);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(copy(ne: 'उजुरी पठाइयो', en: 'Report sent')),
        ));
      }
    } catch (_) {
      if (_current) {
        setState(() => _errorText = copy(
              ne: 'उजुरी पठाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
              en: 'Could not send report. Please try again.',
            ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || _items.isEmpty) return const SizedBox.shrink();
    final copy = context.launchText;
    return Column(
      key: const Key('person-stories-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 32, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              widget.own
                  ? copy(ne: 'मेरा कथाहरू', en: 'My stories')
                  : copy(ne: 'कथाहरू', en: 'Stories'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ),
        if (_errorText != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _errorText!,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: context.colors.accent),
              ),
            ),
          ),
        for (final answer in _items)
          ElderStoryCard(
            answer: answer,
            voice: _voice,
            voiceSupported: _voiceSupported,
            busy: _busy,
            onPlay: () => _play(answer),
            onChangeAudience:
                answer.canManage ? () => _changeAudience(answer) : null,
            onWithdraw: answer.canManage ? () => _withdraw(answer) : null,
            onReport: !answer.canManage ? () => _report(answer) : null,
          ),
      ],
    );
  }
}

/// One kept story card on Home for viewers allowed to see it.
class HomeElderStoryCard extends StatefulWidget {
  const HomeElderStoryCard({
    super.key,
    required this.api,
    this.viewerPersonId,
    this.voiceAudio,
    this.asked = 0,
  });

  final GenealogyApiService api;
  final String? viewerPersonId;

  /// Goes up when Home asks again: a pull, or coming back to it.
  final int asked;
  final VoiceAudio? voiceAudio;

  @override
  State<HomeElderStoryCard> createState() => _HomeElderStoryCardState();
}

class _HomeElderStoryCardState extends State<HomeElderStoryCard> {
  late final int _session = widget.api.pushSessionGeneration;
  late final VoiceController _voice =
      VoiceController(widget.voiceAudio ?? NativeVoiceAudio());
  ElderAnswer? _answer;
  late int _memoryEpoch = widget.api.pageMemory.epoch;
  String get _memoryKey =>
      'elder-story:${widget.api.familyPlaces.chosenFamilyId}';

  bool get _current =>
      mounted && widget.api.pushSessionGeneration == _session;
  bool get _voiceSupported =>
      NativeVoiceAudio.supported || widget.voiceAudio != null;

  @override
  void initState() {
    super.initState();
    widget.api.sessionChanges.addListener(_onSession);
    _memoryEpoch;
    // The story the last Home showed, while the server is asked again.
    if (widget.api.authToken != null) {
      _answer = widget.api.pageMemory.read<ElderAnswer>(_memoryKey);
    }
    _load(initial: true);
  }

  void _onSession() {
    if (mounted && !_current) {
      unawaited(_voice.stopPlayback());
      setState(() => _answer = null);
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_onSession);
    _voice.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(HomeElderStoryCard old) {
    super.didUpdateWidget(old);
    if (old.asked != widget.asked) _load();
  }

  int _request = 0;

  /// A story its teller took back leaves with the next answer.
  Future<void> _load({bool initial = false}) async {
    if (widget.api.authToken == null) return;
    final request = ++_request;
    bool latest() => _current && request == _request;
    try {
      final preloader =
          initial && widget.asked == 0 ? HomePreloader.of(widget.api) : null;
      final asked = widget.api.pageMemory.epoch;
      final ElderAnswer? answer;
      if (preloader != null) {
        final raw = await preloader.elderHome();
        await preloader.waitUntilCanApply();
        answer = raw is Map ? ElderAnswer.tryParse(raw['answer']) : null;
      } else {
        answer = await fetchHomeElderAnswer(widget.api);
      }
      if (latest()) {
        // The app's first questions may have been asked before a change.
        if (preloader == null) _memoryEpoch = asked;
        _show(answer);
      }
    } catch (error) {
      // No signal leaves what is shown; a refusal does not.
      if (latest() && const {403, 404}.contains(failureStatus(error))) {
        _show(null);
      }
    }
  }

  void _show(ElderAnswer? answer) {
    final before = _answer;
    if (before != null &&
        before.id != answer?.id &&
        _voice.playingId == before.id) {
      unawaited(_voice.stopPlayback());
    }
    setState(() => _answer = answer);
    if (answer != null) {
      widget.api.pageMemory.keep(_memoryKey, answer, _memoryEpoch);
    } else if (before != null) {
      widget.api.pageMemory.changed();
    }
  }

  Future<void> _play(ElderAnswer answer) {
    final owner = widget.api.chatAccountId;
    if (owner == null) return Future.value();
    return _voice.toggle(answer.id, () async {
      final response = await downloadStoryAudioWithFreshUrl(
        widget.api,
        answer.id,
        owner,
      );
      return response.bodyBytes;
    });
  }

  @override
  Widget build(BuildContext context) {
    final answer = _answer;
    if (answer == null) return const SizedBox.shrink();
    return Padding(
      key: const Key('home-elder-story'),
      padding: const EdgeInsets.only(bottom: 16),
      child: ElderStoryCard(
        answer: answer,
        voice: _voice,
        voiceSupported: _voiceSupported,
        showAuthor: true,
        onPlay: () => _play(answer),
        onOpenAuthor: () {
          unawaited(_voice.stopPlayback());
          Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => PersonDetailScreen(
                personId: answer.elderPersonId,
                apiService: widget.api,
                viewerPersonId: widget.viewerPersonId,
              ),
            ),
          );
        },
      ),
    );
  }
}
