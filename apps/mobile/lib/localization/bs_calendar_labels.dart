import 'package:flutter/widgets.dart';

import '../services/bs_calendar.dart';
import '../services/friendly_time.dart';
import 'launch_copy.dart';

/// A BS month's name, for words built without a page.
String bsMonthNameIn(int month, {required bool nepali}) => (nepali
    ? const [
        'वैशाख',
        'जेठ',
        'असार',
        'साउन',
        'भदौ',
        'असोज',
        'कार्तिक',
        'मंसिर',
        'पुस',
        'माघ',
        'फागुन',
        'चैत'
      ]
    : const [
        'Baisakh',
        'Jestha',
        'Asar',
        'Shrawan',
        'Bhadra',
        'Asoj',
        'Kartik',
        'Mangsir',
        'Poush',
        'Magh',
        'Falgun',
        'Chaitra'
      ])[month - 1];

extension BsCalendarLabels on BuildContext {
  String bsNumber(int number) {
    final text = number.toString();
    return usesNepali
        ? text.replaceAllMapped(
            RegExp('[0-9]'), (match) => '०१२३४५६७८९'[int.parse(match[0]!)])
        : text;
  }

  String bsMonthName(int month) => bsMonthNameIn(month, nepali: usesNepali);

  List<String> get bsWeekdays => usesNepali
      ? const ['आ', 'सो', 'मं', 'बु', 'बि', 'शु', 'श']
      : const ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  String bsMonthYear(BsDay date) {
    final month = bsMonthName(date.month);
    final year = bsNumber(date.year);
    return usesNepali ? '$month $year वि.सं.' : '$month $year BS';
  }

  /// A recorded BS date in words. Works for old years too, because nothing is
  /// converted. Text that is not a date is returned as it is.
  String bsText(String raw) {
    final match = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(raw.trim());
    if (match == null) return raw.trim();
    final month = int.parse(match[2]!);
    if (month < 1 || month > 12) return raw.trim();
    return bsDate(BsDay(int.parse(match[1]!), month, int.parse(match[3]!)));
  }

  String bsYear(int year) =>
      usesNepali ? '${bsNumber(year)} वि.सं.' : '$year BS';

  /// "10 Poush", where the year is clear.
  String bsDayMonth(BsDay date) =>
      '${bsNumber(date.day)} ${bsMonthName(date.month)}';

  String bsDate(BsDay date) => '${bsNumber(date.day)} ${bsMonthYear(date)}';

  /// The day somebody just chose. A Nepali reader sees the Nepali date first,
  /// with the other calendar after it.
  String chosenDayAndTime(DateTime wall) {
    final bs = usesNepali ? BsDay.fromAd(wall) : null;
    if (bs == null) return friendlyWall(wall, nepali: usesNepali);
    return '${bsDate(bs)}, ${friendlyClock(wall, nepali: true)}\n'
        '${friendlyDate(wall, nepali: true)}';
  }
}
