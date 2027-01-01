import 'package:flutter/foundation.dart' show visibleForTesting;

import '../localization/bs_calendar_labels.dart';
import 'bs_calendar.dart';
import 'calendar_time.dart';

const _enMonths = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const _neMonths = [
  'जनवरी', 'फेब्रुअरी', 'मार्च', 'अप्रिल', 'मे', 'जुन', //
  'जुलाई', 'अगस्ट', 'सेप्टेम्बर', 'अक्टोबर', 'नोभेम्बर', 'डिसेम्बर',
];

/// "20 Dec", where the year is clear.
String friendlyDayMonth(DateTime wall, {required bool nepali}) => localDigits(
    '${wall.day} ${(nepali ? _neMonths : _enMonths)[wall.month - 1]}',
    nepali: nepali);

/// The small English day in a BS month: the first of a month names it.
String adCellDay(DateTime day) =>
    day.day == 1 ? '${_enMonths[day.month - 1]} 1' : '${day.day}';

String localDigits(String text, {required bool nepali}) => nepali
    ? text.replaceAllMapped(
        RegExp('[0-9]'), (match) => '०१२३४५६७८९'[int.parse(match[0]!)])
    : text;

/// Formats the Gregorian fields of [wall]; no calendar conversion.
String friendlyDate(DateTime wall, {required bool nepali}) => localDigits(
    '${wall.day} ${(nepali ? _neMonths : _enMonths)[wall.month - 1]} ${wall.year}',
    nepali: nepali);

/// A space a line is never broken at: a time stays whole.
const _together = '\u00A0';

String friendlyClock(DateTime wall, {required bool nepali}) {
  final hour = wall.hour % 12 == 0 ? 12 : wall.hour % 12;
  final minute = wall.minute.toString().padLeft(2, '0');
  if (!nepali) {
    return '$hour:$minute$_together${wall.hour < 12 ? 'AM' : 'PM'}';
  }
  final part = wall.hour >= 4 && wall.hour < 12
      ? 'बिहान'
      : wall.hour >= 12 && wall.hour < 16
          ? 'दिउँसो'
          : wall.hour >= 16 && wall.hour < 20
              ? 'साँझ'
              : 'राति';
  return '$part$_together${localDigits('$hour:$minute', nepali: true)}';
}

String friendlyWall(DateTime wall, {required bool nepali}) =>
    '${friendlyDate(wall, nepali: nepali)}, ${friendlyClock(wall, nepali: nepali)}';

String _unavailable(bool nepali) =>
    nepali ? 'समय उपलब्ध छैन' : 'Time unavailable';

const _enWeekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _neWeekdays = ['सोम', 'मंग', 'बुध', 'बिही', 'शुक्र', 'शनि', 'आइत'];

/// How far this phone's clock is from UTC at [instant], summer time included.
/// Tests replace it to stand somewhere else.
@visibleForTesting
Duration Function(DateTime instant) phoneOffsetAt = _phoneOffset;

Duration _phoneOffset(DateTime instant) => instant.toLocal().timeZoneOffset;

/// Puts the real phone clock back after a test.
@visibleForTesting
void resetPhoneOffset() => phoneOffsetAt = _phoneOffset;

/// True when the device's local offset differs from Nepal Standard Time (UTC+05:45).
bool isOutsideNepalTimeZone({DateTime? reference, Duration? deviceOffset}) {
  final offset =
      deviceOffset ?? phoneOffsetAt((reference ?? DateTime.now()).toUtc());
  return offset != const Duration(minutes: 345);
}

/// A timed event's start on this phone's own clock, "Sun 3 Jan, 4:15 AM". When
/// that is another day than in Nepal, the BS date of it comes first.
/// Null on a phone set to Nepal time, and for anything without a clock time.
String? phoneTimeText(Object? startsAt,
    {required bool nepali, bool allDay = false}) {
  final instant = startsAt is String ? DateTime.tryParse(startsAt) : null;
  if (allDay || instant == null || !instant.isUtc) return null;
  final offset = phoneOffsetAt(instant);
  if (offset == const Duration(minutes: 345)) return null;
  final wall = instant.add(offset);
  final day = '${(nepali ? _neWeekdays : _enWeekdays)[wall.weekday - 1]} '
      '${wall.day} ${(nepali ? _neMonths : _enMonths)[wall.month - 1]}';
  final bs = wall.day == nepalWallClock(instant).day
      ? null
      : BsDay.fromAd(DateTime.utc(wall.year, wall.month, wall.day));
  final other = bs == null
      ? ''
      : '${bs.day} ${bsMonthNameIn(bs.month, nepali: nepali)} · ';
  return '${localDigits('$other$day', nepali: nepali)}, '
      '${friendlyClock(wall, nepali: nepali)}';
}

/// "UTC+3": which clock "your time" is. A country or city is never guessed
/// from it, since many places share an offset.
String? phoneZoneText(Object? startsAt, {required bool nepali}) {
  final instant = startsAt is String ? DateTime.tryParse(startsAt) : null;
  if (instant == null) return null;
  final minutes = phoneOffsetAt(instant.toUtc()).inMinutes;
  final rest = minutes.abs() % 60;
  return localDigits(
      'UTC${minutes < 0 ? '-' : '+'}${minutes.abs() ~/ 60}'
      '${rest == 0 ? '' : ':${rest.toString().padLeft(2, '0')}'}',
      nepali: nepali);
}

/// "Your time (UTC+3): Sun 3 Jan, 4:15 AM", the second line under an event's
/// time. [mine] says it is the sender's, in a message others read.
String? yourTimeLine(Object? startsAt,
    {required bool nepali, bool allDay = false, bool mine = false}) {
  final time = phoneTimeText(startsAt, nepali: nepali, allDay: allDay);
  if (time == null) return null;
  if (nepali) {
    final whose = mine ? 'मेरो स्थानीय समय' : 'तपाईंको स्थानीय समय';
    return '$whose: $time';
  }
  final whose = mine ? 'My time' : 'Your time';
  return '$whose (${phoneZoneText(startsAt, nepali: false)}): $time';
}

/// Strictly parses a Gregorian YYYY-MM-DD calendar date without rollover.
DateTime? parseIsoDateOnly(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value.trim());
  if (match == null) return null;
  final y = int.parse(match.group(1)!);
  final m = int.parse(match.group(2)!);
  final d = int.parse(match.group(3)!);
  final date = DateTime.utc(y, m, d);
  if (date.year != y || date.month != m || date.day != d) return null;
  return date;
}

/// Formats a wall-clock date as "Fri, 25 Dec" (or with year when [includeYear] is true).
String friendlyWeekdayDate(
  DateTime wall, {
  required bool nepali,
  bool includeYear = false,
}) {
  final weekday = (nepali ? _neWeekdays : _enWeekdays)[wall.weekday - 1];
  final month = (nepali ? _neMonths : _enMonths)[wall.month - 1];
  final base = includeYear
      ? '$weekday, ${wall.day} $month ${wall.year}'
      : '$weekday, ${wall.day} $month';
  return localDigits(base, nepali: nepali);
}

/// Formats a strict YYYY-MM-DD date as "Fri, 25 Dec" (no year by default).
String? friendlyDateOnly(
  String ymd, {
  required bool nepali,
  bool includeYear = false,
}) {
  final parsed = parseIsoDateOnly(ymd);
  if (parsed == null) return null;
  return friendlyWeekdayDate(parsed, nepali: nepali, includeYear: includeYear);
}

/// Formats a server UTC instant as "Fri, 25 Dec · 10:00 AM", appending
/// " · Nepal time" only when the device is in a different time zone.
String friendlyEventDateTime(
  Object? value, {
  required bool nepali,
  bool includeYear = false,
  bool dateOnly = false,
  Duration? deviceOffset,
}) {
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (parsed == null) return _unavailable(nepali);
  if (!parsed.isUtc) {
    return friendlyWeekdayDate(parsed,
        nepali: nepali, includeYear: includeYear);
  }
  final wall = nepalWallClock(parsed);
  final datePart =
      friendlyWeekdayDate(wall, nepali: nepali, includeYear: includeYear);
  // An all-day event has no time to claim.
  if (dateOnly) return datePart;
  final timePart = friendlyClock(wall, nepali: nepali);
  final zoneSuffix =
      isOutsideNepalTimeZone(reference: parsed, deviceOffset: deviceOffset)
          ? (nepali ? ' · नेपाल$_togetherसमय' : ' · Nepal${_together}time')
          : '';
  return '$datePart · $timePart$zoneSuffix';
}

/// When something happened, on this phone's own clock, as the phone showed it
/// then. A value without a zone (a plain date) is shown as its recorded date
/// only, never shifted.
String friendlyDateTime(Object? value, {required bool nepali}) {
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (parsed == null) return _unavailable(nepali);
  if (!parsed.isUtc) return friendlyDate(parsed, nepali: nepali);
  return friendlyWall(parsed.add(phoneOffsetAt(parsed)), nepali: nepali);
}

/// "11 Poush 2083 BS · 26 Dec 2026 AD", the day of [wall]. Outside the BS table
/// it is [noBs], when given, and the AD day: a BS date is never guessed.
String bothDates(DateTime wall, {required bool nepali, String? noBs}) {
  final bs = BsDay.fromAd(wall);
  final shownBs = bs == null
      ? noBs
      : '${localDigits('${bs.day} ${bsMonthNameIn(bs.month, nepali: nepali)} ${bs.year}', nepali: nepali)} '
          '${nepali ? 'वि.सं.' : 'BS'}';
  final ad =
      '${friendlyDate(wall, nepali: nepali)} ${nepali ? 'ई.सं.' : 'AD'}';
  return shownBs == null ? ad : '$shownBs · $ad';
}

/// [friendlyDateTime] with both calendars, on the same phone clock.
String bothDatesTime(Object? value, {required bool nepali}) {
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (parsed == null) return _unavailable(nepali);
  return parsed.isUtc
      ? accountDeadline(parsed, nepali: nepali)
      : bothDates(parsed, nepali: nepali);
}

/// Both calendars describe the same day on this phone, without guessing coverage.
String accountDeadline(DateTime instant, {required bool nepali}) {
  final wall = instant.isUtc ? instant.add(phoneOffsetAt(instant)) : instant;
  final date = bothDates(wall,
      nepali: nepali, noBs: nepali ? 'वि.सं. उपलब्ध छैन' : 'BS unavailable');
  return '$date, ${friendlyClock(wall, nepali: nepali)}';
}

/// "5 minutes ago", "Yesterday", then the date, all judged in Nepal time.
String friendlyRelative(Object? value, {required bool nepali, DateTime? now}) {
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (parsed == null || !parsed.isUtc) return _unavailable(nepali);
  final current = (now ?? DateTime.now()).toUtc();
  final age = current.difference(parsed);
  final wall = nepalWallClock(parsed);
  final today = nepalWallClock(current);
  final days = DateTime.utc(today.year, today.month, today.day)
      .difference(DateTime.utc(wall.year, wall.month, wall.day))
      .inDays;
  String number(int n) => localDigits('$n', nepali: nepali);
  if (!age.isNegative && age.inMinutes < 1) {
    return nepali ? 'भर्खरै' : 'Just now';
  }
  if (!age.isNegative && age.inMinutes < 60) {
    final n = age.inMinutes;
    return nepali
        ? '${number(n)} मिनेट अघि'
        : '$n ${n == 1 ? 'minute' : 'minutes'} ago';
  }
  if (!age.isNegative && days == 0) {
    final n = age.inHours;
    return nepali
        ? '${number(n)} घण्टा अघि'
        : '$n ${n == 1 ? 'hour' : 'hours'} ago';
  }
  if (days == 1) return nepali ? 'हिजो' : 'Yesterday';
  return friendlyDate(wall, nepali: nepali);
}
