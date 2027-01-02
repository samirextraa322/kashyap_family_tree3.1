import '../localization/bs_calendar_labels.dart';
import 'bs_calendar.dart';
import 'calendar_time.dart';
import 'friendly_error.dart';
import 'friendly_time.dart';
import 'genealogy_api_service.dart';

/// What waits for a family's owner or admin: "this is me" requests and
/// corrections. Every answer goes through the same server routes as the admin
/// website, so the server's rules decide, not the app.

/// What an admin may answer.
enum ReviewAnswer { yes, no, ask }

/// What the server says about a request after an answer that got lost.
enum ReviewOutcome { done, notSent, quicker }

/// The requests the app can show in full, and so can answer.
const _shownTypes = {
  'EDIT_PERSON', 'RECORD_DEATH', 'ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE', //
  'ADD_PARENT_LINK', 'ADD_SPOUSE_LINK', 'REMOVE_PARENT_LINK',
  'REMOVE_SPOUSE_LINK',
};

/// The fields the app can put in words.
const _shownFields = {
  'primaryNameNepali', 'primaryNameEnglish', 'gender', 'livingStatus', //
  'birthDateBs', 'birthDateAd', 'birthYearBs', 'birthPlace', 'occupation',
  'education', 'biography', 'currentAddress', 'gotra', 'deathDateBs',
  'deathYearBs', 'isChild',
};

/// The kinds the sender can put right and send again in this app. Asking
/// more about any other would leave them with nothing to press.
const _canSendAgain = {
  'EDIT_PERSON', 'RECORD_DEATH', 'ADD_CHILD', 'ADD_SPOUSE', //
  'ADD_SPOUSE_LINK', 'ADD_PARENT', 'ADD_PARENT_LINK',
};

class ReviewItem {
  ReviewItem.claim(this.json) : isClaim = true;
  ReviewItem.change(this.json) : isClaim = false;

  final Map<dynamic, dynamic> json;
  final bool isClaim;

  String get id => '${json['id']}';
  String get key => '${isClaim ? 'claim' : 'change'}-$id';
  String get status => '${json['status']}';
  String get type => '${json['type']}';
  String? get block => json['block'] as String?;
  bool get otherReviewer => json['otherReviewer'] != false;

  /// Nobody else can confirm: this account's yes is enough.
  bool get alone => json['alone'] == true;

  /// This answer is the last one: the second yes, or the only one needed.
  bool _final(ReviewAnswer answer) =>
      _secondStep || (alone && answer == ReviewAnswer.yes);
  String? get personId => json['personId'] as String?;
  String? get photoVersion => json['photoVersion'] as String?;
  String? get said => json['said'] as String?;
  List<String> get warnings =>
      [for (final w in (json['warnings'] as List?) ?? const []) '$w'];

  String? _name(Object? value, bool nepali) {
    if (value is String) return value.trim().isEmpty ? null : value.trim();
    if (value is! Map) return null;
    final ne = value['ne'] as String?, en = value['en'] as String?;
    return nepali ? ne ?? en : en ?? ne;
  }

  String? personName(bool nepali) => _name(json['personName'], nepali);
  String? addedName(bool nepali) => _name(json['addedName'], nepali);
  String? relativeName(bool nepali) => _name(json['relativeName'], nepali);

  /// Who asks.
  String? asker(bool nepali) =>
      _name(json[isClaim ? 'claimantName' : 'requesterName'], nepali);
  String? get email => json['claimantEmail'] as String?;

  Map? get _firstYes => json['firstYesBy'] as Map?;
  bool get hasFirstYes => _firstYes != null;
  bool get firstYesIsMine => _firstYes?['you'] == true;
  String? get firstYesName => _firstYes?['name'] as String?;

  List<Map> get changes =>
      [for (final row in (json['changes'] as List?) ?? const []) row as Map];

  bool get isChildLink =>
      changes.any((c) => c['field'] == 'isChild' && c['new'] == true);

  /// Something here the app cannot show, so it must not offer a yes.
  bool get tooMuchForTheApp =>
      !isClaim &&
      (!_shownTypes.contains(type) ||
          changes.any((c) => !_shownFields.contains(c['field'])) ||
          (json['linksExisting'] == true && json['relativeName'] == null));

  /// Decided on the admin website: marked unusual, or too much to show.
  bool get forTheWebsite =>
      warnings.isNotEmpty ||
      tooMuchForTheApp ||
      block == 'SUPER_ADMIN_ONLY' ||
      block == 'OTHER_BRANCH';

  bool get mayAnswer => block == null && !forTheWebsite;

  bool get mayAsk =>
      isClaim ||
      (_canSendAgain.contains(type) &&
          !(type == 'ADD_PARENT_LINK' && isChildLink));

  bool get _secondStep => status == 'PENDING_TIER2';

  /// The route and body of one answer.
  (String, Map<String, dynamic>) request(ReviewAnswer answer, String note) {
    final path = Uri.encodeComponent(id);
    if (isClaim) {
      final decision = switch (answer) {
        ReviewAnswer.yes => _final(answer) ? 'APPROVED' : 'VOUCHED',
        ReviewAnswer.no => 'REJECTED',
        ReviewAnswer.ask => 'CORRECTION_REQUESTED',
      };
      return (
        '/claims/$path/${_final(answer) ? 'tier2' : 'tier1'}-review',
        {
          'decision': decision,
          'notes': note.isEmpty ? 'Said yes in the app' : note
        }
      );
    }
    if (answer == ReviewAnswer.ask) {
      return ('/change-requests/$path/correction-request', {'notes': note});
    }
    return (
      '/change-requests/$path/review',
      {
        'status': answer == ReviewAnswer.yes ? 'APPROVED' : 'REJECTED',
        'reviewNotes': note
      }
    );
  }

  /// Reads how the request stands now, and says whether [answer] by [me] is
  /// what happened to it.
  ReviewOutcome outcome(Map now, ReviewAnswer answer, String? me) {
    final is_ = '${now['status']}';
    final mine = me != null &&
        (isClaim
            ? now[_final(answer) ? 'tier2ReviewedBy' : 'tier1ReviewedBy'] == me
            : answer == ReviewAnswer.ask || now['reviewedByUserId'] == me);
    final wanted = switch (answer) {
      ReviewAnswer.yes => isClaim && !_final(answer)
          ? is_ == 'PENDING_TIER2' || is_ == 'APPROVED'
          : is_ == 'APPROVED',
      ReviewAnswer.no => is_ == 'REJECTED',
      ReviewAnswer.ask => is_ == 'CORRECTION_REQUESTED',
    };
    if (wanted && mine) return ReviewOutcome.done;
    return is_ == status ? ReviewOutcome.notSent : ReviewOutcome.quicker;
  }

  String get detailPath =>
      '/${isClaim ? 'claims' : 'change-requests'}/${Uri.encodeComponent(id)}';
}

/// Everything waiting for this admin in one family, "this is me" first. Empty
/// from a server without the lists, or when this account is not an admin.
Future<List<ReviewItem>> loadReviewQueue(
    GenealogyApiService api, String familyId) async {
  Future<List<Map>> list(String path) async {
    try {
      final raw = await api.requestJson(
          '$path?familyId=${Uri.encodeQueryComponent(familyId)}',
          boundAccountId: api.chatAccountId);
      if (raw is! List) throw const FormatException('Unexpected answer');
      return [for (final row in raw) row as Map];
    } on ApiRequestException catch (error) {
      // An older server reads the word as a request's number.
      if (const {400, 403, 404}.contains(error.statusCode)) return const [];
      rethrow;
    }
  }

  return [
    for (final row in await list('/claims/to-decide')) ReviewItem.claim(row),
    for (final row in await list('/change-requests/to-decide'))
      ReviewItem.change(row),
  ];
}

/// One yes given without a second person, which can still be taken back.
class AloneDecision {
  AloneDecision(this.json);
  final Map<dynamic, dynamic> json;
  String get id => '${json['id']}';
  String name(bool nepali) {
    final value = json['personName'];
    final names = value is Map ? value : const {};
    return '${(nepali ? names['ne'] ?? names['en'] : names['en'] ?? names['ne']) ?? ''}';
  }
}

/// Empty for somebody who is not an admin, and from an older server.
Future<List<AloneDecision>> loadAloneDecisions(
    GenealogyApiService api, String familyId) async {
  try {
    final raw = await api.requestJson(
        '/claims/alone-decisions?familyId=${Uri.encodeQueryComponent(familyId)}',
        boundAccountId: api.chatAccountId);
    return [
      for (final row in raw is List ? raw : const [])
        if (row is Map) AloneDecision(row)
    ];
  } catch (_) {
    return const [];
  }
}

Future<void> undoAloneDecision(GenealogyApiService api, String id) =>
    api.requestJson('/claims/alone-decisions/${Uri.encodeComponent(id)}/undo',
        method: 'POST', data: const {}, boundAccountId: api.chatAccountId);

/// The day in both calendars.
String reviewDay(DateTime wall, {required bool nepali}) =>
    bothDates(wall, nepali: nepali);

String _bs(BsDay bs, bool nepali) => localDigits(
    '${bs.day} ${bsMonthNameIn(bs.month, nepali: nepali)} ${bs.year}',
    nepali: nepali);

String? reviewSentOn(ReviewItem item, {required bool nepali}) {
  final at = DateTime.tryParse('${item.json['createdAt']}');
  return at == null
      ? null
      : reviewDay(nepalWallClock(at), nepali: nepali);
}

String reviewFieldLabel(String field, {required bool nepali}) {
  String say(String ne, String en) => nepali ? ne : en;
  return switch (field) {
    'primaryNameNepali' => say('नेपाली नाम', 'Name in Nepali'),
    'primaryNameEnglish' => say('अंग्रेजी नाम', 'Name in English'),
    'gender' => say('लिङ्ग', 'Gender'),
    'livingStatus' => say('जीवित कि दिवंगत', 'Living or passed away'),
    'birthDateBs' || 'birthDateAd' => say('जन्म मिति', 'Date of birth'),
    'birthYearBs' => say('जन्म साल (वि.सं.)', 'Birth year (BS)'),
    'birthPlace' => say('जन्म ठाउँ', 'Place of birth'),
    'occupation' => say('पेसा', 'Work'),
    'education' => say('पढाइ', 'Education'),
    'biography' => say('जीवनीका कुरा', 'Life story'),
    'currentAddress' => say('अहिलेको ठेगाना', 'Address now'),
    'gotra' => say('गोत्र', 'Gotra'),
    'deathDateBs' => say('बितेको मिति', 'Date of death'),
    'deathYearBs' => say('बितेको साल (वि.सं.)', 'Year of death (BS)'),
    _ => field,
  };
}

String reviewValue(String field, Object? value, {required bool nepali}) {
  String say(String ne, String en) => nepali ? ne : en;
  final text = '${value ?? ''}'.trim();
  if (text.isEmpty) return say('खाली', 'Empty');
  if (field == 'gender') {
    return switch (text) {
      'MALE' => say('पुरुष', 'Male'),
      'FEMALE' => say('महिला', 'Female'),
      'OTHER' => say('अन्य', 'Other'),
      _ => say('थाहा छैन', 'Not known'),
    };
  }
  if (field == 'livingStatus') {
    return switch (text) {
      'LIVING' => say('जीवित', 'Living'),
      'DECEASED' => say('दिवंगत', 'Passed away'),
      _ => say('थाहा छैन', 'Not known'),
    };
  }
  if (field == 'birthDateBs' || field == 'deathDateBs') {
    final bs = BsDay.parse(text);
    if (bs != null && bs.daysInMonth != null) return _bs(bs, nepali);
  }
  if (field == 'birthDateAd') {
    final ad = parseIsoDateOnly(text);
    if (ad != null) return friendlyDate(ad, nepali: nepali);
  }
  return localDigits(text, nepali: nepali);
}

/// Plain words for a refusal; never the server's own English.
String reviewRefusal(Object error, {required bool nepali}) {
  String say(String ne, String en) => nepali ? ne : en;
  return switch (error is ApiRequestException ? error.errorCode : null) {
    'SELF_VERIFICATION_PROHIBITED' || 'SELF_ELEVATION_PROHIBITED' => say(
        'आफ्नो वा नजिकको परिवारको कुरामा अर्को व्यवस्थापकले निर्णय गर्नुपर्छ।',
        'Another admin has to decide what is about you or your close family.'),
    'SECOND_PARENT_UNAVAILABLE' => say(
        'अहिले दुवै अभिभावकमा जोड्न मिलेन: उहाँहरूको नाता वा विवरण बदलिएको छ। ‘होइन’ भन्नुहोस् वा थप सोध्नुहोस्।',
        'It cannot be added under both parents now: their link or a record has changed. Say no, or ask for more.'),
    'CHILD_HAS_TWO_PARENTS' => say(
        'यो सन्तानको अर्कै अभिभावक लेखिएको छ। ‘होइन’ भन्नुहोस् वा थप सोध्नुहोस्।',
        'This child already has another parent recorded. Say no, or ask for more.'),
    'SEPARATION_OF_DUTIES_VIOLATION' => say(
        'तपाईंले पहिलो पटक ‘हो’ भनिसक्नुभयो। दोस्रो पटक अर्को व्यवस्थापकले भन्नुपर्छ।',
        'You already gave the first yes. Another admin has to give the second.'),
    'PERSON_ALREADY_LINKED' || 'PERSON_ALREADY_CLAIMED' => say(
        'यो व्यक्ति वा खाता पहिले नै जोडिइसकेको छ।',
        'This person or this account is already connected.'),
    'DUPLICATE_CANDIDATE_DETECTED' => say(
        'यस्तै व्यक्ति वंशवृक्षमा पहिले नै हुन सक्नुहुन्छ। यसको निर्णय एडमिन वेबसाइटमा गर्नुहोस्।',
        'This person may already be in the tree. Decide this on the admin website.'),
    'STALE_UPDATE_DETECTED' => say(
        'यो विवरण बीचमा बदलिएकाले यो बदलाव भएन। पठाउने व्यक्तिलाई खबर जान्छ, उहाँले फेरि पठाउन सक्नुहुन्छ।',
        'These details changed in the meantime, so nothing was changed. The sender is told and can send it again.'),
    'FORBIDDEN' || 'BRANCH_MISMATCH' => say(
        'यसको निर्णय गर्ने अनुमति तपाईंलाई छैन।',
        'You are not allowed to decide this one.'),
    _ => friendlyError(error, nepali: nepali),
  };
}

/// The server supplies this only after detail and name visibility checks.
String? alreadyAnsweredText(Map? summary, {required bool nepali}) {
  if (summary == null || summary['name'] is! Map) return null;
  final names = summary['name'] as Map;
  final name = (nepali ? names['ne'] ?? names['en'] : names['en'] ?? names['ne']);
  if (name is! String || name.isEmpty) return null;
  return switch (summary['answer']) {
    'YES' => nepali ? '$nameले पहिले नै ‘हो’ भन्नुभएको छ।' : '$name already said yes.',
    'NO' => nepali ? '$nameले पहिले नै ‘होइन’ भन्नुभएको छ।' : '$name already said no.',
    'ASK' => nepali ? '$nameले थप कुरा सोध्नुभएको छ।' : '$name already asked for more.',
    _ => null,
  };
}
