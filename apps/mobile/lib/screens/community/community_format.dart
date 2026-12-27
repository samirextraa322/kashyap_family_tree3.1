import 'package:flutter/widgets.dart';

import '../../services/calendar_time.dart';

const _nepaliMonths = [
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

const _englishMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _digits(int value, {required bool nepali}) {
  final text = value.toString();
  if (!nepali) {
    return text;
  }
  return text.replaceAllMapped(
    RegExp('[0-9]'),
    (match) => '०१२३४५६७८९'[int.parse(match[0]!)],
  );
}

/// Formats a post or comment author name without ever exposing raw IDs.
String communityAuthorName(Object? raw, {required bool nepali}) {
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty && trimmed.toLowerCase() != 'community member') {
      return trimmed;
    }
  }
  return nepali ? 'परिवारका सदस्य' : 'Family member';
}

/// Formats an ISO timestamp as a friendly relative time or date in Nepal time (UTC+05:45).
String communityRelativeTime(
  Object? raw, {
  required bool nepali,
  DateTime? now,
}) {
  if (raw is! String || raw.trim().isEmpty) {
    return '';
  }
  final parsed = DateTime.tryParse(raw.trim());
  if (parsed == null) {
    return '';
  }

  final createdUtc = parsed.toUtc();
  final nowUtc = (now ?? DateTime.now()).toUtc();
  final createdWall = nepalWallClock(createdUtc);
  final nowWall = nepalWallClock(nowUtc);
  final diff = nowUtc.difference(createdUtc);

  if (!diff.isNegative || diff.abs() < const Duration(minutes: 1)) {
    if (diff.inSeconds < 60) {
      return nepali ? 'अहिले भर्खर' : 'Just now';
    }
    if (diff.inMinutes < 60) {
      final mins = diff.inMinutes;
      final n = _digits(mins, nepali: nepali);
      return nepali
          ? '$n मिनेट अघि'
          : mins == 1
              ? '1 minute ago'
              : '$mins minutes ago';
    }
    final createdDay = DateTime.utc(
      createdWall.year,
      createdWall.month,
      createdWall.day,
    );
    final nowDay = DateTime.utc(nowWall.year, nowWall.month, nowWall.day);
    final dayDiff = nowDay.difference(createdDay).inDays;
    if (dayDiff == 0) {
      final hours = diff.inHours < 1 ? 1 : diff.inHours;
      final n = _digits(hours, nepali: nepali);
      return nepali
          ? '$n घण्टा अघि'
          : hours == 1
              ? '1 hour ago'
              : '$hours hours ago';
    }
    if (dayDiff == 1) {
      return nepali ? 'हिजो' : 'Yesterday';
    }
  }

  final day = _digits(createdWall.day, nepali: nepali);
  final year = _digits(createdWall.year, nepali: nepali);
  final month = nepali
      ? _nepaliMonths[createdWall.month - 1]
      : _englishMonths[createdWall.month - 1];
  return '$day $month $year';
}

/// Maps known moderation statuses to plain words; never returns raw codes.
String communityStatusLabel(String? status, {required bool nepali}) =>
    switch (status?.trim().toUpperCase()) {
      'PUBLISHED' => nepali ? 'प्रकाशित' : 'Published',
      'PENDING' ||
      'PENDING_MODERATION' ||
      'NEEDS_REVIEW' =>
        nepali ? 'समीक्षाको पर्खाइमा' : 'Waiting for review',
      'FLAGGED' => nepali ? 'समीक्षाका लागि चिह्नित' : 'Flagged for review',
      'ESCALATED' => nepali ? 'माथिल्लो समीक्षामा' : 'Escalated for review',
      'REJECTED' => nepali ? 'अस्वीकृत' : 'Not approved',
      'HIDDEN' => nepali ? 'लुकाइएको' : 'Hidden',
      'REMOVED' || 'DELETED' => nepali ? 'हटाइएको' : 'Removed',
      'ARCHIVED' => nepali ? 'अभिलेखमा राखिएको' : 'Archived',
      'DRAFT' => nepali ? 'मस्यौदा' : 'Draft',
      _ => nepali ? 'स्थिति उपलब्ध छैन' : 'Status unavailable',
    };

/// Categories that always go through review before publication.
bool isReviewedCommunityCategory(String? category) =>
    category == 'PROPERTY_ROOM' ||
    category == 'ASSISTANCE' ||
    category == 'MISSING_PERSON';

/// Maps a post create/edit/sharing API response to a notice key using moderationStatus.
String communitySubmitNoticeKey(Object? response) {
  final status = response is Map ? response['moderationStatus'] : null;
  if (status is String) {
    switch (status.trim().toUpperCase()) {
      case 'PUBLISHED':
        return 'posted';
      case 'PENDING':
      case 'PENDING_MODERATION':
        return 'sentForReview';
    }
  }
  return 'submittedNeutral';
}

String? communityNoticeText(String? key, {required bool nepali}) =>
    switch (key) {
      'posted' => nepali ? 'पोस्ट भयो' : 'Posted',
      'sentForReview' => nepali
          ? 'समीक्षामा पठाइयो। स्वीकृत भएपछि देखिनेछ।'
          : 'Sent for review. It will appear once approved.',
      'submittedNeutral' => nepali
          ? 'पठाइयो। स्वीकृति अवस्था पृष्ठमा देखिनेछ।'
          : 'Saved. Check the feed for its current status.',
      'nowRelatives' => nepali
          ? 'अब यो तपाईंका आफन्तले मात्र देख्नेछन्।'
          : 'Now only your relatives can see it.',
      'nowEveryone' => nepali
          ? 'अब यो तपाईंको परिवारका सबै जनाले देख्नेछन्।'
          : 'Now everyone in your family can see it.',
      'reported' => nepali
          ? 'धन्यवाद। यो पोस्ट अब तपाईंलाई देखिँदैन, र जिम्मेवार सदस्यले हेर्नुहुनेछ।'
          : 'Thank you. This post is now hidden for you, and an admin will look at it.',
      'reelProcessing' => nepali
          ? 'भिडियो अपलोड भयो, प्रशोधन हुँदैछ'
          : 'Reel uploaded and processing',
      _ => null,
    };

/// Convenience for localized digits matching [BsCalendarLabels.bsNumber].
String communityNumber(int value, {required bool nepali}) =>
    _digits(value, nepali: nepali);

/// "Name · time" line of a post or comment.
String communityAuthorAndTime({
  required Object? authorName,
  required Object? createdAt,
  required bool nepali,
  DateTime? now,
}) {
  final author = communityAuthorName(authorName, nepali: nepali);
  final time = communityRelativeTime(createdAt, nepali: nepali, now: now);
  return time.isEmpty ? author : '$author · $time';
}

/// Review states in words. A code this app does not know is never shown raw.
String communityStatusText(Object? code, {required bool nepali}) {
  String say(String ne, String en) => nepali ? ne : en;
  return switch (code) {
    'PUBLISHED' => say('प्रकाशित', 'Published'),
    'REJECTED' => say('अस्वीकृत', 'Not approved'),
    'OPEN' => say('समीक्षा बाँकी', 'Waiting for review'),
    'RESOLVED' => say('समीक्षा भयो', 'Reviewed'),
    'WITHDRAWN' => say('फिर्ता लिइयो', 'Taken back'),
    'KEPT' => say('राखियो', 'Kept'),
    'REMOVED' => say('हटाइयो', 'Removed'),
    'DISCUSSION' => say('छलफल', 'Discussion'),
    'ANNOUNCEMENT' => say('सूचना', 'Announcement'),
    'MEMORY' => say('सम्झना', 'Memory'),
    _ => say('अवस्था उपलब्ध छैन', 'Status unavailable'),
  };
}

/// Why a comment was reported, in words.
String communityReportText(Object? code, {required bool nepali}) =>
    switch (code) {
      'ABUSE' => nepali ? 'दुर्व्यवहार' : 'Abuse',
      'PRIVACY' => nepali ? 'गोपनीयता' : 'Privacy',
      'SPAM' => nepali ? 'अनावश्यक सन्देश' : 'Spam',
      _ => nepali ? 'अन्य' : 'Other',
    };

/// The title sent for a post written without one: its first line, cut at a
/// word so it stays short.
String communityTitleFrom(String content) {
  final line = content.trim().split('\n').first.trim();
  if (line.characters.length <= 60) return line;
  final head = line.characters.take(61).toString();
  final space = head.lastIndexOf(' ');
  return space > 0
      ? head.substring(0, space).trim()
      : line.characters.take(60).toString();
}

/// False when the title only repeats how the post begins.
bool communityShowsTitle(Map post) {
  String plain(Object? value) =>
      (value?.toString() ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  final title = plain(post['title']);
  return title.isNotEmpty && !plain(post['content']).startsWith(title);
}
