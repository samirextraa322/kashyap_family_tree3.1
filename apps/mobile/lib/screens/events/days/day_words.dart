import 'package:flutter/material.dart';

import '../../../localization/bs_calendar_labels.dart';
import '../../../localization/launch_copy.dart';
import '../../../services/bs_calendar.dart';
import '../../../services/event_days.dart';
import '../../../services/friendly_time.dart';

/// "१८ माघ · १ Feb · 10:00": the Nepali day first, then the Western one.
String dayLine(BuildContext context, DateTime? date, {String? time}) {
  if (date == null) {
    return context.launchText(ne: 'मिति उपलब्ध छैन', en: 'Date unavailable');
  }
  final bs = BsDay.fromAd(date);
  final clock = time?.split(':');
  return [
    if (bs != null) context.bsDate(bs),
    friendlyDate(date, nepali: context.usesNepali),
    if (clock != null && clock.length >= 2)
      friendlyClock(
          DateTime.utc(date.year, date.month, date.day,
              int.tryParse(clock[0]) ?? 0, int.tryParse(clock[1]) ?? 0),
          nepali: context.usesNepali),
  ].join(' · ');
}

/// The first and the last of the reader's days.
String daySpan(BuildContext context, EventSchedule schedule) {
  String short(DateTime date) {
    final bs = BsDay.fromAd(date);
    return [
      if (bs != null) context.bsDayMonth(bs),
      friendlyDate(date, nepali: context.usesNepali),
    ].join(' · ');
  }

  if (schedule.first == schedule.last) return short(schedule.first);
  return context.launchText(
      ne: '${short(schedule.first)} देखि ${short(schedule.last)} सम्म',
      en: '${short(schedule.first)} to ${short(schedule.last)}');
}

/// "Next: Wedding · 20 Magh · 1 Feb · 10:00", or null when all are past.
String? nextProgramLine(BuildContext context, EventSchedule schedule) {
  final next = schedule.upcoming();
  if (next == null) return null;
  final words = [
    next.name(context.usesNepali),
    dayLine(context, next.date, time: next.time),
  ].whereType<String>().join(' · ');
  return context.launchText(ne: 'अर्को: $words', en: 'Next: $words');
}
