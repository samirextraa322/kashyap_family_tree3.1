import 'package:flutter/material.dart';

import '../../../localization/launch_copy.dart';
import '../../../services/event_days.dart';
import '../../../services/family_dates.dart' show rsvpStatusLabel;
import '../../../services/friendly_error.dart';
import '../../../services/friendly_time.dart';
import '../../../services/genealogy_api_service.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/event_party_size.dart';
import '../../../widgets/look/app_icon.dart';
import '../../../widgets/look/look_parts.dart';
import '../../../widgets/notification_invite.dart';
import '../answer_for_sheet.dart';
import '../event_summary.dart';
import 'day_words.dart';
import 'event_days_roster_screen.dart';

/// Reads the event again and gives back what is then on the page.
typedef ReloadEvent = Future<Map<String, dynamic>?> Function();

/// The reader's programs on the event page, each with their own answer.
class EventDaysSection extends StatefulWidget {
  const EventDaysSection(
      {super.key,
      required this.api,
      required this.family,
      required this.event,
      required this.busy,
      required this.canReply,
      required this.onReload,
      this.openAnswerFor = false});

  final GenealogyApiService api;
  final FamilyOperation? family;
  final Map<String, dynamic> event;
  final bool busy, canReply, openAnswerFor;
  final ReloadEvent onReload;

  @override
  State<EventDaysSection> createState() => _EventDaysSectionState();
}

class _EventDaysSectionState extends State<EventDaysSection> {
  static const _all = 'all';

  bool _saving = false;

  /// What went wrong, and beside which button it is said.
  String? _error, _errorAt;

  EventDaysApi get _api => EventDaysApi(widget.api, widget.family);
  String get _eventId => widget.event['id'] as String;
  List<EventDay> get _days => EventDay.listOf(widget.event['days']);
  bool get _cancelled => widget.event['lifecycleState'] == 'CANCELLED';

  @override
  void initState() {
    super.initState();
    if (widget.openAnswerFor) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _cancelled) return;
        for (final day in _days) {
          if (!day.isPast() && _targets(widget.event, day).isNotEmpty) {
            _answerFor(day);
            return;
          }
        }
      });
    }
  }

  List<ProxyTarget> _targets(Map<String, dynamic> event, EventDay day) {
    final people = {
      for (final target in parseProxyTargets(event)) target.personId: target
    };
    return [
      for (final proxy in day.answerFor)
        if (people[proxy.personId] case final person?)
          ProxyTarget(
              personId: person.personId,
              displayName: person.displayName,
              displayNameNepali: person.displayNameNepali,
              displayNameEnglish: person.displayNameEnglish,
              photoVersion: person.photoVersion,
              isCloseRelative: person.isCloseRelative,
              response: proxy.response),
    ];
  }

  String _refusal(BuildContext context, Object error) {
    final copy = context.launchText;
    if (isConnectionProblem(error)) {
      return offlineMessage(nepali: context.usesNepali);
    }
    final code = error is ApiRequestException ? error.errorCode : null;
    return switch (code) {
      'EVENT_CHANGED' => copy(
          ne: 'यो कार्यक्रम फेरियो। एक पटक हेरेर जवाफ दिनुहोस्।',
          en: 'This program changed. Look again, then reply.'),
      'EVENT_OVER' =>
        copy(ne: 'यो कार्यक्रम सकियो।', en: 'This program is over.'),
      'EVENT_CANCELLED' =>
        copy(ne: 'यो कार्यक्रम रद्द भयो।', en: 'This event was cancelled.'),
      'EVENT_DAY_NOT_FOUND' => copy(
          ne: 'यो कार्यक्रम अब सूचीमा छैन।',
          en: 'This program is not on the list any more.'),
      _ => copy(
          ne: 'तपाईंको जवाफ सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
          en: 'Your reply was not saved. Please try again.'),
    };
  }

  Future<void> _send(String at, Future<void> Function() send) async {
    if (_saving || widget.busy) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await send();
      markNotificationWorthyAct(widget.api);
      if (mounted) await widget.onReload();
    } catch (error) {
      if (!mounted) return;
      final message = _refusal(context, error);
      // Refused: the page is not how the event is now. Read it again.
      if (const {403, 404, 409}.contains(failureStatus(error))) {
        await widget.onReload();
      }
      if (mounted) {
        setState(() {
          _error = message;
          _errorAt = at;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _answerFor(EventDay day) async {
    final targets = _targets(widget.event, day);
    if (targets.isEmpty) return;
    // The day as the sheet shows it; an answer says which version that was.
    var shown = day;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => AnswerForSheet(
        api: widget.api,
        family: widget.family,
        targets: targets,
        total: targets.length,
        over: day.isPast(),
        cancelled: _cancelled,
        subject: () => [
          if (shown.name(context.usesNepali) case final name?) name,
          dayLine(context, shown.date, time: shown.time),
        ].join(' · '),
        onAnswer: (personId, response) async {
          String? notice;
          var failed = false;
          Map<String, dynamic>? fresh;
          try {
            await _api.answer(_eventId, shown.id, response,
                onBehalfOf: personId, seenVersion: shown.version);
            fresh = await widget.onReload();
            if (mounted) {
              notice = context.launchText(ne: 'सुरक्षित भयो', en: 'Saved');
            }
          } catch (error) {
            failed = true;
            if (mounted) notice = proxyRsvpErrorMessage(context, error);
            if (!isConnectionProblem(error) && mounted) {
              fresh = await widget.onReload();
            }
          }
          final event = fresh ?? widget.event;
          final now = EventDay.listOf(event['days'])
              .where((d) => d.id == day.id)
              .firstOrNull;
          if (now != null) shown = now;
          final list = now == null ? const <ProxyTarget>[] : _targets(event, now);
          return (
            targets: list,
            total: list.length,
            over: now?.isPast() ?? true,
            cancelled: event['lifecycleState'] == 'CANCELLED',
            notice: notice,
            isError: failed,
          );
        },
      ),
    );
  }

  List<Widget> _said(BuildContext context, String at) {
    if (_error == null || _errorAt != at) return const [];
    return [
      const SizedBox(height: 10),
      Semantics(
        liveRegion: true,
        child: Text(_error!,
            key: const ValueKey('days-failed'),
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ),
    ];
  }

  Widget _day(BuildContext context, EventDay day, int number) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final past = day.isPast();
    final name = day.name(context.usesNepali);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    final answers = widget.canReply && day.canAnswer();
    final targets =
        _cancelled || past ? const <ProxyTarget>[] : _targets(widget.event, day);
    final count =
        localDigits('$number', nepali: context.usesNepali);
    final locked = widget.busy || _saving;
    return SoftCard(
      key: ValueKey('event-day-${day.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: OnCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MergeSemantics(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                        [
                          copy(ne: 'कार्यक्रम $count', en: 'Program $count'),
                          if (past) copy(ne: 'सकियो', en: 'Over'),
                        ].join(' · '),
                        style: theme.textTheme.labelMedium?.copyWith(
                            color: past ? colors.muted : colors.marigoldInk)),
                    if (name != null)
                      Text(name,
                          style: theme.textTheme.titleLarge?.copyWith(
                              color: past ? colors.muted : colors.text)),
                    const SizedBox(height: 4),
                    Text(dayLine(context, day.date, time: day.time),
                        style: past ? quiet : theme.textTheme.titleMedium),
                    if (day.place case final place?)
                      Text(place,
                          style: past ? quiet : theme.textTheme.bodyMedium),
                    if (day.note case final note?) Text(note, style: quiet),
                  ]),
            ),
            if (past && day.myResponse != null && widget.canReply) ...[
              const SizedBox(height: 6),
              Text(rsvpStatusLabel(context, day.myResponse), style: quiet),
            ],
            if (answers) ...[
              const SizedBox(height: 12),
              if (day.answeredForOldTime) ...[
                Text(
                    copy(
                        ne: 'जवाफ दिएपछि मिति वा समय फेरियो। फेरि हेर्नुहोस्।',
                        en: 'The date or time changed after you answered. Please look again.'),
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
              ],
              Semantics(
                container: true,
                label: copy(
                    ne: 'कार्यक्रम $count को जवाफ',
                    en: 'Your answer for program $count'),
                child: EventReplyButtons(
                    keyPrefix: 'day-rsvp-${day.id}',
                    selected: day.myResponse,
                    onSelected: locked
                        ? null
                        : (response) => _send(
                            day.id,
                            () => _api.answer(_eventId, day.id, response,
                                seenVersion: day.version))),
              ),
              if (widget.event['askPartySize'] == true &&
                  day.myResponse == 'GOING') ...[
                const SizedBox(height: 10),
                EventPartySizePicker(
                    value: day.myPartySize,
                    enabled: !locked,
                    onChanged: (size) => _send(
                        day.id,
                        () => _api.answer(_eventId, day.id, 'GOING',
                            seenVersion: day.version,
                            partySize: size,
                            clearPartySize: size == null))),
              ],
            ],
            ..._said(context, day.id),
            if (targets.isNotEmpty) ...[
              const SizedBox(height: 10),
              KeyedSubtree(
                key: ValueKey('day-answer-for-${day.id}'),
                child: AnswerForRow(
                    targets: targets,
                    total: targets.length,
                    onTap: locked ? null : () => _answerFor(day)),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final days = _days;
    final open = [for (final day in days) if (day.canAnswer()) day];
    final toAll = widget.canReply &&
        open.length > 1 &&
        open.any((day) => day.myResponse != 'GOING');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (toAll)
        FilledButton(
            key: const ValueKey('days-coming-to-all'),
            onPressed: widget.busy || _saving
                ? null
                : () => _send(_all, () => _api.answerAll(_eventId, 'GOING')),
            child: Text(
                copy(ne: 'म सबैमा आउँछु', en: 'I’m coming to all'),
                textAlign: TextAlign.center)),
      ..._said(context, _all),
      if (toAll) const SizedBox(height: 14),
      for (var i = 0; i < days.length; i++)
        _day(context, days[i],
            days[i].raw['position'] is int
                ? days[i].raw['position'] as int
                : i + 1),
      if (widget.event['canManage'] == true && days.isNotEmpty)
        RowsCard(children: [
          LinkRow(
              key: const ValueKey('days-roster'),
              glyph: AppGlyph.people,
              title: copy(ne: 'को-को आउँदै हुनुहुन्छ', en: 'Who’s coming'),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => EventDaysRosterScreen(
                        api: widget.api,
                        family: widget.family,
                        event: widget.event)));
                if (mounted) await widget.onReload();
              }),
        ]),
    ]);
  }
}
