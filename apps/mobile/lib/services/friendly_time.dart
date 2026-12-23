import 'calendar_time.dart';

const _enMonths = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const _neMonths = [
  'जनवरी', 'फेब्रुअरी', 'मार्च', 'अप्रिल', 'मे', 'जुन', //
  'जुलाई', 'अगस्ट', 'सेप्टेम्बर', 'अक्टोबर', 'नोभेम्बर', 'डिसेम्बर',
];

String localDigits(String text, {required bool nepali}) => nepali
    ? text.replaceAllMapped(
        RegExp('[0-9]'), (match) => '०१२३४५६७८९'[int.parse(match[0]!)])
    : text;

/// Formats the Gregorian fields of [wall]; no calendar conversion.
String friendlyDate(DateTime wall, {required bool nepali}) => localDigits(
    '${wall.day} ${(nepali ? _neMonths : _enMonths)[wall.month - 1]} ${wall.year}',
    nepali: nepali);

String friendlyClock(DateTime wall, {required bool nepali}) {
  final hour = wall.hour % 12 == 0 ? 12 : wall.hour % 12;
  final minute = wall.minute.toString().padLeft(2, '0');
  if (!nepali) return '$hour:$minute ${wall.hour < 12 ? 'AM' : 'PM'}';
  final part = wall.hour >= 4 && wall.hour < 12
      ? 'बिहान'
      : wall.hour >= 12 && wall.hour < 16
          ? 'दिउँसो'
          : wall.hour >= 16 && wall.hour < 20
              ? 'साँझ'
              : 'राति';
  return '$part ${localDigits('$hour:$minute', nepali: true)}';
}

String friendlyWall(DateTime wall, {required bool nepali}) =>
    '${friendlyDate(wall, nepali: nepali)}, ${friendlyClock(wall, nepali: nepali)}';

String _unavailable(bool nepali) =>
    nepali ? 'समय उपलब्ध छैन' : 'Time unavailable';

/// A server instant in Nepal time. A value without a zone (a plain date) is
/// shown as its recorded date only, never shifted.
String friendlyDateTime(Object? value, {required bool nepali}) {
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (parsed == null) return _unavailable(nepali);
  if (!parsed.isUtc) return friendlyDate(parsed, nepali: nepali);
  return friendlyWall(nepalWallClock(parsed), nepali: nepali);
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
