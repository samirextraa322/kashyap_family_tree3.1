/// Events of several days (DAYS-116): what the server sends and is sent, as in
/// `packages/contracts/src/event-days.ts`. The server only ever sends the days
/// the reader is a guest of, so nothing here counts or guesses at others.
library;

import 'bs_calendar.dart';
import 'calendar_time.dart';
import 'genealogy_api_service.dart';

const maxEventDays = 20;

const eventDaysChanged = 'EVENT_DAYS_CHANGED';

String? _text(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _dayOf(Object? date, Object? solar) {
  if (date is String && date.length >= 10) {
    final parsed = DateTime.tryParse('${date.substring(0, 10)}T00:00:00Z');
    if (parsed != null) return parsed;
  }
  final ad = solar is String ? BsDay.parse(solar)?.ad : null;
  return ad == null ? null : DateTime.utc(ad.year, ad.month, ad.day);
}

/// Today in Nepal, as a day without a time.
DateTime daysToday([DateTime? now]) {
  final wall = nepalWallClock(now ?? DateTime.now());
  return DateTime.utc(wall.year, wall.month, wall.day);
}

/// A relative the reader may answer for on one day.
class DayProxy {
  const DayProxy(this.personId, this.response, this.partySize);
  final String personId, response;
  final int? partySize;
}

/// One day or program as the reader sees it.
class EventDay {
  EventDay._(this.raw);

  static EventDay? fromJson(Object? json) =>
      json is Map && json['id'] is String ? EventDay._(json) : null;

  static List<EventDay> listOf(Object? json) => json is List
      ? [for (final row in json) if (fromJson(row) case final day?) day]
      : const [];

  final Map<dynamic, dynamic> raw;

  String get id => raw['id'] as String;
  String? get nameNepali => _text(raw['nameNepali']);
  String? get nameEnglish => _text(raw['nameEnglish']);
  String? name(bool nepali) => nepali
      ? nameNepali ?? nameEnglish
      : nameEnglish ?? nameNepali;

  /// The Gregorian day; from the BS day where only that was entered.
  DateTime? get date => _dayOf(raw['date'], raw['solarDate']);
  String? get solarDate => _text(raw['solarDate']);
  String? get time => _text(raw['time']);
  String? get startsAt => _text(raw['startsAt']);
  String? get place => _text(raw['place']);
  String? get note => _text(raw['note']);
  int get version => raw['version'] is int ? raw['version'] as int : 0;
  String? get myResponse => _text(raw['myResponse']);
  int? get myPartySize =>
      raw['myPartySize'] is int ? raw['myPartySize'] as int : null;
  bool get answeredForOldTime => raw['answeredForOldTime'] == true;

  bool isPast([DateTime? now]) {
    if (raw['isPast'] == true) return true;
    final day = date;
    return day != null && day.isBefore(daysToday(now));
  }

  /// The reader is a guest of this day and it is still to come.
  bool canAnswer([DateTime? now]) => myResponse != null && !isPast(now);

  List<DayProxy> get answerFor => [
        if (raw['answerFor'] case final List rows)
          for (final row in rows)
            if (row is Map && row['personId'] is String)
              DayProxy(
                  row['personId'] as String,
                  row['response'] is String
                      ? row['response'] as String
                      : 'INVITED',
                  row['partySize'] is int ? row['partySize'] as int : null),
      ];
}

/// What every calendar entry of an event with days carries.
class EventSchedule {
  const EventSchedule._(
      this.dayCount, this.first, this.last, this.next, this.dates);

  /// Null for an event of one day, and for anything unreadable.
  static EventSchedule? of(Map<dynamic, dynamic>? event) {
    final json = event?['schedule'];
    if (json is! Map) return null;
    DateTime? day(Object? row) =>
        row is Map ? _dayOf(row['date'], row['solarDate']) : null;
    final first = day(json['first']);
    if (first == null) return null;
    return EventSchedule._(
        json['dayCount'] is int ? json['dayCount'] as int : 1,
        first,
        day(json['last']) ?? first,
        EventDay.fromJson(json['next']),
        json['dates'] is List
            ? {
                for (final row in json['dates'] as List)
                  if (day(row) case final one?) one
              }
            : null);
  }

  final int dayCount;
  final DateTime first, last;
  final EventDay? next;

  /// The reader's own days; null from a server that does not send them.
  final Set<DateTime>? dates;

  /// All the reader's days are behind them. Judged by the dates, so that a
  /// copy kept on the phone does not stay "to come" for ever.
  bool isOver([DateTime? now]) => last.isBefore(daysToday(now));

  /// The program to show: the server's next, unless the copy on the phone is
  /// so old that its day has gone by.
  EventDay? upcoming([DateTime? now]) {
    final day = next;
    return day == null || day.isPast(now) ? null : day;
  }

  /// The reader has a program on [day]. Without the list only the days that
  /// are named are known: never the ones between them.
  bool covers(DateTime day) =>
      dates?.contains(day) ?? (day == first || day == last || day == next?.date);
}

/// A day being written by an organizer.
class DayDraft {
  DayDraft(
      {this.id,
      this.nameNepali = '',
      this.nameEnglish = '',
      this.date,
      this.solarDate,
      this.minutes,
      this.place = '',
      this.note = '',
      this.guests,
      this.offset});

  factory DayDraft.of(EventDay day) {
    final clock = day.time?.split(':');
    return DayDraft(
        id: day.id,
        nameNepali: day.nameNepali ?? '',
        nameEnglish: day.nameEnglish ?? '',
        date: _dayOf(day.raw['date'], null),
        solarDate: day.raw['date'] == null ? day.solarDate : null,
        minutes: clock != null && clock.length >= 2
            ? (int.tryParse(clock[0]) ?? 0) * 60 + (int.tryParse(clock[1]) ?? 0)
            : null,
        place: day.place ?? '',
        note: day.note ?? '',
        guests: day.raw['guestPersonIds'] is List
            ? {...(day.raw['guestPersonIds'] as List).whereType<String>()}
            : null);
  }

  String? id;
  String nameNepali, nameEnglish, place, note;

  /// The Gregorian day chosen; [solarDate] only for a BS day kept as it came.
  DateTime? date;
  String? solarDate;

  /// Minutes after midnight, Nepal time.
  int? minutes;

  /// Null for everybody invited to the event.
  Set<String>? guests;

  /// Days after the first in the suggestion this came from.
  int? offset;

  /// The date was filled from the first one and follows it until changed here.
  bool filled = false;

  DateTime? get day => date ?? _dayOf(null, solarDate);

  String name(bool nepali) {
    final own = nepali ? nameNepali : nameEnglish;
    return own.trim().isNotEmpty ? own : (nepali ? nameEnglish : nameNepali);
  }

  /// The words typed belong to the language on screen. A suggestion's word in
  /// the other language would say something else, so it goes.
  void rename(String value, bool nepali) {
    nameNepali = nepali ? value : '';
    nameEnglish = nepali ? '' : value;
  }

  bool get isEmpty =>
      nameNepali.trim().isEmpty &&
      nameEnglish.trim().isEmpty &&
      day == null &&
      minutes == null &&
      place.trim().isEmpty &&
      note.trim().isEmpty;

  String? get time => minutes == null
      ? null
      : '${(minutes! ~/ 60).toString().padLeft(2, '0')}:'
          '${(minutes! % 60).toString().padLeft(2, '0')}';

  Map<String, dynamic> toInput() => {
        if (id != null) 'id': id,
        if (nameNepali.trim().isNotEmpty) 'nameNepali': nameNepali.trim(),
        if (nameEnglish.trim().isNotEmpty) 'nameEnglish': nameEnglish.trim(),
        if (date != null)
          'date': date!.toIso8601String().substring(0, 10)
        else if (solarDate != null)
          'solarDate': solarDate,
        if (time != null) 'time': time,
        if (place.trim().isNotEmpty) 'place': place.trim(),
        if (note.trim().isNotEmpty) 'note': note.trim(),
        if (guests != null) 'guestPersonIds': guests!.toList()..sort(),
      };

  DayDraft copy() => DayDraft(
      id: id,
      nameNepali: nameNepali,
      nameEnglish: nameEnglish,
      date: date,
      solarDate: solarDate,
      minutes: minutes,
      place: place,
      note: note,
      guests: guests == null ? null : {...guests!},
      offset: offset)
    ..filled = filled;
}

/// The date of [drafts][at] has just been chosen. When it is the first one, the
/// other days of a suggestion follow at their distance; a date somebody chose
/// for a day stays.
void fillFromFirst(List<DayDraft> drafts, int at) {
  drafts[at].filled = false;
  final first = drafts.first;
  final start = first.date;
  if (at != 0 || start == null || first.offset == null) return;
  for (final other in drafts.skip(1)) {
    final offset = other.offset;
    if (offset == null || (other.day != null && !other.filled)) continue;
    other
      ..date = start.add(Duration(days: offset - first.offset!))
      ..solarDate = null
      ..filled = true;
  }
}

/// Somebody else saved the list meanwhile. What the organizer changed stays,
/// everything else is as the server has it now. [lost] counts the days they
/// had changed which the other person removed: those stay, as new ones.
({List<DayDraft> days, int lost}) mergeDays(
    List<DayDraft> base, List<DayDraft> mine, List<DayDraft> server) {
  Map<String, DayDraft> byId(List<DayDraft> list) =>
      {for (final d in list) if (d.id != null) d.id!: d};
  final before = byId(base), now = byId(server), own = byId(mine);
  var lost = 0;

  bool changed(DayDraft a, DayDraft b) =>
      a.toInput().toString() != b.toInput().toString();

  DayDraft merged(DayDraft local, DayDraft was, DayDraft theirs) {
    final result = theirs.copy();
    if (local.nameNepali != was.nameNepali ||
        local.nameEnglish != was.nameEnglish) {
      result
        ..nameNepali = local.nameNepali
        ..nameEnglish = local.nameEnglish;
    }
    if (local.date != was.date || local.solarDate != was.solarDate) {
      result
        ..date = local.date
        ..solarDate = local.solarDate;
    }
    if (local.minutes != was.minutes) result.minutes = local.minutes;
    if (local.place != was.place) result.place = local.place;
    if (local.note != was.note) result.note = local.note;
    if ('${local.toInput()['guestPersonIds']}' !=
        '${was.toInput()['guestPersonIds']}') {
      result.guests = local.guests;
    }
    return result;
  }

  final result = <DayDraft>[];
  for (final local in mine) {
    final id = local.id;
    if (id == null) {
      result.add(local.copy());
    } else if (now[id] case final theirs?) {
      result.add(merged(local, before[id] ?? theirs, theirs));
    } else if (before[id] case final was? when changed(local, was)) {
      lost++;
      result.add(local.copy()..id = null);
    }
  }
  // Days the other person added. Ones removed here stay removed.
  for (final theirs in server) {
    final id = theirs.id;
    if (id != null && !own.containsKey(id) && !before.containsKey(id)) {
      result.add(theirs.copy());
    }
  }
  return (days: result, lost: lost);
}

/// A suggestion of the server, or a family's own way.
class EventTemplate {
  EventTemplate._(this.raw);

  static List<EventTemplate> listOf(Object? json) => json is List
      ? [
          for (final row in json)
            if (row is Map && row['days'] is List) EventTemplate._(row)
        ]
      : const [];

  final Map<dynamic, dynamic> raw;

  String? get id => _text(raw['id']);
  String get key => _text(raw['key']) ?? id ?? '';
  bool get canDelete => raw['canDelete'] == true && id != null;
  String? name(bool nepali) => nepali
      ? _text(raw['nameNepali']) ?? _text(raw['nameEnglish'])
      : _text(raw['nameEnglish']) ?? _text(raw['nameNepali']);

  /// New cards for these days; no dates, no people, no places.
  List<DayDraft> drafts() {
    final days = [
      for (final row in raw['days'] as List)
        if (row is Map)
          DayDraft(
              nameNepali: _text(row['nameNepali']) ?? '',
              nameEnglish: _text(row['nameEnglish']) ?? '',
              offset: row['offsetDays'] is int ? row['offsetDays'] as int : 0)
    ];
    return days.isEmpty ? [DayDraft()] : days.take(maxEventDays).toList();
  }
}

/// What "Keep this as our family's way" sends: names and distances only.
List<Map<String, dynamic>> templateDays(List<DayDraft> drafts) {
  final dates = [for (final d in drafts) if (d.day != null) d.day!]..sort();
  return [
    for (final d in drafts)
      {
        if (d.nameNepali.trim().isNotEmpty) 'nameNepali': d.nameNepali.trim(),
        if (d.nameEnglish.trim().isNotEmpty)
          'nameEnglish': d.nameEnglish.trim(),
        'offsetDays': d.day == null || dates.isEmpty
            ? 0
            : d.day!.difference(dates.first).inDays.clamp(0, 60),
      }
  ];
}

/// The routes of the several-day event, each in [family] when the page was
/// opened from a list of several families.
class EventDaysApi {
  const EventDaysApi(this.api, [this.family]);

  final GenealogyApiService api;
  final FamilyOperation? family;

  static String _event(String id) =>
      '/calendar/events/${Uri.encodeComponent(id)}/days';

  Future<dynamic> _ask(String path,
      {String method = 'GET', Map<String, dynamic>? data}) {
    Future<dynamic> send() => api.requestJson(path,
        method: method, data: data, boundAccountId: api.chatAccountId);
    return family == null ? send() : family!.run(send);
  }

  /// An answer that is not what was asked for is a failure, never a success.
  Future<Map<String, dynamic>> _map(String path,
      {String method = 'GET',
      Map<String, dynamic>? data,
      required String holds}) async {
    final result = await _ask(path, method: method, data: data);
    if (result is! Map || !result.containsKey(holds)) {
      throw const FormatException('Unexpected answer');
    }
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> days(String eventId) =>
      _map(_event(eventId), holds: 'days');

  Future<void> save(
          String eventId, int scheduleVersion, List<DayDraft> drafts) =>
      _map(_event(eventId),
          method: 'PUT',
          data: {
            'scheduleVersion': scheduleVersion,
            'days': [for (final d in drafts) d.toInput()],
          },
          holds: 'days');

  Future<void> answerAll(String eventId, String response,
          {String? onBehalfOf}) =>
      _map('${_event(eventId)}/rsvp',
          method: 'POST',
          data: {
            'response': response,
            if (onBehalfOf != null) 'onBehalfOfPersonId': onBehalfOf,
          },
          holds: 'myRsvp');

  Future<void> answer(String eventId, String dayId, String response,
          {String? onBehalfOf,
          int? seenVersion,
          int? partySize,
          bool clearPartySize = false}) =>
      _map('${_event(eventId)}/${Uri.encodeComponent(dayId)}/rsvp',
          method: 'POST',
          data: {
            'response': response,
            if (onBehalfOf != null) 'onBehalfOfPersonId': onBehalfOf,
            if (seenVersion != null) 'seenVersion': seenVersion,
            if (clearPartySize)
              'partySize': null
            else if (partySize != null)
              'partySize': partySize,
          },
          holds: 'myRsvp');

  Future<Map<String, dynamic>> roster(String eventId) =>
      _map('${_event(eventId)}/roster', holds: 'days');

  Future<({List<EventTemplate> builtIn, List<EventTemplate> family})> templates(
      String? familyId) async {
    final query =
        familyId == null ? '' : '?familyId=${Uri.encodeQueryComponent(familyId)}';
    final json =
        await _map('/calendar/event-templates$query', holds: 'builtIn');
    return (
      builtIn: EventTemplate.listOf(json['builtIn']),
      family: EventTemplate.listOf(json['family'])
    );
  }

  Future<void> keepTemplate(
          String? familyId, String name, List<DayDraft> drafts) =>
      _map('/calendar/event-templates',
          method: 'POST',
          data: {
            if (familyId != null) 'familyId': familyId,
            'name': name,
            'days': templateDays(drafts),
          },
          holds: 'days');

  Future<void> deleteTemplate(String id) =>
      _map('/calendar/event-templates/${Uri.encodeComponent(id)}',
          method: 'DELETE', holds: 'deleted');
}
