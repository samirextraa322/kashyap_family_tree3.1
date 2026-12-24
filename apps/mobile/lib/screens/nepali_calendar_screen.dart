import 'package:flutter/material.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/bs_calendar.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import 'calendar_event_detail_screen.dart';
import 'calendar_events_screen.dart';
import 'calendar_session_guard.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/stale_notice.dart';
import '../widgets/nepal_day.dart';
import '../services/friendly_error.dart';

class NepaliCalendarScreen extends StatefulWidget {
  const NepaliCalendarScreen({
    super.key,
    required this.api,
    this.showBackButton = true,
    this.messagesAction,
    this.header,
    this.now,
  });
  final GenealogyApiService api;
  final bool showBackButton;
  final Widget? messagesAction;

  /// Shown above the month, inside the same scroll view.
  final Widget? header;

  /// Clock override for tests.
  final DateTime Function()? now;

  @override
  State<NepaliCalendarScreen> createState() => _NepaliCalendarScreenState();
}

typedef _AgendaEvent = ({String id, String title});

class _NepaliCalendarScreenState extends State<NepaliCalendarScreen>
    with CalendarSessionGuard<NepaliCalendarScreen>, NepalDayWatcher {
  late BsDay _day;
  var _request = 0;
  var _loading = true;
  var _failed = false;
  var _events = <_AgendaEvent>[];
  var _eventDays = <String>{};
  String? _loadedMonth;
  DateTime? _staleAt;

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
  Future<({Set<String> days, Map<String, dynamic> agendas, DateTime at})?>
      _savedMonth(String month) async {
    final saved = await widget.api.lastSeen.get('calendar/$month');
    final value = saved?.value;
    if (saved == null || value is! Map) return null;
    return (
      days: {...(value['days'] as List).cast<String>()},
      agendas: Map<String, dynamic>.from(value['agendas'] as Map),
      at: saved.at
    );
  }

  static List<_AgendaEvent>? _agendaOf(Object? rows) => rows is List
      ? [
          for (final row in rows.whereType<Map>())
            (id: row['id'] as String, title: row['title'] as String)
        ]
      : null;

  Future<void> _load({bool refreshMonth = false}) async {
    if (!checkCalendarSession()) return;
    final day = _day;
    final first = BsDay(day.year, day.month, 1);
    final firstAd = first.ad!;
    final lastAd = firstAd.add(Duration(days: day.daysInMonth! - 1));
    final request = ++_request;
    final loadMonth = refreshMonth || _loadedMonth != first.iso;
    setState(() {
      _loading = true;
      _failed = false;
      _staleAt = null;
      _events = [];
      if (loadMonth) {
        _eventDays = {};
        _loadedMonth = null;
      }
    });
    bool latest() => mounted && request == _request && calendarSessionCurrent;
    final saved = await _savedMonth(first.iso);
    if (!latest()) return;
    final agenda = _agendaOf(saved?.agendas[day.iso]);
    if (saved != null) {
      setState(() {
        if (loadMonth) _eventDays = saved.days;
        if (agenda != null) {
          _events = agenda;
          _loading = false;
        }
      });
    }
    try {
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
      if (!mounted || request != _request || !calendarSessionCurrent) return;
      final events = <String, _AgendaEvent>{};
      for (final result in results.take(2)) {
        for (final event
            in (result['items'] as List).cast<Map<String, dynamic>>()) {
          final id = event['id'] as String;
          events[id] = (id: id, title: event['title'] as String);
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
      setState(() {
        _events = events.values.toList();
        if (loadMonth) {
          _eventDays = markers;
          _loadedMonth = first.iso;
        }
        _loading = false;
      });
      final latestDays = _eventDays;
      await widget.api.lastSeen.put('calendar/${first.iso}', {
        'days': latestDays.toList(),
        'agendas': {
          ...?saved?.agendas,
          day.iso: [
            for (final event in events.values)
              {'id': event.id, 'title': event.title}
          ],
        },
      });
    } catch (error) {
      if (const {403, 404}.contains(failureStatus(error))) {
        await widget.api.lastSeen.remove('calendar/${first.iso}');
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
          if (kept == null) _eventDays = {};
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
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.showBackButton,
        // Smaller rather than cut, beside Today and messages on a narrow phone.
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(context.launchText(
              ne: 'पारिवारिक पात्रो', en: 'Family calendar')),
        ),
        actions: [
          TextButton(
            onPressed: today == null ? null : () => _select(today),
            child: Text(context.launchText(ne: 'आज', en: 'Today')),
          ),
          if (widget.messagesAction != null) widget.messagesAction!,
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          if (widget.header != null) widget.header!,
          if (_staleAt != null)
            StaleNotice(
                savedAt: _staleAt!,
                onRetry: () => _load(refreshMonth: true)),
          _month(context, today),
          const SizedBox(height: 16),
          _agenda(context),
          if (calendarSessionCurrent) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _open(CalendarEventsScreen(
                    apiService: widget.api,
                    preferredAdDate: _day.ad,
                  )),
                  icon: const AppIcon(AppGlyph.event, size: 20),
                  label: Text(context.launchText(
                      ne: 'कार्यक्रम व्यवस्थापन', en: 'Manage events')),
                ),
                TextButton.icon(
                  onPressed: () => _open(CalendarBrowseScreen(api: widget.api),
                      refresh: false),
                  icon: const Icon(Icons.filter_list),
                  label: Text(context.launchText(
                      ne: 'कार्यक्रम खोज्नुहोस्', en: 'Browse events')),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _agenda(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.launchText(ne: 'यस दिनमा', en: 'On this day'),
                style: theme.textTheme.titleMedium),
            Text(context.bsDate(_day), style: theme.textTheme.titleSmall),
            Text(MaterialLocalizations.of(context).formatFullDate(_day.ad!),
                style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            if (!calendarSessionCurrent)
              Text(context.launchText(
                ne: 'कार्यक्रम हेर्न सक्रिय सत्रबाट पात्रो खोल्नुहोस्।',
                en: 'Open the calendar from your active session to see family events.',
              ))
            else if (_loading) ...[
              Text(context.launchText(
                  ne: 'कार्यक्रम लोड हुँदैछन्…', en: 'Loading family events…')),
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ] else if (_failed) ...[
              Text(context.launchText(
                  ne: 'कार्यक्रम लोड गर्न सकिएन।',
                  en: 'Could not load family events.')),
              TextButton(
                onPressed: _load,
                child: Text(context.launchText(
                    ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
              ),
            ] else if (_events.isEmpty)
              Text(context.launchText(
                  ne: 'यस दिन कुनै पारिवारिक कार्यक्रम छैन।',
                  en: 'No family events for this day.'))
            else
              for (final event in _events)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: AppIcon(AppGlyph.event,
                      color: context.colors.accent),
                  title: Text(event.title),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(CalendarEventDetailScreen(
                      api: widget.api, eventId: event.id)),
                ),
          ],
        ),
      ),
    );
  }

  Widget _month(BuildContext context, BsDay? today) {
    final theme = Theme.of(context);
    final ad = MaterialLocalizations.of(context);
    final first = BsDay(_day.year, _day.month, 1).ad!;
    final count = _day.daysInMonth!;
    final last = first.add(Duration(days: count - 1));
    final previous = BsDay.fromAd(first.subtract(const Duration(days: 1)));
    final next = BsDay.fromAd(last.add(const Duration(days: 1)));
    final offset = first.weekday % 7;
    return Card(
      color: context.colors.surface,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(children: [
          Row(children: [
            IconButton(
              tooltip:
                  context.launchText(ne: 'अघिल्लो महिना', en: 'Previous month'),
              onPressed: previous == null
                  ? null
                  : () => _select(BsDay(previous.year, previous.month, 1)),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
                child: Text(context.bsMonthYear(_day),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall)),
            IconButton(
              tooltip: context.launchText(ne: 'अर्को महिना', en: 'Next month'),
              onPressed: next == null ? null : () => _select(next),
              icon: const Icon(Icons.chevron_right),
            ),
          ]),
          Text('${ad.formatShortDate(first)} – ${ad.formatShortDate(last)}',
              textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          Wrap(
            spacing: 12,
            alignment: WrapAlignment.center,
            children: [
              DropdownButton<int>(
                value: _day.year,
                items: [
                  for (final year in BsDay.supportedYears)
                    DropdownMenuItem(
                        value: year,
                        child: Text(context.launchText(
                            ne: 'वि.सं. ${context.bsNumber(year)}',
                            en: '$year BS')))
                ],
                onChanged: (year) {
                  if (year != null) _select(BsDay(year, _day.month, 1));
                },
              ),
              DropdownButton<int>(
                value: _day.month,
                items: [
                  for (var month = 1; month <= 12; month++)
                    DropdownMenuItem(
                        value: month, child: Text(context.bsMonthName(month)))
                ],
                onChanged: (month) {
                  if (month != null) _select(BsDay(_day.year, month, 1));
                },
              ),
            ],
          ),
          Row(children: [
            for (final name in context.bsWeekdays)
              Expanded(
                  child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(name, style: theme.textTheme.labelSmall),
              )),
          ]),
          const SizedBox(height: 8),
          for (var row = 0; row < offset + count; row += 7)
            Row(children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                    child:
                        _cell(context, row + col - offset + 1, count, today)),
            ]),
        ]),
      ),
    );
  }

  Widget _cell(BuildContext context, int number, int count, BsDay? today) {
    if (number < 1 || number > count) return const SizedBox(height: 48);
    final day = BsDay(_day.year, _day.month, number);
    final selected = number == _day.day;
    final isToday = day.iso == today?.iso;
    final hasEvents = _eventDays.contains(day.iso);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = [
      context.bsDate(day),
      MaterialLocalizations.of(context).formatFullDate(day.ad!),
      if (isToday) context.launchText(ne: 'आज', en: 'Today'),
      if (hasEvents)
        context.launchText(ne: 'कार्यक्रम छन्', en: 'Has family events'),
    ].join(', ');
    return Semantics(
      key: ValueKey('bs-calendar-day-${day.iso}'),
      selected: selected,
      button: true,
      label: label,
      onTap: () => _select(day),
      child: ExcludeSemantics(
        child: Material(
          color: selected ? colors.primaryContainer : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: isToday ? BorderSide(color: colors.primary) : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _select(day),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(context.bsNumber(number),
                          style: theme.textTheme.titleMedium?.copyWith(
                            height: 1.2,
                            fontWeight: isToday || selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: selected
                                ? colors.onPrimaryContainer
                                : colors.onSurface,
                          )),
                    ),
                    // The English date, small and always in English digits so
                    // the two dates are never mixed up. The event dot sits
                    // right under its own day.
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (hasEvents)
                            Align(
                                // Beside "Jan 1", under its day otherwise.
                                alignment: day.ad!.day == 1
                                    ? Alignment.centerLeft
                                    : Alignment.center,
                                heightFactor: 1,
                                child: Icon(Icons.circle,
                                    size: 6, color: colors.primary)),
                          Align(
                            alignment: Alignment.centerRight,
                            heightFactor: 1,
                            child: Text(adCellDay(day.ad!),
                                key: ValueKey('ad-day-${day.iso}'),
                                maxLines: 1,
                                // The full date is in the label and below the
                                // month; big text would not fit seven columns.
                                textScaler: MediaQuery.textScalerOf(context)
                                    .clamp(maxScaleFactor: 1.3),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontSize: 11,
                                  height: 1.2,
                                  color: selected
                                      ? colors.onPrimaryContainer
                                      : context.colors.muted,
                                )),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
