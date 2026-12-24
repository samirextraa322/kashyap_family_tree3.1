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
  final bs = (solar is String ? BsDay.parse(solar) : null) ??
      BsDay.fromAd(nepalWallClock(instant));
  return [
    if (bs != null) context.bsDate(bs),
    friendlyDate(nepalWallClock(instant), nepali: context.usesNepali),
  ].join(' · ');
}

/// "Time: 10:00 AM is now 10:00 PM", one line for each thing that changed. The
/// server sends only what this reader may see; nothing is worked out here.
List<String> eventChangeLines(
    BuildContext context, Map<dynamic, dynamic> event) {
  final changes = event['changes'];
  if (changes is! Map) return const [];
  final copy = context.launchText;
  final nepali = context.usesNepali;
  final lines = <String>[];
  String line(String labelNe, String labelEn, String old, String now) => copy(
      ne: '$labelNe: पहिले $old, अब $now', en: '$labelEn: $old is now $now');
  final start = changes['startsAt'];
  if (start is Map) {
    final old = DateTime.tryParse('${start['old']}');
    final now = DateTime.tryParse('${start['new']}');
    if (old != null && now != null) {
      final before = nepalWallClock(old), after = nepalWallClock(now);
      if (DateUtils.dateOnly(before) != DateUtils.dateOnly(after)) {
        lines.add(line('मिति', 'Date', friendlyDate(before, nepali: nepali),
            friendlyDate(after, nepali: nepali)));
      }
      if (before.hour != after.hour || before.minute != after.minute) {
        lines.add(line('समय', 'Time', friendlyClock(before, nepali: nepali),
            friendlyClock(after, nepali: nepali)));
      }
    }
  }
  final place = changes['location'];
  if (place is Map) {
    final none = copy(ne: 'नलेखिएको', en: 'not given');
    lines.add(line('स्थान', 'Place', '${place['old'] ?? none}',
        '${place['new'] ?? none}'));
  }
  return lines;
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
  // Others read this message, so "your time" would be wrong: it says "my".
  final mine = phoneTimeText(event['startsAt'],
      nepali: context.usesNepali, allDay: event['isAllDay'] == true);
  return [
    if (title is String) title,
    eventDateText(context, event),
    if (mine != null) '${copy(ne: 'मेरो समय', en: 'My time')}: $mine',
    if (location is String && location.trim().isNotEmpty)
      '${copy(ne: 'स्थान', en: 'Venue')}: ${location.trim()}',
    copy(
        ne: 'नेपाली वंशावली एपमा जवाफ दिनुहोस्',
        en: 'Reply in the Nepali Bansawali app'),
    if (link != null) '${copy(ne: 'डाउनलोड', en: 'Download')}: $link',
  ].join('\n');
}
