import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/bs_calendar.dart';
import '../services/calendar_time.dart';
import 'calendar_audience_picker.dart';
import 'calendar_session_guard.dart';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'calendar_period_screen.dart';
import 'calendar_event_detail_screen.dart';
import 'calendar_recurrence_screen.dart';
import '../services/genealogy_api_service.dart';
import '../localization/calendar_labels.dart';

class CalendarEventsScreen extends StatefulWidget {
  final GenealogyApiService apiService;

  final DateTime? preferredAdDate;
  const CalendarEventsScreen({super.key, required this.apiService, this.preferredAdDate});

  @override
  State<CalendarEventsScreen> createState() => _CalendarEventsScreenState();
}

class _CalendarEventsScreenState extends State<CalendarEventsScreen> with CalendarSessionGuard<CalendarEventsScreen> {
  @override
  GenealogyApiService get calendarApi => widget.apiService;
  int _epoch = 0;
  bool _resolvingCreate = false;
  DialogRoute<dynamic>? _activeDialog;
  VoidCallback? _clearDialogDraft;

  @override
  void clearCalendarSession() {
    _epoch++;
    _resolvingCreate = false;
    _events = [];
    _savingRsvps.clear();
    _blockedEdits.clear();
    _errorKey = 'sessionChanged';
    _loading = false;
    _clearDialogDraft?.call();
    final dialog = _activeDialog;
    if (dialog != null && dialog.isActive) dialog.navigator?.removeRoute(dialog);
    _activeDialog = null;
  }
  bool _loading = true;
  List<dynamic> _events = [];
  String? _errorKey;
  final Set<String> _savingRsvps = {};
  final Set<String> _blockedEdits = {};

  @override
  void initState() {
    super.initState();
    _loadEvents();
  }

  Future<void> _loadEvents() async {
    if (!checkCalendarSession()) return;
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _errorKey = null;
    });

    try {
      final events = await widget.apiService.getCalendarEvents();
      if (epoch == _epoch && checkCalendarSession()) { setState(() {
        _events = events;
        _blockedEdits.clear();
      }); }
    } catch (_) {
      if (epoch == _epoch && checkCalendarSession()) { setState(() {
        _errorKey = 'loadFailed';
      }); }
    } finally {
      if (epoch == _epoch && checkCalendarSession()) { setState(() {
        _loading = false;
      }); }
    }
  }

  Future<void> _rsvp(String eventId, String response) async {
    if (!checkCalendarSession() || _savingRsvps.contains(eventId)) return;
    setState(() => _savingRsvps.add(eventId));
    try {
      await widget.apiService.rsvpEvent(eventId, response);
      if (!checkCalendarSession()) return;
      await _loadEvents();
    } catch (error) {
      if (mounted && checkCalendarSession()) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (checkCalendarSession()) { setState(() => _savingRsvps.remove(eventId)); }
    }
  }

  String? _textError(Map<String, String> labels, String title, String description, String location) {
    if (title.trim().isEmpty || title.trim().length > 255) return labels['titleLimit'];
    if (description.trim().length > 10000) return labels['descriptionLimit'];
    if (location.trim().length > 255) return labels['locationLimit'];
    return null;
  }

  Future<bool> _resolvePendingCreate() async {
    if (!checkCalendarSession() || _resolvingCreate || !widget.apiService.hasPendingCalendarCreate) return false;
    final labels = calendarLabels(nepali: context.usesNepali);
    setState(() => _resolvingCreate = true);
    try {
      final outcome = await widget.apiService.resolveCalendarCreate();
      if (!checkCalendarSession()) return false;
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(labels[outcome == 'CREATED' ? 'createRecovered' : 'createClosed']!))); }
      await _loadEvents();
      return checkCalendarSession();
    } catch (_) {
      if (mounted && checkCalendarSession()) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(labels['createFailed']!))); }
      return false;
    } finally { if (checkCalendarSession()) { setState(() => _resolvingCreate = false); } }
  }

  Future<void> _create() async {
    if (!checkCalendarSession() || _activeDialog != null) return;
    final initialLabels = calendarLabels(nepali: context.usesNepali);
    if (widget.apiService.hasPendingCalendarCreate) {
      try {
        await widget.apiService.createCalendarEvent();
        if (checkCalendarSession()) {
          await _loadEvents();
        }
      } catch (_) {
        if (mounted && checkCalendarSession()) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(initialLabels['createFailed']!)));
        }
      }
      return;
    }
    final title = TextEditingController();
    final description = TextEditingController();
    final location = TextEditingController();
    var eventType = 'GENERAL_EVENT';
    var privateEvent = false;
    DateTime? selected;
    var reminder = false;
    var busy = false;
    var submitted = false;
    String? error;
    Map<String, dynamic>? audience;
    _clearDialogDraft = () {
      title.clear();
      description.clear();
      location.clear();
      selected = null;
      audience = null;
      privateEvent = false;
    };
    try {
      final route = DialogRoute<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (context, update) {
              final usesNepali = context.usesNepali;
              final copy = context.launchText;
              final labels = calendarLabels(nepali: usesNepali);
              return Scaffold(
                  key: const ValueKey('calendar-create-form'),
                  appBar: AppBar(
                    automaticallyImplyLeading: false,
                    title: Text(labels['create']!),
                  ),
                  body: SafeArea(
                    bottom: false,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                              key: const ValueKey('calendar-title'),
                              controller: title,
                              enabled: !busy && !submitted,
                              decoration: InputDecoration(
                                  labelText: labels['title'])),
                          DropdownButtonFormField<String>(
                              isExpanded: true,
                              key: const ValueKey('calendar-event-type'),
                              initialValue: eventType,
                              decoration: InputDecoration(
                                  labelText: labels['eventType']),
                              items: [
                                DropdownMenuItem(
                                    value: 'GENERAL_EVENT',
                                    child: Text(labels['generalEvent']!,
                                        overflow: TextOverflow.ellipsis)),
                                DropdownMenuItem(
                                    value: 'COMMUNITY_MEETING',
                                    child: Text(
                                        labels['communityMeeting']!,
                                        overflow: TextOverflow.ellipsis))
                              ],
                              onChanged: busy || submitted
                                  ? null
                                  : (value) {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          !submitted) {
                                        update(() => eventType = value!);
                                      }
                                    }),
                          TextButton(
                              onPressed: busy || submitted
                                  ? null
                                  : () async {
                                      if (!dialogContext.mounted ||
                                          !checkCalendarSession() ||
                                          busy ||
                                          _activeDialog?.isCurrent != true) {
                                        return;
                                      }
                                      final today =
                                          nepalWallClock(DateTime.now());
                                      final earliest = DateTime.utc(
                                          today.year, today.month, today.day);
                                      final preferred = widget.preferredAdDate;
                                      final date = await showDatePicker(
                                          context: context,
                                          initialDate: preferred != null &&
                                                  !preferred
                                                      .isBefore(earliest) &&
                                                  !preferred.isAfter(
                                                      DateTime.utc(2100))
                                              ? preferred
                                              : earliest
                                                  .add(const Duration(days: 1)),
                                          firstDate: DateTime.utc(today.year,
                                              today.month, today.day),
                                          lastDate: DateTime.utc(2100));
                                      if (date == null ||
                                          !context.mounted ||
                                          !checkCalendarSession()) {
                                        return;
                                      }
                                      final time = await showTimePicker(
                                          context: context,
                                          initialTime: const TimeOfDay(
                                              hour: 10, minute: 0));
                                      if (time != null &&
                                          context.mounted &&
                                          checkCalendarSession()) {
                                        update(() => selected = DateTime.utc(
                                            date.year,
                                            date.month,
                                            date.day,
                                            time.hour,
                                            time.minute));
                                      }
                                    },
                              child: Text(selected == null
                                  ? labels['time']!
                                  : formatNepalWallTime(selected!,
                                      nepali: usesNepali))),
                          CheckboxListTile(
                              key: const ValueKey('calendar-private-event'),
                              title: Text(copy(
                                  ne: 'निजी कार्यक्रम · तपाईं मात्र',
                                  en: 'Private event · only you')),
                              value: privateEvent,
                              onChanged: busy || submitted
                                  ? null
                                  : (value) {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          !submitted) {
                                        update(() {
                                          privateEvent = value ?? false;
                                          audience = null;
                                        });
                                      }
                                    }),
                          TextButton(
                              onPressed: busy || submitted || privateEvent
                                  ? null
                                  : () async {
                                      if (!dialogContext.mounted ||
                                          !checkCalendarSession() ||
                                          busy ||
                                          _activeDialog?.isCurrent != true) {
                                        return;
                                      }
                                      final picked = await Navigator.of(
                                              dialogContext)
                                          .push<Map<String, dynamic>>(
                                              MaterialPageRoute(
                                                  builder: (_) =>
                                                      CalendarAudiencePicker(
                                                          api: widget
                                                              .apiService)));
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          picked != null) {
                                        update(() => audience = picked);
                                      }
                                    },
                              child: Text(copy(
                                  ne: 'आमन्त्रित समूह छान्नुहोस्',
                                  en: 'Choose invitation audience'))),
                          if (audience != null) ...[
                            Text(
                                '${copy(ne: 'आमन्त्रित खाताहरू', en: 'Recipient accounts')}: ${audience!['recipientCount']}'),
                            Text(copy(
                                ne: 'छानिएको समूहका खाताहरू मात्र कार्यक्रम हेर्न सक्छन्।',
                                en: 'Only invited accounts can view this event.')),
                            TextButton(
                                onPressed: busy || submitted
                                    ? null
                                    : () {
                                        if (dialogContext.mounted &&
                                            checkCalendarSession() &&
                                            !busy &&
                                            !submitted) {
                                          update(() => audience = null);
                                        }
                                      },
                                child: Text(copy(
                                    ne: 'समूह हटाउनुहोस्',
                                    en: 'Clear audience'))),
                          ],
                          if (!privateEvent && audience == null)
                            Text(copy(
                              ne: 'समुदायमा कार्यक्रम हेर्न अनुमति पाएका सदस्यहरूले यो देख्न सक्छन्।',
                              en: 'Community members with calendar access can see this event.',
                            )),
                          Text(labels['detailsAudience']!),
                          TextField(
                              key: const ValueKey('calendar-description'),
                              controller: description,
                              enabled: !busy && !submitted,
                              minLines: 2,
                              maxLines: 4,
                              decoration: InputDecoration(
                                  labelText: labels['description'])),
                          TextField(
                              key: const ValueKey('calendar-location'),
                              controller: location,
                              enabled: !busy && !submitted,
                              decoration: InputDecoration(
                                  labelText: labels['location'])),
                          CheckboxListTile(
                              title: Text(labels['reminder']!),
                              value: reminder,
                              onChanged: busy || submitted
                                  ? null
                                  : (value) {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          !submitted) {
                                        update(() => reminder = value ?? false);
                                      }
                                    }),
                          Text(copy(
                              ne: 'नेपाल समय · UTC+05:45',
                              en: 'Nepal UTC+05:45')),
                          Text(labels['dateNote']!),
                          if (error != null)
                            Text(error!,
                                style: const TextStyle(color: Colors.red)),
                        ],
                      ),
                    ),
                  ),
                  bottomNavigationBar: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: OverflowBar(
                        alignment: MainAxisAlignment.end,
                        overflowAlignment: OverflowBarAlignment.end,
                        children: [
                          if (submitted)
                            TextButton(
                                onPressed: busy
                                    ? null
                                    : () async {
                                        if (!dialogContext.mounted ||
                                            !checkCalendarSession() ||
                                            busy ||
                                            _activeDialog?.isCurrent != true) {
                                          return;
                                        }
                                        update(() => busy = true);
                                        final resolved =
                                            await _resolvePendingCreate();
                                        if (dialogContext.mounted &&
                                            checkCalendarSession()) {
                                          if (resolved) {
                                            Navigator.pop(dialogContext);
                                          } else {
                                            update(() => busy = false);
                                          }
                                        }
                                      },
                                child: Text(labels['resolveCreate']!)),
                          TextButton(
                              onPressed: busy
                                  ? null
                                  : () {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          _activeDialog?.isCurrent == true) {
                                        Navigator.pop(dialogContext);
                                      }
                                    },
                              child: Text(labels['close']!)),
                          TextButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      if (!dialogContext.mounted ||
                                          !checkCalendarSession() ||
                                          busy ||
                                          _activeDialog?.isCurrent != true) {
                                        return;
                                      }
                                      final textError = _textError(
                                          labels,
                                          title.text,
                                          description.text,
                                          location.text);
                                      if (textError != null) {
                                        update(() => error = textError);
                                        return;
                                      }
                                      if (selected == null) {
                                        update(() =>
                                            error = labels['required']);
                                        return;
                                      }
                                      if (!submitted && audience != null) {
                                        final expiry = DateTime.tryParse(
                                            audience!['expiresAt'] as String);
                                        if (expiry == null ||
                                            !expiry.isAfter(DateTime.now())) {
                                          update(() => error = labels[
                                              'audienceExpired']);
                                          return;
                                        }
                                      }
                                      update(() {
                                        busy = true;
                                        submitted = true;
                                        error = null;
                                      });
                                      try {
                                        await widget.apiService
                                            .createCalendarEvent({
                                          'title': title.text.trim(),
                                          'description':
                                              description.text.trim(),
                                          'location': location.text.trim(),
                                          'eventType': eventType,
                                          'audienceScope': privateEvent
                                              ? 'PRIVATE'
                                              : audience == null
                                                  ? 'COMMUNITY'
                                                  : 'INVITED_ONLY',
                                          if (audience != null)
                                            'audienceSelection':
                                                audience!['audienceSelection'],
                                          if (audience != null)
                                            'audiencePreviewId':
                                                audience!['audiencePreviewId'],
                                          'startsAt':
                                              nepalWallTimeToUtc(selected!)
                                                  .toIso8601String(),
                                          'reminderOffsets':
                                              reminder ? [60] : <int>[],
                                        });
                                        if (!checkCalendarSession()) return;
                                        if (dialogContext.mounted) {
                                          Navigator.pop(dialogContext);
                                        }
                                        await _loadEvents();
                                      } catch (_) {
                                        if (dialogContext.mounted &&
                                            checkCalendarSession()) {
                                          update(() {
                                            busy = false;
                                            error = labels['createFailed'];
                                          });
                                        }
                                      }
                                    },
                              child: Text(labels['save']!)),
                        ],
                      ),
                    ),
                  ),
                );
            }),
      );
      _activeDialog = route;
      await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      _activeDialog = null;
      _clearDialogDraft = null;
      title.dispose();
      description.dispose();
      location.dispose();
      if (checkCalendarSession()) {
        setState(() {});
      }
    }
  }

  Future<void> _manage(Map event, {bool cancel = false}) async {
    if (!checkCalendarSession() || _activeDialog != null || _blockedEdits.contains(event['id'])) return;
    final title = TextEditingController(text: cancel ? '' : event['title'] as String? ?? '');
    final ordinary = !cancel && ['GENERAL_EVENT', 'COMMUNITY_MEETING'].contains(event['eventType']);
    final description = TextEditingController(text: ordinary ? event['description'] as String? ?? '' : '');
    final location = TextEditingController(text: ordinary ? event['location'] as String? ?? '' : '');
    final canReschedule = ordinary && event['startsAt'] != null && event['recurrenceRuleId'] == null;
    final start = TextEditingController(text: canReschedule ? nepalWallClock(DateTime.parse(event['startsAt'] as String)).toIso8601String().substring(0,16) : '');
    var timeChanged = false;
    var busy = false, needsReload = false;
    String? error;
    _clearDialogDraft = () {title.clear(); description.clear(); location.clear(); start.clear();};
    try {
      final route = DialogRoute<void>(context: context, builder: (dialogContext) => StatefulBuilder(builder: (context, update) {
        final copy = context.launchText;
        final labels = calendarLabels(nepali: context.usesNepali);
        return AlertDialog(
        title: Text(labels[cancel ? 'cancel' : 'edit']!),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const ValueKey('calendar-title'), controller: title, enabled: !busy,
            decoration: InputDecoration(labelText: labels[cancel ? 'reason' : 'title'])),
          if(ordinary) ...[
            Text(labels['detailsAudience']!),
            TextField(key: const ValueKey('calendar-description'), controller: description, enabled: !busy, minLines: 2, maxLines: 4,
              decoration: InputDecoration(labelText: labels['description'])),
            TextField(key: const ValueKey('calendar-location'), controller: location, enabled: !busy,
              decoration: InputDecoration(labelText: labels['location'])),
          ],
          if(canReschedule) TextField(key: const ValueKey('calendar-edit-start'), controller: start, enabled: !busy && !needsReload,
            decoration: InputDecoration(labelText: copy(ne: 'सुरु समय · नेपाल UTC+05:45', en: 'Start · Nepal UTC+05:45'), hintText: 'YYYY-MM-DDTHH:mm'),
            onChanged: (_) { timeChanged = true; }),
          if(error != null) Text(error!, key: const ValueKey('calendar-edit-error'), style: const TextStyle(color: Colors.red)),
          if(needsReload) Text(labels['reloadRequired']!),
        ])),
        actions: [
          TextButton(onPressed: busy ? null : () {if(dialogContext.mounted && checkCalendarSession() && !busy && _activeDialog?.isCurrent == true) Navigator.pop(dialogContext);}, child: Text(labels['close']!)),
          if(needsReload) TextButton(onPressed: busy ? null : () async {
            if(!dialogContext.mounted || !checkCalendarSession() || busy || _activeDialog?.isCurrent != true) return;
            Navigator.pop(dialogContext);
            await _loadEvents();
          }, child: Text(labels['closeReload']!)),
          TextButton(onPressed: busy || needsReload ? null : () async {
            if(!dialogContext.mounted || !checkCalendarSession() || busy || needsReload || _activeDialog?.isCurrent != true) return;
            final textError = cancel
                ? (title.text.trim().length < 5 || title.text.trim().length > 1000 ? labels['reasonLimit'] : null)
                : _textError(labels, title.text, ordinary ? description.text : '', ordinary ? location.text : '');
            if(textError != null) {update(() => error = textError); return;}
            String? updatedStart;
            if(canReschedule && timeChanged) {
              try { updatedStart = nepalWallInputToUtc(start.text); }
              on FormatException { update(() => error = copy(ne: 'मान्य मिति र समय YYYY-MM-DDTHH:mm दिनुहोस्', en: 'Enter YYYY-MM-DDTHH:mm · Nepal UTC+05:45')); return; }
            }
            update(() {busy=true; error=null;});
            try {
              await widget.apiService.requestJson('/calendar/events/${event['id']}${cancel ? '/cancel' : ''}', method: cancel ? 'POST' : 'PATCH',
                data: {'version': event['version'], (cancel ? 'reason' : 'title'): title.text.trim(),
                  if(ordinary) 'description': description.text.trim(), if(ordinary) 'location': location.text.trim(),
                  if(updatedStart != null) 'startsAt': updatedStart});
              if(!checkCalendarSession()) return;
              if(dialogContext.mounted) Navigator.pop(dialogContext);
              await _loadEvents();
            } catch(_) {
              if(dialogContext.mounted && checkCalendarSession()) {
                setState(() => _blockedEdits.add(event['id'] as String));
                update(() {busy=false; needsReload=true; error=labels['editFailed'];});
              }
            }
          }, child: Text(labels['save']!)),
        ],
      );
      }));
      _activeDialog=route;
      await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      _activeDialog=null; _clearDialogDraft=null;
      title.dispose(); description.dispose(); location.dispose(); start.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final labels = calendarLabels(nepali: usesNepali);
    final errorMessage = _errorKey == 'sessionChanged'
        ? calendarSessionChangedMessage(nepali: usesNepali)
        : _errorKey == 'loadFailed'
            ? copy(ne: 'कार्यक्रम लोड गर्न सकिएन।', en: 'Could not load family events.')
            : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'पारिवारिक पात्रो', en: 'Calendar')),
        bottom: PreferredSize(preferredSize: const Size.fromHeight(52), child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          IconButton(tooltip: copy(ne: 'पात्रो दृश्य', en: 'Calendar day month agenda'), onPressed: !calendarSessionCurrent ? null : () { if(checkCalendarSession()) Navigator.push(context, MaterialPageRoute(builder: (_) => CalendarPeriodScreen(api: widget.apiService, loadCurrentMonth: true))); }, icon: const Icon(Icons.calendar_month)),
          IconButton(tooltip: copy(ne: 'सबै कार्यक्रम खोज्नुहोस्', en: 'Browse all calendar events'), onPressed: !calendarSessionCurrent ? null : () { if(checkCalendarSession()) Navigator.push(context, MaterialPageRoute(builder: (_) => CalendarBrowseScreen(api: widget.apiService))); }, icon: const Icon(Icons.list_alt)),
          IconButton(tooltip: copy(ne: 'वार्षिक सम्झना', en: 'Annual reminders'), onPressed: !calendarSessionCurrent ? null : () { if(checkCalendarSession()) Navigator.push(context, MaterialPageRoute(builder: (_) => CalendarRecurrenceScreen(api: widget.apiService))); }, icon: const Icon(Icons.event_repeat)),
          IconButton(tooltip: labels['resolveCreate'], onPressed: !calendarSessionCurrent || _resolvingCreate || !widget.apiService.hasPendingCalendarCreate ? null : () { _resolvePendingCreate(); }, icon: const Icon(Icons.fact_check)),
          IconButton(tooltip: widget.apiService.hasPendingCalendarCreate ? copy(ne: 'बाँकी सिर्जना पुनः प्रयास', en: 'Retry pending creation') : labels['create'], onPressed: !calendarSessionCurrent ? null : _create, icon: const Icon(Icons.add)),
          IconButton(tooltip: copy(ne: 'पुनः लोड गर्नुहोस्', en: 'Refresh'), onPressed: !calendarSessionCurrent ? null : _loadEvents, icon: const Icon(Icons.refresh)),
        ]))),
      ),
      body: !calendarSessionCurrent ? Center(child: Text(calendarSessionChangedMessage(nepali: usesNepali))) : _loading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(errorMessage, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
                        const SizedBox(height: 12),
                        ElevatedButton(onPressed: !calendarSessionCurrent ? null : _loadEvents, child: Text(copy(ne: 'पुनः प्रयास गर्नुहोस्', en: 'Retry'))),
                      ],
                    ),
                  ),
                )
              : _events.isEmpty
                  ? Center(child: Text(copy(ne: 'कुनै कार्यक्रम दर्ता गरिएको छैन।', en: 'No events scheduled yet.')))
                  : ListView.builder(
                      itemCount: _events.length,
                      padding: const EdgeInsets.all(12),
                      itemBuilder: (context, idx) {
                        final ev = _events[idx];
                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          child: ListTile(
                            key: ValueKey('calendar-event-${ev['id']}'),
                            onTap: () async {
                              if (!checkCalendarSession()) return;
                              await Navigator.push(context, MaterialPageRoute(builder: (_) => CalendarEventDetailScreen(
                                api: widget.apiService, eventId: ev['id'] as String,
                                onEdit: (event) => _manage(event), onCancel: (event) => _manage(event, cancel: true))));
                              if (checkCalendarSession()) await _loadEvents();
                            },
                            leading: const CircleAvatar(
                              backgroundColor: AppTheme.softPeach,
                              child: Icon(Icons.event, color: AppTheme.saffron),
                            ),
                            title: Text(
                              ev['title'] ?? copy(ne: 'कार्यक्रम', en: 'Event'),
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 4),
                                Text('${copy(ne: 'मिति', en: 'Date')}: ${(ev['startsAt'] == null ? null : formatNepalInstant(ev['startsAt'] as String, nepali: usesNepali)) ?? ev['solarDate'] ?? copy(ne: 'तिथि आधारित', en: 'Tithi-based')} • ${copy(ne: 'दायरा', en: 'Scope')}: ${ev['audienceScope']}'),
                                if(ev['lifecycleState'] == 'CANCELLED') Text(labels['cancelled']!),
                                if(ev['rsvpCounts'] != null) Text(copy(
                                  ne: '${labels['attendance']}: ${ev['rsvpCounts']['going']} जानेछु · ${ev['rsvpCounts']['maybe']} सम्भवतः',
                                  en: '${labels['attendance']}: ${ev['rsvpCounts']['going']} Going · ${ev['rsvpCounts']['maybe']} Maybe',
                                )),
                                if(ev['canManage'] == true && ev['lifecycleState'] != 'CANCELLED') Wrap(children: [
                                  if(ev['startsAt'] != null && ev['recurrenceRuleId'] == null && ['GENERAL_EVENT','COMMUNITY_MEETING'].contains(ev['eventType']))
                                    TextButton(onPressed: () { if(checkCalendarSession()) Navigator.push(context, MaterialPageRoute(builder: (_) => CalendarRecurrenceScreen(api: widget.apiService, source: Map<String,dynamic>.from(ev as Map)))); }, child: Text(copy(ne: 'वार्षिक सम्झना प्रस्ताव', en: 'Propose annual reminder'))),
                                  TextButton(onPressed: _blockedEdits.contains(ev['id']) ? null : () => _manage(ev as Map), child: Text(labels['edit']!)),
                                  TextButton(onPressed: _blockedEdits.contains(ev['id']) ? null : () => _manage(ev as Map, cancel: true), child: Text(labels['cancel']!)),
                                ]),
                                if (_blockedEdits.contains(ev['id'])) Text(labels['reloadRequired']!),
                                if (['GENERAL_EVENT', 'COMMUNITY_MEETING'].contains(ev['eventType']))
                                  Text(labels[ev['eventType'] == 'COMMUNITY_MEETING' ? 'communityMeeting' : 'generalEvent']!),
                                if (ev['description'] is String && (ev['description'] as String).isNotEmpty) Text(ev['description'] as String),
                                if (ev['location'] is String && (ev['location'] as String).isNotEmpty) Text('${labels['location']}: ${ev['location']}'),
                                if (widget.apiService.authToken != null)
                                  Wrap(spacing: 8, children: [
                                    for (final option in {'GOING': copy(ne: 'जानेछु', en: 'Going'), 'MAYBE': copy(ne: 'सम्भवतः', en: 'Maybe'), 'DECLINED': copy(ne: 'जान्न', en: 'Decline')}.entries)
                                      ChoiceChip(
                                        key: ValueKey('rsvp-${ev['id']}-${option.key}'),
                                        label: Text(option.value),
                                        selected: ev['myRsvp'] == option.key,
                                        onSelected: _savingRsvps.contains(ev['id']) || ev['lifecycleState'] == 'CANCELLED' ? null
                                            : (_) => _rsvp(ev['id'] as String, option.key),
                                      ),
                                  ]),
                              ],
                            ),
                            trailing: ev['myRsvp'] != null
                                ? Chip(label: Text(ev['myRsvp'], style: const TextStyle(fontSize: 10)))
                                : null,
                          ),
                        );
                      },
                    ),
    );
  }
}

class CalendarBrowseScreen extends StatefulWidget {
  const CalendarBrowseScreen({super.key, required this.api});
  final GenealogyApiService api;

  @override
  State<CalendarBrowseScreen> createState() => _CalendarBrowseScreenState();
}

class _CalendarBrowseScreenState extends State<CalendarBrowseScreen>
    with CalendarSessionGuard<CalendarBrowseScreen> {
  int _epoch = 0;
  int? _year;
  int? _month;
  String? _next;
  String? _cursor;
  var _items = <Map<String, dynamic>>[];
  var _busy = true;
  var _failed = false;
  var _loaded = false;

  @override
  GenealogyApiService get calendarApi => widget.api;

  @override
  void clearCalendarSession() {
    _epoch++;
    _year = null;
    _month = null;
    _next = null;
    _cursor = null;
    _items = [];
    _busy = _failed = _loaded = false;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _clearResults() {
    _epoch++;
    _next = null;
    _cursor = null;
    _items = [];
    _failed = _loaded = false;
  }

  Future<void> _load([String? before]) async {
    if (!checkCalendarSession() ||
        (_year != null && !BsDay.supportedYears.contains(_year))) {
      return;
    }
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _failed = _loaded = false;
      _items = [];
      _next = null;
      _cursor = before;
    });
    final query = Uri(queryParameters: {
      if (before != null) 'before': before,
      if (_year != null) 'yearBs': _year.toString(),
      if (_month != null) 'monthBs': _month.toString(),
    }).query;
    try {
      final result = await widget.api.requestJson('/calendar/browse?$query')
          as Map<String, dynamic>;
      if (epoch != _epoch || !checkCalendarSession()) return;
      setState(() {
        _items = (result['items'] as List).cast<Map<String, dynamic>>();
        _next = result['nextBefore'] as String?;
        _loaded = true;
      });
    } catch (_) {
      if (epoch == _epoch && checkCalendarSession()) {
        setState(() => _failed = true);
      }
    } finally {
      if (epoch == _epoch && checkCalendarSession()) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
          title: Text(context.launchText(
              ne: 'कार्यक्रम खोज्नुहोस्', en: 'Browse all events'))),
      body: !calendarSessionCurrent
          ? Center(
              child: Text(
                  calendarSessionChangedMessage(nepali: context.usesNepali)))
          : ListView(padding: const EdgeInsets.all(16), children: [
              Text(
                context.launchText(
                  ne: 'यी फिल्टरहरू वि.सं. मिति भएका कार्यक्रममा लागू हुन्छन्। सबै पात्रोका कार्यक्रम हेर्न सबै वर्ष र महिना छान्नुहोस्।',
                  en: 'These filters apply to events recorded in BS. Choose all years and months to see events from both calendars.',
                ),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                key: const ValueKey('calendar-filter-year'),
                isExpanded: true,
                initialValue: _year ?? 0,
                decoration: InputDecoration(
                    labelText:
                        context.launchText(ne: 'वि.सं. वर्ष', en: 'BS year')),
                items: [
                  DropdownMenuItem(
                      value: 0,
                      child: Text(
                          context.launchText(ne: 'सबै वर्ष', en: 'All years'))),
                  for (final year in BsDay.supportedYears.toList().reversed)
                    DropdownMenuItem(
                        value: year, child: Text(context.bsNumber(year))),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        if (!checkCalendarSession() ||
                            value == null ||
                            (value != 0 &&
                                !BsDay.supportedYears.contains(value))) {
                          return;
                        }
                        setState(() {
                          _year = value == 0 ? null : value;
                          _clearResults();
                        });
                      },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: _month ?? 0,
                decoration: InputDecoration(
                    labelText:
                        context.launchText(ne: 'वि.सं. महिना', en: 'BS month')),
                items: [
                  DropdownMenuItem(
                      value: 0,
                      child: Text(context.launchText(
                          ne: 'सबै महिना', en: 'All months'))),
                  for (var month = 1; month <= 12; month++)
                    DropdownMenuItem(
                        value: month, child: Text(context.bsMonthName(month))),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        if (!checkCalendarSession() || value == null) return;
                        setState(() {
                          _month = value == 0 ? null : value;
                          _clearResults();
                        });
                      },
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: _busy ? null : () => _load(),
                child: Text(context.launchText(
                    ne: 'फिल्टर लागू गर्नुहोस्', en: 'Apply calendar filters')),
              ),
              if (_busy)
                Center(
                    child: CircularProgressIndicator(
                  semanticsLabel: context.launchText(
                      ne: 'कार्यक्रम लोड हुँदैछन्', en: 'Loading events'),
                ))
              else if (_failed) ...[
                Text(context.launchText(
                    ne: 'कार्यक्रम लोड गर्न सकिएन।',
                    en: 'Could not load events.')),
                TextButton(
                    onPressed: () => _load(_cursor),
                    child: Text(context.launchText(
                        ne: 'फेरि प्रयास गर्नुहोस्',
                        en: 'Retry calendar page'))),
              ] else if (_loaded && _items.isEmpty)
                Text(context.launchText(
                    ne: 'यी फिल्टरसँग मिल्ने कार्यक्रम छैनन्।',
                    en: 'No events match these filters.'))
              else
                for (final event in _items)
                  Card(
                      child: ListTile(
                    title: Text(event['title'] as String),
                    subtitle: Text(_eventDate(event)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      if (!checkCalendarSession()) return;
                      Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => CalendarEventDetailScreen(
                              api: widget.api,
                              eventId: event['id'] as String)));
                    },
                  )),
              if (_loaded) ...[
                TextButton(
                    onPressed: _busy ? null : () => _load(),
                    child: Text(context.launchText(
                        ne: 'पछिल्ला कार्यक्रम',
                        en: 'Latest calendar events'))),
                TextButton(
                    onPressed:
                        _busy || _next == null ? null : () => _load(_next),
                    child: Text(context.launchText(
                        ne: 'पुराना कार्यक्रम', en: 'Older calendar events'))),
              ],
            ]),
    );
  }

  String _eventDate(Map<String, dynamic> event) {
    final solar = event['solarDate'] as String?;
    final start = event['startsAt'] as String?;
    final bs = solar == null ? null : BsDay.parse(solar);
    if (bs != null) return context.bsDate(bs);
    if (start != null) return formatNepalInstant(start, nepali: context.usesNepali);
    final year = event['tithiYearBs'] as int?;
    final month = event['tithiMonthBs'] as int?;
    final number = event['tithiNumber'] as int?;
    final paksha = switch (event['tithiPaksha']) {
      'SHUKLA' => context.launchText(ne: 'शुक्ल पक्ष', en: 'Shukla Paksha'),
      'KRISHNA' => context.launchText(ne: 'कृष्ण पक्ष', en: 'Krishna Paksha'),
      _ => '',
    };
    final unavailable = context.launchText(
        ne: 'तिथि रूपान्तरण उपलब्ध छैन', en: 'Tithi conversion unavailable');
    if (year == null ||
        month == null ||
        month < 1 ||
        month > 12 ||
        number == null) {
      return unavailable;
    }
    final recorded = context.bsMonthYear(BsDay(year, month, 1));
    return '$recorded · $paksha ${context.bsNumber(number)} · $unavailable';
  }
}
