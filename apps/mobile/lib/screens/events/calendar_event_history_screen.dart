import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/bs_calendar.dart';
import '../../services/calendar_time.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../calendar_session_guard.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../theme/app_theme.dart';

/// Who changed what, for people who manage the event.
class CalendarEventHistoryScreen extends StatefulWidget {
  const CalendarEventHistoryScreen(
      {super.key, required this.api, required this.eventId});

  final GenealogyApiService api;
  final String eventId;

  @override
  State<CalendarEventHistoryScreen> createState() =>
      _CalendarEventHistoryScreenState();
}

class _CalendarEventHistoryScreenState extends State<CalendarEventHistoryScreen>
    with CalendarSessionGuard<CalendarEventHistoryScreen> {
  @override
  GenealogyApiService get calendarApi => widget.api;

  List<Map<String, dynamic>>? _rows;
  bool _busy = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void clearCalendarSession() {
    _rows = null;
    _busy = false;
    _failed = false;
  }

  Future<void> _load() async {
    if (_busy || !checkCalendarSession()) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final rows = await widget.api.getCalendarEventHistory(widget.eventId);
      if (checkCalendarSession()) setState(() => _rows = rows);
    } catch (_) {
      if (checkCalendarSession()) setState(() => _failed = true);
    } finally {
      if (checkCalendarSession()) setState(() => _busy = false);
    }
  }

  String _action(BuildContext context, Object? action) {
    final copy = context.launchText;
    return switch (action) {
      'CALENDAR_EVENT_CREATED' => copy(ne: 'कार्यक्रम बनाइयो', en: 'Created'),
      'CALENDAR_EVENT_UPDATED' =>
        copy(ne: 'विवरण परिवर्तन गरियो', en: 'Changed'),
      'CALENDAR_EVENT_CANCELLED' =>
        copy(ne: 'कार्यक्रम रद्द गरियो', en: 'Cancelled'),
      _ => copy(ne: 'अद्यावधिक गरियो', en: 'Updated'),
    };
  }

  String _whenText(BuildContext context, Map<String, dynamic> row) {
    final nepali = context.usesNepali;
    final raw = row['createdAt'] as String;
    final parsed = DateTime.tryParse(raw);
    final day = parsed == null
        ? null
        : (parsed.isUtc ? nepalWallClock(parsed) : parsed);
    final bs = day == null
        ? null
        : BsDay.fromAd(DateTime.utc(day.year, day.month, day.day));
    final when = friendlyDateTime(raw, nepali: nepali);
    final parts = [
      if (bs != null) context.bsDate(bs),
      when,
      if (row['actorKind'] == 'SYSTEM')
        context.launchText(ne: 'प्रणाली', en: 'System'),
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final nepali = context.usesNepali;
    final copy = context.launchText;
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(
          leading: Navigator.maybeOf(context)?.canPop() == true
              ? IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => Navigator.maybeOf(context)?.pop(),
                  icon: const AppIcon(AppGlyph.back, size: 24),
                )
              : null,
          title: Text(copy(ne: 'कार्यक्रम इतिहास', en: 'Event history'))),
      body: !calendarSessionCurrent
          ? Center(
              child: Text(calendarSessionChangedMessage(nepali: nepali)))
          : ListView(padding: const EdgeInsets.all(20), children: [
              if (_busy) const LinearProgressIndicator(),
              if (_failed)
                HeritageEmpty(
                  icon: Icons.history,
                  message: copy(
                    ne: 'इतिहास अहिले खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।',
                    en: 'We could not load the history right now. Please try again.',
                  ),
                  action: TextButton.icon(
                    onPressed: _busy ? null : _load,
                    icon: const Icon(Icons.refresh),
                    label: Text(
                        copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
                  ),
                ),
              if (!_failed && rows != null && rows.isEmpty)
                HeritageEmpty(
                  icon: Icons.history,
                  message: copy(
                    ne: 'यस कार्यक्रममा अहिलेसम्म कुनै परिवर्तन भएको छैन।',
                    en: 'No changes have been made to this event yet.',
                  ),
                ),
              for (final row in rows ?? <Map<String, dynamic>>[])
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  leading: AppIcon(AppGlyph.clock,
                      color: context.colors.accent),
                  title: Text(
                      '${copy(ne: 'क्रम', en: 'Update')} ${localDigits('${row['version']}', nepali: nepali)} · ${_action(context, row['action'])}'),
                  subtitle: row['createdAt'] is String
                      ? Text(
                          _whenText(context, row),
                          style: Theme.of(context).textTheme.bodySmall)
                      : (row['actorKind'] == 'SYSTEM'
                          ? Text(
                              copy(ne: 'प्रणाली', en: 'System'),
                              style: Theme.of(context).textTheme.bodySmall)
                          : null),
                ),
            ]),
    );
  }
}
