import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../services/event_names.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/open_reports.dart';
import '../services/voice_audio.dart';
import '../services/voice_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/voice_message.dart';
import 'calendar_event_card.dart';
import 'calendar_event_detail_screen.dart';
import 'community/community_editors.dart';
import 'events/event_text.dart';
import '../widgets/look/app_icon.dart';

/// The line said in the review list after a decision; null for nothing done.
String? reportedThingResult(BuildContext context, String kind, String done) {
  final copy = context.launchText;
  return switch ((kind, done)) {
    ('EVENT', 'KEPT') => copy(
        ne: 'कार्यक्रम राखियो। रिपोर्ट बन्द भयो।',
        en: 'The event stays. The report is closed.'),
    ('EVENT', 'CANCELLED') => copy(
        ne: 'कार्यक्रम रद्द गरियो। रिपोर्ट बन्द भयो।',
        en: 'The event is cancelled. The report is closed.'),
    ('EVENT_PHOTO', 'KEPT') => copy(
        ne: 'फोटो राखियो। रिपोर्ट बन्द भयो।',
        en: 'The photo stays. The report is closed.'),
    ('EVENT_PHOTO', 'REMOVED') => copy(
        ne: 'फोटो हटाइयो। रिपोर्ट बन्द भयो।',
        en: 'The photo is removed. The report is closed.'),
    ('CHAT_MESSAGE', 'KEPT') => copy(
        ne: 'सन्देश राखियो। रिपोर्ट बन्द भयो।',
        en: 'The message stays. The report is closed.'),
    ('CHAT_MESSAGE', 'REMOVED') => copy(
        ne: 'सन्देश हटाइयो। रिपोर्ट बन्द भयो।',
        en: 'The message is removed. The report is closed.'),
    (_, 'CLOSED') =>
      copy(ne: 'रिपोर्ट बन्द भयो।', en: 'The report is closed.'),
    _ => null,
  };
}

/// A reported event, event photo or chat message, decided on the phone. It
/// closes with what was done ('KEPT', 'REMOVED', 'CANCELLED' or 'CLOSED').
class ReportedThingScreen extends StatefulWidget {
  const ReportedThingScreen(
      {super.key, required this.api, required this.report, this.voiceAudio});

  final GenealogyApiService api;
  final OpenReport report;
  final VoiceAudio? voiceAudio;

  @override
  State<ReportedThingScreen> createState() => _ReportedThingScreenState();
}

class _ReportedThingScreenState extends State<ReportedThingScreen>
    with WidgetsBindingObserver {
  static const _files = MethodChannel('kashyap/chat_attachments');

  late final int _session = widget.api.pushSessionGeneration;
  VoiceController? _voice;

  /// The open reports of this thing; null until read.
  List<Map>? _reports;

  /// The event's own page; null when this person may not open it.
  Map? _event;

  /// The reported picture, and whether it could not be read.
  Uint8List? _picture;
  bool _noPicture = false;

  /// The picture was drawn, the voice played or the file kept: only then may
  /// the report be answered with "keep".
  bool _seen = false;

  String? _error, _refused;
  bool _loading = true, _sending = false;

  /// The server said, on "keep", that the thing is removed or cancelled.
  bool _gone = false;

  String get _kind => widget.report.kind;
  bool get _chat => _kind == 'CHAT_MESSAGE';
  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  Map? get _first => _reports?.isEmpty == false ? _reports!.first : null;

  Map? get _attachment {
    final attachment = _first?['attachment'];
    return attachment is Map ? attachment : null;
  }

  String get _mime => '${_attachment?['mimeType'] ?? ''}';
  bool get _isVoice => _mime.startsWith('audio/');
  bool get _isPhoto => _mime.startsWith('image/');

  /// Something must be looked at or listened to before "keep".
  bool get _mustSee =>
      _kind == 'EVENT_PHOTO' ||
      _chat &&
          _first?['isDeleted'] != true &&
          (_attachment != null || _first?['hasAttachment'] == true);

  @override
  void initState() {
    super.initState();
    widget.api.sessionChanges.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    _voice?.removeListener(_heard);
    _voice?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_voice?.stopPlayback());
  }

  void _sessionChanged() {
    if (mounted && !_current) {
      unawaited(_voice?.stopPlayback());
      setState(() {
        _reports = null;
        _event = null;
        _picture = null;
        _error = _refused = null;
      });
    }
  }

  void _heard() {
    if (!_seen &&
        _voice?.playState(widget.report.reviewId!) == PlayState.playing) {
      setState(() => _seen = true);
    }
  }

  /// The reports of this one thing. An older server ignores `id` and answers
  /// with its whole list, so what comes back is always sorted out here.
  Future<List<Map>> _readReports() async {
    final id = Uri.encodeQueryComponent(widget.report.reviewId!);
    final answer = await widget.api.requestJson(
        _chat
            ? '/chat/reports?id=$id'
            : '/calendar/content-reports?status=ALL&id=$id',
        boundAccountId: widget.api.chatAccountId);
    final rows = (_chat ? answer as List : (answer as Map)['items'] as List)
        .whereType<Map>();
    final mine = rows.where((row) => !_chat
        ? row['targetType'] == _kind && row['targetId'] == widget.report.id
        : row['messageId'] == widget.report.id ||
            row['messageId'] == null && row['id'] == widget.report.reviewId);
    return [
      for (final row in mine)
        if (row['status'] == 'OPEN') row
    ];
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final reports = await _readReports();
      Map? event;
      if (!_chat && reports.isNotEmpty) {
        try {
          event = await widget.api.getCalendarEvent(widget.report.eventId!);
        } on ApiRequestException catch (e) {
          if (e.statusCode != 403 && e.statusCode != 404) rethrow;
        }
      }
      if (!_current) return;
      setState(() {
        _reports = reports;
        _event = event;
        _loading = false;
      });
      await _loadPicture();
    } catch (e) {
      if (!_current) return;
      setState(() {
        _error = friendlyError(e, nepali: context.usesNepali);
        _reports = null;
        _loading = false;
      });
    }
  }

  Future<void> _loadPicture() async {
    final owner = widget.api.chatAccountId;
    if (owner == null || _picture != null) return;
    if (_kind != 'EVENT_PHOTO' && !(_chat && _isPhoto)) return;
    if (_first == null) return;
    setState(() => _noPicture = false);
    Uint8List? bytes;
    try {
      if (_chat) {
        bytes = await widget.api.downloadReportedAttachment(
            widget.report.reviewId!, owner,
            photo: true);
      } else {
        // Asked each time, not from the phone's photo store: it may be gone.
        final response = await widget.api.downloadEventPhoto(
            widget.report.eventId!, widget.report.id, owner,
            variant: 'display');
        if (response.statusCode == 200) bytes = response.bodyBytes;
      }
    } catch (_) {}
    if (!_current) return;
    setState(() {
      _picture = bytes;
      _noPicture = bytes == null || bytes.isEmpty;
    });
  }

  Future<void> _playVoice() async {
    final owner = widget.api.chatAccountId;
    if (owner == null) return;
    final voice = _voice ??=
        VoiceController(widget.voiceAudio ?? NativeVoiceAudio())
          ..addListener(_heard);
    setState(() {});
    await voice.toggle(
        widget.report.reviewId!,
        () => widget.api
            .downloadReportedAttachment(widget.report.reviewId!, owner));
  }

  Future<void> _saveFile() async {
    final owner = widget.api.chatAccountId;
    if (owner == null) return;
    setState(() => _refused = null);
    try {
      final bytes = await widget.api
          .downloadReportedAttachment(widget.report.reviewId!, owner);
      if (!_current) return;
      await _files.invokeMethod('save', {
        'dataBase64': base64Encode(bytes),
        'mimeType': _mime,
        'fileName': _attachment?['fileName'],
      });
      if (_current) setState(() => _seen = true);
    } catch (e) {
      if (mounted) {
        setState(
            () => _refused = friendlyError(e, nepali: context.usesNepali));
      }
    }
  }

  String get _name => _chat
      ? context.launchText(ne: 'च्याटको सन्देश', en: 'A chat message')
      : '${_first?['eventTitle'] ?? ''}';

  /// The same page as for a post: one sentence on what happens, and the reason.
  /// [cancel] also cancels the event, by the event's own route.
  Future<void> _decide(String decision, String sentence, String done,
      {bool cancel = false}) async {
    if (_sending) return;
    unawaited(_voice?.stopPlayback());
    final written = await Navigator.push<Map<String, dynamic>>(
        context,
        MaterialPageRoute(
            builder: (_) => CommunityReviewEditor(
                title: _name,
                review: true,
                decision: decision,
                sentence: sentence)));
    if (written == null || !_current) return;
    setState(() {
      _sending = true;
      _refused = null;
    });
    final reports = List<Map>.of(_reports!);
    final owner = widget.api.chatAccountId;
    try {
      if (cancel) {
        // Without a reason: a reason would be shown to the invited.
        await widget.api.requestJson(
            '/calendar/events/${Uri.encodeComponent(widget.report.eventId!)}/cancel',
            method: 'POST',
            data: {'version': _event!['version']},
            boundAccountId: owner);
      }
      // "Keep" is said to the server, which refuses it for a thing that is gone.
      // Without it a dismissal only closes the report.
      final keep = done == 'KEPT' ? '?keep=1' : '';
      var answered = 0;
      for (final report in reports) {
        final id = Uri.encodeComponent('${report['id']}');
        try {
          await widget.api.requestJson(
              _chat
                  ? '/chat/reports/$id/resolve$keep'
                  : '/calendar/content-reports/$id/resolve$keep',
              method: 'POST',
              data: {
                'decision': decision,
                _chat ? 'note' : 'notes': written['notes'],
              },
              boundAccountId: owner);
          answered++;
        } on ApiRequestException catch (e) {
          // Another admin was quicker with this one.
          if (e.statusCode != 409 ||
              e.errorCode == 'CONTENT_ALREADY_REMOVED') {
            rethrow;
          }
        }
      }
      if (!mounted || !_current) return;
      if (answered > 0 || cancel) {
        Navigator.pop(context, done);
      } else {
        await _load();
      }
    } catch (e) {
      if (!mounted || !_current) return;
      setState(() {
        _refused = friendlyError(e, nepali: context.usesNepali);
        if (e is ApiRequestException &&
            e.errorCode == 'CONTENT_ALREADY_REMOVED') {
          _gone = true;
        }
      });
      // The next try is about the thing as it is now.
      await _load();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    final reports = _reports;
    return Scaffold(
      appBar: AppBar(
        // Smaller rather than cut off at large text.
        title: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(switch (_kind) {
              'EVENT' =>
                copy(ne: 'रिपोर्ट गरिएको कार्यक्रम', en: 'Reported event'),
              'EVENT_PHOTO' =>
                copy(ne: 'रिपोर्ट गरिएको फोटो', en: 'Reported photo'),
              _ => copy(ne: 'रिपोर्ट गरिएको सन्देश', en: 'Reported message'),
            })),
      ),
      body: _loading
          ? const LoadingRows.page()
          : ListView(
              padding: pageInsets(context, const EdgeInsets.all(20)),
              children: [
                if (_refused != null) ...[
                  Semantics(
                      liveRegion: true,
                      child: Text(_refused!,
                          key: const Key('thing-refused'),
                          style: TextStyle(color: context.colors.accent))),
                  const SizedBox(height: 12),
                ],
                if (_error != null) ...[
                  Text(_error!, style: text.bodyLarge),
                  TextButton(style: context.redWords, 
                    onPressed: _load,
                    child: Text(
                        copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
                  ),
                ],
                if (reports != null && reports.isEmpty)
                  Text(
                      copy(
                          ne: 'यसमा अघि नै निर्णय भइसक्यो, वा यो अब रहेन। तपाईंले केही गर्नु पर्दैन।',
                          en: 'This has already been decided, or it is no longer there. You do not need to do anything.'),
                      key: const Key('thing-decided'),
                      style: text.bodyLarge),
                if (reports != null && reports.isNotEmpty) ...[
                  _what(context),
                  const SizedBox(height: 20),
                  Text(copy(ne: 'किन रिपोर्ट गरियो', en: 'Why it was reported'),
                      style: text.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                      copy(
                          ne: 'रिपोर्ट गर्ने व्यक्तिको नाम गोप्य रहन्छ।',
                          en: 'Who reported it is kept private.'),
                      style: text.bodySmall),
                  for (final report in reports) ...[
                    const SizedBox(height: 8),
                    SoftCard(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('${report['reason']}', style: text.bodyLarge),
                            const SizedBox(height: 4),
                            Text(
                                friendlyRelative('${report['createdAt']}',
                                    nepali: context.usesNepali),
                                style: text.bodySmall),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (_sending) const BusyLine(),
                  ..._answers(context),
                ],
              ],
            ),
    );
  }

  /// What was reported, and who can see it now.
  Widget _what(BuildContext context) {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    final lines = switch (_kind) {
      'EVENT' => _eventLines(context),
      'EVENT_PHOTO' => [
          Text(_name, style: text.titleMedium),
          const SizedBox(height: 12),
          if (_gone)
            Text(
                copy(
                    ne: 'यो फोटो हटाइसकिएको छ।',
                    en: 'This photo has already been removed.'),
                style: text.bodyLarge)
          else ...[
            _pictureBox(context),
            const SizedBox(height: 8),
            Text(
                copy(
                    ne: 'कार्यक्रम खोल्न सक्नेले यो फोटो देख्न सक्नुहुन्छ।',
                    en: 'People who can open the event can see this photo.'),
                style: text.bodySmall),
          ],
        ],
      _ => _messageLines(context),
    };
    return SoftCard(
      key: const Key('reported-thing'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: lines),
      ),
    );
  }

  List<Widget> _eventLines(BuildContext context) {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    final event = _event;
    final place = '${event?['location'] ?? ''}'.trim();
    final maker = event == null
        ? null
        : event['createdByUserId'] == widget.api.chatAccountId
            ? copy(ne: 'तपाईं', en: 'You')
            : personNameIn(
                    event['invitedBy'] as Map?, context.usesNepali) ??
                copy(ne: 'नाम देखाउन मिल्दैन', en: 'name not shown');
    return [
      Text(_name, style: text.titleMedium),
      const SizedBox(height: 8),
      if (event == null && _gone) ...[
        Text(
            copy(
                ne: 'यो कार्यक्रम रद्द भइसक्यो।',
                en: 'This event is already cancelled.'),
            style: text.bodyLarge),
        const SizedBox(height: 8),
      ],
      if (event == null)
        Text(
            copy(
                ne: 'तपाईं यो कार्यक्रम खोल्न सक्नुहुन्न, त्यसैले यसको मिति र ठाउँ यहाँ देखाइएको छैन।',
                en: 'You cannot open this event, so its date and place are not shown here.'),
            style: text.bodyLarge)
      else ...[
        Text(eventDateText(context, event), style: text.bodyLarge),
        if (place.isNotEmpty)
          Text('${copy(ne: 'स्थान', en: 'Venue')}: $place',
              style: text.bodyLarge),
        Text(copy(ne: 'बनाउने: $maker', en: 'Made by: $maker'),
            style: text.bodyLarge),
        const SizedBox(height: 8),
        Text(
            event['lifecycleState'] == 'CANCELLED'
                ? copy(
                    ne: 'यो कार्यक्रम रद्द भइसक्यो।',
                    en: 'This event is already cancelled.')
                : calendarAudienceText(context, event['audienceScope']),
            style: text.bodySmall),
        TextButton(
            key: const Key('thing-open-event'),
            style: TextButton.styleFrom(foregroundColor: context.colors.accent, minimumSize: const Size(48, 48)),
            onPressed: () async {
              await Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => CalendarEventDetailScreen(
                          api: widget.api, eventId: widget.report.eventId!)));
              // It may have been changed or cancelled there.
              if (_current) await _load();
            },
            child: Text(copy(ne: 'कार्यक्रम खोल्नुहोस्', en: 'Open the event'),
                textAlign: TextAlign.center)),
      ],
    ];
  }

  List<Widget> _messageLines(BuildContext context) {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    final nepali = context.usesNepali;
    final message = _first!;
    final deleted = message['isDeleted'] == true;
    final words = '${message['content'] ?? ''}'.trim();
    final sender = !message.containsKey('senderNameEnglish')
        ? null
        : personNameIn({
              'nameNepali': message['senderNameNepali'],
              'nameEnglish': message['senderNameEnglish'],
            }, nepali) ??
            copy(ne: 'नाम देखाउन मिल्दैन', en: 'name not shown');
    final chat = switch (message['chatType']) {
      'DIRECT' => copy(
          ne: 'दुई जनाबीचको निजी कुराकानी',
          en: 'A private chat between two people'),
      'GROUP' => copy(ne: 'समूहको कुराकानी', en: 'A group chat'),
      'FAMILY_BRANCH' =>
        copy(ne: 'शाखा समूहको कुराकानी', en: 'A branch group chat'),
      _ => null,
    };
    return [
      if (sender != null)
        Text(copy(ne: 'पठाउने: $sender', en: 'Sent by: $sender'),
            style: text.titleMedium),
      if (chat != null) Text(chat, style: text.bodySmall),
      const SizedBox(height: 8),
      if (deleted)
        Text(
            copy(
                ne: 'यो सन्देश हटाइसकिएको छ। कुराकानीमा कसैले देख्दैन।',
                en: 'This message has already been removed. Nobody sees it in the chat.'),
            style: text.bodyLarge)
      else ...[
        if (words.isNotEmpty)
          Text(words, key: const Key('thing-words'), style: text.bodyLarge),
        if (_isPhoto) ...[
          const SizedBox(height: 12),
          _pictureBox(context),
        ] else if (_isVoice) ...[
          const SizedBox(height: 12),
          if (_voice == null)
            TextButton.icon(
                key: const Key('thing-voice'),
                style: TextButton.styleFrom(foregroundColor: context.colors.accent, minimumSize: const Size(48, 48)),
                onPressed: _playVoice,
                icon: const AppIcon(AppGlyph.play),
                label: Text(copy(
                    ne: 'आवाज सन्देश सुन्नुहोस्', en: 'Play voice message')))
          else
            // The bubble has one width; smaller on a narrow phone.
            FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: VoiceBubble(
                    voice: _voice!,
                    id: widget.report.reviewId!,
                    durationSeconds:
                        (_attachment?['durationSeconds'] as num?)?.toInt(),
                    onToggle: _playVoice)),
        ] else if (_attachment != null) ...[
          const SizedBox(height: 12),
          Text('${_attachment!['fileName'] ?? ''}', style: text.bodyLarge),
          TextButton(
              key: const Key('thing-file'),
              style: TextButton.styleFrom(foregroundColor: context.colors.accent, minimumSize: const Size(48, 48)),
              onPressed: _saveFile,
              child: Text(
                  copy(
                      ne: 'फाइल फोनमा राखेर हेर्नुहोस्',
                      en: 'Save the file and look at it'),
                  textAlign: TextAlign.center)),
        ] else if (message['hasAttachment'] == true)
          Text(
              copy(
                  ne: 'यससँगको फाइल यहाँ देखाउन सकिएन। एडमिन वेबसाइटमा हेर्न सकिन्छ।',
                  en: 'The file with it cannot be shown here. It can be seen on the admin website.'),
              style: text.bodyLarge),
        const SizedBox(height: 8),
        Text(
            copy(
                ne: 'यो कुराकानीमा भएकाहरूले देख्न सक्नुहुन्छ।',
                en: 'The people in this chat can see it.'),
            style: text.bodySmall),
      ],
    ];
  }

  Widget _pictureBox(BuildContext context) {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    if (_noPicture) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            copy(
                ne: 'फोटो देखाउन सकिएन। यो हटाइसकिएको वा तपाईंले खोल्न नमिल्ने हुन सक्छ।',
                en: 'The picture cannot be shown. It may be removed already, or not open to you.'),
            key: const Key('thing-no-picture'),
            style: text.bodyLarge),
        TextButton(style: context.redWords, 
            onPressed: _loadPicture,
            child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
      ]);
    }
    final bytes = _picture;
    if (bytes == null) {
      return const SizedBox(height: 120, child: Center(child: BusyLine()));
    }
    return Semantics(
      button: true,
      label: copy(
          ne: 'रिपोर्ट गरिएको फोटो, ठूलो पार्न थिच्नुहोस्',
          en: 'The reported photo, press to make it larger'),
      child: GestureDetector(
        onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                    appBar: AppBar(),
                    body: InteractiveViewer(
                        maxScale: 4,
                        child: Center(
                            child:
                                Image.memory(bytes, fit: BoxFit.contain)))))),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: Image.memory(bytes,
              key: const Key('thing-picture'),
              width: double.infinity,
              fit: BoxFit.contain,
              frameBuilder: (_, child, frame, __) {
                if (frame != null && !_seen) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && !_seen) setState(() => _seen = true);
                  });
                }
                return child;
              },
              errorBuilder: (_, __, ___) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && !_noPicture) {
                    setState(() {
                      _noPicture = true;
                      _picture = null;
                    });
                  }
                });
                return const SizedBox.shrink();
              }),
        ),
      ),
    );
  }

  List<Widget> _answers(BuildContext context) {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    final first = _first!;
    final event = _event;
    final own = first['ownContent'] == true ||
        first['ownMessage'] == true ||
        _kind == 'EVENT' &&
            event != null &&
            event['createdByUserId'] == widget.api.chatAccountId;

    Widget answer(String key, String label, VoidCallback? onPressed,
            {bool main = false}) =>
        main
            ? FilledButton(
                key: Key(key),
                onPressed: _sending ? null : onPressed,
                child: Text(label, textAlign: TextAlign.center))
            : OutlinedButton(
                key: Key(key),
                style: key == 'thing-remove' ? context.refusal : null,
                onPressed: _sending ? null : onPressed,
                child: Text(label, textAlign: TextAlign.center));

    Widget keep(String label, String sentence) => answer(
        'thing-keep',
        label,
        _mustSee && !_seen
            ? null
            : () => _decide('DISMISSED', sentence, 'KEPT'),
        main: true);

    if (own && _kind != 'EVENT_PHOTO') {
      return [
        Text(
            _chat
                ? copy(
                    ne: 'यो तपाईंकै सन्देश हो, त्यसैले अर्को व्यवस्थापकले निर्णय गर्नुपर्छ।',
                    en: 'This is your own message, so another admin has to decide.')
                : copy(
                    ne: 'यो तपाईंकै कार्यक्रम हो, त्यसैले अर्को व्यवस्थापकले निर्णय गर्नुपर्छ।',
                    en: 'This is your own event, so another admin has to decide.'),
            key: const Key('thing-own'),
            style: text.bodyLarge),
      ];
    }

    if (_chat && first['isDeleted'] == true) {
      return [
        answer(
            'thing-close',
            copy(ne: 'रिपोर्ट बन्द गर्नुहोस्', en: 'Close the report'),
            () => _decide(
                'DISMISSED',
                copy(
                    ne: 'सन्देश हटाइसकिएको छ। रिपोर्ट मात्र बन्द हुन्छ।',
                    en: 'The message is already removed. Only the report is closed.'),
                'CLOSED'),
            main: true),
      ];
    }

    if (_kind == 'EVENT') {
      final cancelled = _gone || event?['lifecycleState'] == 'CANCELLED';
      final mayCancel = !cancelled && event?['canManage'] == true;
      final told = event?['noticeCount'];
      final n = told is int
          ? localDigits('$told', nepali: context.usesNepali)
          : null;
      final toldNe = told == 0
          ? 'अरू कसैलाई खबर जाँदैन।'
          : n == null
              ? 'निम्तो पाएकाहरूलाई खबर जान्छ।'
              : '$n जनालाई खबर जान्छ।';
      final toldEn = told == 0
          ? 'Nobody else is told.'
          : n == null
              ? 'The people invited are told.'
              : '$n ${told == 1 ? 'person is' : 'people are'} told.';
      if (cancelled) {
        return [
          answer(
              'thing-close',
              copy(ne: 'रिपोर्ट बन्द गर्नुहोस्', en: 'Close the report'),
              () => _decide(
                  'ACTIONED',
                  copy(
                      ne: 'कार्यक्रम रद्द भइसक्यो। रिपोर्ट मात्र बन्द हुन्छ।',
                      en: 'The event is already cancelled. Only the report is closed.'),
                  'CLOSED'),
              main: true),
        ];
      }
      return [
        keep(
            copy(ne: 'कार्यक्रम राख्नुहोस्', en: 'Keep event'),
            copy(
                ne: 'कार्यक्रम जस्ताको तस्तै रहन्छ, र रिपोर्ट बन्द हुन्छ। कसैलाई खबर जाँदैन।',
                en: 'The event stays as it is, and the report is closed. Nobody is told.')),
        const SizedBox(height: 8),
        if (mayCancel) ...[
          Text(
              copy(
                  ne: 'रद्द गरेको कार्यक्रम फेरि फर्काउन मिल्दैन।',
                  en: 'A cancelled event cannot be brought back.'),
              style: text.bodySmall),
          const SizedBox(height: 4),
          answer(
              'thing-remove',
              copy(ne: 'कार्यक्रम रद्द गर्नुहोस्', en: 'Cancel event'),
              () => _decide(
                  'ACTIONED',
                  copy(
                      ne: 'कार्यक्रम रद्द हुन्छ र फेरि फर्काउन मिल्दैन। $toldNe तपाईंले यहाँ लेखेको कुरा उहाँहरूले देख्नुहुन्न।',
                      en: 'The event is cancelled and cannot be brought back. $toldEn What you write here is not shown to them.'),
                  'CANCELLED',
                  cancel: true)),
        ] else ...[
          Text(
              copy(
                  ne: 'यो कार्यक्रम बनाउने वा यसको व्यवस्थापन गर्नेले मात्र रद्द गर्न सक्नुहुन्छ।',
                  en: 'Only its organizer, or an admin who manages it, can cancel it.'),
              style: text.bodySmall),
          const SizedBox(height: 4),
          answer(
              'thing-close',
              copy(ne: 'रिपोर्ट बन्द गर्नुहोस्', en: 'Close the report'),
              () => _decide(
                  'ACTIONED',
                  copy(
                      ne: 'रिपोर्ट मात्र बन्द हुन्छ। कार्यक्रम जस्ताको तस्तै रहन्छ, र कसैलाई खबर जाँदैन।',
                      en: 'Only the report is closed. The event stays as it is, and nobody is told.'),
                  'CLOSED')),
        ],
      ];
    }

    final photo = _kind == 'EVENT_PHOTO';
    if (photo && _gone) {
      return [
        answer(
            'thing-close',
            copy(ne: 'रिपोर्ट बन्द गर्नुहोस्', en: 'Close the report'),
            () => _decide(
                'ACTIONED',
                copy(
                    ne: 'फोटो हटाइसकिएको छ। रिपोर्ट मात्र बन्द हुन्छ।',
                    en: 'The photo is already removed. Only the report is closed.'),
                'CLOSED'),
            main: true),
      ];
    }
    return [
      if (_mustSee && !_seen && !own) ...[
        Text(
            photo || _isPhoto
                    ? copy(
                        ne: 'फोटो हेरेपछि मात्र राख्न सकिन्छ।',
                        en: 'You can keep it only after you have seen it.')
                    : _isVoice
                        ? copy(
                            ne: 'आवाज सुनेपछि मात्र राख्न सकिन्छ।',
                            en: 'You can keep it only after you have listened.')
                        : copy(
                            ne: 'फाइल हेरेपछि मात्र राख्न सकिन्छ।',
                            en: 'You can keep it only after you have looked at the file.'),
            key: const Key('thing-see-first'),
            style: text.bodySmall),
        const SizedBox(height: 4),
      ],
      if (own)
        Text(
            copy(
                ne: 'यो तपाईंकै कार्यक्रम वा फोटोबारे हो। तपाईं फोटो हटाउन सक्नुहुन्छ; राख्ने निर्णय अर्को व्यवस्थापकले गर्नुपर्छ।',
                en: 'This is about your own event or photo. You may remove the photo; only another admin may decide to keep it.'),
            key: const Key('thing-own'),
            style: text.bodyLarge)
      else
        keep(
            photo
                ? copy(ne: 'फोटो राख्नुहोस्', en: 'Keep photo')
                : copy(ne: 'सन्देश राख्नुहोस्', en: 'Keep message'),
            photo
                ? copy(
                    ne: 'फोटो कार्यक्रममा रहन्छ, र रिपोर्ट बन्द हुन्छ।',
                    en: 'The photo stays with the event, and the report is closed.')
                : copy(
                    ne: 'सन्देश कुराकानीमा रहन्छ, र रिपोर्ट बन्द हुन्छ।',
                    en: 'The message stays in the chat, and the report is closed.')),
      const SizedBox(height: 8),
      answer(
          'thing-remove',
          photo
              ? copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove photo')
              : copy(ne: 'सन्देश हटाउनुहोस्', en: 'Remove message'),
          () => _decide(
              photo ? 'ACTIONED' : 'REMOVED',
              photo
                  ? copy(
                      ne: 'फोटो कार्यक्रमबाट सबैका लागि हट्छ। एपमा फिर्ता ल्याउने बटन छैन।',
                      en: 'The photo is removed from the event for everybody. The app has no button to bring it back.')
                  : copy(
                      ne: 'सन्देश कुराकानीका सबैका लागि हट्छ। यसलाई फिर्ता ल्याउन मिल्दैन।',
                      en: 'The message is removed for everybody in the chat. It cannot be brought back.'),
              'REMOVED')),
    ];
  }
}
