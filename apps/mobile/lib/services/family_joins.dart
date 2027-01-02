import 'friendly_error.dart';
import 'genealogy_api_service.dart';

/// Client side of "Join through a shared ancestor", after the contract in
/// packages/contracts/src/family-joins.ts. Every call names the family the
/// caller acts for, and every page reads itself again from the server.

const _joinCodePrefix = 'kashyap-join:';

/// What the QR picture carries; the words read out are the short code.
String joinQrData(String token) => '$_joinCodePrefix$token';

/// `{'token': …}` or `{'code': …}` from a scanned or typed text, or null.
Map<String, String>? joinSecretIn(String? text) {
  final raw = (text ?? '').trim();
  final token =
      RegExp('$_joinCodePrefix([A-Za-z0-9_-]{16,})').firstMatch(raw)?.group(1);
  if (token != null) return {'token': token};
  // The ten letters and digits, alone or inside a forwarded message, where
  // only capitals count so that ordinary words are not taken for a code.
  final alone = raw.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
  if (RegExp(r'^[A-Z0-9]{10}$').hasMatch(alone)) return {'code': alone};
  final inside = RegExp(r'(?<![A-Za-z0-9])[A-Z0-9]{5}[ -]?[A-Z0-9]{5}(?![A-Za-z0-9])')
      .allMatches(raw)
      .map((m) => m.group(0)!.replaceAll(RegExp(r'[ -]'), ''))
      .toSet();
  return inside.length == 1 ? {'code': inside.single} : null;
}

/// "ABCDE FGHJK": two groups are easier to read out.
String joinCodeShown(String code) => code.length <= 5
    ? code
    : '${code.substring(0, 5)} ${code.substring(5)}';

String _pick(Object? ne, Object? en, bool nepali) {
  final a = (nepali ? ne : en) is String ? ((nepali ? ne : en) as String).trim() : '';
  if (a.isNotEmpty) return a;
  final b = nepali ? en : ne;
  return b is String ? b.trim() : '';
}

class JoinFamilyName {
  JoinFamilyName(Map json)
      : familyId = '${json['familyId']}',
        _ne = json['nameNepali'],
        _en = json['nameEnglish'],
        closeness = '${json['closeness'] ?? ''}';
  final String familyId, closeness;
  final Object? _ne, _en;
  String name(bool nepali) {
    final found = _pick(_ne, _en, nepali);
    return found.isNotEmpty ? found : (nepali ? 'नाम नलेखिएको परिवार' : 'Family with no name');
  }
}

List<JoinFamilyName> _names(Object? rows) => [
      if (rows is List)
        for (final row in rows.whereType<Map>()) JoinFamilyName(row)
    ];

String joinFamilies(List<JoinFamilyName> families, bool nepali) =>
    families.map((f) => f.name(nepali)).join(', ');

enum JoinStatus {
  asked, compared, waitingB, objecting, active, separating,
  separated, declined, objected, withdrawn, expired, unknown;

  static JoinStatus of(Object? value) => switch (value) {
        'ASKED' => asked,
        'COMPARED' => compared,
        'WAITING_B' => waitingB,
        'OBJECTING' => objecting,
        'ACTIVE' => active,
        'SEPARATING' => separating,
        'SEPARATED' => separated,
        'DECLINED' => declined,
        'OBJECTED' => objected,
        'WITHDRAWN' => withdrawn,
        'EXPIRED' => expired,
        _ => unknown,
      };

  bool get over => const {separated, declined, objected, withdrawn, expired}.contains(this);
}

class FamilyJoin {
  FamilyJoin(Map json)
      : id = '${json['joinId']}',
        status = JoinStatus.of(json['status']),
        side = json['side'] as String?,
        otherAnswered = json['otherAnswered'] == true,
        otherFamilies = _names(json['otherFamilies']),
        upward = json['upward'] == true,
        missingGenerations = (json['missingGenerations'] as num?)?.toInt() ?? 0,
        hasWarnings = json['hasWarnings'] == true,
        approvedByMySide = json['approvedByMySide'] == true,
        approvedByOtherSide = json['approvedByOtherSide'] == true,
        askedAt = json['askedAt'] as String?,
        expiresAt = json['expiresAt'] as String?,
        objectionDeadline = json['objectionDeadline'] as String?,
        separatesAt = json['separatesAt'] as String?,
        canConsentToCompare = json['canConsentToCompare'] == true,
        canApprove = json['canApprove'] == true,
        canObject = json['canObject'] == true,
        canCancel = json['canCancel'] == true,
        canSeparate = json['canSeparate'] == true,
        canCancelSeparation = json['canCancelSeparation'] == true;

  final String id;
  final JoinStatus status;
  final String? side, askedAt, expiresAt, objectionDeadline, separatesAt;
  final bool otherAnswered, upward, hasWarnings, approvedByMySide, approvedByOtherSide;
  final int missingGenerations;
  final List<JoinFamilyName> otherFamilies;
  final bool canConsentToCompare, canApprove, canObject, canCancel, canSeparate,
      canCancelSeparation;

  bool get needsMe => canConsentToCompare || canApprove || canObject;

  /// The two records may be looked at: both agreed and the join is going on.
  bool get comparable =>
      side != null && !status.over && status != JoinStatus.asked && status != JoinStatus.unknown;
}

class JoinInvite {
  JoinInvite(Map json)
      : joinId = '${json['joinId']}',
        token = json['token'] as String,
        code = json['code'] as String,
        expiresAt = json['expiresAt'] as String?;
  final String joinId, token, code;
  final String? expiresAt;
}

class AncestorRecord {
  AncestorRecord(Map json)
      : _ne = json['nameNepali'],
        _en = json['nameEnglish'],
        gender = '${json['gender'] ?? 'UNKNOWN'}',
        deceased = json['deceased'] == true,
        birthYearBs = (json['birthYearBs'] as num?)?.toInt(),
        birthYearAd = (json['birthYearAd'] as num?)?.toInt(),
        deathYearBs = (json['deathYearBs'] as num?)?.toInt(),
        deathYearAd = (json['deathYearAd'] as num?)?.toInt();
  final Object? _ne, _en;
  final String gender;
  final bool deceased;
  final int? birthYearBs, birthYearAd, deathYearBs, deathYearAd;
  String name(bool nepali) => _pick(_ne, _en, nepali);
}

class JoinCompare {
  JoinCompare(Map json)
      : mine = AncestorRecord(json['mine'] as Map),
        theirs = AncestorRecord(json['theirs'] as Map),
        differs = {
          for (final entry in (json['differences'] as Map).entries)
            if (entry.value == true) '${entry.key}'
        },
        hasWarnings = json['hasWarnings'] == true;
  final AncestorRecord mine, theirs;
  final Set<String> differs;
  final bool hasWarnings;
}

class JoinPreview {
  JoinPreview(Map json)
      : myPeopleCount = (json['myPeopleCount'] as num).toInt(),
        myFamilies = _names(json['myFamilies']),
        otherFamilies = _names(json['otherFamilies']),
        upward = json['upward'] == true,
        missingGenerations = (json['missingGenerations'] as num?)?.toInt() ?? 0,
        staysPrivate = [for (final s in (json['staysPrivate'] as List? ?? const [])) '$s'];
  final int myPeopleCount, missingGenerations;
  final List<JoinFamilyName> myFamilies, otherFamilies;
  final bool upward;
  final List<String> staysPrivate;
}

class GroupProposal {
  GroupProposal(Map json)
      : id = '${json['proposalId']}',
        isPicture = json['kind'] == 'PICTURE',
        _ne = json['nameNepali'],
        _en = json['nameEnglish'],
        pictureAssetId = json['pictureAssetId'] as String?,
        proposedByFamilyId = '${json['proposedByFamilyId']}',
        canApprove = json['canApprove'] == true,
        canReject = json['canReject'] == true;
  final String id, proposedByFamilyId;
  final bool isPicture, canApprove, canReject;
  final Object? _ne, _en;
  final String? pictureAssetId;
  String name(bool nepali) => _pick(_ne, _en, nepali);
}

class FamilyGroup {
  FamilyGroup(Map json)
      : id = '${json['groupId']}',
        _ne = json['nameNepali'],
        _en = json['nameEnglish'],
        pictureAssetId = json['pictureAssetId'] as String?,
        families = _names(json['families']),
        proposals = [
          for (final row in (json['proposals'] as List? ?? const []).whereType<Map>())
            GroupProposal(row)
        ],
        canPropose = json['canPropose'] == true;
  final String id;
  final Object? _ne, _en;
  final String? pictureAssetId;
  final List<JoinFamilyName> families;
  final List<GroupProposal> proposals;
  final bool canPropose;
  String name(bool nepali) => _pick(_ne, _en, nepali);
}

/// The calls of one family. A failure is thrown, never turned into success.
class JoinApi {
  JoinApi(this.api, this.familyId);
  final GenealogyApiService api;
  final String familyId;

  String get _q => 'familyId=${Uri.encodeQueryComponent(familyId)}';
  String _e(String id) => Uri.encodeComponent(id);

  Future<dynamic> _get(String path) =>
      api.requestJson('$path?$_q', boundAccountId: api.chatAccountId);

  Future<dynamic> _post(String path, [Map<String, dynamic> data = const {}]) =>
      api.requestJson(path,
          method: 'POST',
          data: {'familyId': familyId, ...data},
          boundAccountId: api.chatAccountId);

  Future<List<FamilyJoin>> joins() async {
    final answer = await _get('/family-joins') as Map;
    return [for (final row in (answer['joins'] as List).whereType<Map>()) FamilyJoin(row)];
  }

  Future<FamilyJoin> join(String id) async =>
      FamilyJoin(await _get('/family-joins/${_e(id)}') as Map);

  Future<JoinInvite> create(String ancestorPersonId, int missing) async =>
      JoinInvite(await _post('/family-joins', {
        'ancestorPersonId': ancestorPersonId,
        if (missing > 0) 'missingGenerations': missing,
      }) as Map);

  /// Only says that the invitation works, and until when.
  Future<String?> look(Map<String, String> secret) async =>
      (await _post('/family-joins/look', secret) as Map)['expiresAt'] as String?;

  /// The join's id when the server names it, else null.
  Future<String?> accept(Map<String, String> secret, String ancestorPersonId) async {
    final answer = await _post('/family-joins/accept',
        {...secret, 'ancestorPersonId': ancestorPersonId, 'agreeToCompare': true});
    return answer is Map && answer['joinId'] is String ? answer['joinId'] as String : null;
  }

  Future<void> consent(String id, bool agree) =>
      _post('/family-joins/${_e(id)}/compare-consent', {'agree': agree});

  /// approve, object, cancel, separate or cancel-separation.
  Future<void> act(String id, String what) => _post('/family-joins/${_e(id)}/$what');

  Future<JoinCompare> compare(String id) async =>
      JoinCompare(await _get('/family-joins/${_e(id)}/compare') as Map);

  Future<JoinPreview> preview(String id) async =>
      JoinPreview(await _get('/family-joins/${_e(id)}/preview') as Map);

  /// At most one; null when this family is in no big family.
  Future<FamilyGroup?> group() async {
    final answer = await _get('/family-groups') as Map;
    final rows = (answer['groups'] as List).whereType<Map>();
    return rows.isEmpty ? null : FamilyGroup(rows.first);
  }

  Future<void> proposeName(String groupId, String ne, String en) =>
      _post('/family-groups/${_e(groupId)}/proposals', {
        'kind': 'NAME',
        if (ne.isNotEmpty) 'nameNepali': ne,
        if (en.isNotEmpty) 'nameEnglish': en,
      });

  Future<void> proposePicture(String groupId, String mimeType, String dataBase64) async {
    final Map uploaded;
    try {
      uploaded = await _post('/family-groups/${_e(groupId)}/picture',
          {'mimeType': mimeType, 'dataBase64': dataBase64}) as Map;
    } on ApiRequestException catch (error) {
      // A server without the route yet, not a fault of the photo.
      if (error.statusCode == 404 && error.errorCode == null) {
        throw const ApiRequestException(404, 'No picture route',
            errorCode: _noPictures);
      }
      rethrow;
    }
    await _post('/family-groups/${_e(groupId)}/proposals',
        {'kind': 'PICTURE', 'pictureAssetId': uploaded['pictureAssetId'] as String});
  }

  Future<void> decide(String groupId, String proposalId, bool yes) => _post(
      '/family-groups/${_e(groupId)}/proposals/${_e(proposalId)}/${yes ? 'approve' : 'reject'}');

  String picturePath(String groupId, String assetId) =>
      '/family-groups/${_e(groupId)}/picture?$_q&assetId=${_e(assetId)}&variant=display';
}

/// One clear sentence for each refusal of the contract.
const Map<String, (String, String)> joinRefusals = {
  'FAMILY_NOT_FOUND': ('यो परिवार अब फेला परेन।', 'This family was not found.'),
  'JOIN_ADMIN_REQUIRED': (
    'परिवारका प्रमुख वा व्यवस्थापकले मात्र परिवार जोड्ने काम गर्न सक्नुहुन्छ।',
    'Only the owner or an admin of the family can work on joining families.'
  ),
  'JOIN_OWNER_REQUIRED': (
    'यो काम परिवार प्रमुखले मात्र गर्न सक्नुहुन्छ।',
    'Only the owner of the family can do this.'
  ),
  'MINOR_NOT_ALLOWED': (
    '१८ वर्ष नपुगेको सदस्यले परिवार जोड्ने काम गर्न सक्नुहुन्न।',
    'Someone under 18 cannot join families together.'
  ),
  'ADULT_AGE_NOT_KNOWN': (
    'पहिले आफ्नो जन्म मिति राख्नुहोस्, अनि फेरि प्रयास गर्नुहोस्।',
    'Add your own birth date first, then try again.'
  ),
  'ACCOUNT_CLOSING': (
    'यो खाता बन्द हुँदै छ, त्यसैले यो काम गर्न मिल्दैन।',
    'This account is being closed, so this cannot be done.'
  ),
  'JOIN_ANCESTOR_NOT_AVAILABLE': (
    'यो व्यक्ति छान्न मिल्दैन। अर्को पुर्खा छान्नुहोस्, वा परिवारका व्यवस्थापकसँग सोध्नुहोस्।',
    'This person cannot be chosen. Choose another ancestor, or ask a family admin.'
  ),
  'JOIN_CODE_UNAVAILABLE': (
    'यो निम्तो चल्दैन। म्याद सकिएको, प्रयोग भइसकेको वा फिर्ता लिइएको हुन सक्छ। नयाँ निम्तो माग्नुहोस्।',
    'This invitation does not work. It may be over, used or taken back. Ask for a new one.'
  ),
  'JOIN_NOT_FOUND': ('यो अनुरोध अब फेला परेन।', 'This request was not found.'),
  'JOIN_SAME_FAMILY': (
    'यी पहिले नै एउटै परिवारमा छन्। निम्तो अर्को परिवारलाई पठाउनुहोस्।',
    'These are already in one family. An invitation is for another family.'
  ),
  'JOIN_ALREADY': (
    'यी परिवार पहिले नै जोडिएका वा जोडिने क्रममा छन्।',
    'These families are already joined, or are being joined.'
  ),
  'JOIN_NOT_COMPARED': (
    'दुवै पक्षले दुई विवरण मिलाएर हेर्न अझै हुन्छ भनेका छैनन्।',
    'Both sides have not yet agreed to compare the two records.'
  ),
  'JOIN_NOT_YOUR_TURN': (
    'पहिले निम्तो पठाउने परिवारले हुन्छ भन्नुपर्छ।',
    'The family that sent the invitation says yes first.'
  ),
  'JOIN_NEEDS_SECOND_PERSON': (
    'एउटै व्यक्तिले दुवैतिरबाट हुन्छ भन्न मिल्दैन। अर्को व्यवस्थापकले हेर्नुपर्छ।',
    'One person cannot say yes for both sides. Another admin has to do it.'
  ),
  'JOIN_NOT_WAITING': (
    'यसमा अब जवाफ पर्खिएको छैन। नयाँ अवस्था हेर्नुहोस्।',
    'This is not waiting for an answer any more. See how it stands now.'
  ),
  'JOIN_CHANGED': (
    'बीचमा विवरण बदलियो। दुवै पक्षले फेरि हेरेर हुन्छ भन्नुपर्छ।',
    'Something changed meanwhile. Both sides have to look and say yes again.'
  ),
  'JOIN_ANCESTRY_CYCLE': (
    'यसरी जोड्दा कोही आफ्नै पुर्खा बन्ने देखिन्छ। छानिएको व्यक्ति जाँच्नुहोस्।',
    'Joined this way, someone would be their own ancestor. Check the person chosen.'
  ),
  'GROUP_CYCLE_DETECTED': (
    'यी परिवार यसरी एकअर्काभित्र पर्न सक्दैनन्। छानिएको पुर्खा जाँच्नुहोस्।',
    'These families cannot sit inside each other this way. Check the ancestor chosen.'
  ),
  'JOIN_OBJECTION_OVER': (
    'आपत्ति जनाउने ७ दिन सकियो।',
    'The seven days for objecting are over.'
  ),
  'JOIN_NOT_ACTIVE': ('यी परिवार अहिले जोडिएका छैनन्।', 'These families are not joined now.'),
  'JOIN_SEPARATION_OVER': (
    'छुट्टिने ७ दिन सकियो। फेरि जोड्न नयाँ निम्तो पठाउनुहोस्।',
    'The seven days are over and the families are apart. Send a new invitation to join again.'
  ),
  'JOIN_TOO_MANY': (
    'आज धेरै निम्ता बनाइए। भोलि फेरि प्रयास गर्नुहोस्।',
    'Too many invitations today. Try again tomorrow.'
  ),
  'GROUP_NOT_FOUND': ('यो ठूलो परिवार अब फेला परेन।', 'This big family was not found.'),
  'GROUP_NAME_INVALID': (
    'यो नाम राख्न मिलेन। छोटो र सादा नाम लेख्नुहोस्।',
    'This name cannot be used. Write a short, plain name.'
  ),
  'GROUP_PICTURE_NOT_AVAILABLE': (
    'यो फोटो राख्न मिलेन। अर्को फोटो छान्नुहोस्।',
    'This picture cannot be used. Choose another one.'
  ),
  'GROUP_PROPOSAL_NOT_FOUND': ('यो प्रस्ताव अब छैन।', 'This suggestion is not there any more.'),
  'GROUP_PROPOSAL_NEEDS_OTHER_BRANCH': (
    'अर्को शाखाका प्रमुखले हुन्छ भन्नुपर्छ।',
    'The owner of another branch has to agree.'
  ),
  'GROUP_PROPOSAL_OUTDATED': (
    'प्रस्ताव आएपछि ठूलो परिवार बदलियो। फेरि नयाँ प्रस्ताव राख्नुहोस्।',
    'The big family changed after this was suggested. Suggest it again.'
  ),
  'EVENT_NOT_FOUND': ('यो कार्यक्रम अब फेला परेन।', 'This event was not found.'),
  'EVENT_BRANCH_NOT_IN_GROUP': (
    'यो शाखा ठूलो परिवारमा छैन।',
    'This branch is not part of the big family.'
  ),
  'EVENT_BRANCH_NOT_INVITED': (
    'तपाईंको शाखालाई यो कार्यक्रमको निम्तो छैन।',
    'Your branch is not invited to this event.'
  ),
  'EVENT_ALREADY_ANSWERED_ELSEWHERE': (
    'तपाईंले अर्को शाखाबाट जवाफ दिइसक्नुभएको छ।',
    'You already answered from another branch.'
  ),
};

const _noPictures = 'GROUP_PICTURES_NOT_YET';

String joinError(Object error, {required bool nepali}) {
  if (error is ApiRequestException) {
    if (error.errorCode == _noPictures) {
      return nepali
          ? 'ठूलो परिवारको फोटो अहिले पठाउन मिल्दैन। पछि प्रयास गर्नुहोस्।'
          : 'A picture for the big family cannot be sent yet. Try again later.';
    }
    final own = joinRefusals[error.errorCode];
    if (own != null) return nepali ? own.$1 : own.$2;
  }
  return friendlyError(error, nepali: nepali);
}
