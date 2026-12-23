import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/calendar_time.dart';
import '../widgets/heritage.dart';
import 'calendar_session_guard.dart';
import 'chat_screen.dart';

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
  List<Map<String, dynamic>>? _history;
  bool _busy = false, _historyFailed = false;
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
    _history = null;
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
      _history = null;
      _errorKey = null;
      _eventGroupErrorStatus = null;
      _historyFailed = false;
    });
    try {
      final event = await widget.api.getCalendarEvent(widget.eventId);
      if (!checkCalendarSession() || epoch != _epoch) return;
      setState(() => _event = event);
      if (event['canManage'] == true) {
        try {
          final rows = await widget.api.getCalendarEventHistory(widget.eventId);
          if (checkCalendarSession() && epoch == _epoch) {
            setState(() => _history = rows);
          }
        } catch (_) {
          if (checkCalendarSession() && epoch == _epoch) {
            setState(() => _historyFailed = true);
          }
        }
      }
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

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final errorMessage = _errorMessage(context);
    final event = _event;
    return Scaffold(
        appBar: AppBar(
            title: Text(copy(ne: 'कार्यक्रम विवरण', en: 'Event details')),
            actions: [
              IconButton(
                  tooltip: copy(ne: 'कार्यक्रम पुनः लोड गर्नुहोस्', en: 'Reload event'),
                  onPressed: _busy || !calendarSessionCurrent ? null : _load,
                  icon: const Icon(Icons.refresh)),
            ]),
        body: !calendarSessionCurrent
            ? Center(child: Text(calendarSessionChangedMessage(nepali: usesNepali)))
            : ListView(padding: const EdgeInsets.all(20), children: [
                if (_busy) const LinearProgressIndicator(),
                if (errorMessage != null)
                  HeritageEmpty(
                      icon: Icons.event_busy_outlined,
                      message: errorMessage,
                      action: TextButton(
                          onPressed: _busy ? null : _load,
                          child: Text(copy(ne: 'पुनः प्रयास', en: 'Retry')))),
                if (event != null) ...[
                  HeritageHeading(event['title'] as String,
                      icon: Icons.event_outlined),
                  if (event['canMessageOrganizer'] == true && widget.api.chatAccountId != null)
                    OutlinedButton.icon(onPressed: _busy ? null : _messageOrganizer,
                      icon: const Icon(Icons.chat_outlined),
                      label: Text(copy(ne: 'आयोजकलाई सन्देश', en: 'Message organizer'))),
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(event['lifecycleState'] == 'CANCELLED'
                                    ? copy(ne: 'रद्द भएको', en: 'Cancelled')
                                    : copy(ne: 'सक्रिय', en: 'Active')),
                                const SizedBox(height: 12),
                                if (event['startsAt'] is String)
                                  Text(formatNepalInstant(
                                      event['startsAt'] as String,
                                      nepali: usesNepali)),
                                if (event['startsAt'] is String &&
                                    event['isAllDay'] != true &&
                                    event['deviceLocal'] is Map &&
                                    event['deviceLocal']['label'] is String &&
                                    (event['deviceLocal']['label'] as String)
                                        .trim()
                                        .isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      (event['deviceLocal']['label'] as String)
                                          .trim(),
                                      key: const ValueKey(
                                          'detail-device-local-time'),
                                    ),
                                  ),
                                if (event['solarDate'] is String)
                                  Text(
                                      '${copy(ne: 'विक्रम संवत्', en: 'BS')}: ${event['solarDate']}'),
                                if (event['startsAt'] == null &&
                                    event['solarDate'] == null)
                                  Text(copy(
                                      ne: 'तिथिमा आधारित · मिति रूपान्तरण उपलब्ध छैन',
                                      en: 'Tithi-based; date conversion unavailable')),
                                if (event['description'] is String &&
                                    event['description'].isNotEmpty)
                                  Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child:
                                          Text(event['description'] as String)),
                                if (event['location'] is String &&
                                    event['location'].isNotEmpty)
                                  Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: Text(
                                          '${copy(ne: 'स्थान', en: 'Venue')}: ${event['location']}')),
                                if (event['rsvpCounts'] is Map)
                                  Text(copy(
                                      ne: 'उपस्थिति: ${event['rsvpCounts']['going']} जानेछु · ${event['rsvpCounts']['maybe']} सम्भवतः · ${event['rsvpCounts']['declined']} जान्न'
                                          '${event['rsvpCounts']['awaiting'] is int ? ' · ${event['rsvpCounts']['awaiting']} जवाफ बाँकी' : ''}',
                                      en: 'Attendance: ${event['rsvpCounts']['going']} Going · ${event['rsvpCounts']['maybe']} Maybe · ${event['rsvpCounts']['declined']} Declined'
                                          '${event['rsvpCounts']['awaiting'] is int ? ' · ${event['rsvpCounts']['awaiting']} awaiting reply' : ''}')),
                              ]))),
                  if (event['lifecycleState'] != 'CANCELLED')
                    Wrap(spacing: 8, children: [
                      for (final option in {
                        'GOING': copy(ne: 'जानेछु', en: 'Going'),
                        'MAYBE': copy(ne: 'सम्भवतः', en: 'Maybe'),
                        'DECLINED': copy(ne: 'जान्न', en: 'Decline')
                      }.entries)
                        ChoiceChip(
                            key: ValueKey('detail-rsvp-${option.key}'),
                            label: Text(option.value),
                            selected: event['myRsvp'] == option.key,
                            onSelected:
                                _busy ? null : (_) => _rsvp(option.key)),
                    ]),
                  if (event['canManage'] == true) ...[
                    if (widget.api.chatAccountId != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: OutlinedButton.icon(
                          key: const ValueKey('detail-create-event-group'),
                          onPressed: _busy ? null : _createEventGroup,
                          icon: const Icon(Icons.groups_outlined),
                          label: Text(copy(
                            ne: 'कार्यक्रम समूह बनाउनुहोस्',
                            en: 'Create event group',
                          )),
                        ),
                      ),
                    if (event['lifecycleState'] != 'CANCELLED')
                      Wrap(children: [
                        if (widget.onEdit != null)
                          TextButton(
                              onPressed:
                                  _busy ? null : () => _manage(widget.onEdit!),
                              child: Text(copy(ne: 'सम्पादन', en: 'Edit event'))),
                        if (widget.onCancel != null)
                          TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _manage(widget.onCancel!),
                              child:
                                  Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel event'))),
                      ]),
                    HeritageHeading(copy(ne: 'कार्यक्रम इतिहास', en: 'Event history'),
                        icon: Icons.history),
                    if (_historyFailed)
                      Text(copy(ne: 'इतिहास उपलब्ध छैन।', en: 'History unavailable.')),
                    if (_history != null && _history!.isEmpty)
                      Text(copy(ne: 'इतिहास खाली छ।', en: 'No history.')),
                    for (final row in _history ?? <Map<String, dynamic>>[])
                      Card(
                          child: ListTile(
                        title: Text('v${row['version']} · ${row['action']}'),
                        subtitle: Text(row['createdAt'] is String
                            ? formatNepalInstant(row['createdAt'] as String,
                                nepali: usesNepali)
                            : ''),
                      )),
                  ],
                ],
              ]));
  }
}
