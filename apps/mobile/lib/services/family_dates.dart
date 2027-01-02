import 'package:flutter/widgets.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import 'bs_calendar.dart';
import 'event_days.dart';
import 'calendar_time.dart';
import 'friendly_error.dart';
import 'friendly_time.dart';
import 'genealogy_api_service.dart';

enum FamilyDateKind { birthday, event }

enum FamilyDateBucket { today, tomorrow, thisWeek, later }

/// A close relative (verified parent, child, or current spouse) without an
/// active account who still needs an RSVP reply for an event.
class FamilyDateProxyInvite {
  final String personId;
  final String displayName;
  final String displayNameNepali;
  final String displayNameEnglish;

  const FamilyDateProxyInvite({
    required this.personId,
    required this.displayName,
    this.displayNameNepali = '',
    this.displayNameEnglish = '',
  });

  String nameFor({required bool nepali}) {
    final preferred = (nepali ? displayNameNepali : displayNameEnglish).trim();
    if (preferred.isNotEmpty && preferred != 'Member') return preferred;
    final fallback = (nepali ? displayNameEnglish : displayNameNepali).trim();
    if (fallback.isNotEmpty && fallback != 'Member') return fallback;
    final primary = displayName.trim();
    if (primary.isNotEmpty && primary != 'Member') return primary;
    return nepali ? 'सदस्य' : 'Member';
  }
}

/// One upcoming birthday or visible calendar event on a Nepal-time date.
/// Birthdays never carry an age or birth year.
class FamilyDateItem {
  final FamilyDateKind kind;
  final String id;
  final String title;
  /// A birthday name in each language, when the server has it.
  final String titleNe;
  final String titleEn;
  final String nepalDateYmd;
  final int daysAway;
  final String? startsAt;
  final String? solarDate;
  final bool isAllDay;
  final String? venue;
  final String? myRsvp;
  final bool isPrivate;
  final List<FamilyDateProxyInvite> pendingProxyInvites;
  final Map<String, dynamic>? rawEvent;

  /// DAYS-116: set for an event of several days.
  EventSchedule? get schedule => EventSchedule.of(rawEvent);

  /// The name of the reader's next program, when the event has a list.
  String? programName(bool nepali) => schedule?.upcoming()?.name(nepali);

  /// The birthday person's photo, only when the server lets this member see it.
  final String? photoVersion;

  /// Source family when shown in an aggregate several-family list.
  final String? familyId;
  final String? familyName;

  const FamilyDateItem({
    required this.kind,
    required this.id,
    required this.title,
    this.titleNe = '',
    this.titleEn = '',
    required this.nepalDateYmd,
    required this.daysAway,
    this.startsAt,
    this.solarDate,
    this.isAllDay = false,
    this.venue,
    this.myRsvp,
    this.isPrivate = false,
    this.pendingProxyInvites = const [],
    this.rawEvent,
    this.photoVersion,
    this.canMessage = true,
    this.familyId,
    this.familyName,
  });

  /// False when the server says a message could not reach this person.
  final bool canMessage;

  bool get isBirthday => kind == FamilyDateKind.birthday;

  /// True when the signed-in account created this event.
  bool isOwnEvent(String? viewerAccountId) =>
      !isBirthday &&
      viewerAccountId != null &&
      rawEvent?['createdByUserId'] == viewerAccountId;

  /// An event with a clock time whose end, or start when no end is known, has
  /// gone by.
  bool hasPassed(DateTime now) {
    if (isBirthday || isAllDay) return false;
    final end = rawEvent?['endsAt'];
    final at = DateTime.tryParse((end is String ? end : startsAt) ?? '');
    return at != null && at.isBefore(now);
  }

  FamilyDateItem _in(int days) => _copy(daysAway: days);

  FamilyDateItem answered(String response) => _copy(
        myRsvp: response,
        rawEvent: rawEvent == null ? null : {...rawEvent!, 'myRsvp': response},
      );

  FamilyDateItem _copy(
          {int? daysAway, String? myRsvp, Map<String, dynamic>? rawEvent}) =>
      FamilyDateItem(
        kind: kind,
        id: id,
        title: title,
        titleNe: titleNe,
        titleEn: titleEn,
        nepalDateYmd: nepalDateYmd,
        daysAway: daysAway ?? this.daysAway,
        startsAt: startsAt,
        solarDate: solarDate,
        isAllDay: isAllDay,
        venue: venue,
        myRsvp: myRsvp ?? this.myRsvp,
        isPrivate: isPrivate,
        pendingProxyInvites: pendingProxyInvites,
        rawEvent: rawEvent ?? this.rawEvent,
        photoVersion: photoVersion,
        canMessage: canMessage,
        familyId: familyId,
        familyName: familyName,
      );

  FamilyDateBucket get bucket {
    if (daysAway <= 0) return FamilyDateBucket.today;
    if (daysAway == 1) return FamilyDateBucket.tomorrow;
    if (daysAway <= 6) return FamilyDateBucket.thisWeek;
    return FamilyDateBucket.later;
  }

  String displayTitle(BuildContext context) {
    final own = (context.usesNepali ? titleNe : titleEn).trim();
    final trimmed = own.isNotEmpty ? own : title.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return isBirthday
        ? context.launchText(ne: 'परिवारको सदस्य', en: 'Family member')
        : context.launchText(ne: 'पारिवारिक कार्यक्रम', en: 'Family event');
  }

  String relativeDayLabel(BuildContext context) {
    if (daysAway <= 0) return context.launchText(ne: 'आज', en: 'Today');
    if (daysAway == 1) return context.launchText(ne: 'भोलि', en: 'Tomorrow');
    return context.launchText(
      ne: '${context.bsNumber(daysAway)} दिनमा',
      en: 'In $daysAway days',
    );
  }

  /// The same start on this phone's clock, when it is not on Nepal time.
  String? yourTime(BuildContext context) => isBirthday
      ? null
      : yourTimeLine(startsAt, nepali: context.usesNepali, allDay: isAllDay);

  /// The Nepali day this falls on; null outside the calendar table.
  BsDay? get bsDay {
    final recorded = solarDate == null ? null : BsDay.parse(solarDate!);
    if (recorded != null) return recorded;
    final ad = parseIsoDateOnly(nepalDateYmd);
    return ad == null ? null : BsDay.fromAd(DateTime.utc(ad.year, ad.month, ad.day));
  }

  /// The Nepali date, then the Western one. A row whose date tile already shows
  /// the Nepali day passes [besideTile].
  String formattedDate(BuildContext context,
      {Duration? deviceOffset,
      bool includeYear = false,
      bool besideTile = false}) {
    final usesNepali = context.usesNepali;
    final start = startsAt;
    final western = !isBirthday && start != null && !isAllDay
        ? friendlyEventDateTime(
            start,
            nepali: usesNepali,
            includeYear: includeYear,
            deviceOffset: deviceOffset,
          )
        : friendlyDateOnly(
              nepalDateYmd,
              nepali: usesNepali,
              includeYear: includeYear,
            ) ??
            context.launchText(ne: 'मिति उपलब्ध छैन', en: 'Date unavailable');
    final bs = bsDay;
    if (bs == null || besideTile) return western;
    return '${includeYear ? context.bsDate(bs) : context.bsDayMonth(bs)} · $western';
  }
}

/// Result of loading upcoming birthdays and visible events together.
class FamilyDatesLoadResult {
  final List<FamilyDateItem> items;
  final bool birthdaysEnabled;
  final bool birthdaysFailed;
  final bool eventsFailed;
  final DateTime? birthdaysAt;

  const FamilyDatesLoadResult({
    required this.items,
    required this.birthdaysEnabled,
    required this.birthdaysFailed,
    required this.eventsFailed,
    this.birthdaysAt,
  });

  bool get bothFailed => eventsFailed && (birthdaysFailed || !birthdaysEnabled);

  bool get isEmpty => items.isEmpty;

  /// The same list on the day it is now: "Tomorrow" becomes "Today", and what
  /// is over leaves. Saved birthdays older than a day are dropped.
  FamilyDatesLoadResult asOf(DateTime? now) {
    final checkNow = (now ?? DateTime.now()).toUtc();
    final today = nepalTodayDate(checkNow);
    final staleBirthdays =
        birthdaysAt != null && !_isFreshBirthdayCopy(birthdaysAt!, checkNow);
    return FamilyDatesLoadResult(
      items: [
        for (final item in items)
          if (!(item.isBirthday && staleBirthdays))
            if (parseIsoDateOnly(item.nepalDateYmd)?.difference(today).inDays
                case final days? when days >= 0)
              days == item.daysAway ? item : item._in(days),
      ],
      birthdaysEnabled: birthdaysEnabled && !staleBirthdays,
      birthdaysFailed: birthdaysFailed,
      eventsFailed: eventsFailed,
      birthdaysAt: staleBirthdays ? null : birthdaysAt,
    );
  }
}

const _maxOfflineBirthdayAge = Duration(days: 1);

bool _isFreshBirthdayCopy(DateTime savedAt, DateTime now) {
  final age = now.toUtc().difference(savedAt.toUtc());
  return age <= _maxOfflineBirthdayAge && age >= -_maxOfflineBirthdayAge;
}

/// Today's calendar date in Nepal Standard Time (UTC+05:45), as UTC midnight.
DateTime nepalTodayDate([DateTime? now]) {
  final wall = nepalWallClock((now ?? DateTime.now()).toUtc());
  return DateTime.utc(wall.year, wall.month, wall.day);
}

String _ymd(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// Parses upcoming birthdays response (`GET /life/birthdays/upcoming?days=30`).
/// Never reads or stores ages or birth years.
({List<FamilyDateItem> items, bool enabled}) parseUpcomingBirthdays(
  Object? raw, {
  int days = 30,
  DateTime? now,
}) {
  if (raw is! Map) {
    throw const FormatException('Malformed upcoming birthdays response');
  }
  if (raw['enabled'] != true) {
    return (items: const <FamilyDateItem>[], enabled: false);
  }
  final list = raw['items'];
  if (list is! List) {
    throw const FormatException('Malformed upcoming birthdays items');
  }
  final today = nepalTodayDate(now);
  final parsed = <FamilyDateItem>[];
  for (final entry in list) {
    if (entry is! Map) continue;
    final personId = entry['personId'];
    final dateStr = entry['date'];
    if (personId is! String || personId.isEmpty || dateStr is! String) {
      continue;
    }
    final celebration = parseIsoDateOnly(dateStr);
    if (celebration == null) continue;
    final daysAway = celebration.difference(today).inDays;
    if (daysAway < 0 || daysAway > days) continue;
    final rawName = entry['displayName'];
    final displayName = rawName is String ? rawName.trim() : '';
    parsed.add(
      FamilyDateItem(
        kind: FamilyDateKind.birthday,
        id: personId,
        title: displayName,
        titleNe: entry['displayNameNepali'] is String
            ? entry['displayNameNepali'] as String
            : '',
        titleEn: entry['displayNameEnglish'] is String
            ? entry['displayNameEnglish'] as String
            : '',
        nepalDateYmd: _ymd(celebration),
        daysAway: daysAway,
        photoVersion: entry['photoVersion'] is String
            ? entry['photoVersion'] as String
            : null,
        canMessage: entry['canMessage'] != false,
      ),
    );
  }
  return (items: parsed, enabled: true);
}

/// Parses visible active calendar events occurring within [days] in Nepal time.
/// Undated/Tithi-only events are intentionally skipped (never guessed).
List<FamilyDateItem> parseUpcomingEvents(
  List<dynamic> rawEvents, {
  int days = 30,
  DateTime? now,
  bool past = false,
}) {
  final today = nepalTodayDate(now);
  final parsed = <FamilyDateItem>[];
  for (final raw in rawEvents) {
    if (raw is! Map) continue;
    if (raw['lifecycleState'] == 'CANCELLED') continue;
    final id = raw['id'];
    if (id is! String || id.isEmpty) continue;
    final startsAt = raw['startsAt'] is String ? raw['startsAt'] as String : null;
    var solarDate = raw['solarDate'] is String ? raw['solarDate'] as String : null;
    DateTime? eventDay;
    String? validStartsAt;
    if (startsAt != null) {
      final instant = DateTime.tryParse(startsAt);
      if (instant != null && instant.isUtc) {
        final wall = nepalWallClock(instant);
        eventDay = DateTime.utc(wall.year, wall.month, wall.day);
        validStartsAt = startsAt;
      }
    }
    var allDay = raw['isAllDay'] == true;
    if ((eventDay == null || allDay) && solarDate != null) {
      final bs = BsDay.parse(solarDate);
      if (bs != null && bs.ad != null) {
        eventDay = bs.ad!;
      }
    }
    // Several days: one entry, standing at the reader's next program, and
    // past only when all of theirs are.
    final schedule = EventSchedule.of(raw);
    EventDay? program;
    if (schedule != null) {
      program = schedule.upcoming(now);
      eventDay = program?.date ?? schedule.last;
      validStartsAt = program?.startsAt;
      solarDate = program?.solarDate;
      allDay = program?.time == null;
    }
    if (eventDay == null) continue;
    final daysAway = eventDay.difference(today).inDays;
    if (past ? daysAway >= 0 : daysAway < 0 || daysAway > days) continue;
    final title = raw['title'] is String ? (raw['title'] as String).trim() : '';
    final place = schedule == null ? raw['location'] : program?.place;
    final location = place is String ? place.trim() : '';
    final rsvp = program?.myResponse ??
        (raw['myRsvp'] is String ? raw['myRsvp'] as String : null);
    final pendingProxyInvites = <FamilyDateProxyInvite>[];
    final rawAnswerFor = raw['answerFor'];
    if (rawAnswerFor is List) {
      for (final entry in rawAnswerFor) {
        if (entry is! Map) continue;
        // Home only counts verified parent, child, or current spouse — never an organizer's whole list.
        if (entry['isCloseRelative'] != true) continue;
        if (entry['response'] != 'INVITED') continue;
        final pid = entry['personId'];
        if (pid is! String || pid.isEmpty) continue;
        pendingProxyInvites.add(
          FamilyDateProxyInvite(
            personId: pid,
            displayName: entry['displayName'] is String
                ? (entry['displayName'] as String).trim()
                : '',
            displayNameNepali: entry['displayNameNepali'] is String
                ? (entry['displayNameNepali'] as String).trim()
                : '',
            displayNameEnglish: entry['displayNameEnglish'] is String
                ? (entry['displayNameEnglish'] as String).trim()
                : '',
          ),
        );
      }
    }
    parsed.add(
      FamilyDateItem(
        kind: FamilyDateKind.event,
        id: id,
        title: title,
        nepalDateYmd: _ymd(eventDay),
        daysAway: daysAway,
        startsAt: validStartsAt,
        solarDate: solarDate,
        isAllDay: allDay,
        venue: location.isEmpty ? null : location,
        myRsvp: rsvp,
        isPrivate: raw['audienceScope'] == 'PRIVATE',
        pendingProxyInvites: pendingProxyInvites,
        rawEvent: Map<String, dynamic>.from(raw),
      ),
    );
  }
  return parsed;
}

/// Events whose Nepal day is over, newest first.
List<FamilyDateItem> parsePastEvents(List<dynamic> rawEvents, {DateTime? now}) =>
    parseUpcomingEvents(rawEvents, past: true, now: now)
      ..sort((a, b) {
        final byDay = b.daysAway.compareTo(a.daysAway);
        return byDay != 0 ? byDay : a.id.compareTo(b.id);
      });

/// Events have no far edge: an invitation waits however far away it is.
const _anyDay = 1000000;

/// Combines and sorts birthdays and events chronologically in Nepal time.
List<FamilyDateItem> mergeAndSortFamilyDates(
  List<FamilyDateItem> birthdays,
  List<FamilyDateItem> events,
) {
  int startMillis(FamilyDateItem item) {
    final s = item.startsAt;
    if (s == null) return -1;
    final parsed = DateTime.tryParse(s);
    return parsed?.toUtc().millisecondsSinceEpoch ?? -1;
  }

  final combined = <FamilyDateItem>[...birthdays, ...events];
  combined.sort((a, b) {
    final byDay = a.daysAway.compareTo(b.daysAway);
    if (byDay != 0) return byDay;
    final byStart = startMillis(a).compareTo(startMillis(b));
    if (byStart != 0) return byStart;
    final byKind = a.kind.index.compareTo(b.kind.index);
    if (byKind != 0) return byKind;
    final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    if (byTitle != 0) return byTitle;
    return a.id.compareTo(b.id);
  });
  return combined;
}

/// Loads upcoming birthdays from the same source Home uses.
/// Disabled, unsupported, or failing servers return empty items with no error.
/// When offline, reuses a saved copy only if it is less than a day old.
Future<({List<FamilyDateItem> items, bool enabled})> loadUpcomingBirthdays(
  GenealogyApiService api, {
  int days = 30,
  DateTime? now,
}) async {
  final birthdayPath = '/life/birthdays/upcoming?days=$days';
  try {
    final raw = await api.requestJson(
      birthdayPath,
      boundAccountId: api.chatAccountId,
    );
    final parsed = parseUpcomingBirthdays(raw, days: days, now: now);
    if (!parsed.enabled) {
      await api.lastSeen.remove(birthdayPath);
    }
    return parsed;
  } catch (error) {
    if (const {403, 404}.contains(failureStatus(error))) {
      await api.lastSeen.remove(birthdayPath);
      return (items: const <FamilyDateItem>[], enabled: false);
    }
    final saved = await api.lastSeen.get(birthdayPath);
    final checkNow = (now ?? DateTime.now()).toUtc();
    if (saved == null) {
      return (items: const <FamilyDateItem>[], enabled: false);
    }
    if (!_isFreshBirthdayCopy(saved.at, checkNow)) {
      await api.lastSeen.remove(birthdayPath);
      return (items: const <FamilyDateItem>[], enabled: false);
    }
    try {
      return parseUpcomingBirthdays(saved.value, days: days, now: now);
    } on FormatException {
      return (items: const <FamilyDateItem>[], enabled: false);
    }
  }
}

/// Shared loader used by both Home and the Events tab. Birthdays cover the
/// next [days]; events are all of the coming ones.
/// Each source fails independently: disabled or failing birthdays return
/// events only with no error banner.
Future<FamilyDatesLoadResult> loadUpcomingFamilyDates(
  GenealogyApiService api, {
  int days = 30,
  DateTime? now,
  Future<dynamic> Function()? fetchBirthdaysJson,
  Future<List<dynamic>> Function()? fetchEventsJson,
}) async {
  var birthdays = <FamilyDateItem>[];
  var birthdaysEnabled = false;
  var birthdaysFailed = false;
  var events = <FamilyDateItem>[];
  var eventsFailed = false;

  final birthdayPath = '/life/birthdays/upcoming?days=$days';
  Future<void> fetchBirthdays() async {
    try {
      final raw = await (fetchBirthdaysJson != null
          ? fetchBirthdaysJson()
          : api.requestJson(
              birthdayPath,
              boundAccountId: api.chatAccountId,
            ));
      final parsed = parseUpcomingBirthdays(raw, days: days, now: now);
      birthdaysEnabled = parsed.enabled;
      birthdays = parsed.items;
      if (!parsed.enabled) {
        await api.lastSeen.remove(birthdayPath);
      }
    } catch (_) {
      birthdaysFailed = true;
    }
  }

  Future<void> fetchEvents() async {
    try {
      final raw = await (fetchEventsJson != null
          ? fetchEventsJson()
          : api.getCalendarEvents());
      events = parseUpcomingEvents(raw, days: _anyDay, now: now);
    } catch (_) {
      eventsFailed = true;
    }
  }

  await Future.wait([fetchBirthdays(), fetchEvents()]);
  return FamilyDatesLoadResult(
    items: mergeAndSortFamilyDates(birthdays, events),
    birthdaysEnabled: birthdaysEnabled,
    birthdaysFailed: birthdaysFailed,
    eventsFailed: eventsFailed,
  );
}

/// Synchronously reads cached upcoming dates already in memory for the very
/// first frame, applying the same account and 1-day birthday freshness rules as
/// [loadSavedFamilyDates].
({FamilyDatesLoadResult result, DateTime at})? peekSavedFamilyDates(
  GenealogyApiService api, {
  int days = 30,
  DateTime? now,
}) {
  final events = api.lastSeen.peek('/calendar/events');
  if (events == null || events.value is! List) return null;
  final birthdayPath = '/life/birthdays/upcoming?days=$days';
  final birthdays = api.lastSeen.peek(birthdayPath);
  final checkNow = (now ?? DateTime.now()).toUtc();
  final freshBirthdays =
      birthdays != null && _isFreshBirthdayCopy(birthdays.at, checkNow);
  var people = (items: const <FamilyDateItem>[], enabled: false);
  try {
    if (freshBirthdays) {
      people = parseUpcomingBirthdays(birthdays.value, days: days, now: now);
    }
    return (
      result: FamilyDatesLoadResult(
        items: mergeAndSortFamilyDates(people.items,
            parseUpcomingEvents(events.value as List,
                days: _anyDay, now: now)),
        birthdaysEnabled: people.enabled,
        birthdaysFailed: false,
        eventsFailed: false,
        birthdaysAt: freshBirthdays ? birthdays.at : null,
      ),
      at: events.at,
    );
  } on FormatException {
    return null;
  }
}

/// The upcoming list from the last-seen copy, or null when there is none.
/// Saved birthdays older than a day are dropped and never shown as today's birthday.
Future<({FamilyDatesLoadResult result, DateTime at})?> loadSavedFamilyDates(
  GenealogyApiService api, {
  int days = 30,
  DateTime? now,
}) async {
  final events = await api.lastSeen.get('/calendar/events');
  if (events == null || events.value is! List) return null;
  final birthdayPath = '/life/birthdays/upcoming?days=$days';
  final birthdays = await api.lastSeen.get(birthdayPath);
  final checkNow = (now ?? DateTime.now()).toUtc();
  final freshBirthdays =
      birthdays != null && _isFreshBirthdayCopy(birthdays.at, checkNow);
  if (birthdays != null && !freshBirthdays) {
    await api.lastSeen.remove(birthdayPath);
  }
  var people = (items: const <FamilyDateItem>[], enabled: false);
  try {
    if (freshBirthdays) {
      people = parseUpcomingBirthdays(birthdays.value, days: days, now: now);
    }
    return (
      result: FamilyDatesLoadResult(
        items: mergeAndSortFamilyDates(people.items,
            parseUpcomingEvents(events.value as List,
                days: _anyDay, now: now)),
        birthdaysEnabled: people.enabled,
        birthdaysFailed: false,
        eventsFailed: false,
        birthdaysAt: freshBirthdays ? birthdays.at : null,
      ),
      at: events.at,
    );
  } on FormatException {
    return null;
  }
}

/// Returns the plain-language RSVP label for an event row.
String rsvpStatusLabel(BuildContext context, String? rsvp) {
  final copy = context.launchText;
  return switch (rsvp) {
    'GOING' => copy(ne: 'जानेछु', en: 'Going'),
    'MAYBE' => copy(ne: 'सायद', en: 'Maybe'),
    'DECLINED' => copy(ne: 'जान सक्दिन', en: 'Declined'),
    _ => copy(ne: 'जवाफ दिइएको छैन', en: 'Not answered'),
  };
}

