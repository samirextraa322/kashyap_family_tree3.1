import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/relative_invitations.dart';
import '../../widgets/notification_invite.dart';
import '../access_invite_screen.dart' show inviteShareChannel;
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/arch_frame.dart';
import '../../widgets/look/quiet_loading.dart';
import '../../widgets/look/app_icon.dart';

enum _Step { opening, asking, waiting, notMe, noLongerWorks, alreadyIn, failed }

/// Opened by an invitation link: who invites, and the name on the place that
/// is waiting. A yes only asks the inviter; nothing of the family opens here.
class JoinInvitationScreen extends StatefulWidget {
  const JoinInvitationScreen(
      {super.key, required this.api, required this.token});

  final GenealogyApiService api;
  final String token;

  @override
  State<JoinInvitationScreen> createState() => _JoinInvitationScreenState();
}

class _JoinInvitationScreenState extends State<JoinInvitationScreen> {
  late final int _session;
  _Step _step = _Step.opening;
  JoinPreview? _preview;
  bool _busy = false;
  String? _error;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _open();
  }

  Future<void> _open() async {
    setState(() => _step = _Step.opening);
    try {
      final preview = await widget.api.openInvitation(widget.token);
      if (!_current) return;
      setState(() {
        _preview = preview;
        _step = _Step.asking;
      });
    } catch (error) {
      if (_current) _refused(error, _Step.failed);
    }
  }

  void _refused(Object error, _Step otherwise) {
    final code = error is ApiRequestException ? error.errorCode : null;
    final finished = switch (code) {
      'RELATIVE_INVITE_UNAVAILABLE' => _Step.noLongerWorks,
      'ALREADY_IN_FAMILY' => _Step.alreadyIn,
      _ => null,
    };
    if (finished != null) widget.api.joinInvitation.forget();
    setState(() => _step = finished ?? otherwise);
  }

  Future<void> _answer(bool isMe) async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.answerInvitation(widget.token, isMe: isMe);
      if (!_current) return;
      if (isMe) markNotificationWorthyAct(widget.api);
      await widget.api.joinInvitation.forget();
      if (!_current) return;
      setState(() => _step = isMe ? _Step.waiting : _Step.notMe);
    } catch (error) {
      if (!mounted || !_current) return;
      _refused(error, _Step.asking);
      if (_step == _Step.asking) {
        setState(() => _error = failureStatus(error) == 429
            ? context.launchText(
                ne: 'धेरै पटक प्रयास भयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
                en: 'Too many tries. Wait a while and try again.')
            : context.launchText(
                ne: 'तपाईंको जवाफ पुगेन। फेरि प्रयास गर्नुहोस्।',
                en: 'Your answer did not go through. Try again.'));
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  String? _told;

  /// Hands a ready line to WhatsApp or whatever the newcomer chooses. It
  /// carries no link and no code.
  Future<void> _tell() async {
    final copy = context.launchText;
    final inviter = _preview?.inviter(context.usesNepali) ?? '';
    final text = copy(
        ne: 'नमस्ते! मैले हाम्रो परिवारको एपको निम्तो खोलें। एप खोलेर यो म नै हुँ भनी पुष्टि गरिदिनुहोस् है।',
        en: 'Namaste! I opened your invitation to our family app. Please open the app and confirm that it is me.');
    final copied = copy(
        ne: 'सन्देश कपी भयो। $inviterलाई टाँसेर पठाउनुहोस्।',
        en: 'Message copied. Paste it and send it to $inviter.');
    try {
      await inviteShareChannel.invokeMethod<Object?>('shareText', {
        'text': text,
        'chooserTitle':
            copy(ne: '$inviterलाई भन्नुहोस्', en: 'Tell $inviter'),
      });
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (_current) setState(() => _told = copied);
    }
  }

  void _leave() => Navigator.pop(context, _step == _Step.waiting);

  ImageProvider? get _photo {
    final photo = _preview?.photo;
    if (photo == null) return null;
    try {
      return MemoryImage(base64Decode(photo));
    } on FormatException {
      return null;
    }
  }

  List<Widget> _question(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final nepali = context.usesNepali;
    final inviter = _preview!.inviter(nepali);
    return [
      Center(
          child: RoundFrame(
              child: HeritageAvatar(
                  name: inviter, size: 132, photo: _photo))),
      const SizedBox(height: 20),
      Text(
          copy(
              ne: '$inviterले तपाईंलाई परिवारमा बोलाउनुभएको छ',
              en: '$inviter invited you to the family'),
          textAlign: TextAlign.center,
          style: theme.headlineSmall),
      const SizedBox(height: 24),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
            color: context.colors.softPeach,
            borderRadius: BorderRadius.circular(24)),
        child: Column(children: [
          Text(copy(ne: 'यो निम्तो यहाँको लागि हो', en: 'This invitation is for'),
              textAlign: TextAlign.center, style: theme.bodyMedium),
          const SizedBox(height: 4),
          Text(_preview!.person(nepali),
              key: const Key('join-person'),
              textAlign: TextAlign.center,
              style: theme.headlineSmall),
        ]),
      ),
      const SizedBox(height: 20),
      if (_error != null)
        Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(
                liveRegion: true,
                child: Text(_error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error)))),
      FilledButton(
          key: const Key('join-yes'),
          style:
              FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          onPressed: _busy ? null : () => _answer(true),
          child: Text(copy(ne: 'हो, यो म हुँ', en: 'Yes, this is me'))),
      const SizedBox(height: 12),
      OutlinedButton(
          key: const Key('join-no'),
          style: context.refusal.copyWith(
              minimumSize:
                  const WidgetStatePropertyAll(Size.fromHeight(56))),
          onPressed: _busy ? null : () => _answer(false),
          child: Text(copy(ne: 'यो म होइन', en: 'This is not me'))),
      const SizedBox(height: 16),
      Text(
          copy(
              ne: 'तपाईंले हो भनेपछि हामी $inviterलाई सोध्छौं।',
              en: 'If you say yes, we ask $inviter.'),
          textAlign: TextAlign.center,
          style: theme.bodySmall),
    ];
  }

  List<Widget> _message(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final inviter = _preview?.inviter(context.usesNepali) ?? '';
    final person = _preview?.person(context.usesNepali) ?? '';
    final (icon, title, body) = switch (_step) {
      _Step.waiting => (
          AppGlyph.waiting,
          copy(ne: 'हामीले $inviterलाई सोध्यौं', en: 'We asked $inviter'),
          copy(
              ne: 'उहाँले हो भनेपछि तपाईंको परिवार यहाँ खुल्छ। अहिले एप बन्द गरे पनि हुन्छ।',
              en: 'Once they say yes, your family opens here. You can close the app for now.')
        ),
      _Step.notMe => (
          AppGlyph.done,
          copy(ne: 'धन्यवाद', en: 'Thank you'),
          copy(
              ne: 'यो निम्तो $personको लागि हो। तपाईंको आफन्तले तपाईंकै नामको लिङ्क पठाउन सक्नुहुन्छ।',
              en: 'This invitation is for $person. A relative can send you a link with your own name.')
        ),
      _Step.alreadyIn => (
          AppGlyph.done,
          copy(ne: 'तपाईं पहिल्यै परिवारमा हुनुहुन्छ', en: 'You are already in the family'),
          copy(ne: 'तपाईंलाई निम्तो चाहिँदैन।', en: 'You do not need an invitation.')
        ),
      _Step.failed => (
          AppGlyph.offline,
          copy(ne: 'निम्तो खोल्न सकिएन', en: 'Could not open the invitation'),
          copy(
              ne: 'इन्टरनेट जाँचेर फेरि प्रयास गर्नुहोस्।',
              en: 'Check your internet and try again.')
        ),
      _ => (
          AppGlyph.linkOff,
          copy(ne: 'यो निम्तो अब चल्दैन', en: 'This invitation no longer works'),
          copy(
              ne: 'आफन्तलाई नयाँ निम्तो पठाउन भन्नुहोस्।',
              en: 'Ask your relative to send you a new one.')
        ),
    };
    return [
      const SizedBox(height: 40),
      AppIcon(icon, size: 64, color: context.colors.accent),
      const SizedBox(height: 20),
      Semantics(
          liveRegion: true,
          child: Text(title,
              textAlign: TextAlign.center, style: theme.headlineSmall)),
      const SizedBox(height: 10),
      Text(body, textAlign: TextAlign.center, style: theme.bodyLarge),
      const SizedBox(height: 28),
      if (_step == _Step.failed) ...[
        FilledButton(
            key: const Key('join-retry'),
            onPressed: _open,
            child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
        const SizedBox(height: 8),
        TextButton(
            onPressed: _leave, child: Text(copy(ne: 'पछि', en: 'Later'))),
      ] else ...[
        if (_step == _Step.waiting) ...[
          if (_told case final told?)
            Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Semantics(
                    liveRegion: true,
                    child: Text(told, textAlign: TextAlign.center))),
          OutlinedButton.icon(
              key: const Key('join-tell'),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56)),
              onPressed: _tell,
              icon: const AppIcon(AppGlyph.share),
              label: Text(
                  copy(ne: '$inviterलाई भन्नुहोस्', en: 'Tell $inviter'))),
          const SizedBox(height: 12),
        ],
        FilledButton(
            key: const Key('join-continue'),
            onPressed: _leave,
            child: Text(copy(ne: 'ठीक छ', en: 'OK'))),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const Scaffold();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
            title: Text(context.launchText(ne: 'निम्तो', en: 'Invitation'))),
        body: SafeArea(
          child: _step == _Step.opening
              ? const LoadingPerson()
              : ListView(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                  children: _step == _Step.asking
                      ? _question(context)
                      : _message(context)),
        ),
      ),
    );
  }
}
