import 'dart:async';

import 'package:flutter/material.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/calendar_time.dart';
import '../services/family_dates.dart' show rsvpStatusLabel;
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/content_report_dialog.dart';
import '../widgets/event_party_size.dart';
import '../widgets/event_photos_section.dart';
import '../widgets/family_places_view.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/messages_icon_button.dart';
import '../widgets/stale_notice.dart';
import '../services/event_days.dart';
import 'events/days/event_days_edit_screen.dart';
import 'events/days/event_days_section.dart';
import '../services/event_rsvp_outbox.dart';
import '../services/last_seen.dart';
import '../widgets/notification_invite.dart';
import '../services/friendly_error.dart';
import 'calendar_event_card.dart';
import 'calendar_events_screen.dart';
import 'calendar_session_guard.dart';
import 'chat_screen.dart';
import 'event_card_preview_sheet.dart';
import 'events/answer_for_sheet.dart';
import 'events/calendar_event_history_screen.dart';
import 'events/event_roster.dart';
import 'events/event_roster_screen.dart';
import 'events/event_summary.dart';
import '../widgets/pull_to_refresh.dart';

class CalendarEventDetailScreen extends StatefulWidget {
  final GenealogyApiService api;
  final String eventId;
  /// Source family when opened from an aggregate several-family list.
  /// Leaves the user's selected family unchanged.
  final String? familyId;
  final Future<void> Function(Map<String, dynamic>)? onEdit, onCancel;
  final bool openAnswerFor;
  final String? focusPersonId;

  /// Opened from "new photos": the page starts at the album.
  final bool showPhotos;
  const CalendarEventDetailScreen(
      {super.key,
      required this.api,
      required this.eventId,
      this.familyId,
      this.onEdit,
      this.onCancel,
      this.openAnswerFor = false,
      this.focusPersonId,
      this.showPhotos = false});
  @override
  State<CalendarEventDetailScreen> createState() =>
      _CalendarEventDetailScreenState();
}

class _CalendarEventDetailScreenState extends State<CalendarEventDetailScreen>
    with CalendarSessionGuard<CalendarEventDetailScreen>, WidgetsBindingObserver {
  @override
  GenealogyApiService get calendarApi => widget.api;
  FamilyOperation? _familyOp;

  Future<T> _inFamily<T>(Future<T> Function() work) {
    final op = _familyOp;
    return op == null ? work() : op.run(work);
  }

  LastSeenCache get _lastSeen => _familyOp?.lastSeen ?? widget.api.lastSeen;
  EventRsvpOutbox get _rsvpOutbox =>
      _familyOp?.eventRsvpOutbox ?? widget.api.eventRsvpOutbox;
  Map<String, dynamic>? _event;

  /// What happened to the event while this reader was looking at it.
  String? _newsKey;
  bool _onTop = true;
  DateTime? _staleAt;
  QueuedEventRsvp? _queuedRsvp;
  StreamSubscription<void>? _rsvpOutboxSub;
  bool _busy = false;
  String? _errorKey;
  int? _eventGroupErrorStatus;
  int _epoch = 0;

  /// Only for people who manage the event; null until (or unless) it loads.
  EventRoster? _roster;
  bool _rosterAsked = false, _rosterFailed = false;

  /// True once the photo has scrolled under the app bar.
  bool _pastPhoto = false;
  bool _autoOpenedAnswerFor = false;
  final _album = GlobalKey();
  bool _albumShown = false;

  String? _errorMessage(BuildContext context) {
    final copy = context.launchText;
    return switch (_errorKey) {
      'sessionChanged' =>
        calendarSessionChangedMessage(nepali: context.usesNepali),
      'eventUnavailable' => copy(
          ne: 'कार्यक्रम उपलब्ध छैन वा हेर्ने अनुमति छैन।',
          en: 'Event unavailable or access denied.',
        ),
      'rsvpFailed' => copy(
          ne: 'उपस्थिति सुरक्षित भएन। फेरि लोड गर्नुहोस्।',
          en: 'We could not save your reply. Refresh, then try again.',
        ),
      'offline' || 'replyOffline' => offlineMessage(nepali: context.usesNepali),
      'actionFailed' => copy(
          ne: 'कार्य पुष्टि भएन। पुनः लोड गर्नुहोस्।',
          en: 'That may not have worked. Refresh to check.',
        ),
      'organizerUnavailable' => copy(
          ne: 'आयोजकसँग कुराकानी उपलब्ध छैन।',
          en: 'Organizer conversation unavailable.',
        ),
      'eventGroupError' =>
        _eventGroupErrorMessage(context, _eventGroupErrorStatus),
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
    final fid = widget.familyId;
    if (fid != null && widget.api.familyPlaces.contains(fid)) {
      _familyOp = widget.api.captureFamilyFor(fid);
    }
    WidgetsBinding.instance.addObserver(this);
    widget.api.eventNotices.addListener(_reload);
    _rsvpOutboxSub =
        _rsvpOutbox.changes.listen((_) => _syncQueuedRsvp());
    unawaited(_syncQueuedRsvp());
    _load();
  }

  Future<void> _syncQueuedRsvp() async {
    if (!mounted || !calendarSessionCurrent) return;
    final previous = _queuedRsvp;
    final next = await _rsvpOutbox.forEvent(widget.eventId);
    if (!mounted || !calendarSessionCurrent) return;
    setState(() => _queuedRsvp = next);
    // Just sent successfully in the background: refresh the event from server.
    if (previous != null && previous.isPending && next == null && !_busy) {
      unawaited(_load());
    }
    // Event changed or cancelled while offline: fetch the latest details.
    if (next != null && next.needsConfirm && previous?.needsConfirm != true && !_busy) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _rsvpOutboxSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.api.eventNotices.removeListener(_reload);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (onTop && !_onTop) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
    }
    _onTop = onTop;
  }

  /// Read again on coming back, never by the clock.
  void _reload() {
    if (mounted && !_busy && calendarSessionCurrent) _load();
  }

  String? _news(BuildContext context) {
    final copy = context.launchText;
    return switch (_newsKey) {
      'cancelled' =>
        copy(ne: 'यो कार्यक्रम रद्द गरियो', en: 'This event was cancelled'),
      'over' => copy(ne: 'यो कार्यक्रम सकियो', en: 'This event is over'),
      'time' => copy(ne: 'समय फेरियो', en: 'The time changed'),
      'date' => copy(ne: 'मिति फेरियो', en: 'The date changed'),
      'place' => copy(ne: 'स्थान फेरियो', en: 'The place changed'),
      'changed' => copy(
          ne: 'कार्यक्रम फेरियो। एक पटक हेरेर जवाफ दिनुहोस्।',
          en: 'This event changed. Look again, then reply.'),
      _ => null,
    };
  }

  String? _difference(Map<String, dynamic>? old, Map<String, dynamic> now) {
    if (old == null) return null;
    if (now['lifecycleState'] == 'CANCELLED') {
      return old['lifecycleState'] == 'CANCELLED' ? null : 'cancelled';
    }
    // With a list of days the event's own time is only the first of them.
    if (EventSchedule.of(now) != null) return null;
    DateTime? at(Object? value) {
      final instant = value is String ? DateTime.tryParse(value) : null;
      return instant == null ? null : nepalWallClock(instant);
    }

    final before = at(old['startsAt']), after = at(now['startsAt']);
    if (before != after && before != null && after != null) {
      return DateUtils.dateOnly(before) != DateUtils.dateOnly(after)
          ? 'date'
          : 'time';
    }
    return old['location'] != now['location'] ? 'place' : null;
  }

  @override
  void clearCalendarSession() {
    _epoch++;
    _event = null;
    _staleAt = null;
    _queuedRsvp = null;
    _clearRoster();
    _errorKey = 'sessionChanged';
    _eventGroupErrorStatus = null;
    _busy = false;
  }

  Future<void> _load() async {
    if (!checkCalendarSession()) return;
    final epoch = ++_epoch;
    final key = '/calendar/events/${Uri.encodeComponent(widget.eventId)}';
    setState(() {
      _busy = true;
      _errorKey = null;
      _eventGroupErrorStatus = null;
    });
    try {
      if (_event == null) {
        final saved = await _lastSeen.get(key);
        if (!checkCalendarSession() || epoch != _epoch) return;
        if (saved != null) {
          setState(
              () => _event = Map<String, dynamic>.from(saved.value as Map));
        }
      }
      final event = await _inFamily(() => widget.api.getCalendarEvent(widget.eventId));
      if (!checkCalendarSession() || epoch != _epoch) return;
      setState(() {
        _newsKey = _difference(_event, event) ?? _newsKey;
        _event = event;
        _staleAt = null;
      });
      if (widget.showPhotos && !_albumShown) {
        _albumShown = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = _album.currentContext;
          if (mounted && target != null) {
            Scrollable.ensureVisible(target,
                duration: const Duration(milliseconds: 250));
          }
        });
      }
      // The server says who manages the event; yearly events have no list.
      // An event with days has its own list, read only when it is opened.
      if (event['canManage'] == true &&
          event['recurrenceRuleId'] == null &&
          EventSchedule.of(event) == null) {
        unawaited(_loadRoster());
      }
      if (widget.openAnswerFor &&
          !_autoOpenedAnswerFor &&
          EventSchedule.of(event) == null &&
          event['lifecycleState'] != 'CANCELLED' &&
          !calendarEventIsOver(event) &&
          parseProxyTargets(event).isNotEmpty) {
        _autoOpenedAnswerFor = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && checkCalendarSession()) {
            unawaited(_openAnswerFor(focusPersonId: widget.focusPersonId));
          }
        });
      }
    } catch (_) {
      final saved = await _lastSeen.get(key);
      if (checkCalendarSession() && epoch == _epoch) {
        setState(() {
          if (saved != null && _event != null) {
            _staleAt = saved.at;
          } else {
            _event = null;
            _staleAt = null;
            _clearRoster();
            _pastPhoto = false;
            _errorKey = 'eventUnavailable';
          }
        });
      }
    } finally {
      if (checkCalendarSession() && epoch == _epoch) {
        setState(() => _busy = false);
      }
    }
  }

  void _clearRoster() {
    _roster = null;
    _rosterAsked = false;
    _rosterFailed = false;
  }

  Future<void> _loadRoster() async {
    if (!checkCalendarSession()) return;
    final epoch = _epoch;
    setState(() {
      _rosterAsked = true;
      _rosterFailed = false;
    });
    try {
      final json = await _inFamily(() => widget.api.getCalendarEventRoster(widget.eventId));
      if (!mounted || !checkCalendarSession() || epoch != _epoch) return;
      setState(() => _roster = EventRoster.fromJson(json));
    } catch (error) {
      if (!mounted || !checkCalendarSession() || epoch != _epoch) return;
      final refused = error is ApiRequestException &&
          (error.statusCode == 403 || error.statusCode == 404);
      setState(() {
        if (refused) {
          _clearRoster();
        } else {
          _rosterFailed = _roster == null;
        }
      });
    }
  }

  Future<void> _openRoster() async {
    final event = _event;
    if (_busy || event == null || !checkCalendarSession()) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => EventRosterScreen(api: widget.api, event: event, family: _familyOp)));
    if (mounted && checkCalendarSession()) {
      await _load();
    }
  }

  Future<({
    List<ProxyTarget> targets,
    int total,
    bool over,
    bool cancelled,
    String? notice,
    bool isError,
  })> _answerFor(String personId, String response) async {
    final beforeVersion = _event?['version'];
    final current = _event;
    if (current != null) {
      final cancelled = current['lifecycleState'] == 'CANCELLED';
      final over = calendarEventIsOver(current);
      if (cancelled || over) {
        final targets = parseProxyTargets(current);
        return (
          targets: targets,
          total: parseProxyTargetsTotal(current, targets),
          over: over,
          cancelled: cancelled,
          notice: null,
          isError: cancelled,
        );
      }
    }
    try {
      await _inFamily(() => widget.api.rsvpEvent(
        widget.eventId,
        response,
        onBehalfOfPersonId: personId,
      ));
      markNotificationWorthyAct(widget.api);
      if (!mounted || !checkCalendarSession()) {
        return (
          targets: const <ProxyTarget>[],
          total: 0,
          over: false,
          cancelled: false,
          notice: null,
          isError: false,
        );
      }
      final updated = await _inFamily(() => widget.api.getCalendarEvent(widget.eventId));
      if (!mounted || !checkCalendarSession()) {
        return (
          targets: const <ProxyTarget>[],
          total: 0,
          over: false,
          cancelled: false,
          notice: null,
          isError: false,
        );
      }
      setState(() {
        _event = updated;
        _staleAt = null;
      });
      if (updated['canManage'] == true && updated['recurrenceRuleId'] == null) {
        unawaited(_loadRoster());
      }
      final targets = parseProxyTargets(updated);
      final total = parseProxyTargetsTotal(updated, targets);
      final changed = beforeVersion != null &&
          updated['version'] != null &&
          updated['version'] != beforeVersion;
      final copy = context.launchText;
      return (
        targets: targets,
        total: total,
        over: calendarEventIsOver(updated),
        cancelled: updated['lifecycleState'] == 'CANCELLED',
        notice: changed
            ? copy(
                ne: 'जवाफ सुरक्षित भयो। यो कार्यक्रम बदलियो, नयाँ विवरण देखाइएको छ।',
                en: 'Saved. This event changed; showing the latest details.',
              )
            : copy(ne: 'सुरक्षित भयो', en: 'Saved'),
        isError: false,
      );
    } catch (error) {
      String? notice;
      if (mounted) {
        notice = proxyRsvpErrorMessage(context, error);
      }
      if (!isConnectionProblem(error) && mounted && checkCalendarSession()) {
        try {
          final refreshed = await _inFamily(() => widget.api.getCalendarEvent(widget.eventId));
          if (mounted && checkCalendarSession()) {
            setState(() {
              _event = refreshed;
              _staleAt = null;
            });
            if (refreshed['canManage'] == true &&
                refreshed['recurrenceRuleId'] == null) {
              unawaited(_loadRoster());
            }
          }
        } catch (_) {}
      }
      final latest = _event;
      final targets =
          latest != null ? parseProxyTargets(latest) : const <ProxyTarget>[];
      return (
        targets: targets,
        total: latest != null ? parseProxyTargetsTotal(latest, targets) : 0,
        over: latest != null && calendarEventIsOver(latest),
        cancelled: latest?['lifecycleState'] == 'CANCELLED',
        notice: notice,
        isError: true,
      );
    }
  }

  Future<void> _openAnswerFor({String? focusPersonId}) async {
    final event = _event;
    if (event == null || !checkCalendarSession()) return;
    final targets = parseProxyTargets(event);
    final total = parseProxyTargetsTotal(event, targets);
    if (targets.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => AnswerForSheet(
        family: _familyOp,
        api: widget.api,
        targets: targets,
        total: total,
        focusPersonId: focusPersonId,
        over: calendarEventIsOver(event),
        cancelled: event['lifecycleState'] == 'CANCELLED',
        onAnswer: _answerFor,
        onOpenRoster: event['canManage'] == true &&
                event['recurrenceRuleId'] == null
            ? _openRoster
            : null,
      ),
    );
  }

  Future<void> _rsvp(String response,
      {int? partySize, bool clearPartySize = false}) async {
    if (_busy || !checkCalendarSession()) return;
    setState(() {
      _busy = true;
      _newsKey = null;
      _errorKey = null;
    });
    final seenVersion = _event?['version'] as int?;
    try {
      await _inFamily(() => widget.api.rsvpEvent(
        widget.eventId,
        response,
        seenVersion: seenVersion,
        partySize: partySize,
        clearPartySize: clearPartySize,
      ));
      markNotificationWorthyAct(widget.api);
      await _rsvpOutbox.discard(widget.eventId);
      if (checkCalendarSession()) {
        setState(() => _queuedRsvp = null);
        await _load();
      }
    } catch (error) {
      if (isConnectionProblem(error) && widget.api.chatAccountId != null) {
        final queued = await _rsvpOutbox.enqueue(
          eventId: widget.eventId,
          response: response,
          seenVersion: seenVersion,
          partySize: partySize,
          clearPartySize: clearPartySize,
        );
        if (checkCalendarSession()) {
          setState(() {
            _queuedRsvp = queued;
            _busy = false;
          });
        }
        return;
      }
      final status = error is ApiRequestException ? error.statusCode : null;
      // Refused: the event is not what this page shows. Read it and say what.
      if (status == 409 || status == 403 || status == 404) {
        await _rsvpOutbox.discard(widget.eventId);
        if (!checkCalendarSession()) return;
        setState(() => _queuedRsvp = null);
        await _load();
        final code = (error as ApiRequestException).errorCode;
        if (checkCalendarSession() && _event != null) {
          setState(() => _newsKey = switch (code) {
                'EVENT_OVER' => 'over',
                'EVENT_CANCELLED' => 'cancelled',
                'EVENT_CHANGED' => _newsKey ?? 'changed',
                _ => _newsKey ?? 'changed',
              });
        }
      } else if (checkCalendarSession()) {
        setState(() {
          _errorKey = isConnectionProblem(error) ? 'replyOffline' : 'rsvpFailed';
          _busy = false;
        });
      }
    }
  }

  Future<void> _manage(
      Future<void> Function(Map<String, dynamic>) action) async {
    if (_busy || _event == null || !checkCalendarSession()) return;
    setState(() => _busy = true);
    try {
      await action(_event!);
      if (checkCalendarSession()) await _load();
    } catch (error) {
      if (checkCalendarSession()) {
        setState(() {
          _busy = false;
          _errorKey = isConnectionProblem(error) ? 'offline' : 'actionFailed';
        });
      }
    }
  }

  Future<void> _messageOrganizer() async {
    final userId = widget.api.chatAccountId;
    if (_busy || userId == null || !checkCalendarSession()) return;
    setState(() {
      _busy = true;
      _errorKey = null;
      _eventGroupErrorStatus = null;
    });
    try {
      final conversation = await _inFamily(() => widget.api.requestJson(
        '/chat/event-organizers/${Uri.encodeComponent(widget.eventId)}',
        method: 'POST',
        boundAccountId: userId,
      ));
      if (!mounted || !checkCalendarSession()) return;
      if (conversation is! Map ||
          conversation['id'] is! String ||
          conversation['type'] != 'DIRECT' ||
          conversation['isParticipant'] != true) {
        throw const FormatException('Organizer conversation unavailable');
      }
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ChatConversationScreen(
                api: widget.api,
                conversation: conversation,
                userId: userId,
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

  /// A number and the possible reasons together, never who has which: that
  /// could give away somebody's age.
  Future<void> _sayWhoIsMissing(int count) => showDialog<void>(
        context: context,
        builder: (dialog) {
          final copy = dialog.launchText;
          return AppDialog(
            key: const ValueKey('event-group-left-out'),
            scrollable: true,
            title: Text(copy(
                ne: '${dialog.bsNumber(count)} जना यो कुराकानीमा छैनन्',
                en: count == 1
                    ? '1 person is not in this chat'
                    : '$count people are not in this chat')),
            content: Text(copy(
                ne: 'आउँछु वा सायद भन्नेलाई मात्र थपिन्छ। एप नचलाउने, जन्म मिति नराखेका वा कुराकानी प्रयोग गर्न नमिल्ने मानिस छुट्छन्। उनीहरूलाई आफैँ खबर गर्नुहोस्। छुटेका आफन्तले आफ्नो प्रोफाइलमा जन्म मिति राखेपछि तपाईंले उनीहरूलाई थप्न सक्नुहुन्छ।',
                en: 'People who said Going or Maybe are added. Someone is left out when they do not use the app, have no birth date on their record, or cannot use chat. Please tell them yourself. Once a relative has added their birth date in their profile, you may be able to add them.')),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(copy(ne: 'ठीक छ', en: 'OK')),
              ),
            ],
          );
        },
      );

  Future<void> _openEventChat(Map<dynamic, dynamic> chat) async {
    final userId = widget.api.chatAccountId;
    if (_busy || userId == null || !checkCalendarSession()) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ChatConversationScreen(
              api: widget.api,
              conversation: {
                ...Map<String, dynamic>.from(chat),
                'isParticipant': true,
              },
              userId: userId,
            )));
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
      final conversation = await _inFamily(() => widget.api.requestJson(
        '/chat/event-groups/${Uri.encodeComponent(widget.eventId)}',
        method: 'POST',
        boundAccountId: userId,
      ));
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
      final leftOut = resolved.remove('leftOutCount');
      if (leftOut is int && leftOut > 0) {
        await _sayWhoIsMissing(leftOut);
        if (!mounted || !checkCalendarSession()) return;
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
    setState(() => _errorKey = null);
    await showEventCardPreview(context, event: event);
  }

  void _menu(String action) {
    if (_busy || _event == null || !checkCalendarSession()) return;
    switch (action) {
      case 'edit':
        _manage(widget.onEdit ??
            (event) => manageCalendarEvent(context, widget.api, event, family: _familyOp));
      case 'cancel':
        _manage(widget.onCancel ??
            (event) =>
                manageCalendarEvent(context, widget.api, event, cancel: true, family: _familyOp));
      case 'days':
        _manage((event) => Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => EventDaysEditScreen(
                api: widget.api, event: event, family: _familyOp))));
      case 'history':
        Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => CalendarEventHistoryScreen(
                api: widget.api, eventId: widget.eventId, family: _familyOp)));
      case 'report':
        _reportEvent();
    }
  }

  Future<void> _reportEvent() async {
    if (_busy || _event == null || !checkCalendarSession()) return;
    final copy = context.launchText;
    final reason = await askContentReportReason(
      context,
      titleNe: 'कार्यक्रम रिपोर्ट गर्नुहोस्',
      titleEn: 'Report event',
      hintNe: 'के समस्या भयो छोटकरीमा लेख्नुहोस्। यो जिम्मेवार समीक्षकलाई पठाइनेछ।',
      hintEn: 'Briefly explain the problem. A moderator will review it.',
    );
    if (reason == null || !mounted || !checkCalendarSession()) return;
    final sentText = copy(ne: 'रिपोर्ट पठाइयो।', en: 'Report sent.');
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      await _inFamily(() => widget.api.requestJson(
        '/calendar/events/${Uri.encodeComponent(widget.eventId)}/report',
        method: 'POST',
        data: {'reason': reason},
      ));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(sentText)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(error, nepali: context.usesNepali))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  PopupMenuItem<String> _menuItem(String value, AppGlyph icon, String label) =>
      PopupMenuItem(
          value: value,
          child: Row(children: [
            AppIcon(icon),
            const SizedBox(width: 12),
            Flexible(child: Text(label)),
          ]));

  PreferredSizeWidget _appBar(BuildContext context, {required bool hero}) {
    final copy = context.launchText;
    final event = _event;
    final cancelled = event?['lifecycleState'] == 'CANCELLED';
    final overPhoto = hero && !_pastPhoto;
    final round = roundIconStyle(
        context, overPhoto ? context.colors.background : context.colors.stone);
    return AppBar(
        backgroundColor:
            overPhoto ? Colors.transparent : context.colors.background,
        leading: Navigator.canPop(context)
            ? Center(child: BackButton(style: round))
            : null,
        title: overPhoto
            ? null
            : Text(copy(ne: 'कार्यक्रम विवरण', en: 'Event details')),
        actions: [
          if (calendarSessionCurrent && event != null)
            PopupMenuButton<String>(
              key: const ValueKey('detail-menu'),
              tooltip: copy(ne: 'थप विकल्प', en: 'More options'),
              icon: AppIcon(AppGlyph.more, color: context.colors.text),
              style: round,
              enabled: !_busy,
              onSelected: _menu,
              itemBuilder: (_) => [
                if (event['canManage'] == true && !cancelled)
                  _menuItem('edit', AppGlyph.edit,
                      copy(ne: 'सम्पादन', en: 'Edit event')),
                if (event['canManage'] == true &&
                    !cancelled &&
                    EventSchedule.of(event) != null)
                  _menuItem('days', AppGlyph.list,
                      copy(ne: 'कार्यक्रमको सूची बदल्ने', en: 'Change the programs')),
                if (event['canManage'] == true && !cancelled)
                  _menuItem('cancel', AppGlyph.eventOff,
                      copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel event')),
                if (event['canManage'] == true)
                  _menuItem('history', AppGlyph.history,
                      copy(ne: 'कार्यक्रम इतिहास', en: 'Event history')),
                // Nobody reports their own event.
                if (event['createdByUserId'] != widget.api.chatAccountId ||
                    widget.api.chatAccountId == null)
                  _menuItem('report', AppGlyph.flag,
                      copy(ne: 'रिपोर्ट', en: 'Report event')),
              ],
            ),
          const SizedBox(width: 8),
        ]);
  }

  /// The one red action: start the event's chat, or else write to the
  /// organizer. "Tell others" sits beside it; alone it stands lower down, apart
  /// from the answers, so nobody takes it for "send my answer".
  List<Widget> _actions(BuildContext context, Map<String, dynamic> event) {
    final copy = context.launchText;
    final cancelled = event['lifecycleState'] == 'CANCELLED';
    final scope = event['audienceScope'];
    final chat = widget.api.chatAccountId != null;
    // The server refuses a new group for a cancelled event.
    final group = chat && !cancelled && event['canManage'] == true;
    final organizer = chat && event['canMessageOrganizer'] == true;
    final joined = event['eventChat'];
    // For those already in the event's chat; managers have "Discuss this event".
    final eventChat = chat && !group && joined is Map ? joined : null;
    final share = !cancelled && scope is String && scope != 'PRIVATE';
    final messageLabel = copy(ne: 'आयोजकलाई सन्देश', en: 'Message organizer');
    const chatIcon = AppIcon(AppGlyph.chat, size: 22);
    final primary = group
        ? FilledButton.icon(
            key: const ValueKey('detail-create-event-group'),
            onPressed: _busy ? null : _createEventGroup,
            icon: chatIcon,
            label: Text(copy(
                ne: 'यो कार्यक्रमबारे कुरा गर्नुहोस्',
                en: 'Discuss this event')))
        : eventChat != null
        ? FilledButton.icon(
            key: const ValueKey('detail-event-chat'),
            onPressed: _busy ? null : () => _openEventChat(eventChat),
            icon: chatIcon,
            label: Text(copy(ne: 'कार्यक्रमको कुराकानी', en: 'Event chat')))
        : organizer
            ? FilledButton.icon(
                onPressed: _busy ? null : _messageOrganizer,
                icon: chatIcon,
                label: Text(messageLabel))
            : null;
    final shareLabel = copy(ne: 'अरूलाई पठाउनुहोस्', en: 'Tell others');
    const shareKey = ValueKey('detail-share');
    const shareIcon = AppIcon(AppGlyph.share, size: 22);
    return [
      if (primary != null)
        Row(children: [
          Expanded(child: primary),
          if (share) ...[
            const SizedBox(width: 10),
            IconButton.outlined(
                key: shareKey,
                tooltip: shareLabel,
                style: IconButton.styleFrom(
                    backgroundColor: context.colors.stone,
                    minimumSize: const Size(52, 52),
                    side: BorderSide.none),
                onPressed: _busy ? null : _share,
                icon: shareIcon),
          ],
        ]),
      if ((group || eventChat != null) && organizer) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
            onPressed: _busy ? null : _messageOrganizer,
            icon: chatIcon,
            label: Text(messageLabel)),
      ],
    ];
  }

  /// The share button of a page that has no red action to sit beside.
  List<Widget> _tellOthers(BuildContext context, Map<String, dynamic> event) {
    final scope = event['audienceScope'];
    final chat = widget.api.chatAccountId != null;
    final cancelled = event['lifecycleState'] == 'CANCELLED';
    final hasPrimary = chat &&
        ((!cancelled && event['canManage'] == true) ||
            event['canMessageOrganizer'] == true ||
            event['eventChat'] is Map);
    if (hasPrimary || cancelled || scope is! String || scope == 'PRIVATE') {
      return const [];
    }
    return [
      const Divider(height: 32),
      OutlinedButton.icon(
          key: const ValueKey('detail-share'),
          onPressed: _busy ? null : _share,
          icon: const AppIcon(AppGlyph.share, size: 22),
          label: Text(context.launchText(
              ne: 'अरूलाई पठाउनुहोस्', en: 'Tell others'))),
    ];
  }

  List<Widget> _errorBlock(BuildContext context) {
    final message = _errorMessage(context);
    if (message == null) return const [];
    return [
      const SizedBox(height: 16),
      Text(message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium),
      TextButton.icon(style: context.redWords, 
          onPressed: _busy ? null : _load,
          icon: const AppIcon(AppGlyph.refresh),
          label: Text(context.launchText(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
    ];
  }

  Widget _buildQueuedRsvpNotice(BuildContext context, QueuedEventRsvp queued) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    if (queued.isPending) {
      return Semantics(
        liveRegion: true,
        child: Container(
          key: const ValueKey('event-rsvp-will-be-sent'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: context.colors.marigoldSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(AppGlyph.clock,
                      size: 18, color: context.colors.marigoldInk),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      copy(ne: 'पठाइनेछ', en: 'Will be sent'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.colors.marigoldInk,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              TextButton(
                onPressed: () async {
                  await _rsvpOutbox.discard(widget.eventId);
                  if (mounted) setState(() => _queuedRsvp = null);
                },
                child: Text(copy(ne: 'रद्द', en: 'Cancel')),
              ),
            ],
          ),
        ),
      );
    }
    final text = switch (queued.reasonCode) {
      'EVENT_CANCELLED' => copy(
          ne: 'तपाईंको जवाफ पठाउनुअघि नै यो कार्यक्रम रद्द गरियो।',
          en: 'This event was cancelled before your answer was sent.',
        ),
      'EVENT_OVER' => copy(
          ne: 'तपाईंको जवाफ पठाउनुअघि नै यो कार्यक्रम सकियो।',
          en: 'This event ended before your answer was sent.',
        ),
      _ => copy(
          ne: 'तपाईंको जवाफ पठाउनुअघि यो कार्यक्रम फेरियो। एक पटक हेरेर फेरि जवाफ दिनुहोस्।',
          en: 'This event changed before your answer was sent. Look again, then reply.',
        ),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('event-rsvp-needs-confirm'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.colors.softPeach,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          text,
          style: theme.textTheme.bodySmall?.copyWith(
            color: context.colors.text,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  /// Only the answers someone gave; a row of zeros tells nobody anything.
  String _attendance(BuildContext context, Map<dynamic, dynamic> counts) {
    final copy = context.launchText;
    final parts = [
      for (final (key, ne, en) in const [
        // Said about others: the guest list's words, never "I will go".
        ('going', 'आउने', 'Going'),
        ('maybe', 'सायद', 'Maybe'),
        ('declined', 'आउन नसक्ने', 'Can’t go'),
        ('awaiting', 'जवाफ बाँकी', 'awaiting reply'),
      ])
        if (counts[key] case final int count when count > 0)
          copy(ne: localDigits('$count $ne', nepali: true), en: '$count $en'),
    ];
    if (parts.isEmpty) {
      return copy(ne: 'अहिलेसम्म कसैले जवाफ दिएको छैन', en: 'No replies yet');
    }
    return '${copy(ne: 'उपस्थिति', en: 'Attendance')}: ${parts.join(' · ')}';
  }

  Widget _details(BuildContext context, Map<String, dynamic> event) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final cancelled = event['lifecycleState'] == 'CANCELLED';
    final scope = event['audienceScope'];
    final counts = event['rsvpCounts'];
    final proxyTargets = parseProxyTargets(event);
    final proxyTotal = parseProxyTargetsTotal(event, proxyTargets);
    final ownProxyNote = proxiedOwnReplyNote(context, event);
    final over = calendarEventIsOver(event);
    final schedule = EventSchedule.of(event);
    // A private event with nobody invited has nothing to list.
    final showRoster = _rosterAsked &&
        !(scope == 'PRIVATE' && (_roster == null || _roster!.total == 0));
    final canReply = schedule == null &&
        !cancelled &&
        scope != 'PRIVATE' &&
        !over &&
        // Nobody is asked to reply to their own event.
        !(widget.api.chatAccountId != null &&
            event['createdByUserId'] == widget.api.chatAccountId);
    final largeShort =
        MediaQuery.textScalerOf(context).scale(10) >= 15 &&
            MediaQuery.sizeOf(context).height < 700;
    // A reply that did not go is said right above the reply buttons.
    final replyFailed = canReply &&
        (_errorKey == 'rsvpFailed' || _errorKey == 'replyOffline');
    Widget? replyButtons = canReply
        ? EventReplyButtons(
            selected: _queuedRsvp?.isPending == true
                ? _queuedRsvp!.response
                : event['myRsvp'],
            onSelected: _busy ? null : _rsvp)
        : null;
    if (replyFailed) {
      replyButtons = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ..._errorBlock(context),
            const SizedBox(height: 8),
            replyButtons!,
          ]);
    }
    final replyExtras = canReply
        ? <Widget>[
            if (_queuedRsvp case final queued?) ...[
              const SizedBox(height: 8),
              _buildQueuedRsvpNotice(context, queued),
            ],
            if (event['askPartySize'] == true && event['myRsvp'] == 'GOING') ...[
              const SizedBox(height: 10),
              EventPartySizePicker(
                value: event['myPartySize'] is int
                    ? event['myPartySize'] as int
                    : null,
                enabled: !_busy,
                onChanged: (next) => _rsvp(
                  'GOING',
                  partySize: next,
                  clearPartySize: next == null,
                ),
              ),
            ],
            if (ownProxyNote != null) ...[
              const SizedBox(height: 8),
              Text(
                ownProxyNote,
                key: const ValueKey('detail-own-proxy-note'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.colors.muted,
                ),
              ),
            ],
          ]
        : const <Widget>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // A saved copy is already something to read, so no bar over it.
      if (_busy && _staleAt == null) const LinearProgressIndicator(),
      if (_staleAt != null)
        StaleNotice(
            savedAt: _staleAt!,
            onRetry: () async {
              if (!_busy) await _load();
            }),
      // The summary already says it is cancelled.
      if (widget.familyId != null && widget.api.familyPlaces.several)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FamilyTag(
              api: widget.api,
              familyId: widget.familyId!,
              label: widget.api.familyPlaces.places
                      .where((p) => p.familyId == widget.familyId)
                      .firstOrNull
                      ?.name(context.usesNepali) ??
                  copy(ne: 'परिवार', en: 'Family'),
            ),
          ),
        ),
      if (!cancelled || _newsKey != 'cancelled')
        if (_news(context) case final news?) ...[
        Semantics(
          liveRegion: true,
          child: Container(
            key: const ValueKey('detail-news'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                color: context.colors.softPeach,
                borderRadius: BorderRadius.circular(16)),
            child: Text(news, style: theme.textTheme.titleMedium),
          ),
        ),
        const SizedBox(height: 12),
      ],
      EventSummary(
        event: event,
        afterTitle: largeShort && replyButtons != null ? replyButtons : null,
      ),
      if (canReply && !largeShort) ...[
        const SizedBox(height: 18),
        replyButtons!,
      ],
      if (canReply) ...replyExtras
      else if (schedule == null &&
          !cancelled &&
          scope != 'PRIVATE' &&
          widget.api.chatAccountId != null &&
          event['createdByUserId'] == widget.api.chatAccountId) ...[
        const SizedBox(height: 14),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SoftPill(
            const {'GOING', 'MAYBE', 'DECLINED'}.contains(event['myRsvp'])
                ? rsvpStatusLabel(context, event['myRsvp'] as String?)
                : copy(ne: 'तपाईंको कार्यक्रम', en: 'Your event'),
            background: context.colors.field,
            foreground: context.colors.muted,
          ),
        ),
      ],
      if (schedule == null &&
          !cancelled &&
          !over &&
          proxyTargets.isNotEmpty) ...[
        const SizedBox(height: 12),
        AnswerForRow(
          targets: proxyTargets,
          total: proxyTotal,
          onTap: _busy ? null : _openAnswerFor,
        ),
      ],
      if (schedule != null) ...[
        const SizedBox(height: 16),
        EventDaysSection(
          key: ValueKey('event-days-${widget.eventId}'),
          api: widget.api,
          family: _familyOp,
          event: event,
          busy: _busy,
          openAnswerFor: widget.openAnswerFor,
          canReply: !cancelled &&
              scope != 'PRIVATE' &&
              !(widget.api.chatAccountId != null &&
                  event['createdByUserId'] == widget.api.chatAccountId),
          onReload: () async {
            if (mounted && calendarSessionCurrent) await _load();
            return _event;
          },
        ),
      ] else if (showRoster) ...[
        const SizedBox(height: 14),
        EventRosterCard(
          roster: _roster,
          failed: _rosterFailed,
          over: cancelled || over,
          onOpen: _openRoster,
          onRetry: _loadRoster,
        ),
      ] else if (scope != 'PRIVATE' && counts is Map) ...[
        const SizedBox(height: 12),
        Text(_attendance(context, counts)),
      ],
      const SizedBox(height: 18),
      ..._actions(context, event),
      if (!replyFailed) ..._errorBlock(context),
      KeyedSubtree(
        key: _album,
        child: EventPhotosSection(
          family: _familyOp,
          key: ValueKey('event-photos-${widget.eventId}'),
          api: widget.api,
          eventId: widget.eventId,
          canAdd: !cancelled && widget.api.chatAccountId != null,
        ),
      ),
      ..._tellOthers(context, event),
      const SizedBox(height: 20),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AppIcon(
            scope == 'PRIVATE' ? AppGlyph.lock : AppGlyph.eye,
            size: 20,
            color: context.colors.muted),
        const SizedBox(width: 12),
        Expanded(
            child: Text(calendarAudienceText(context, scope),
                style: theme.textTheme.bodySmall)),
      ]),
    ]);
  }

  /// The carved window with the white sheet rising over it.
  Widget _page(BuildContext context, Map<String, dynamic> event) {
    final size = MediaQuery.sizeOf(context);
    final largeShort =
        MediaQuery.textScalerOf(context).scale(10) >= 15 && size.height < 700;
    final photo = largeShort
        ? MediaQuery.paddingOf(context).top + 56.0
        : (size.height * .3).clamp(150.0, 270.0);
    return NotificationListener<ScrollNotification>(
      onNotification: (scroll) {
        final past = scroll.depth == 0 && scroll.metrics.pixels > photo - 90;
        if (scroll.depth == 0 && past != _pastPhoto) {
          setState(() => _pastPhoto = past);
        }
        return false;
      },
      child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            Stack(children: [
              Image.asset('assets/heritage/window.jpg',
                  height: photo,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  alignment: const Alignment(0, -.3),
                  excludeFromSemantics: true,
                  errorBuilder: (_, __, ___) =>
                      Container(height: photo, color: context.colors.stone)),
              Container(
                margin: EdgeInsets.only(top: photo - 28),
                padding: EdgeInsets.fromLTRB(
                    20, 22, 20, 20 + MediaQuery.paddingOf(context).bottom),
                decoration: BoxDecoration(
                    color: context.colors.background,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(28))),
                child: _details(context, event),
              ),
            ]),
          ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final event = _event;
    final hero = calendarSessionCurrent && event != null;
    return Scaffold(
        extendBodyBehindAppBar: hero,
        appBar: _appBar(context, hero: hero),
        body: !calendarSessionCurrent
            ? Center(
                child: Text(
                    calendarSessionChangedMessage(nepali: context.usesNepali)))
            : PullToRefresh(
                onRefresh: () async {
                  if (!_busy && calendarSessionCurrent) await _load();
                },
                label: context.launchText(
                    ne: 'कार्यक्रम पुनः लोड गर्नुहोस्', en: 'Refresh'),
                child: event != null
                    ? _page(context, event)
                    : ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        children: [
                            if (_busy) const LinearProgressIndicator(),
                            ..._errorBlock(context),
                          ])));
  }
}
