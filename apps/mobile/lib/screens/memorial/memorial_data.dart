import 'package:flutter/widgets.dart';

import '../../localization/launch_copy.dart';
import '../../services/genealogy_api_service.dart';

/// Field limits enforced by `services/api/src/modules/genealogy/memorial.ts`.
abstract final class MemorialLimits {
  static const int tithiTextMax = 100;
  static const int tithiNoteMax = 500;
  static const int biographyMax = 4000;
}

/// Exact Tithi source codes accepted by the API and `person_memorials` check.
enum TithiSource {
  familyKnowledge('FAMILY_KNOWLEDGE'),
  document('DOCUMENT'),
  priestRecord('PRIEST_RECORD'),
  other('OTHER');

  const TithiSource(this.apiValue);

  final String apiValue;

  static TithiSource? fromApi(Object? value) {
    if (value is! String) {
      return null;
    }
    for (final source in TithiSource.values) {
      if (source.apiValue == value) {
        return source;
      }
    }
    return null;
  }

  String label(BuildContext context) {
    return switch (this) {
      TithiSource.familyKnowledge => context.launchText(
          ne: 'पारिवारिक जानकारी',
          en: 'Family knowledge',
        ),
      TithiSource.document => context.launchText(
          ne: 'लिखित कागजात',
          en: 'Written document',
        ),
      TithiSource.priestRecord => context.launchText(
          ne: 'पुरोहित वा जानकारको टिपोट',
          en: 'Priest or guide’s record',
        ),
      TithiSource.other => context.launchText(
          ne: 'अन्य',
          en: 'Other',
        ),
    };
  }
}

/// Returns a readable label for a raw source string without hiding unknowns.
String tithiSourceLabel(BuildContext context, String rawSource) {
  final parsed = TithiSource.fromApi(rawSource);
  if (parsed != null) {
    return parsed.label(context);
  }
  return context.launchText(
    ne: 'स्रोत उपलब्ध छैन',
    en: 'Source unavailable',
  );
}

class MemorialDeathTithi {
  const MemorialDeathTithi({
    required this.text,
    required this.source,
    this.note,
    required this.verified,
    this.verifiedAt,
  });

  /// Exact text entered by the family; never modified, converted, or guessed.
  final String text;
  final String source;
  final String? note;
  final bool verified;
  final String? verifiedAt;

  static MemorialDeathTithi? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final text = raw['text'];
    final source = raw['source'];
    if (text is! String || text.isEmpty || source is! String || source.isEmpty) {
      return null;
    }
    final note = raw['note'];
    final verifiedAt = raw['verifiedAt'];
    return MemorialDeathTithi(
      text: text,
      source: source,
      note: note is String && note.isNotEmpty ? note : null,
      verified: raw['verified'] == true,
      verifiedAt: verifiedAt is String && verifiedAt.isNotEmpty ? verifiedAt : null,
    );
  }
}

/// Parsed response from `GET /genealogy/people/:id/memorial`.
class MemorialRecord {
  const MemorialRecord({
    required this.personId,
    required this.livingStatus,
    this.deathDateAd,
    this.deathDateBs,
    this.biography,
    this.deathTithi,
    this.createdAt,
  });

  final String personId;
  final String livingStatus;
  final String? deathDateAd;

  /// Exactly as recorded in Bikram Sambat, never converted.
  final String? deathDateBs;
  final String? biography;
  final MemorialDeathTithi? deathTithi;
  final String? createdAt;

  factory MemorialRecord.fromJson(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('Invalid memorial response');
    }
    final personId = raw['personId'];
    final livingStatus = raw['livingStatus'];
    if (personId is! String || personId.isEmpty) {
      throw const FormatException('Invalid memorial response');
    }
    final deathDateAd = raw['deathDateAd'];
    final deathDateBs = raw['deathDateBs'];
    final biography = raw['biography'];
    final createdAt = raw['createdAt'];
    return MemorialRecord(
      personId: personId,
      livingStatus: livingStatus is String ? livingStatus : '',
      deathDateAd:
          deathDateAd is String && deathDateAd.isNotEmpty ? deathDateAd : null,
      deathDateBs:
          deathDateBs is String && deathDateBs.isNotEmpty ? deathDateBs : null,
      biography: biography is String && biography.isNotEmpty ? biography : null,
      deathTithi: MemorialDeathTithi.fromJson(raw['deathTithi']),
      createdAt: createdAt is String && createdAt.isNotEmpty ? createdAt : null,
    );
  }
}

final RegExp _isoDayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Checks only the shape of a BS date; the server owns the BS month lengths.
bool isPlausibleBsDay(String value) {
  if (!_isoDayPattern.hasMatch(value)) {
    return false;
  }
  final parts = value.split('-').map(int.parse).toList();
  return parts[0] >= 1500 &&
      parts[0] <= 2200 &&
      parts[1] >= 1 &&
      parts[1] <= 12 &&
      parts[2] >= 1 &&
      parts[2] <= 32;
}

/// Validates a `YYYY-MM-DD` real calendar date without timezone guessing.
bool isValidIsoCalendarDay(String value) {
  if (!_isoDayPattern.hasMatch(value)) {
    return false;
  }
  final parts = value.split('-');
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) {
    return false;
  }
  if (month < 1 || month > 12 || day < 1 || day > 31) {
    return false;
  }
  final parsed = DateTime.utc(year, month, day);
  return parsed.year == year && parsed.month == month && parsed.day == day;
}

/// Maps every memorial and change-request API error code to a calm message.
String memorialErrorMessage(BuildContext context, Object error) {
  final copy = context.launchText;
  if (error is ApiRequestException) {
    switch (error.errorCode) {
      case 'MEMORIAL_ALREADY_PENDING':
        return copy(
          ne: 'यस व्यक्तिका लागि एउटा स्मृति प्रस्ताव पहिले नै समीक्षामा छ।',
          en: 'A memorial proposal for this person is already waiting for review.',
        );
      case 'MEMORIAL_ALREADY_EXISTS':
        return copy(
          ne: 'यस व्यक्तिका लागि स्मृति पृष्ठ पहिले नै उपलब्ध छ।',
          en: 'A memorial already exists for this person.',
        );
      case 'PERSON_PRIVACY_REDACTED':
        return copy(
          ne: 'यो अभिलेख गोपनीयताका कारण हटाइएको छ, त्यसैले स्मृति पृष्ठ थप्न मिल्दैन।',
          en: 'This record has been privacy-redacted and cannot receive a memorial.',
        );
      case 'PERSON_ARCHIVED':
        return copy(
          ne: 'यो अभिलेख अभिलेखित छ, त्यसैले स्मृति पृष्ठ थप्न मिल्दैन।',
          en: 'This person record is archived and cannot receive a memorial.',
        );
      case 'PERSON_NOT_FOUND':
        return copy(
          ne: 'यो व्यक्ति फेला परेन।',
          en: 'This person could not be found.',
        );
      case 'MEMORIAL_INVALID_DATE':
        return copy(
          ne: 'यो मिति मिलेन। साल, महिना र दिन फेरि हेर्नुहोस्।',
          en: 'This date does not look right. Check the year, month and day.',
        );
      case 'BIRTH_DATE_IN_FUTURE':
        return copy(
          ne: 'जन्म मिति भविष्यको हुन सक्दैन।',
          en: 'The birth date cannot be in the future.',
        );
      case 'DEATH_DATE_IN_FUTURE':
        return copy(
          ne: 'निधन मिति भविष्यको हुन सक्दैन।',
          en: 'The death date cannot be in the future.',
        );
      case 'DEATH_BEFORE_BIRTH':
        return copy(
          ne: 'निधन मिति जन्म मितिभन्दा अघिको हुन सक्दैन।',
          en: 'The death date cannot be before the birth date.',
        );
      case 'MEMORIAL_INVALID_TITHI':
        return copy(
          ne: 'कृपया पुण्यतिथि (अधिकतम १०० अक्षर) र त्यसको स्रोत दुवै दिनुहोस्।',
          en: 'Enter the death Tithi (up to 100 characters) and select where it came from.',
        );
      case 'MEMORIAL_INVALID_FIELD':
        return copy(
          ne: 'कृपया लेखिएका अक्षरको सीमा जाँच गरेर फेरि प्रयास गर्नुहोस्।',
          en: 'Please check the text length limits and try again.',
        );
      case 'MEMORIAL_UNKNOWN_FIELD':
        return copy(
          ne: 'पठाइएको कुनै विवरण सर्भरले स्वीकार गर्दैन।',
          en: 'One of the fields is not accepted by the server.',
        );
      case 'MEMORIAL_INVALID_PAYLOAD':
        return copy(
          ne: 'स्मृति विवरण जाँच गरेर फेरि प्रयास गर्नुहोस्।',
          en: 'Please check the memorial details and try again.',
        );
      case 'MEMORIAL_PERSON_REQUIRED':
        return copy(
          ne: 'कृपया पहिले वंशवृक्षबाट विद्यमान व्यक्ति छान्नुहोस्।',
          en: 'Choose an existing person from the family tree first.',
        );
      case 'JUSTIFICATION_REQUIRED':
        return copy(
          ne: 'परिवार समीक्षकहरूका लागि छोटो टिपोट अनिवार्य छ।',
          en: 'Add a short note for family reviewers before sending.',
        );
      case 'DUPLICATE_CANDIDATE_DETECTED':
        return copy(
          ne: 'मिल्दो व्यक्ति पहिले नै वंशवृक्षमा देखिन्छ। कृपया सोही व्यक्ति छान्नुहोस्।',
          en: 'A matching person already exists in the tree. Please select that person.',
        );
      case 'MFA_REQUIRED':
        return copy(
          ne: 'कृपया पहिले दुई-चरण प्रमाणीकरण पूरा गर्नुहोस्।',
          en: 'Please complete two-step verification and try again.',
        );
      case 'FORBIDDEN':
        return copy(
          ne: 'यो काम गर्न तपाईंलाई अनुमति छैन।',
          en: 'You do not have permission to do this.',
        );
    }
    if (error.statusCode == 401) {
      return copy(
        ne: 'तपाईंको सत्र सकियो। कृपया फेरि साइन इन गर्नुहोस्।',
        en: 'Your session has ended. Please sign in again.',
      );
    }
    if (error.statusCode == 403) {
      return copy(
        ne: 'यो काम गर्न तपाईंलाई अनुमति छैन।',
        en: 'You do not have permission to do this.',
      );
    }
    if (error.statusCode == 429) {
      return copy(
        ne: 'धेरै पटक प्रयास गरियो। कृपया एकछिन पर्खनुहोस्।',
        en: 'Too many requests. Please wait a moment and try again.',
      );
    }
    if (error.statusCode >= 500) {
      return copy(
        ne: 'सर्भरमा समस्या आयो। तपाईंको लेख सुरक्षित छ, फेरि प्रयास गर्नुहोस्।',
        en: 'The server had a problem. Your text is still here — please try again.',
      );
    }
  }
  return copy(
    ne: 'सर्भरसँग सम्पर्क गर्न सकिएन। इन्टरनेट जाँच गरेर फेरि प्रयास गर्नुहोस्।',
    en: 'Could not reach the server. Check your connection and try again.',
  );
}
