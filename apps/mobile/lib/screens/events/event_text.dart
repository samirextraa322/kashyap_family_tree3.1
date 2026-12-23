import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/bs_calendar.dart';
import '../../services/calendar_time.dart';
import '../../services/friendly_time.dart';
import '../access_invite_screen.dart';
import '../calendar_event_card.dart';

/// The event's recorded date and time. An all-day event never shows a time.
String eventDateText(BuildContext context, Map<dynamic, dynamic> event) {
  final start = event['startsAt'];
  final instant = start is String ? DateTime.tryParse(start) : null;
  if (event['isAllDay'] != true || instant == null || !instant.isUtc) {
    return calendarEventDateLine(context, event);
  }
  final solar = event['solarDate'];
  final bs = solar is String ? BsDay.parse(solar) : null;
  return [
    if (bs != null) context.bsDate(bs),
    friendlyDate(nepalWallClock(instant), nepali: context.usesNepali),
  ].join(' · ');
}

/// "Today", "Tomorrow" or "In 5 days", counted between Nepal calendar days.
/// Null when the event has no recorded instant; nothing is converted or guessed.
String? eventCountdown(Object? startsAt,
    {required bool nepali, DateTime? now}) {
  final instant = startsAt is String ? DateTime.tryParse(startsAt) : null;
  if (instant == null || !instant.isUtc) return null;
  final start = nepalWallClock(instant);
  final today = nepalWallClock(now ?? DateTime.now());
  final days = DateTime.utc(start.year, start.month, start.day)
      .difference(DateTime.utc(today.year, today.month, today.day))
      .inDays;
  if (days == 0) return nepali ? 'आज' : 'Today';
  if (days == 1) return nepali ? 'भोलि' : 'Tomorrow';
  if (days == -1) return nepali ? 'हिजो' : 'Yesterday';
  final number = localDigits('${days.abs()}', nepali: nepali);
  if (days > 0) return nepali ? '$number दिनपछि' : 'In $number days';
  return nepali ? '$number दिन अघि' : '$number days ago';
}

/// Only title, date and time, venue and how to reply. Never the description,
/// guest names, counts or ids.
String buildEventShareText(
  BuildContext context,
  Map<dynamic, dynamic> event, {
  String downloadUrl = inviteDownloadUrl,
}) {
  final copy = context.launchText;
  final title = event['title'];
  final location = event['location'];
  final link = normalizedInviteDownloadUrl(downloadUrl);
  return [
    if (title is String) title,
    eventDateText(context, event),
    if (location is String && location.trim().isNotEmpty)
      '${copy(ne: 'स्थान', en: 'Venue')}: ${location.trim()}',
    copy(
        ne: 'नेपाली वंशावली एपमा जवाफ दिनुहोस्',
        en: 'Reply in the Nepali Bansawali app'),
    if (link != null) '${copy(ne: 'डाउनलोड', en: 'Download')}: $link',
  ].join('\n');
}
