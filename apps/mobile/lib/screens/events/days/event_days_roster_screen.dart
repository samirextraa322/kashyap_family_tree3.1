import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../localization/launch_copy.dart';
import '../../../services/event_days.dart';
import '../../../services/friendly_error.dart';
import '../../../services/friendly_time.dart';
import '../../../services/genealogy_api_service.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/look/app_icon.dart';
import '../../../widgets/look/look_parts.dart';
import '../../../widgets/look/quiet_loading.dart';
import '../../calendar_session_guard.dart';
import '../answer_for_sheet.dart';
import '../event_roster.dart';
import '../event_summary.dart';
import 'day_words.dart';

/// Who is coming to each program, for the event's organizer. A program opens
/// to show the names.
class EventDaysRosterScreen extends StatefulWidget {
  const EventDaysRosterScreen(
      {super.key, required this.api, required this.event, this.family});

  final GenealogyApiService api;
  final FamilyOperation? family;

  /// The event as the detail page loaded it.
  final Map<String, dynamic> event;

  @override
  State<EventDaysRosterScreen> createState() => _EventDaysRosterScreenState();
}

class _EventDaysRosterScreenState extends State<EventDaysRosterScreen>
    with CalendarSessionGuard<EventDaysRosterScreen> {
  @override
  GenealogyApiService get calendarApi => widget.api;

  List<({String dayId, EventRoster roster})>? _days;
  Object? _error;
  String? _failedAnswer;
  bool _busy = false, _saving = false;
  final _open = <String>{};
  int _epoch = 0;

  /// The programs as last read: the event page's, and again after one changed.
  late Map<String, EventDay> _names = {
    for (final day in EventDay.listOf(widget.event['days'])) day.id: day
  };

  EventDaysApi get _api => EventDaysApi(widget.api, widget.family);
  String get _eventId => widget.event['id'] as String;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void clearCalendarSession() {
    _epoch++;
    _days = null;
    _busy = false;
  }

  Future<void> _load() async {
    if (!checkCalendarSession()) return;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final json = await _api.roster(_eventId);
      if (!mounted || epoch != _epoch || !checkCalendarSession()) return;
      final days = [
        for (final row in (json['days'] as List).whereType<Map>())
          (
            dayId: row['dayId'] as String,
            roster: EventRoster.fromJson({
              ...Map<String, dynamic>.from(row),
              'askPartySize': json['askPartySize'],
            })
          ),
      ];
      setState(() {
        _days = days;
        _busy = false;
      });
    } catch (error) {
      if (!mounted || epoch != _epoch || !checkCalendarSession()) return;
      setState(() {
        // Access taken away removes the names; a weak connection keeps them.
        if (const {403, 404}.contains(failureStatus(error))) _days = null;
        _error = error;
        _busy = false;
      });
    }
  }

  Future<void> _answer(String dayId, String personId, String response) async {
    if (_saving || !checkCalendarSession()) return;
    setState(() {
      _saving = true;
      _failedAnswer = null;
    });
    try {
      await _api.answer(_eventId, dayId, response,
          onBehalfOf: personId, seenVersion: _names[dayId]?.version);
      if (mounted && checkCalendarSession()) await _load();
    } catch (error) {
      if (!mounted || !checkCalendarSession()) return;
      final message = proxyRsvpErrorMessage(context, error);
      if (error is ApiRequestException && error.errorCode == 'EVENT_CHANGED') {
        await _readDays();
      }
      if (!isConnectionProblem(error)) await _load();
      if (mounted) setState(() => _failedAnswer = message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// The new day and time are on the page before it is answered again.
  Future<void> _readDays() async {
    try {
      final json = await _api.days(_eventId);
      if (!mounted) return;
      setState(() => _names = {
            for (final day in EventDay.listOf(json['days'])) day.id: day
          });
    } catch (_) {
      // The old version stays, so the next answer is refused again.
    }
  }

  String _dayTitle(BuildContext context, EventDay? day, int number) {
    final count = localDigits('$number', nepali: context.usesNepali);
    return day?.name(context.usesNepali) ??
        context.launchText(ne: 'कार्यक्रम $count', en: 'Program $count');
  }

  Future<void> _copy(Map<String, EventDay> names) async {
    final days = _days;
    if (days == null || !checkCalendarSession()) return;
    final done = context.launchText(
        ne: 'सूची कपी भयो। अब च्याटमा टाँस्न सक्नुहुन्छ।',
        en: 'List copied. You can now paste it in a chat.');
    var number = 0;
    final text = [
      for (final day in days)
        rosterShareText(context, day.roster,
            title:
                '${widget.event['title']} · ${_dayTitle(context, names[day.dayId], ++number)}',
            dateLine: dayLine(context, names[day.dayId]?.date,
                time: names[day.dayId]?.time),
            over: names[day.dayId]?.isPast() ?? false),
    ].join('\n\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    }
  }

  Widget _person(BuildContext context, String dayId, RosterPerson person,
      {required bool over}) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final name = person.displayNameFor(context) ??
        copy(ne: 'सदस्य', en: 'Member');
    final by = person.answeredByFor(context);
    final hints = [
      if (person.answeredByMe && person.group != RosterGroup.awaiting)
        copy(ne: 'तपाईंले जवाफ दिनुभएको', en: 'Answered by you')
      else if (by != null && by.isNotEmpty)
        copy(ne: '$byले जवाफ दिनुभएको', en: 'Answered by $by'),
      if (person.answeredForOldTime)
        copy(ne: 'पुरानो समयका लागि जवाफ', en: 'Answered for the old time'),
      if (!person.hasApp && !over)
        copy(ne: 'अझै एपमा हुनुहुन्न', en: 'Not on the app yet'),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(name, style: theme.textTheme.titleMedium),
        for (final hint in hints) Text(hint, style: theme.textTheme.bodySmall),
        if (person.canAnswerFor && person.personId != null && !over) ...[
          const SizedBox(height: 6),
          EventReplyButtons(
              keyPrefix: 'day-roster-$dayId-${person.personId}',
              compact: true,
              selected: person.group == RosterGroup.awaiting
                  ? null
                  : person.group.code,
              onSelected: _saving
                  ? null
                  : (choice) => _answer(dayId, person.personId!, choice)),
        ],
      ]),
    );
  }

  Widget _section(BuildContext context, String dayId, EventRoster roster,
      EventDay? day, int number) {
    final theme = Theme.of(context);
    final over = (day?.isPast() ?? false) ||
        widget.event['lifecycleState'] == 'CANCELLED';
    final open = _open.contains(dayId);
    // Only the answers there are; a row of zeros tells nobody anything.
    final parts = [
      for (final group in RosterGroup.values)
        if (roster.of(group).isNotEmpty)
          '${group.label(context, over: over)} ${rosterNumber(context, roster.of(group).length)}',
    ];
    final counts = parts.isEmpty
        ? context.launchText(
            ne: 'अहिलेसम्म कसैले जवाफ दिएको छैन', en: 'No replies yet')
        : parts.join(' · ');
    return SoftCard(
      key: ValueKey('days-roster-$dayId'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: OnCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MergeSemantics(
              child: Semantics(
                button: true,
                expanded: open,
                child: InkWell(
                  key: ValueKey('days-roster-open-$dayId'),
                  onTap: () => setState(() {
                    if (!_open.remove(dayId)) _open.add(dayId);
                  }),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                    child: Row(children: [
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_dayTitle(context, day, number),
                                  style: theme.textTheme.titleMedium),
                              Text(
                                  dayLine(context, day?.date, time: day?.time),
                                  style: theme.textTheme.bodySmall),
                              const SizedBox(height: 4),
                              Text(counts, style: theme.textTheme.bodyMedium),
                              if (roster.showsPartyCounts &&
                                  roster.partyReplies > 0)
                                Text(
                                    context.launchText(
                                        ne: 'घरका समेत ${rosterNumber(context, roster.peopleComing)} जना',
                                        en: '${rosterNumber(context, roster.peopleComing)} people with their households'),
                                    style: theme.textTheme.bodySmall),
                            ]),
                      ),
                      const SizedBox(width: 8),
                      AppIcon(open ? AppGlyph.collapse : AppGlyph.expand,
                          color: context.colors.muted),
                    ]),
                  ),
                ),
              ),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final group in RosterGroup.values)
                        if (roster.of(group).isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Semantics(
                            header: true,
                            child: Text(group.label(context, over: over),
                                style: theme.textTheme.titleSmall
                                    ?.copyWith(color: context.colors.accent)),
                          ),
                          for (final person in roster.of(group))
                            _person(context, dayId, person, over: over),
                        ],
                    ]),
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final days = _days;
    final names = _names;
    return Scaffold(
      appBar: AppBar(
          title: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                  copy(ne: 'को-को आउँदै हुनुहुन्छ', en: 'Who’s coming')))),
      body: !calendarSessionCurrent
          ? Center(
              child: Text(calendarSessionChangedMessage(
                  nepali: context.usesNepali)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: pageInsets(
                    context, const EdgeInsets.fromLTRB(16, 16, 16, 24)),
                children: [
                  Text(widget.event['title'] as String? ?? '',
                      style: theme.textTheme.titleLarge),
                  const SizedBox(height: 12),
                  if (_busy) const BusyLine(),
                  if (_error != null) ...[
                    Text(
                        days == null
                            ? '${copy(ne: 'सूची लोड हुन सकेन।', en: 'Could not load the list.')} ${friendlyError(_error!, nepali: context.usesNepali)}'
                            : copy(
                                ne: 'नयाँ सूची आउन सकेन। पुरानो सूची देखाइएको छ।',
                                en: 'Could not refresh. Showing the earlier list.'),
                        key: const ValueKey('days-roster-failed'),
                        textAlign: TextAlign.center),
                    TextButton.icon(
                        style: context.redWords,
                        onPressed: _busy ? null : _load,
                        icon: const AppIcon(AppGlyph.refresh),
                        label: Text(copy(
                            ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
                  ],
                  if (_failedAnswer != null) ...[
                    Text(_failedAnswer!,
                        style: TextStyle(color: theme.colorScheme.error)),
                    const SizedBox(height: 8),
                  ],
                  if (days != null) ...[
                    for (var i = 0; i < days.length; i++)
                      _section(context, days[i].dayId, days[i].roster,
                          names[days[i].dayId], i + 1),
                    OutlinedButton.icon(
                        key: const ValueKey('days-roster-copy'),
                        onPressed: () => _copy(names),
                        icon: const AppIcon(AppGlyph.copy),
                        label: Text(copy(
                            ne: 'सूची कपी गर्नुहोस्', en: 'Copy list'))),
                  ],
                ],
              ),
            ),
    );
  }
}
