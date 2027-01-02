import 'package:flutter/material.dart';

import '../../../localization/launch_copy.dart';
import '../../../services/event_days.dart';
import '../../../services/event_names.dart';
import '../../../services/friendly_error.dart';
import '../../../services/genealogy_api_service.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/app_dialog.dart';
import '../../../widgets/look/app_icon.dart';
import '../../../widgets/look/look_parts.dart';
import '../../../widgets/look/quiet_loading.dart';
import '../../calendar_session_guard.dart';
import '../event_roster.dart';
import 'day_editor.dart';

/// The organizer changes the list of programs. What was typed is kept through
/// every failure, also when somebody else saved the list meanwhile.
class EventDaysEditScreen extends StatefulWidget {
  const EventDaysEditScreen(
      {super.key, required this.api, required this.event, this.family});

  final GenealogyApiService api;
  final FamilyOperation? family;
  final Map<String, dynamic> event;

  @override
  State<EventDaysEditScreen> createState() => _EventDaysEditScreenState();
}

class _EventDaysEditScreenState extends State<EventDaysEditScreen>
    with CalendarSessionGuard<EventDaysEditScreen> {
  @override
  GenealogyApiService get calendarApi => widget.api;

  List<DayDraft> _base = [];
  List<DayDraft>? _drafts;
  List<DayGuest> _guests = const [];
  int _version = 0;
  bool _busy = false, _guestsFailed = false;
  String? _error, _notice;
  Map<DayDraft, String> _problems = const {};

  EventDaysApi get _api => EventDaysApi(widget.api, widget.family);
  String get _eventId => widget.event['id'] as String;

  Future<T> _inFamily<T>(Future<T> Function() work) {
    final family = widget.family;
    return family == null ? work() : family.run(work);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void clearCalendarSession() {
    _drafts = null;
    _base = [];
    _busy = false;
  }

  Future<({List<DayDraft> days, int version})> _server() async {
    final json = await _api.days(_eventId);
    return (
      days: [for (final day in EventDay.listOf(json['days'])) DayDraft.of(day)],
      version:
          json['scheduleVersion'] is int ? json['scheduleVersion'] as int : 0
    );
  }

  Future<void> _load() async {
    if (!checkCalendarSession()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final list = await _server();
      if (!mounted || !checkCalendarSession()) return;
      setState(() {
        _base = [for (final d in list.days) d.copy()];
        _drafts = list.days;
        _version = list.version;
        _busy = false;
      });
      if (widget.event['audienceScope'] == 'INVITED_ONLY') await _loadGuests();
    } catch (error) {
      if (!mounted || !checkCalendarSession()) return;
      setState(() {
        _busy = false;
        _error = friendlyError(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _loadGuests() async {
    setState(() => _guestsFailed = false);
    try {
      final roster = EventRoster.fromJson(await _inFamily(
          () => widget.api.getCalendarEventRoster(_eventId)));
      if (!mounted || !checkCalendarSession()) return;
      final nepali = context.usesNepali;
      setState(() => _guests = [
            for (final person in roster.people)
              if (person.personId != null && person.name != null)
                DayGuest(
                    person.personId!,
                    personNameIn({
                          'nameNepali': person.nameNepali,
                          'nameEnglish': person.nameEnglish,
                        }, nepali, person.name) ??
                        person.name!),
          ]);
    } catch (_) {
      if (mounted) setState(() => _guestsFailed = true);
    }
  }

  bool get _changed {
    final drafts = _drafts;
    if (drafts == null) return false;
    String of(List<DayDraft> list) =>
        [for (final d in list) d.toInput()].toString();
    return of(drafts) != of(_base);
  }

  Future<void> _save() async {
    final drafts = _drafts;
    if (drafts == null || _busy || !checkCalendarSession()) return;
    final problems = dayProblems(context, drafts);
    setState(() {
      _problems = problems;
      _notice = null;
      _error = null;
    });
    if (problems.isNotEmpty) return;
    setState(() => _busy = true);
    try {
      await _api.save(_eventId, _version, drafts);
      if (!mounted || !checkCalendarSession()) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted || !checkCalendarSession()) return;
      if (error is ApiRequestException && error.errorCode == eventDaysChanged) {
        await _takeOthers(drafts);
        return;
      }
      setState(() {
        _busy = false;
        _error = friendlyError(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _takeOthers(List<DayDraft> mine) async {
    try {
      final list = await _server();
      if (!mounted || !checkCalendarSession()) return;
      final merged = mergeDays(_base, mine, list.days);
      final copy = context.launchText;
      setState(() {
        _base = list.days;
        _drafts = merged.days;
        _version = list.version;
        _busy = false;
        _notice = [
          copy(
              ne: 'अरू कसैले सूची बदल्नुभयो। तपाईंले फेर्नुभएको कुरा जस्ताको तस्तै छ। हेरेर फेरि सुरक्षित गर्नुहोस्।',
              en: 'Somebody else changed the list. Your changes are kept. Look, then save again.'),
          if (merged.lost > 0)
            copy(
                ne: 'तपाईंले फेरेको एउटा कार्यक्रम उहाँले हटाउनुभएको थियो। त्यो सूचीमा राखिएको छ। नचाहिए हटाउनुहोस्।',
                en: 'They had removed a program you changed. It is still in your list. Remove it if it is not wanted.'),
        ].join(' ');
      });
    } catch (error) {
      if (!mounted || !checkCalendarSession()) return;
      setState(() {
        _busy = false;
        _error = friendlyError(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    final leave = await showDialog<bool>(
        context: context,
        builder: (dialog) {
          final copy = dialog.launchText;
          return AppDialog(
            scrollable: true,
            title: Text(copy(
                ne: 'सुरक्षित नगरी जाने?', en: 'Leave without saving?')),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: Text(copy(ne: 'जानुहोस्', en: 'Leave'))),
              FilledButton(
                  onPressed: () => Navigator.pop(dialog, false),
                  child: Text(copy(ne: 'लेखिरहनुहोस्', en: 'Keep writing'))),
            ],
          );
        });
    if (leave == true) navigator.pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final drafts = _drafts;
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
            title: FittedBox(
                fit: BoxFit.scaleDown,
                child:
                    Text(copy(ne: 'कार्यक्रमको सूची', en: 'Programs')))),
        body: !calendarSessionCurrent
            ? Center(
                child: Text(calendarSessionChangedMessage(
                    nepali: context.usesNepali)))
            : SafeArea(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_notice != null) ...[
                                  Semantics(
                                    liveRegion: true,
                                    child: SoftCard(
                                      key: const ValueKey('days-others-changed'),
                                      margin: const EdgeInsets.only(bottom: 12),
                                      child: Padding(
                                          padding: const EdgeInsets.all(14),
                                          child: Text(_notice!)),
                                    ),
                                  ),
                                ],
                                if (_guestsFailed) ...[
                                  Text(copy(
                                      ne: 'बोलाइएकाहरूको सूची आएन।',
                                      en: 'The guest list did not load.')),
                                  TextButton(
                                      onPressed: _loadGuests,
                                      child: Text(copy(
                                          ne: 'फेरि प्रयास गर्नुहोस्',
                                          en: 'Try again'))),
                                ],
                                if (drafts == null && _busy)
                                  const LoadingRows(count: 3),
                                if (drafts != null)
                                  DayListEditor(
                                      drafts: drafts,
                                      guests: _guests,
                                      enabled: !_busy,
                                      errors: _problems,
                                      onChanged: () => setState(() {})),
                                if (drafts == null && _error != null) ...[
                                  Text(_error!,
                                      key: const ValueKey('days-edit-failed')),
                                  TextButton.icon(
                                      style: context.redWords,
                                      onPressed: _load,
                                      icon: const AppIcon(AppGlyph.refresh),
                                      label: Text(copy(
                                          ne: 'फेरि प्रयास गर्नुहोस्',
                                          en: 'Try again'))),
                                ],
                              ]),
                        ),
                      ),
                      if (drafts != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_error != null) ...[
                                  Text(_error!,
                                      key: const ValueKey('days-edit-failed'),
                                      style: TextStyle(
                                          color: theme.colorScheme.error)),
                                  const SizedBox(height: 6),
                                ],
                                FilledButton(
                                    key: const ValueKey('days-save'),
                                    onPressed: _busy ? null : _save,
                                    child: Text(copy(
                                        ne: 'सुरक्षित गर्नुहोस्', en: 'Save'))),
                              ]),
                        ),
                    ]),
              ),
      ),
    );
  }
}
