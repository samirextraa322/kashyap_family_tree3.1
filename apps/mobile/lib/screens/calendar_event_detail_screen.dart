import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import 'access_invite_screen.dart';
import 'calendar_event_card.dart';
import 'calendar_session_guard.dart';
import 'chat_screen.dart';
import 'events/calendar_event_history_screen.dart';
import 'events/event_summary.dart';
import 'events/event_text.dart';

class CalendarEventDetailScreen extends StatefulWidget {
  final GenealogyApiService api;
  final String eventId;
  final Future<void> Function(Map<String, dynamic>)? onEdit, onCancel;
  const CalendarEventDetailScreen(
      {super.key,
      required this.api,
      required this.eventId,
      this.onEdit,
      this.onCancel});
  @override
  State<CalendarEventDetailScreen> createState() =>
      _CalendarEventDetailScreenState();
}

class _CalendarEventDetailScreenState extends State<CalendarEventDetailScreen>
    with CalendarSessionGuard<CalendarEventDetailScreen> {
  @override
  GenealogyApiService get calendarApi => widget.api;
  Map<String, dynamic>? _event;
  bool _busy = false;
  String? _errorKey;
  int? _eventGroupErrorStatus;
  int _epoch = 0;

  String? _errorMessage(BuildContext context) {
    final copy = context.launchText;
    return switch (_errorKey) {
      'sessionChanged' => calendarSessionChangedMessage(nepali: context.usesNepali),
      'eventUnavailable' => copy(
          ne: 'कार्यक्रम उपलब्ध छैन वा हेर्ने अनुमति छैन।',
          en: 'Event unavailable or access denied.',
        ),
      'rsvpFailed' => copy(
          ne: 'उपस्थिति सुरक्षित भएन। फेरि लोड गर्नुहोस्।',
          en: 'RSVP not confirmed. Reload before retrying.',
        ),
      'actionFailed' => copy(
          ne: 'कार्य पुष्टि भएन। पुनः लोड गर्नुहोस्।',
          en: 'Action unconfirmed. Reload.',
        ),
      'organizerUnavailable' => copy(
          ne: 'आयोजकसँग कुराकानी उपलब्ध छैन।',
          en: 'Organizer conversation unavailable.',
        ),
      'eventGroupError' => _eventGroupErrorMessage(context, _eventGroupErrorStatus),
      'shareFailed' => copy(
          ne: 'पठाउने विकल्प खुल्न सकेन। फेरि प्रयास गर्नुहोस्।',
          en: 'Could not open sharing. Please try again.',
        ),
      _ => null,
    };
  }
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void clearCalendarSession() {
    _epoch++;
    _event = null;
    _errorKey = 'sessionChanged';
    _eventGroupErrorStatus = null;
    _busy = false;
  }

  Future<void> _load() async {
    if (!checkCalendarSession()) return;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _event = null;
      _errorKey = null;
      _eventGroupErrorStatus = null;
    });
    try {
      final event = await widget.api.getCalendarEvent(widget.eventId);
      if (!checkCalendarSession() || epoch != _epoch) return;
      setState(() => _event = event);
    } catch (_) {
      if (checkCalendarSession() && epoch == _epoch) {
        setState(() => _errorKey = 'eventUnavailable');
      }
    } finally {
      if (checkCalendarSession() && epoch == _epoch) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _rsvp(String response) async {
    if (_busy || !checkCalendarSession()) return;
    setState(() => _busy = true);
    try {
      await widget.api.rsvpEvent(widget.eventId, response);
      if (checkCalendarSession()) await _load();
    } catch (_) {
      if (checkCalendarSession()) {
        setState(() {
          _errorKey = 'rsvpFailed';
          _busy = false;
        });
      }
    }
  }

  Future<void> _manage(
      Future<void> Function(Map<String, dynamic>) action) async {
    if (_busy || _event == null || !checkCalendarSession()) return;
    setState(() => _busy = true);
    try { await action(_event!); if (checkCalendarSession()) await _load(); }
    catch (_) { if (checkCalendarSession()) setState(() { _busy=false; _errorKey='actionFailed'; }); }
  }

  Future<void> _messageOrganizer() async {
    final userId = widget.api.chatAccountId;
    if (_busy || userId == null || !checkCalendarSession()) return;
    setState(() { _busy = true; _errorKey = null; _eventGroupErrorStatus = null; });
    try {
      final conversation = await widget.api.requestJson(
        '/chat/event-organizers/${Uri.encodeComponent(widget.eventId)}', method: 'POST',
        boundAccountId: userId,
      );
      if (!mounted || !checkCalendarSession()) return;
      if (conversation is! Map || conversation['id'] is! String ||
          conversation['type'] != 'DIRECT' || conversation['isParticipant'] != true) {
        throw const FormatException('Organizer conversation unavailable');
      }
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatConversationScreen(
        api: widget.api, conversation: conversation, userId: userId,
      )));
      if (checkCalendarSession()) await _load();
    } catch (_) {
      if (checkCalendarSession()) {
        setState(() => _errorKey = 'organizerUnavailable');
      }
    } finally {
      if (checkCalendarSession()) setState(() => _busy = false);
    }
  }

  String _eventGroupErrorMessage(BuildContext context, int? statusCode) {
    return switch (statusCode) {
      403 => context.launchText(
          ne: 'यो कार्यक्रमका लागि समूह बनाउने अनुमति छैन।',
          en: 'You are not allowed to create a group for this event.',
        ),
      404 => context.launchText(
          ne: 'यो कार्यक्रमको समूह उपलब्ध छैन।',
          en: 'Event group is unavailable for this event.',
        ),
      409 => context.launchText(
          ne: 'यो कार्यक्रमको हालको अवस्थामा समूह बनाउन सकिँदैन।',
          en: 'Event group cannot be created in the current state.',
        ),
      _ => context.launchText(
          ne: 'कार्यक्रम समूह खोल्न सकिएन। पुनः प्रयास गर्नुहोस्।',
          en: 'Could not open event group. Please try again.',
        ),
    };
  }

  Future<void> _createEventGroup() async {
    final userId = widget.api.chatAccountId;
    if (_busy || userId == null || !checkCalendarSession()) return;
    setState(() {
      _busy = true;
      _errorKey = null;
      _eventGroupErrorStatus = null;
    });
    try {
      final conversation = await widget.api.requestJson(
        '/chat/event-groups/${Uri.encodeComponent(widget.eventId)}',
        method: 'POST',
        boundAccountId: userId,
      );
      if (!mounted || !checkCalendarSession()) return;
      if (conversation is! Map ||
          conversation['id'] is! String ||
          conversation['title'] is! String ||
          conversation['type'] == 'DIRECT') {
        throw const FormatException('Event group unavailable');
      }
      final resolved = Map<String, dynamic>.from(conversation);
      if (resolved['isParticipant'] != true) {
        await widget.api.requestJson(
          '/chat/conversations/${Uri.encodeComponent(resolved['id'] as String)}/join',
          method: 'POST',
          boundAccountId: userId,
        );
        if (!mounted || !checkCalendarSession()) return;
        resolved['isParticipant'] = true;
      }
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatConversationScreen(
          api: widget.api,
          conversation: resolved,
          userId: userId,
        ),
      ));
      if (checkCalendarSession()) await _load();
    } on ApiRequestException catch (error) {
      if (mounted && checkCalendarSession()) {
        setState(() {
          _errorKey = 'eventGroupError';
          _eventGroupErrorStatus = error.statusCode;
        });
      }
    } catch (_) {
      if (mounted && checkCalendarSession()) {
        setState(() {
          _errorKey = 'eventGroupError';
          _eventGroupErrorStatus = null;
        });
      }
    } finally {
      if (checkCalendarSession()) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    final event = _event;
    if (_busy || event == null || !checkCalendarSession()) return;
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(copy(ne: 'कार्यक्रम पठाउने?', en: 'Share this event?')),
        content: Text(copy(
            ne: 'यो सन्देश पाउने जोसुकैले मिति र ठाउँ पढ्न सक्छन्।',
            en: 'Anyone who gets this message can read the date and place.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(copy(ne: 'नपठाउने', en: 'Don’t share'))),
          FilledButton(
              key: const ValueKey('detail-share-confirm'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(copy(ne: 'पठाउनुहोस्', en: 'Share'))),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        !checkCalendarSession() ||
        !identical(event, _event)) {
      return;
    }
    setState(() => _errorKey = null);
    try {
      await inviteShareChannel.invokeMethod<Object?>('shareText', {
        'text': buildEventShareText(context, event),
        'chooserTitle': copy(ne: 'कार्यक्रम पठाउनुहोस्', en: 'Share event'),
      });
    } on PlatformException {
      if (checkCalendarSession()) setState(() => _errorKey = 'shareFailed');
    } on MissingPluginException {
      if (checkCalendarSession()) setState(() => _errorKey = 'shareFailed');
    }
  }

  void _menu(String action) {
    if (_busy || _event == null || !checkCalendarSession()) return;
    switch (action) {
      case 'edit':
        _manage(widget.onEdit!);
      case 'cancel':
        _manage(widget.onCancel!);
      case 'history':
        Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => CalendarEventHistoryScreen(
                api: widget.api, eventId: widget.eventId)));
    }
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label) =>
      PopupMenuItem(
          value: value,
          child: Row(children: [
            Icon(icon),
            const SizedBox(width: 12),
            Flexible(child: Text(label)),
          ]));

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final errorMessage = _errorMessage(context);
    final event = _event;
    final cancelled = event?['lifecycleState'] == 'CANCELLED';
    final scope = event?['audienceScope'];
    final chat = widget.api.chatAccountId != null;
    // The server refuses a new group for a cancelled event.
    final group = chat && !cancelled && event?['canManage'] == true;
    final organizer = chat && event?['canMessageOrganizer'] == true;
    final share = !cancelled && scope is String && scope != 'PRIVATE';
    final counts = event?['rsvpCounts'];
    final description = event?['description'];
    return Scaffold(
        appBar: AppBar(
            title: Text(copy(ne: 'कार्यक्रम विवरण', en: 'Event details')),
            actions: [
              IconButton(
                  tooltip: copy(ne: 'कार्यक्रम पुनः लोड गर्नुहोस्', en: 'Reload event'),
                  onPressed: _busy || !calendarSessionCurrent ? null : _load,
                  icon: const Icon(Icons.refresh)),
              if (calendarSessionCurrent && event?['canManage'] == true)
                PopupMenuButton<String>(
                  key: const ValueKey('detail-menu'),
                  tooltip: copy(ne: 'थप विकल्प', en: 'More options'),
                  icon: const Icon(Icons.more_vert),
                  enabled: !_busy,
                  onSelected: _menu,
                  itemBuilder: (_) => [
                    if (!cancelled && widget.onEdit != null)
                      _menuItem('edit', Icons.edit_outlined,
                          copy(ne: 'सम्पादन', en: 'Edit event')),
                    if (!cancelled && widget.onCancel != null)
                      _menuItem('cancel', Icons.event_busy_outlined,
                          copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel event')),
                    _menuItem('history', Icons.history,
                        copy(ne: 'कार्यक्रम इतिहास', en: 'Event history')),
                  ],
                ),
            ]),
        body: !calendarSessionCurrent
            ? Center(child: Text(calendarSessionChangedMessage(nepali: usesNepali)))
            : ListView(padding: const EdgeInsets.all(16), children: [
                if (_busy) const LinearProgressIndicator(),
                if (event != null) ...[
                  EventSummary(event: event),
                  if (!cancelled && scope != 'PRIVATE') ...[
                    const SizedBox(height: 16),
                    EventReplyButtons(
                        selected: event['myRsvp'],
                        onSelected: _busy ? null : _rsvp),
                  ],
                  if (scope != 'PRIVATE' && counts is Map) ...[
                    const SizedBox(height: 8),
                    Text(copy(
                        ne: 'उपस्थिति: ${counts['going']} जानेछु · ${counts['maybe']} सम्भवतः · ${counts['declined']} जान सक्दिन'
                            '${counts['awaiting'] is int ? ' · ${counts['awaiting']} जवाफ बाँकी' : ''}',
                        en: 'Attendance: ${counts['going']} Going · ${counts['maybe']} Maybe · ${counts['declined']} Can’t go'
                            '${counts['awaiting'] is int ? ' · ${counts['awaiting']} awaiting reply' : ''}')),
                  ],
                  if (group) ...[
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      key: const ValueKey('detail-create-event-group'),
                      onPressed: _busy ? null : _createEventGroup,
                      icon: const Icon(Icons.forum_outlined),
                      label: Text(copy(
                          ne: 'यो कार्यक्रमबारे कुरा गर्नुहोस्',
                          en: 'Discuss this event')),
                    ),
                  ],
                  if (organizer) ...[
                    SizedBox(height: group ? 8 : 24),
                    if (group)
                      OutlinedButton.icon(
                          onPressed: _busy ? null : _messageOrganizer,
                          icon: const Icon(Icons.chat_outlined),
                          label: Text(copy(
                              ne: 'आयोजकलाई सन्देश', en: 'Message organizer')))
                    else
                      FilledButton.icon(
                          onPressed: _busy ? null : _messageOrganizer,
                          icon: const Icon(Icons.chat_outlined),
                          label: Text(copy(
                              ne: 'आयोजकलाई सन्देश', en: 'Message organizer'))),
                  ],
                  if (share) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                        key: const ValueKey('detail-share'),
                        onPressed: _busy ? null : _share,
                        icon: const Icon(Icons.share_outlined),
                        label: Text(copy(ne: 'पठाउनुहोस्', en: 'Share'))),
                  ],
                ],
                if (errorMessage != null) ...[
                  const SizedBox(height: 16),
                  Text(errorMessage,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16)),
                  TextButton.icon(
                      onPressed: _busy ? null : _load,
                      icon: const Icon(Icons.refresh),
                      label: Text(copy(ne: 'पुनः प्रयास', en: 'Retry'))),
                ],
                if (event != null) ...[
                  const SizedBox(height: 24),
                  if (description is String && description.isNotEmpty) ...[
                    Text(description, style: const TextStyle(fontSize: 16)),
                    const SizedBox(height: 12),
                  ],
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(
                        scope == 'PRIVATE'
                            ? Icons.lock_outline
                            : Icons.visibility_outlined,
                        size: 20),
                    const SizedBox(width: 12),
                    Expanded(child: Text(calendarAudienceText(context, scope))),
                  ]),
                ],
              ]));
  }
}
