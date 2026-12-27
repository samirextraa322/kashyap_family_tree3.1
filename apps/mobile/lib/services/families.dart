import 'friendly_error.dart';
import 'genealogy_api_service.dart';

/// Families as groups: what the server says about them, in the shape the app
/// needs. See packages/contracts/src/families.ts.

/// The limits the server holds, counted in code points as it counts them.
const familyNameLimit = 60;
const familyPlaceLimit = 80;

/// The one id of a "start" not yet known to be done, kept with the account so
/// that a lost answer or a restart never makes a second family.
const startFamilyKey = 'draft/start-family';

final _devanagari = RegExp('[\u0900-\u097F]');

/// The one typed name, under the language it was written in.
Map<String, String> familyNameFields(String name) =>
    {_devanagari.hasMatch(name) ? 'nameNepali' : 'nameEnglish': name};

class FamilyAdmin {
  const FamilyAdmin(this.personId, this.nameNepali, this.nameEnglish,
      {required this.isOwner});
  final String personId;
  final String? nameNepali, nameEnglish;
  final bool isOwner;

  String name(bool nepali) =>
      (nepali ? nameNepali ?? nameEnglish : nameEnglish ?? nameNepali) ?? '';
}

class FamilyCodeSharer {
  const FamilyCodeSharer(this.nameNepali, this.nameEnglish);
  final String? nameNepali, nameEnglish;
  String name(bool nepali) =>
      (nepali ? nameNepali ?? nameEnglish : nameEnglish ?? nameNepali) ?? '';
}

class Family {
  Family.fromJson(Map<dynamic, dynamic> json)
      : id = '${json['familyId']}',
        nameNepali = json['nameNepali'] as String?,
        nameEnglish = json['nameEnglish'] as String?,
        originPlace = json['originPlace'] as String?,
        codeSharing = json['codeSharing'] as String? ?? 'EVERYBODY',
        mayShareCode = json['mayShareCode'] != false,
        canEditCodeSharing = json['canEditCodeSharing'] == true,
        role = '${json['role']}',
        isActive = json['isActive'] == true,
        reviewsRequests = json['reviewsRequests'] == true,
        personId = json['personId'] as String?,
        members = (json['memberCount'] as num?)?.toInt() ?? 0,
        people = (json['peopleCount'] as num?)?.toInt() ?? 0,
        canManageAdmins = json['canManageAdmins'] == true,
        canEdit = json['canEdit'] == true,
        additionsCountAtOnce = json['additionsCountAtOnce'] == true,
        codeSharers = [
          for (final row in (json['codeSharers'] as List?) ?? const [])
            if (row is Map)
              FamilyCodeSharer(row['nameNepali'] as String?, row['nameEnglish'] as String?),
        ],
        admins = [
          for (final row in (json['admins'] as List?) ?? const [])
            if (row is Map)
              FamilyAdmin('${row['personId']}', row['nameNepali'] as String?,
                  row['nameEnglish'] as String?,
                  isOwner: row['role'] == 'OWNER'),
        ];

  final String id, role, codeSharing;
  final bool mayShareCode, canEditCodeSharing;
  final String? nameNepali, nameEnglish, originPlace, personId;
  final bool isActive, canManageAdmins, canEdit, additionsCountAtOnce;

  /// A member who looks after a private branch here: "To review" is theirs too.
  final bool reviewsRequests;
  final int members, people;
  final List<FamilyAdmin> admins;
  final List<FamilyCodeSharer> codeSharers;

  String name(bool nepali) {
    final name =
        nepali ? nameNepali ?? nameEnglish : nameEnglish ?? nameNepali;
    return name ?? (nepali ? 'मेरो परिवार' : 'My Family');
  }
}

class MyFamilies {
  const MyFamilies(this.families, {required this.canStart, this.cannotStart});
  final List<Family> families;
  final bool canStart;
  final String? cannotStart;

  Family? get active =>
      families.where((f) => f.isActive).firstOrNull ?? families.firstOrNull;
}

Future<MyFamilies> loadMyFamilies(GenealogyApiService api) async {
  final answer = await api.requestJson('/families/mine',
      boundAccountId: api.chatAccountId);
  if (answer is! Map || answer['families'] is! List) {
    throw const FormatException('Unexpected families answer');
  }
  return MyFamilies([
    for (final row in answer['families'] as List)
      if (row is Map) Family.fromJson(row),
  ],
      canStart: answer['canStartFamily'] == true,
      cannotStart: answer['cannotStartReason'] as String?);
}

/// One family with its admins. [path] is what comes after the family's id.
Future<Family> familyRequest(GenealogyApiService api, String familyId,
    {String path = '',
    String method = 'GET',
    Map<String, dynamic>? data}) async {
  final answer = await api.requestJson('/families/$familyId$path',
      method: method, data: data, boundAccountId: api.chatAccountId);
  if (answer is! Map || answer['familyId'] is! String) {
    throw const FormatException('Unexpected family answer');
  }
  return Family.fromJson(answer);
}

/// The family the member is in now, when starting families is on; null when it
/// is off, unreadable or they are in none.
Future<Family?> loadActiveFamily(GenealogyApiService api) async {
  if (!(await api.capabilities()).familiesStart) return null;
  try {
    final active = (await loadMyFamilies(api)).active;
    return active == null ? null : await familyRequest(api, active.id);
  } catch (_) {
    return null;
  }
}

/// Plain words for a refusal about a family; never the server's own English.
String familyError(Object error, {required bool nepali}) {
  String say(String ne, String en) => nepali ? ne : en;
  return switch (error is ApiRequestException ? error.errorCode : null) {
    'FAMILY_OWNER_REQUIRED' => say('यो काम परिवार प्रमुखले मात्र गर्न सक्नुहुन्छ।',
        'Only the family owner can do this.'),
    'FAMILY_ADMIN_REQUIRED' => say('यो काम परिवारका व्यवस्थापकले मात्र गर्न सक्नुहुन्छ।',
        'Only a family admin can do this.'),
    'FAMILY_HAND_OVER_FIRST' => say('पहिले अरू कसैलाई परिवार प्रमुख बनाउनुहोस्।',
        'First make somebody else the owner.'),
    'NOT_A_MEMBER_ACCOUNT' => say('उहाँ आफ्नै खाताबाट अझै जोडिनुभएको छैन।',
        'They have not joined with their own account.'),
    'MINOR_NOT_ALLOWED' => say(
        '१८ वर्ष पुगेको र जन्म मिति राखेको व्यक्तिलाई मात्र यो जिम्मा दिन सकिन्छ।',
        'This can be given only to somebody aged 18 or over, with a birth date.'),
    'TOO_MANY_ADMINS' => say('व्यवस्थापक पर्याप्त भइसक्नुभयो।',
        'This family has enough admins already.'),
    'NAME_TOO_LONG' => say('धेरै लामो भयो। अलि छोटो लेख्नुहोस्।',
        'That is too long. Write it shorter.'),
    'NAME_INVALID' || 'NAME_REQUIRED' => say(
        'अक्षर, अंक र साधारण चिह्न मात्र लेख्नुहोस्।',
        'Use letters, numbers and simple marks only.'),
    _ => friendlyError(error, nepali: nepali),
  };
}
