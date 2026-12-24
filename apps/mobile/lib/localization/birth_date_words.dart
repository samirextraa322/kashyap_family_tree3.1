import 'package:flutter/widgets.dart';

import '../services/bs_calendar.dart';
import '../services/friendly_time.dart';
import 'bs_calendar_labels.dart';
import 'launch_copy.dart';

/// A recorded birth date in words: "12 Shrawan 2050 BS". A date kept in AD
/// says both, so nobody has to convert it. Null when nothing is recorded.
String? birthDateWords(BuildContext context,
    {Object? bs, Object? yearBs, Object? ad}) {
  final recorded = '${bs ?? yearBs ?? ''}'.trim();
  if (recorded.isNotEmpty) {
    final words = context.bsText(recorded);
    if (words != recorded) return words;
    final year = RegExp(r'^\d{4}$').hasMatch(recorded);
    return year ? context.bsYear(int.parse(recorded)) : recorded;
  }
  // An older server sends the day as an instant at midnight in its own zone.
  final day = parseIsoDateOnly(
      '${ad ?? ''}'.trim().replaceFirst(RegExp(r'T00:00:00.*$'), ''));
  if (day == null) return null;
  final converted = BsDay.fromAd(day);
  final inAd =
      '${friendlyDate(day, nepali: context.usesNepali)} ${context.usesNepali ? 'ई.सं.' : 'AD'}';
  return converted == null ? inAd : '${context.bsDate(converted)} ($inAd)';
}
