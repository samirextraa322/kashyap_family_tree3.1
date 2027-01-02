import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/event_party_size.dart';
import '../../widgets/heritage.dart';
import '../../widgets/person_avatar.dart';
import '../calendar_event_card.dart';
import '../calendar_session_guard.dart';
import '../chat_screen.dart';
import 'answer_for_sheet.dart';
import 'event_roster.dart';
import 'event_summary.dart';
import 'roster_remind.dart';
import '../../widgets/look/app_icon.dart';

/// A search box appears only for lists longer than this.
const rosterSearchAfter = 15;

/// Everyone's answer to one event, for its organizer or a manager.
class EventRosterScreen extends StatefulWidget {
  const EventRosterScreen(
      {super.key, required this.api, required this.event, this.family});

  final GenealogyApiService api;
  final FamilyOperation? family;

  /// The event as the detail page loaded it.
  final Map<String, dynamic> event;

  @override
  State<EventRosterScreen> createState() => _EventRosterScreenState();
}

class _EventRosterScreenState extends State<EventRosterScreen>
    with CalendarSessionGuard<EventRosterScreen> {
  @override
  GenealogyApiService get calendarApi => widget.api;

  Future<T> _inFamily<T>(Future<T> Function() work) {
    final family = widget.family;
    return family == null ? work() : family.run(work);
  }
  EventRoster? _roster;
  bool _busy = false, _failed = false, _cancelled = false;
  RosterGroup? _only;
  final _search = TextEditingController();
  final Set<String> _savingPersonIds = <String>{};
  int _epoch = 0;

  bool get _over =>
      _cancelled ||
      widget.event['lifecycleState'] == 'CANCELLED' ||
      calendarEventIsOver(widget.event);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  void clearCalendarSession() {
    _epoch++;
    _roster = null;
    _busy = false;
    _search.clear();
  }

  Future<void> _load() async {
    if (!checkCalendarSession()) return;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final json = await _inFamily(() => widget.api
          .getCalendarEventRoster(widget.event['id'] as String));
      if (!mounted || !checkCalendarSession() || epoch != _epoch) return;
      setState(() {
        _roster = EventRoster.fromJson(json);
        _busy = false;
      });
    } catch (error) {
      if (!mounted || !checkCalendarSession() || epoch != _epoch) return;
      // Access that was taken away removes the names; a weak connection
      // keeps the list already on screen.
      final refused = error is ApiRequestException &&
          (error.statusCode == 403 || error.statusCode == 404);
      setState(() {
        if (refused) _roster = null;
        _failed = _roster == null;
        _busy = false;
      });
      if (_roster != null) {
        _say(context.launchText(
            ne: 'नयाँ सूची आउन सकेन। पुरानो सूची देखाइएको छ।',
            en: 'Could not refresh. Showing the earlier list.'));
      }
    }
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _answerFor(String personId, String response) async {
    if (_savingPersonIds.contains(personId) || _over || !checkCalendarSession()) {
      return;
    }
    setState(() => _savingPersonIds.add(personId));
    try {
      await _inFamily(() => widget.api.rsvpEvent(
        widget.event['id'] as String,
        response,
        onBehalfOfPersonId: personId,
      ));
      if (!mounted || !checkCalendarSession()) return;
      _say(context.launchText(ne: 'सुरक्षित भयो', en: 'Saved'));
      await _load();
    } catch (error) {
      if (!mounted || !checkCalendarSession()) return;
      if (error is ApiRequestException &&
          error.statusCode == 409 &&
          error.message.toLowerCase().contains('cancelled')) {
        setState(() => _cancelled = true);
      }
      _say(proxyRsvpErrorMessage(context, error));
      if (!isConnectionProblem(error)) {
        await _load();
      }
    } finally {
      if (mounted) {
        setState(() => _savingPersonIds.remove(personId));
      }
    }
  }

  Future<void> _copy(EventRoster roster) async {
    if (!checkCalendarSession()) return;
    final done = context.launchText(
        ne: 'सूची कपी भयो। अब च्याटमा टाँस्न सक्नुहुन्छ।',
        en: 'List copied. You can now paste it in a chat.');
    await Clipboard.setData(ClipboardData(
        text: rosterShareText(context, roster,
            title: (widget.event['title'] as String? ?? context.launchText(ne: 'परिवारको कार्यक्रम', en: 'Family event')),
            dateLine: calendarEventDateLine(context, widget.event),
            over: _over)));
    if (mounted && checkCalendarSession()) _say(done);
  }

  Widget _person(BuildContext context, RosterPerson person) {
    final copy = context.launchText;
    final unnamed = copy(ne: 'सदस्य', en: 'Member');
    final shownName = person.displayNameFor(context) ?? unnamed;
    final by = person.answeredByFor(context);
    final saving =
        person.personId != null && _savingPersonIds.contains(person.personId);
    final canAnswer =
        person.canAnswerFor && person.personId != null && !_over;
    final hints = [
      if (saving)
        copy(ne: 'सुरक्षित हुँदैछ…', en: 'Saving…')
      else if (person.answeredByMe && person.group != RosterGroup.awaiting)
        copy(ne: 'तपाईंले जवाफ दिनुभएको', en: 'Answered by you')
      else if (by != null)
        by.isEmpty
            ? copy(
                ne: 'अर्कै सदस्यले जवाफ दिनुभएको',
                en: 'Answered by another member')
            : copy(ne: '$byले जवाफ दिनुभएको', en: 'Answered by $by'),
      if (person.answeredForOldTime && !saving)
        copy(ne: 'पुरानो समयका लागि जवाफ', en: 'Answered for the old time'),
      if (!person.hasApp && !_over)
        copy(ne: 'अझै एपमा हुनुहुन्न', en: 'Not on the app yet'),
    ];
    final theme = Theme.of(context);
    final rowBody = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ExcludeSemantics(
        child: person.photoVersion != null && person.personId != null
            ? PersonAvatar(
                family: widget.family,
                api: widget.api,
                personId: person.personId!,
                name: shownName,
                photoVersion: person.photoVersion,
                size: 46,
              )
            : HeritageAvatar(name: person.name ?? '', size: 46),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(shownName, style: theme.textTheme.titleMedium),
            for (final hint in hints)
              Text(hint, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
      if (person.group == RosterGroup.going && person.partySize != null) ...[
        const SizedBox(width: 8),
        EventPartyCountChip(count: person.partySize!),
      ],
    ]);
    if (!canAnswer) {
      final personId = person.personId;
      // Someone with the app can be asked in a chat; the line can be changed
      // before it is sent.
      if (person.hasApp && personId != null) {
        return InkWell(
          key: ValueKey('roster-chat-$personId'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => _inFamily(() => openDirectChatWithPerson(
            context: context,
            api: widget.api,
            personId: personId,
            isCurrent: () => mounted && calendarSessionCurrent &&
                (widget.family?.available ?? true),
            initialDraft: rosterChatLine(context, widget.event,
                waiting: person.group == RosterGroup.awaiting && !_over),
          )).ignore(),
          child: Semantics(
            button: true,
            hint: copy(ne: 'सन्देश पठाउनुहोस्', en: 'Send a message'),
            child: MergeSemantics(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 60),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    Expanded(child: rowBody),
                    AppIcon(AppGlyph.chat,
                        color: context.colors.accent),
                  ]),
                ),
              ),
            ),
          ),
        );
      }
      return MergeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: rowBody,
          ),
        ),
      );
    }
    return Padding(
      key: ValueKey('roster-answer-row-${person.personId}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          rowBody,
          const SizedBox(height: 8),
          EventReplyButtons(
            keyPrefix: 'roster-rsvp-${person.personId}',
            compact: true,
            selected:
                person.group == RosterGroup.awaiting ? null : person.group.code,
            onSelected: saving
                ? null
                : (choice) => _answerFor(person.personId!, choice),
          ),
        ],
      ),
    );
  }

  List<Widget> _content(BuildContext context, EventRoster roster) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final over = _over;
    final searchable = roster.total > rosterSearchAfter;
    final query = searchable ? _search.text.trim().toLowerCase() : '';
    final groups = [
      for (final group in RosterGroup.values)
        if (_only == null || _only == group)
          (
            group,
            [
              for (final person in roster.of(group))
                if (query.isEmpty ||
                    [person.name, person.nameNepali, person.nameEnglish].any((n) =>
                        n is String && n.toLowerCase().contains(query)))
                  person
            ]
          ),
    ].where((entry) => entry.$2.isNotEmpty).toList();
    Widget chip(RosterGroup? group, String label, int count) => ChoiceChip(
          key: ValueKey('roster-filter-${group?.name ?? 'all'}'),
          label: Text('$label ${rosterNumber(context, count)}'),
          selected: _only == group,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: (_) => setState(() => _only = group),
        );
    return [
      Text((widget.event['title'] as String? ?? context.launchText(ne: 'परिवारको कार्यक्रम', en: 'Family event')), style: theme.textTheme.titleLarge),
      Text(calendarEventDateLine(context, widget.event),
          style: theme.textTheme.bodySmall),
      const SizedBox(height: 8),
      RosterHeadCount(
          going: roster.of(RosterGroup.going).length, over: over),
      if (roster.showsPartyCounts) ...[
        const SizedBox(height: 8),
        EventPartyTotalBanner(
          peopleComing: roster.peopleComing,
          partyReplies: roster.partyReplies,
          possibleDoubleCount: roster.possibleDoubleCount,
        ),
      ],
      if (roster.total == 0) ...[
        const SizedBox(height: 24),
        Text(
            over
                ? copy(
                    ne: 'कसैको जवाफ आएन।', en: 'Nobody replied.')
                : copy(
                    ne: 'अहिलेसम्म कसैले जवाफ दिनुभएको छैन।',
                    en: 'Nobody has replied yet.'),
            textAlign: TextAlign.center),
      ] else ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
            key: const ValueKey('roster-copy'),
            onPressed: () => _copy(roster),
            icon: const AppIcon(AppGlyph.copy),
            label: Text(copy(ne: 'सूची कपी गर्नुहोस्', en: 'Copy list'))),
        if (!over &&
            widget.event['createdByUserId'] == widget.api.chatAccountId &&
            roster.of(RosterGroup.awaiting).any((person) => person.hasApp)) ...[
          const SizedBox(height: 8),
          RosterRemindButton(
              family: widget.family,
              api: widget.api,
              eventId: widget.event['id'] as String,
              waiting: roster
                  .of(RosterGroup.awaiting)
                  .where((person) => person.hasApp)
                  .length),
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 4, children: [
          chip(null, copy(ne: 'सबै', en: 'All'), roster.total),
          for (final group in RosterGroup.values)
            chip(group, group.label(context, over: over),
                roster.of(group).length),
        ]),
        if (searchable) ...[
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('roster-search'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                prefixIcon: const AppIcon(AppGlyph.search),
                labelText: copy(ne: 'नाम खोज्नुहोस्', en: 'Search a name')),
          ),
        ],
        if (groups.isEmpty) ...[
          const SizedBox(height: 24),
          Text(
              query.isEmpty
                  ? copy(
                      ne: 'यो समूहमा कोही हुनुहुन्न।',
                      en: 'Nobody in this group.')
                  : copy(
                      ne: 'यस्तो नाम भेटिएन।', en: 'No name matches.'),
              textAlign: TextAlign.center),
        ],
        for (final (group, people) in groups) ...[
          const SizedBox(height: 18),
          Semantics(
            header: true,
            child: Text(
                '${group.label(context, over: over)} · ${rosterNumber(context, people.length)}',
                style: theme.textTheme.titleMedium
                    ?.copyWith(color: context.colors.accent)),
          ),
          for (final person in people) _person(context, person),
        ],
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final roster = _roster;
    return Scaffold(
      appBar: AppBar(title: Text(rosterTitle(context, over: _over))),
      body: !calendarSessionCurrent
          ? Center(
              child: Text(calendarSessionChangedMessage(
                  nepali: context.usesNepali)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                    16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_failed) ...[
                    const SizedBox(height: 24),
                    Text(
                        copy(
                            ne: 'सूची लोड हुन सकेन।',
                            en: 'Could not load the list.'),
                        textAlign: TextAlign.center),
                    TextButton.icon(style: context.redWords, 
                        onPressed: _busy ? null : _load,
                        icon: const AppIcon(AppGlyph.refresh),
                        label: Text(
                            copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
                  ],
                  if (roster != null) ..._content(context, roster),
                ],
              ),
            ),
    );
  }
}
