import 'package:shared_preferences/shared_preferences.dart';

import 'bs_calendar.dart';
import 'event_days.dart';
import 'family_dates.dart';
import 'friendly_error.dart';
import 'friendly_time.dart';
import 'genealogy_api_service.dart';

enum SeveralEventKind { event, birthday, remembrance }

/// One item from `GET /me/events` (R13 contract).
class SeveralEventItem {
  const SeveralEventItem({
    required this.id,
    required this.familyId,
    required this.familyName,
    required this.kind,
    this.date,
    this.title,
    this.location,
    this.dateBs,
    this.lifecycleState,
    this.scheduleJson,
  });

  /// DAYS-116: as the server sent it, for an event of several days.
  final Map<dynamic, dynamic>? scheduleJson;

  EventSchedule? get schedule => scheduleJson == null
      ? null
      : EventSchedule.of({'schedule': scheduleJson});

  final String id;
  final String familyId;
  final String familyName;
  final SeveralEventKind kind;

  /// Event UTC instant, or birthday/remembrance civil AD `YYYY-MM-DD`.
  final String? date;
  final String? title;
  final String? location;
  final String? dateBs;
  final String? lifecycleState;

  bool get isEvent => kind == SeveralEventKind.event;
  bool get isBirthday => kind == SeveralEventKind.birthday;
  bool get isRemembrance => kind == SeveralEventKind.remembrance;
  bool get isCancelled => lifecycleState == 'CANCELLED';

  /// Unique key across families and kinds.
  String get uniqueKey => '${kind.name}|$familyId|$id';

  /// Civil Nepal calendar date (`YYYY-MM-DD`), or null if unparseable/undated.
  String? get nepalDateYmd {
    // Several days: where the reader's next program stands.
    final days = schedule;
    if (days != null) return _ymd(days.upcoming()?.date ?? days.last);
    final raw = date;
    if (raw == null || raw.isEmpty) {
      final bs = dateBs == null ? null : BsDay.parse(dateBs!);
      return bs?.ad?.toIso8601String().substring(0, 10);
    }
    if (raw.length == 10 && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      return raw;
    }
    final instant = DateTime.tryParse(raw);
    if (instant == null) return null;
    final wall = instant.toUtc().add(const Duration(minutes: 345));
    return _ymd(wall);
  }

  /// AD month string (`YYYY-MM`) in Nepal time, or null.
  String? get adMonth {
    final ymd = nepalDateYmd;
    return ymd != null && ymd.length >= 7 ? ymd.substring(0, 7) : null;
  }

  BsDay? get bsDay {
    final recorded = dateBs == null || scheduleJson != null ? null : BsDay.parse(dateBs!);
    if (recorded != null) return recorded;
    final ymd = nepalDateYmd;
    if (ymd == null) return null;
    final parsed = DateTime.tryParse('${ymd}T00:00:00Z');
    return parsed == null ? null : BsDay.fromAd(parsed);
  }

  /// Converts to a [FamilyDateItem] when the row has a Nepal date.
  FamilyDateItem? toDateItem(DateTime now) {
    final ymd = nepalDateYmd;
    if (ymd == null) return null;
    final day = DateTime.tryParse('${ymd}T00:00:00Z');
    if (day == null) return null;
    final today = nepalTodayDate(now);
    final days = schedule;
    final next = days?.upcoming();
    final startsAt = days != null
        ? (next?.time == null ? null : next?.startsAt)
        : isEvent && date != null && date!.contains('T')
            ? date
            : null;
    return FamilyDateItem(
      kind: isBirthday ? FamilyDateKind.birthday : FamilyDateKind.event,
      id: id,
      title: title ?? '',
      nepalDateYmd: ymd,
      daysAway: day.difference(today).inDays,
      startsAt: startsAt,
      solarDate: days == null ? dateBs : next?.solarDate,
      rawEvent: days == null ? null : {'schedule': scheduleJson},
      isAllDay: isRemembrance || startsAt == null,
      venue: days == null ? location : next?.place,
      familyId: familyId,
      familyName: familyName,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'familyId': familyId,
        'familyName': familyName,
        'kind': switch (kind) {
          SeveralEventKind.event => 'EVENT',
          SeveralEventKind.birthday => 'BIRTHDAY',
          SeveralEventKind.remembrance => 'REMEMBRANCE',
        },
        if (date != null) 'date': date,
        if (title != null) 'title': title,
        if (location != null) 'location': location,
        if (dateBs != null) 'dateBs': dateBs,
        if (lifecycleState != null) 'lifecycleState': lifecycleState,
        if (scheduleJson != null) 'schedule': scheduleJson,
      };

  static SeveralEventItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final familyId = raw['familyId'];
    final kindRaw = raw['kind'];
    if (id is! String || id.isEmpty || familyId is! String || familyId.isEmpty) {
      return null;
    }
    final kind = switch (kindRaw) {
      'EVENT' => SeveralEventKind.event,
      'BIRTHDAY' => SeveralEventKind.birthday,
      'REMEMBRANCE' => SeveralEventKind.remembrance,
      _ => null,
    };
    if (kind == null) return null;
    final familyName =
        raw['familyName'] is String ? (raw['familyName'] as String).trim() : '';
    final title = raw['title'] is String ? (raw['title'] as String).trim() : null;
    final location =
        raw['location'] is String ? (raw['location'] as String).trim() : null;
    return SeveralEventItem(
      id: id,
      familyId: familyId,
      familyName: familyName,
      kind: kind,
      date: raw['date'] is String ? raw['date'] as String : null,
      title: title != null && title.isNotEmpty ? title : null,
      location: location != null && location.isNotEmpty ? location : null,
      dateBs: raw['dateBs'] is String ? raw['dateBs'] as String : null,
      scheduleJson: raw['schedule'] is Map ? raw['schedule'] as Map : null,
      lifecycleState:
          raw['lifecycleState'] is String ? raw['lifecycleState'] as String : null,
    );
  }
}

/// Family summary inside `GET /me/events`.
class SeveralFamilySummary {
  const SeveralFamilySummary({
    required this.id,
    this.nameEnglish,
    this.nameNepali,
    this.letter,
    this.pictureUrl,
    this.personId,
    this.ownName,
  });

  final String id;
  final String? nameEnglish;
  final String? nameNepali;
  final String? letter;
  final String? pictureUrl;
  final String? personId;
  final String? ownName;

  String name({required bool nepali}) {
    final chosen = nepali ? nameNepali ?? nameEnglish : nameEnglish ?? nameNepali;
    return (chosen ?? '').trim();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (nameEnglish != null) 'nameEnglish': nameEnglish,
        if (nameNepali != null) 'nameNepali': nameNepali,
        if (letter != null) 'letter': letter,
        if (pictureUrl != null) 'pictureUrl': pictureUrl,
        if (personId != null) 'personId': personId,
        if (ownName != null) 'ownName': ownName,
      };

  static SeveralFamilySummary? fromJson(Object? raw) {
    if (raw is! Map || raw['id'] is! String) return null;
    return SeveralFamilySummary(
      id: raw['id'] as String,
      nameEnglish: raw['nameEnglish'] as String?,
      nameNepali: raw['nameNepali'] as String?,
      letter: raw['letter'] as String?,
      pictureUrl: raw['pictureUrl'] as String?,
      personId: raw['personId'] as String?,
      ownName: raw['ownName'] as String?,
    );
  }
}

/// Parsed answer from `GET /me/events`.
class SeveralEventsPage {
  const SeveralEventsPage({
    required this.families,
    required this.items,
    this.nextCursor,
    this.eventsUnavailable = false,
    this.directoryUnavailable = false,
    this.unavailable = const [],
    required this.fromMonth,
    required this.toMonth,
    this.filterFamilyId,
  });

  final List<SeveralFamilySummary> families;
  final List<SeveralEventItem> items;
  final String? nextCursor;
  final bool eventsUnavailable;
  final bool directoryUnavailable;
  final List<String> unavailable;
  final String fromMonth;
  final String toMonth;
  final String? filterFamilyId;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'families': [for (final f in families) f.toJson()],
        'events': {
          'status': eventsUnavailable ? 'unavailable' : 'available',
          'items': [for (final item in items) item.toJson()],
          'nextCursor': nextCursor,
        },
        'unavailable': unavailable,
      };
}

String _ymd(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// AD month string (`YYYY-MM`).
String adMonthString(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';

/// Shifts an AD `YYYY-MM` month string by [delta] months, clamped to 2000–2099.
String shiftAdMonth(String month, int delta) {
  final parts = month.split('-');
  final year = int.parse(parts[0]);
  final m = int.parse(parts[1]);
  final total = (year * 12 + (m - 1) + delta).clamp(2000 * 12, 2099 * 12 + 11);
  return '${(total ~/ 12).toString().padLeft(4, '0')}-${((total % 12) + 1).toString().padLeft(2, '0')}';
}

/// Returns the inclusive AD `(fromMonth, toMonth)` covering a BS month.
({String fromMonth, String toMonth}) adMonthsForBsMonth(BsDay anyDayInMonth) {
  final first = BsDay(anyDayInMonth.year, anyDayInMonth.month, 1);
  final firstAd = first.ad!;
  final lastAd = firstAd.add(Duration(days: first.daysInMonth! - 1));
  return (fromMonth: adMonthString(firstAd), toMonth: adMonthString(lastAd));
}

/// Default two-month AD range for the Events list (`current`, `next`).
({String fromMonth, String toMonth}) defaultSeveralEventsMonths(DateTime now) {
  final today = nepalTodayDate(now);
  final from = adMonthString(today);
  return (fromMonth: from, toMonth: shiftAdMonth(from, 1));
}

/// Parses a `GET /me/events` JSON response following the R13 contract.
SeveralEventsPage parseSeveralEventsResponse(
  Object? raw, {
  required String fromMonth,
  required String toMonth,
  String? filterFamilyId,
}) {
  if (raw is! Map) {
    throw const FormatException('Malformed several events response');
  }
  final unavailable = raw['unavailable'] is List
      ? [
          for (final entry in raw['unavailable'] as List)
            if (entry is String) entry
        ]
      : const <String>[];
  final familiesRaw = raw['families'];
  final families = familiesRaw is List
      ? [
          for (final entry in familiesRaw)
            if (SeveralFamilySummary.fromJson(entry) case final f?) f
        ]
      : const <SeveralFamilySummary>[];
  final directoryUnavailable =
      unavailable.contains('families') || unavailable.contains('directory');

  final eventsRaw = raw['events'];
  if (eventsRaw is! Map) {
    return SeveralEventsPage(
      families: families,
      items: const [],
      eventsUnavailable: true,
      directoryUnavailable: directoryUnavailable,
      unavailable: unavailable.isEmpty ? const ['events'] : unavailable,
      fromMonth: fromMonth,
      toMonth: toMonth,
      filterFamilyId: filterFamilyId,
    );
  }
  final eventsUnavailable =
      eventsRaw['status'] == 'unavailable' || unavailable.contains('events');
  final itemsRaw = eventsRaw['items'];
  final items = !eventsUnavailable && itemsRaw is List
      ? [
          for (final entry in itemsRaw)
            if (SeveralEventItem.fromJson(entry) case final item?) item
        ]
      : const <SeveralEventItem>[];
  final nextCursorRaw = eventsRaw['nextCursor'];
  final nextCursor = !eventsUnavailable &&
          nextCursorRaw is String &&
          nextCursorRaw.isNotEmpty
      ? nextCursorRaw
      : null;
  return SeveralEventsPage(
    families: families,
    items: items,
    nextCursor: nextCursor,
    eventsUnavailable: eventsUnavailable,
    directoryUnavailable: directoryUnavailable,
    unavailable: unavailable,
    fromMonth: fromMonth,
    toMonth: toMonth,
    filterFamilyId: filterFamilyId,
  );
}

/// Appends [next] page items to [existing], keeping order and removing dupes.
List<SeveralEventItem> mergeSeveralEventItems(
  List<SeveralEventItem> existing,
  List<SeveralEventItem> next,
) {
  final seen = <String>{for (final item in existing) item.uniqueKey};
  return [
    ...existing,
    for (final item in next)
      if (seen.add(item.uniqueKey)) item,
  ];
}

String _severalEventsCacheKey({
  required String fromMonth,
  required String toMonth,
  String? filterFamilyId,
}) =>
    'me/events/$fromMonth/$toMonth/${filterFamilyId ?? 'all'}';

/// Outcome of loading `GET /me/events`.
class SeveralEventsResult {
  const SeveralEventsResult({
    this.page,
    this.unsupported = false,
    this.staleCursor = false,
    this.staleAt,
    this.error,
  });

  final SeveralEventsPage? page;

  /// True when an older server or switched-off feature returned 404.
  final bool unsupported;

  /// True when the server returned 400 for a continuation cursor.
  final bool staleCursor;
  final DateTime? staleAt;
  final Object? error;
}

/// Loads one page from `GET /me/events`.
/// Sends `x-family-id` ONLY when [filterFamilyId] is specified.
Future<SeveralEventsResult> loadSeveralEvents(
  GenealogyApiService api, {
  required String fromMonth,
  required String toMonth,
  int limit = 20,
  String? cursor,
  String? filterFamilyId,
}) async {
  final generation = api.pushSessionGeneration;
  final account = api.chatAccountId;
  bool current() => api.pushSessionGeneration == generation &&
      api.chatAccountId == account;
  final query = Uri(queryParameters: {
    'fromMonth': fromMonth,
    'toMonth': toMonth,
    'limit': '$limit',
    if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
  }).query;
  final cacheKey = _severalEventsCacheKey(
    fromMonth: fromMonth,
    toMonth: toMonth,
    filterFamilyId: filterFamilyId,
  );
  try {
    final raw = await api.withAccount(() => api.requestJsonWithHeaders(
          '/me/events?$query',
          boundAccountId: api.chatAccountId,
          headers: filterFamilyId == null
              ? null
              : {'x-family-id': filterFamilyId},
        ));
    if (!current()) {
      return SeveralEventsResult(error: StateError('Session changed'));
    }
    final page = parseSeveralEventsResponse(
      raw,
      fromMonth: fromMonth,
      toMonth: toMonth,
      filterFamilyId: filterFamilyId,
    );
    // Keep only a complete, available first page as the offline copy.
    if (cursor == null && !page.eventsUnavailable && !page.directoryUnavailable) {
      await api.withAccount(() => api.lastSeen.put(cacheKey, page.toJson()));
    }
    return SeveralEventsResult(page: page);
  } catch (error) {
    if (!current()) return SeveralEventsResult(error: error);
    final status = failureStatus(error);
    if (status == 404) {
      await api.withAccount(() => api.lastSeen.remove(cacheKey));
      return const SeveralEventsResult(unsupported: true);
    }
    if (status == 400 && cursor != null && cursor.isNotEmpty) {
      return SeveralEventsResult(staleCursor: true, error: error);
    }
    if (status == 403 || status == 401) {
      await api.withAccount(() => api.lastSeen.remove(cacheKey));
      return SeveralEventsResult(error: error);
    }
    return SeveralEventsResult(error: error);
  }
}

/// Reads the saved first page for this month range and family filter, if any.
Future<({SeveralEventsPage page, DateTime at})?> loadSavedSeveralEvents(
  GenealogyApiService api, {
  required String fromMonth,
  required String toMonth,
  String? filterFamilyId,
}) async {
  final cacheKey = _severalEventsCacheKey(
    fromMonth: fromMonth,
    toMonth: toMonth,
    filterFamilyId: filterFamilyId,
  );
  final saved = await api.withAccount(() => api.lastSeen.get(cacheKey));
  if (saved == null || saved.value is! Map) return null;
  try {
    return (
      page: parseSeveralEventsResponse(
        saved.value,
        fromMonth: fromMonth,
        toMonth: toMonth,
        filterFamilyId: filterFamilyId,
      ),
      at: saved.at,
    );
  } on FormatException {
    return null;
  }
}

String _lastPostFamilyKey(GenealogyApiService api) =>
    'several_last_post_family_${api.baseUrl}|${api.chatAccountId ?? ''}';

/// Suggests the last family the account posted/created an event in, falling
/// back to the currently chosen family or first available place.
Future<String?> loadLastPostFamily(GenealogyApiService api) async {
  final places = api.familyPlaces;
  String? fallback() =>
      places.chosenFamilyId ?? places.places.firstOrNull?.familyId;
  if (!places.several || api.chatAccountId == null) return fallback();
  try {
    final saved =
        await SharedPreferencesAsync().getString(_lastPostFamilyKey(api));
    if (saved != null && places.contains(saved) && !places.ended(saved)) {
      return saved;
    }
  } catch (_) {
    // Falling back to the open family is harmless.
  }
  return fallback();
}

/// Remembers which family was last used for a new post or new event.
Future<void> rememberLastPostFamily(
  GenealogyApiService api,
  String familyId,
) async {
  if (!api.familyPlaces.several || api.chatAccountId == null) return;
  try {
    await SharedPreferencesAsync()
        .setString(_lastPostFamilyKey(api), familyId);
  } catch (_) {
    // Best-effort suggestion only.
  }
}

/// Plain-language family name for an aggregate item, preferring live directory
/// localization when available.
String severalFamilyLabel(
  GenealogyApiService api,
  String familyId,
  String fallbackName, {
  required bool nepali,
}) {
  final place =
      api.familyPlaces.places.where((p) => p.familyId == familyId).firstOrNull;
  return place?.name(nepali) ??
      (fallbackName.trim().isNotEmpty
          ? fallbackName.trim()
          : (nepali ? 'परिवार' : 'Family'));
}

/// Short month label in the active language (`JANUARY` / `जनवरी`, etc.).
String adMonthHeading(String yearMonth, {required bool nepali}) {
  final month = int.tryParse(yearMonth.split('-').last) ?? 1;
  const en = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  const ne = [
    'जनवरी',
    'फेब्रुअरी',
    'मार्च',
    'अप्रिल',
    'मे',
    'जुन',
    'जुलाई',
    'अगस्ट',
    'सेप्टेम्बर',
    'अक्टोबर',
    'नोभेम्बर',
    'डिसेम्बर',
  ];
  final idx = (month - 1).clamp(0, 11);
  return nepali ? ne[idx] : en[idx];
}

/// Month range label (`January – February 2027` or localized).
String adMonthRangeLabel(
  String fromMonth,
  String toMonth, {
  required bool nepali,
}) {
  final fromParts = fromMonth.split('-');
  final toParts = toMonth.split('-');
  final fromName = adMonthHeading(fromMonth, nepali: nepali);
  final toName = adMonthHeading(toMonth, nepali: nepali);
  final fromYear = localDigits(fromParts.first, nepali: nepali);
  final toYear = localDigits(toParts.first, nepali: nepali);
  if (fromMonth == toMonth) return '$fromName $fromYear';
  if (fromYear == toYear) return '$fromName – $toName $fromYear';
  return '$fromName $fromYear – $toName $toYear';
}
