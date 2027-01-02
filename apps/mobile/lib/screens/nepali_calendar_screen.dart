import 'events/several_remembrance_screen.dart';
import 'package:flutter/material.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/bs_calendar.dart';
import '../services/family_dates.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/several_events.dart';
import '../services/event_days.dart';
import 'events/days/day_words.dart';
import '../widgets/family_places_view.dart';
import 'calendar_event_detail_screen.dart';
import 'calendar_events_screen.dart';
import 'calendar_session_guard.dart';
import 'person_detail_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/look/page_action_button.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/page_header.dart';
import '../widgets/stale_notice.dart';
import '../widgets/nepal_day.dart';
import '../services/friendly_error.dart';
import '../widgets/family_date_picker.dart';
import '../widgets/look/calendar_day.dart';
import '../widgets/look/quiet_loading.dart';

class NepaliCalendarScreen extends StatefulWidget {
  const NepaliCalendarScreen({
    super.key,
    required this.api,
    this.showBackButton = true,
    this.messagesAction,
    this.header,
    this.now,
    this.scroll,
    this.changed,
    this.endRoom = 0,
    this.filterFamilyId,
    this.onFilterFamilyChanged,
    this.onSeveralUnsupported,
  });
  final GenealogyApiService api;

  /// Of the page, for a button that lies over it, with the room it needs after
  /// the last line.
  final ScrollController? scroll;
  final double endRoom;

  /// Says that events were added from outside, so the month is read again.
  final Listenable? changed;
  final bool showBackButton;
  final Widget? messagesAction;

  /// Shown above the month, inside the same scroll view.
  final Widget? header;

  /// Clock override for tests.
  final DateTime Function()? now;

  /// Shared family filter when embedded inside the Events tab.
  final String? filterFamilyId;
  final ValueChanged<String?>? onFilterFamilyChanged;
  final VoidCallback? onSeveralUnsupported;

  @override
  State<NepaliCalendarScreen> createState() => _NepaliCalendarScreenState();
}

typedef _AgendaEvent = ({
  String id,
  String title,
  bool cancelled,
  String? familyId,
  String? familyName,
  Map<dynamic, dynamic>? schedule,
});

class _NepaliCalendarScreenState extends State<NepaliCalendarScreen>
    with CalendarSessionGuard<NepaliCalendarScreen>, NepalDayWatcher {
  late BsDay _day;
  var _request = 0;
  var _loading = true;
  var _failed = false;
  var _events = <_AgendaEvent>[];
  var _eventDays = <String>{};

  /// DAYS-116: the events of several days that reach into this month.
  var _spans = <String, _AgendaEvent>{};
  var _birthdaysByDay = <String, List<FamilyDateItem>>{};
  var _severalByDay = <String, List<SeveralEventItem>>{};
  String? _localFilterFamilyId;
  bool _severalUnsupported = false;
  String? _loadedMonth;
  DateTime? _staleAt;
  late final AppLifecycleListener _onReturn;

  String? get _activeFilter =>
      widget.onFilterFamilyChanged != null ? widget.filterFamilyId : _localFilterFamilyId;

  bool get _useSeveral =>
      widget.api.familyPlaces.several && !_severalUnsupported;

  @override
  GenealogyApiService get calendarApi => widget.api;

  @override
  void initState() {
    super.initState();
    _day = BsDay.today(nepalNow()) ??
        (nepalNow().isBefore(BsDay.first.ad!) ? BsDay.first : BsDay.last);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
    // Somebody may have changed or cancelled something while the app was away.
    _onReturn = AppLifecycleListener(onResume: () {
      if (mounted) _load(refreshMonth: true, quiet: !_loading && !_failed);
    });
    widget.changed?.addListener(_readAgain);
    widget.api.familyPlaces.addListener(_placesChanged);
  }

  @override
  void didUpdateWidget(covariant NepaliCalendarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filterFamilyId != widget.filterFamilyId && _useSeveral) {
      _load(refreshMonth: true);
    }
  }

  void _placesChanged() {
    if (!mounted) return;
    if (_localFilterFamilyId != null &&
        !widget.api.familyPlaces.contains(_localFilterFamilyId!)) {
      _localFilterFamilyId = null;
    }
    _load(refreshMonth: true);
  }

  void _selectFilter(String? familyId) {
    if (widget.onFilterFamilyChanged != null) {
      widget.onFilterFamilyChanged!(familyId);
    } else {
      if (_localFilterFamilyId == familyId) return;
      setState(() => _localFilterFamilyId = familyId);
      _load(refreshMonth: true);
    }
  }

  void _readAgain() => _load(refreshMonth: true);

  @override
  void dispose() {
    widget.api.familyPlaces.removeListener(_placesChanged);
    widget.changed?.removeListener(_readAgain);
    _onReturn.dispose();
    super.dispose();
  }

  @override
  DateTime nepalNow() => widget.now?.call() ?? DateTime.now();

  /// A page left on "today" moves on with the day; a chosen day stays.
  @override
  void onNewNepalDay(DateTime previous) {
    final today = BsDay.today(nepalNow());
    if (today != null && _day.ad == previous) _select(today);
  }

  @override
  void clearCalendarSession() {
    _request++;
    _events = [];
    _eventDays = {};
    _spans = {};
    _birthdaysByDay = {};
    _severalByDay = {};
    _severalUnsupported = false;
    _loadedMonth = null;
    _staleAt = null;
    _loading = false;
    _failed = false;
  }

  Future<Map<String, dynamic>> _period(
      String source, String view, String date) async {
    final query =
        Uri(queryParameters: {'source': source, 'view': view, 'date': date})
            .query;
    return await widget.api.requestJson('/calendar/period?$query')
        as Map<String, dynamic>;
  }

  String _adIso(DateTime date) => date.toIso8601String().substring(0, 10);

  /// What was last seen of [month]: its marked days and the days opened in it.
  Future<
      ({
        Set<String> days,
        Map<String, dynamic> agendas,
        Map<String, _AgendaEvent> spans,
        DateTime at
      })?> _savedMonth(String month) async {
    final saved = await widget.api.lastSeen.get('calendar/$month');
    final value = saved?.value;
    if (saved == null || value is! Map) return null;
    return (
      days: {...(value['days'] as List).cast<String>()},
      agendas: Map<String, dynamic>.from(value['agendas'] as Map),
      spans: _spansOf(value['spans'] is List ? value['spans'] as List : const []),
      at: saved.at
    );
  }

  static _AgendaEvent _eventOf(Map row) => (
        id: row['id'] as String,
        title: row['title'] as String,
        cancelled: row['lifecycleState'] == 'CANCELLED',
        familyId: row['familyId'] as String?,
        familyName: row['familyName'] as String?,
        schedule: row['schedule'] is Map ? row['schedule'] as Map : null,
      );

  /// One entry for each event of several days among [rows].
  static Map<String, _AgendaEvent> _spansOf(Iterable<Object?> rows) => {
        for (final row in rows.whereType<Map>())
          if (EventSchedule.of(row) != null &&
              row['id'] is String &&
              row['title'] is String &&
              row['lifecycleState'] != 'CANCELLED')
            row['id'] as String: _eventOf(row)
      };

  /// The reader has a program of an event of several days on [day]; with
  /// [and], the same event has one on that day too.
  bool _spanned(DateTime day, {DateTime? and}) {
    DateTime utc(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    return _spans.values.any((event) {
      final schedule = EventSchedule.of({'schedule': event.schedule});
      return schedule != null &&
          schedule.covers(utc(day)) &&
          (and == null || schedule.covers(utc(and)));
    });
  }

  /// The chosen day's events, with those of several days that run through it.
  List<_AgendaEvent> get _dayEvents {
    final day = _day.ad!;
    final date = DateTime.utc(day.year, day.month, day.day);
    final shown = {for (final event in _events) event.id};
    return [
      for (final event in _events)
        // The list of the month knows more than a kept day does; and an event
        // of several days is listed on the reader's own days only.
        if (EventSchedule.of({'schedule': _spans[event.id]?.schedule})?.dates
                ?.contains(date) ==
            false)
          ...const <_AgendaEvent>[]
        else
          _spans[event.id] ?? event,
      for (final event in _spans.values)
        if (!shown.contains(event.id) &&
            EventSchedule.of({'schedule': event.schedule})?.covers(date) ==
                true)
          event,
    ];
  }

  static List<_AgendaEvent>? _agendaOf(Object? rows) => rows is List
      ? [
          for (final row in rows.whereType<Map>())
            _eventOf(row)
        ]
      : null;

  /// Loads calendar marks and the selected day's agenda from one `/me/events`
  /// stream when the account belongs to several families.
  Future<void> _loadSeveral({bool refreshMonth = false, bool quiet = false}) async {
    if (!checkCalendarSession()) return;
    final day = _day;
    final first = BsDay(day.year, day.month, 1);
    final filter = _activeFilter;
    final range = adMonthsForBsMonth(first);
    final request = ++_request;
    final loadMonth = refreshMonth || _loadedMonth != first.iso;
    bool latest() => mounted && request == _request && calendarSessionCurrent;

    if (!loadMonth) {
      final forDay = _severalByDay[day.iso] ?? const <SeveralEventItem>[];
      setState(() {
        _loading = false;
        _failed = false;
        _events = [
          for (final item in forDay)
            if (item.isEvent)
              (
                id: item.id,
                title: item.title ?? '',
                cancelled: item.isCancelled,
                familyId: item.familyId,
                familyName: item.familyName,
                schedule: item.span,
              ),
        ];
      });
      return;
    }

    if (!quiet) {
      setState(() {
        _loading = true;
        _failed = false;
        _staleAt = null;
        _events = [];
        _eventDays = {};
        _spans = {};
        _birthdaysByDay = {};
        _severalByDay = {};
        _loadedMonth = null;
      });
    }

    void applyItems(List<SeveralEventItem> items, {DateTime? staleAt}) {
      final byDay = <String, List<SeveralEventItem>>{};
      final days = <String>{};
      final birthdays = <String, List<FamilyDateItem>>{};
      final spans = _spansOf([
        for (final item in items)
          if (item.span != null)
            {
              ...item.toJson(),
              'title': item.title ?? '',
              'schedule': item.span
            }
      ]);
      for (final item in items) {
        final bs = item.bsDay;
        if (bs == null || bs.year != day.year || bs.month != day.month) {
          continue;
        }
        days.add(bs.iso);
        (byDay[bs.iso] ??= []).add(item);
        if (item.isBirthday || item.isRemembrance) {
          final dateItem = item.toDateItem(nepalNow());
          if (dateItem != null) (birthdays[bs.iso] ??= []).add(dateItem);
        }
      }
      final dayItems = byDay[day.iso] ?? const <SeveralEventItem>[];
      setState(() {
        _severalByDay = byDay;
        _eventDays = days;
        _spans = spans;
        _birthdaysByDay = birthdays;
        _events = [
          for (final item in dayItems)
            if (item.isEvent)
              (
                id: item.id,
                title: item.title ?? '',
                cancelled: item.isCancelled,
                familyId: item.familyId,
                familyName: item.familyName,
                schedule: item.span,
              ),
        ];
        _loadedMonth = first.iso;
        _loading = false;
        _failed = false;
        _staleAt = staleAt;
      });
    }

    if (!quiet) {
      final saved = await loadSavedSeveralEvents(
        widget.api,
        fromMonth: range.fromMonth,
        toMonth: range.toMonth,
        filterFamilyId: filter,
      );
      if (!latest()) return;
      if (saved != null) {
        applyItems(saved.page.items, staleAt: saved.at);
      }
    }

    var allItems = <SeveralEventItem>[];
    String? cursor;
    for (var pageIndex = 0; pageIndex < 5; pageIndex++) {
      final result = await loadSeveralEvents(
        widget.api,
        fromMonth: range.fromMonth,
        toMonth: range.toMonth,
        limit: 50,
        cursor: cursor,
        filterFamilyId: filter,
      );
      if (!latest()) return;
      if (result.unsupported) {
        setState(() => _severalUnsupported = true);
        widget.onSeveralUnsupported?.call();
        await _load(refreshMonth: true, quiet: quiet);
        return;
      }
      final page = result.page;
      if (page == null || page.eventsUnavailable || page.directoryUnavailable) {
        if (quiet && _loadedMonth != null) return;
        final saved = await loadSavedSeveralEvents(
          widget.api,
          fromMonth: range.fromMonth,
          toMonth: range.toMonth,
          filterFamilyId: filter,
        );
        if (!latest()) return;
        if (saved != null) {
          applyItems(saved.page.items, staleAt: saved.at);
        } else {
          setState(() {
            _loading = false;
            _failed = true;
            _events = [];
            _eventDays = {};
            _spans = {};
            _birthdaysByDay = {};
            _severalByDay = {};
          });
        }
        return;
      }
      allItems = mergeSeveralEventItems(allItems, page.items);
      if (!page.hasMore) break;
      cursor = page.nextCursor;
      if (pageIndex == 4) {
        // Bounded read still has more items; avoid showing a silently incomplete month.
        setState(() {
          _loading = false;
          _failed = true;
        });
        return;
      }
    }
    applyItems(allItems);
  }

  /// [quiet] reads again behind what is shown, and shows nothing until it has
  /// the answer.
  Future<void> _load({bool refreshMonth = false, bool quiet = false}) async {
    if (_useSeveral) {
      await _loadSeveral(refreshMonth: refreshMonth, quiet: quiet);
      return;
    }
    if (!checkCalendarSession()) return;
    final day = _day;
    final first = BsDay(day.year, day.month, 1);
    final firstAd = first.ad!;
    final lastAd = firstAd.add(Duration(days: day.daysInMonth! - 1));
    final request = ++_request;
    final loadMonth = refreshMonth || _loadedMonth != first.iso;
    if (!quiet) {
      setState(() {
        _loading = true;
        _failed = false;
        _staleAt = null;
        _events = [];
        if (loadMonth) {
          _eventDays = {};
          _spans = {};
          _loadedMonth = null;
        }
      });
    }
    bool latest() => mounted && request == _request && calendarSessionCurrent;
    final saved = await _savedMonth(first.iso);
    if (!latest()) return;
    final agenda = _agendaOf(saved?.agendas[day.iso]);
    if (saved != null && !quiet) {
      setState(() {
        if (loadMonth) {
          _eventDays = saved.days;
          _spans = saved.spans;
        }
        if (agenda != null) {
          _events = agenda;
          _loading = false;
        }
      });
    }
    try {
      final today = nepalTodayDate(nepalNow());
      final lastCovered = today.add(const Duration(days: 30));
      final loadBirthdays = loadMonth &&
          !lastAd.isBefore(today) &&
          !firstAd.isAfter(lastCovered);
      final birthdayFuture = loadBirthdays
          ? loadUpcomingBirthdays(widget.api, now: nepalNow())
          : null;
      final results = await Future.wait([
        _period('BS', 'DAY', day.iso),
        _period('AD', 'DAY', _adIso(day.ad!)),
        if (loadMonth) ...[
          _period('BS', 'MONTH', first.iso),
          _period(
              'AD', 'MONTH', _adIso(DateTime.utc(firstAd.year, firstAd.month))),
          if (firstAd.month != lastAd.month)
            _period(
                'AD', 'MONTH', _adIso(DateTime.utc(lastAd.year, lastAd.month))),
        ],
      ]);
      final birthdayResult =
          birthdayFuture == null ? null : await birthdayFuture;
      if (!mounted || request != _request || !calendarSessionCurrent) return;
      final events = <String, _AgendaEvent>{};
      for (final result in results.take(2)) {
        for (final event
            in (result['items'] as List).cast<Map<String, dynamic>>()) {
          events[event['id'] as String] = _eventOf(event);
        }
      }
      final markers = <String>{};
      for (var i = 2; i < results.length; i++) {
        for (final cell
            in (results[i]['days'] as List).cast<Map<String, dynamic>>()) {
          if ((cell['count'] as num) <= 0) continue;
          final date = cell['date'] as String;
          final bs =
              i == 2 ? BsDay.parse(date) : BsDay.fromAd(DateTime.parse(date));
          if (bs != null && bs.year == day.year && bs.month == day.month) {
            markers.add(bs.iso);
          }
        }
      }
      final spans = _spansOf([
        for (final result in results)
          if (result['items'] case final List rows) ...rows
      ]);
      final birthdays = <String, List<FamilyDateItem>>{};
      if (birthdayResult != null && birthdayResult.enabled) {
        for (final item in birthdayResult.items) {
          final bs = item.bsDay;
          if (bs == null) continue;
          (birthdays[bs.iso] ??= []).add(item);
        }
      }
      setState(() {
        _events = events.values.toList();
        if (loadMonth) {
          _eventDays = markers;
          _spans = spans;
          if (loadBirthdays) {
            _birthdaysByDay = birthdays;
          } else {
            _birthdaysByDay = {};
          }
          _loadedMonth = first.iso;
        }
        _loading = false;
        _staleAt = null;
      });
      final latestDays = _eventDays;
      await widget.api.lastSeen.put('calendar/${first.iso}', {
        'days': latestDays.toList(),
        if (_spans.isNotEmpty)
          'spans': [
            for (final event in _spans.values)
              {
                'id': event.id,
                'title': event.title,
                'schedule': event.schedule
              }
          ],
        'agendas': {
          ...?saved?.agendas,
          day.iso: [
            for (final event in events.values)
              {
                'id': event.id,
                'title': event.title,
                if (event.cancelled) 'lifecycleState': 'CANCELLED'
              }
          ],
        },
      });
    } catch (error) {
      if (const {403, 404}.contains(failureStatus(error))) {
        await widget.api.lastSeen.remove('calendar/${first.iso}');
      } else if (quiet) {
        // What is on the screen stays when a quiet read cannot get through.
        return;
      }
      final kept = await _savedMonth(first.iso);
      if (!latest()) return;
      final keptAgenda = _agendaOf(kept?.agendas[day.iso]);
      setState(() {
        _loading = false;
        if (kept != null && keptAgenda != null) {
          _events = keptAgenda;
          _staleAt = kept.at;
        } else {
          _events = [];
          if (kept == null) {
            _eventDays = {};
            _spans = {};
          }
          _failed = true;
        }
      });
    }
  }

  void _select(BsDay day) {
    if (day.iso == _day.iso) return;
    setState(() => _day = day);
    _load();
  }

  Future<void> _open(Widget screen, {bool refresh = true}) async {
    if (!checkCalendarSession()) return;
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => screen));
    if (mounted && refresh) await _load(refreshMonth: true);
  }

  @override
  Widget build(BuildContext context) {
    final today = BsDay.today(nepalNow());
    final todayButton = TextButton(style: context.redWords, 
      onPressed: today == null ? null : () => _select(today),
      child: Text(context.launchText(ne: 'आज', en: 'Today')),
    );
    final title =
        context.launchText(ne: 'पारिवारिक पात्रो', en: 'Family calendar');
    // Inside the Events tab the page starts with the tab's own header.
    final inTab = widget.header != null;
    return Scaffold(
      appBar: inTab
          ? null
          : AppBar(
              automaticallyImplyLeading: widget.showBackButton,
              // Smaller rather than cut, beside Today and messages.
              title: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(title),
              ),
              actions: [
                todayButton,
                if (widget.messagesAction != null) widget.messagesAction!,
                const SizedBox(width: 8),
              ],
            ),
      body: StatusShade(child: Builder(builder: (below) => ListView(
        controller: widget.scroll,
        padding: pageInsets(below,
            EdgeInsets.fromLTRB(0, inTab ? 0 : 8, 0, 24 + widget.endRoom)),
        children: [
          if (inTab)
            PageHeader(
                leading: widget.showBackButton ? const HeaderBack() : null,
                actions: [
                  // Pill button so "Today" / "आज" has room beside the round icons.
                  TextButton(
                    style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        minimumSize: const Size(48, 48),
                        shape: const StadiumBorder(),),
                    onPressed: today == null ? null : () => _select(today),
                    child: Text(context.launchText(ne: 'आज', en: 'Today')),
                  ),
                  if (widget.messagesAction != null) widget.messagesAction!
                ],
                child: PageTitle(title,
                    subtitle: todayLine(context, widget.now?.call()),
                    showLogo: !widget.showBackButton)),
          ...[
          if (inTab) widget.header!,
          if (_useSeveral) ...[
            _clear(FamilyFilterChips(
              api: widget.api,
              selectedFamilyId: _activeFilter,
              onSelect: _selectFilter,
            )),
            const SizedBox(height: 10),
          ],

          if (_staleAt != null)
            _clear(StaleNotice(
                savedAt: _staleAt!,
                onRetry: () => _load(refreshMonth: true))),
          _month(context, today),
          const SizedBox(height: 24),
          _agenda(context),
          if (calendarSessionCurrent) ...[
            const SizedBox(height: 8),
            _clear(RowsCard(children: [
              LinkRow(
                key: const ValueKey('calendar-change-events'),
                glyph: AppGlyph.edit,
                title: context.launchText(
                    ne: 'कार्यक्रम थप्ने वा बदल्ने',
                    en: 'Add or change events'),
                onTap: () => _open(CalendarEventsScreen(
                  apiService: widget.api,
                  preferredAdDate: _day.ad,
                )),
              ),
              LinkRow(
                key: const ValueKey('calendar-find-events'),
                glyph: AppGlyph.search,
                title: context.launchText(
                    ne: 'वर्ष र महिनाबाट कार्यक्रम खोज्ने',
                    en: 'Find events by year and month'),
                onTap: () => _open(CalendarBrowseScreen(api: widget.api),
                    refresh: false),
              ),
            ])),
          ],
        ].map((child) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: child)),
        ],
      ))),
    );
  }

  Widget _agenda(BuildContext context) {
    final theme = Theme.of(context);
    final dayEvents = _dayEvents;
    final dayBirthdays = _birthdaysByDay[_day.iso] ?? const <FamilyDateItem>[];
    final remembranceIds = {
      for (final item in _severalByDay[_day.iso] ?? const <SeveralEventItem>[])
        if (item.isRemembrance) '${item.familyId}|${item.id}',
    };
    return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.launchText(ne: 'यस दिनमा', en: 'On this day'),
                style: theme.textTheme.titleLarge),
            _clear(Text(
                '${context.bsDate(_day)} · ${friendlyWeekdayDate(_day.ad!, nepali: context.usesNepali)}',
                style: theme.textTheme.bodySmall)),
            const SizedBox(height: 12),
            if (!calendarSessionCurrent)
              Text(context.launchText(
                ne: 'कार्यक्रम हेर्न फेरि साइन इन गरेर पात्रो खोल्नुहोस्।',
                en: 'Open the calendar from your active session to see family events.',
              ))
            else if (_loading) ...[
              const LoadingRows(count: 1),
            ] else if (_failed) ...[
              Text(context.launchText(
                  ne: 'कार्यक्रम लोड गर्न सकिएन।',
                  en: 'Could not load family events.')),
              _clear(TextButton(style: context.redWords, 
                onPressed: _load,
                child: Text(context.launchText(
                    ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
              )),
            ] else if (dayEvents.isEmpty && dayBirthdays.isEmpty)
              Text(context.launchText(
                  ne: 'यस दिन कुनै पारिवारिक कार्यक्रम छैन।',
                  en: 'No family events for this day.'))
            else ...[
              RowsCard(children: [
                for (final birthday in dayBirthdays)
                  _clear(ListTile(
                    key: ValueKey('calendar-birthday-${birthday.id}'),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    leading: AppIcon(
                        remembranceIds.contains(
                                '${birthday.familyId}|${birthday.id}')
                            ? AppGlyph.sunset
                            : AppGlyph.cake,
                        color: context.colors.accent),
                    title: Text(birthday.displayTitle(context)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_useSeveral && birthday.familyId != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 3, top: 2),
                            child: FamilyTag(
                              api: widget.api,
                              familyId: birthday.familyId!,
                              label: severalFamilyLabel(
                                widget.api,
                                birthday.familyId!,
                                birthday.familyName ?? '',
                                nepali: context.usesNepali,
                              ),
                            ),
                          ),
                        Text(
                          remembranceIds.contains(
                                  '${birthday.familyId}|${birthday.id}')
                              ? context.launchText(
                                  ne: 'सम्झना दिन', en: 'Remembrance day')
                              : context.launchText(
                                  ne: 'जन्मदिन', en: 'Birthday'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                    trailing: const RowArrow(),
                    onTap: () => _open(remembranceIds.contains(
                            '${birthday.familyId}|${birthday.id}')
                        ? SeveralRemembranceScreen(
                            api: widget.api,
                            item: _severalByDay[_day.iso]!.firstWhere((item) =>
                                item.isRemembrance && item.id == birthday.id &&
                                item.familyId == birthday.familyId),
                          )
                        : PersonDetailScreen(
                      personId: birthday.id,
                      apiService: widget.api,
                      familyId: birthday.familyId,
                    )),
                  )),
                for (final event in dayEvents)
                  _clear(ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    leading: event.cancelled
                        ? AppIcon(AppGlyph.eventOff, color: context.colors.muted)
                        : AppIcon(AppGlyph.event, color: context.colors.accent),
                    title: Text(
                        event.title.isEmpty
                            ? context.launchText(
                                ne: 'पारिवारिक कार्यक्रम', en: 'Family event')
                            : event.title,
                        style: event.cancelled
                            ? TextStyle(
                                color: context.colors.muted,
                                decoration: TextDecoration.lineThrough)
                            : null),
                    subtitle: event.cancelled ||
                            event.schedule != null ||
                            (_useSeveral && event.familyId != null)
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_useSeveral && event.familyId != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2, bottom: 2),
                                  child: FamilyTag(
                                    api: widget.api,
                                    familyId: event.familyId!,
                                    label: severalFamilyLabel(
                                      widget.api,
                                      event.familyId!,
                                      event.familyName ?? '',
                                      nepali: context.usesNepali,
                                    ),
                                  ),
                                ),
                              if (EventSchedule.of({'schedule': event.schedule})
                                  case final schedule?) ...[
                                Text(daySpan(context, schedule),
                                    style: theme.textTheme.bodySmall),
                                if (nextProgramLine(context, schedule)
                                    case final next?)
                                  Text(next, style: theme.textTheme.bodySmall),
                              ],
                              if (event.cancelled)
                                Text(
                                    context.launchText(
                                        ne: 'कार्यक्रम रद्द भयो', en: 'Cancelled'),
                                    style: TextStyle(
                                        color: context.colors.accent,
                                        fontWeight: FontWeight.w600)),
                            ],
                          )
                        : null,
                    trailing: const RowArrow(),
                    onTap: () => _open(CalendarEventDetailScreen(
                      api: widget.api,
                      eventId: event.id,
                      familyId: event.familyId,
                    )),
                  )),
              ]),
            ],
          ],
        );
  }

  Widget _month(BuildContext context, BsDay? today) {
    final theme = Theme.of(context);
    final first = BsDay(_day.year, _day.month, 1).ad!;
    final count = _day.daysInMonth!;
    final last = first.add(Duration(days: count - 1));
    final previous = BsDay.fromAd(first.subtract(const Duration(days: 1)));
    final next = BsDay.fromAd(last.add(const Duration(days: 1)));
    final offset = first.weekday % 7;
    return Column(children: [
      _clear(Row(children: [
        IconButton(
          tooltip:
              context.launchText(ne: 'अघिल्लो महिना', en: 'Previous month'),
          onPressed: previous == null
              ? null
              : () => _select(BsDay(previous.year, previous.month, 1)),
          icon: const AppIcon(AppGlyph.back),
        ),
        Expanded(
          child: TextButton(
            key: const ValueKey('calendar-choose-month'),
            onPressed: _chooseMonth,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(
                    '${context.bsMonthName(_day.month)} ${context.bsNumber(_day.year)}',
                    style: theme.textTheme.headlineSmall),
                const SizedBox(width: 4),
                const AppIcon(AppGlyph.expand, size: 24),
              ]),
            ),
          ),
        ),
        IconButton(
          tooltip: context.launchText(ne: 'अर्को महिना', en: 'Next month'),
          onPressed: next == null ? null : () => _select(next),
          icon: const RowArrow(),
        ),
      ])),
      _clear(Text(
          '${friendlyDate(first, nepali: context.usesNepali)} – ${friendlyDate(last, nepali: context.usesNepali)}',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall)),
      const SizedBox(height: 12),
      _clear(CalendarWeekdays(context.bsWeekdays)),
      for (var row = 0; row < offset + count; row += 7)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(children: [
            for (var col = 0; col < 7; col++)
              Expanded(
                  child: _cell(context, row + col - offset + 1, count, today)),
          ]),
        ),
    ]);
  }

  Future<void> _chooseMonth() async {
    final picked = await showFamilyDatePicker(context,
        initial: _day.ad,
        first: BsDay.first.ad!,
        last: BsDay.last.ad!,
        startWithYear: true,
        now: nepalNow);
    final day = picked == null ? null : BsDay.fromAd(picked.ad);
    if (mounted && day != null) _select(day);
  }

  Widget _cell(BuildContext context, int number, int count, BsDay? today) {
    if (number < 1 || number > count) return const SizedBox(height: 48);
    final day = BsDay(_day.year, _day.month, number);
    final isToday = day.iso == today?.iso;
    final hasEvents = _eventDays.contains(day.iso);
    final hasBirthdays = _birthdaysByDay[day.iso]?.isNotEmpty == true;
    final date = day.ad!;
    final spanned = _spanned(date);
    final cell = CalendarDay(
      key: ValueKey('bs-calendar-day-${day.iso}'),
      number: context.bsNumber(number),
      // Always in English digits, so the two dates are never mixed up.
      other: '${day.ad!.day}',
      otherKey: ValueKey('ad-day-${day.iso}'),
      selected: number == _day.day,
      today: isToday,
      marked: hasEvents || hasBirthdays,
      label: [
        context.bsDate(day),
        MaterialLocalizations.of(context).formatFullDate(day.ad!),
        if (isToday) context.launchText(ne: 'आज', en: 'Today'),
        if (hasEvents || spanned)
          context.launchText(ne: 'कार्यक्रम छन्', en: 'Has family events'),
        if (hasBirthdays)
          context.launchText(ne: 'जन्मदिन छन्', en: 'Has birthdays'),
      ].join(', '),
      onTap: () => _select(day),
    );
    if (!spanned) return _clear(cell);
    // One thin line over the days of an event of several.
    return _clear(LayoutBuilder(
        builder: (context, box) => Stack(children: [
              cell,
              Positioned(
                  key: ValueKey('day-span-${day.iso}'),
                  top: 0,
                  height: 2,
                  left: _spanned(date,
                          and: date.subtract(const Duration(days: 1)))
                      ? 0
                      : box.maxWidth * .25,
                  right: _spanned(date, and: date.add(const Duration(days: 1)))
                      ? 0
                      : box.maxWidth * .25,
                  child: const IgnorePointer(
                      child: ColoredBox(color: AppTheme.gold))),
            ])));
  }

  static Widget _clear(Widget child) =>
      MetaData(metaData: keepClearOfPageButton, child: child);
}
