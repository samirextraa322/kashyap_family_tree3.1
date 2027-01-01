import 'friendly_error.dart';
import 'genealogy_api_service.dart';

/// Family branches from an ancestor. See packages/contracts/src/family-branches.ts.
/// Behind the `familyBranches` capability.

const familyBranchNameLimit = 60;
const familyBranchMaxAdmins = 4;
const familyBranchCreateAdminsMax = 2;

String _pickName(String? ne, String? en, {required bool nepali}) {
  final a = (nepali ? ne : en)?.trim() ?? '';
  final b = (nepali ? en : ne)?.trim() ?? '';
  return a.isNotEmpty ? a : b;
}

class FamilyBranchPerson {
  const FamilyBranchPerson({
    required this.personId,
    required this.nameNepali,
    required this.nameEnglish,
  });

  factory FamilyBranchPerson.fromJson(Map<dynamic, dynamic> json) =>
      FamilyBranchPerson(
        personId: '${json['personId']}',
        nameNepali: '${json['nameNepali'] ?? ''}',
        nameEnglish: '${json['nameEnglish'] ?? ''}',
      );

  final String personId;
  final String nameNepali;
  final String nameEnglish;

  String name(bool nepali) {
    final picked = _pickName(nameNepali, nameEnglish, nepali: nepali);
    return picked.isNotEmpty ? picked : (nepali ? 'अज्ञात' : 'Unknown');
  }
}

/// An admin of a branch. [personId] is null for somebody who sees only that
/// the branch exists (such as the family owner viewing a private branch).
class FamilyBranchAdmin {
  const FamilyBranchAdmin({
    this.personId,
    required this.nameNepali,
    required this.nameEnglish,
    required this.me,
  });

  factory FamilyBranchAdmin.fromJson(Map<dynamic, dynamic> json) =>
      FamilyBranchAdmin(
        personId: json['personId'] as String?,
        nameNepali: '${json['nameNepali'] ?? ''}',
        nameEnglish: '${json['nameEnglish'] ?? ''}',
        me: json['me'] == true,
      );

  final String? personId;
  final String nameNepali;
  final String nameEnglish;
  final bool me;

  String name(bool nepali) {
    final picked = _pickName(nameNepali, nameEnglish, nepali: nepali);
    return picked.isNotEmpty ? picked : (nepali ? 'अज्ञात' : 'Unknown');
  }
}

class FamilyBranch {
  const FamilyBranch({
    required this.branchId,
    required this.familyId,
    this.nameNepali,
    this.nameEnglish,
    required this.isPrivate,
    this.firstAncestor,
    this.peopleCount,
    required this.isMember,
    this.admins = const [],
    required this.needsSecondAdmin,
    required this.isAdmin,
    required this.canOfferToLookAfter,
    required this.canManage,
    required this.version,
  });

  factory FamilyBranch.fromJson(Map<dynamic, dynamic> json) => FamilyBranch(
        branchId: '${json['branchId']}',
        familyId: '${json['familyId']}',
        nameNepali: json['nameNepali'] as String?,
        nameEnglish: json['nameEnglish'] as String?,
        isPrivate: json['isPrivate'] == true,
        firstAncestor: json['firstAncestor'] is Map
            ? FamilyBranchPerson.fromJson(
                json['firstAncestor'] as Map<dynamic, dynamic>)
            : null,
        peopleCount: (json['peopleCount'] as num?)?.toInt(),
        isMember: json['isMember'] == true,
        admins: [
          for (final row in (json['admins'] as List?) ?? const [])
            if (row is Map) FamilyBranchAdmin.fromJson(row),
        ],
        needsSecondAdmin: json['needsSecondAdmin'] == true,
        isAdmin: json['isAdmin'] == true,
        canOfferToLookAfter: json['canOfferToLookAfter'] == true,
        canManage: json['canManage'] == true,
        version: (json['version'] as num?)?.toInt() ?? 1,
      );

  final String branchId;
  final String familyId;
  final String? nameNepali;
  final String? nameEnglish;
  final bool isPrivate;
  final FamilyBranchPerson? firstAncestor;

  /// Null when the branch is private and the caller is not one of its people.
  final int? peopleCount;
  final bool isMember;
  final List<FamilyBranchAdmin> admins;
  final bool needsSecondAdmin;
  final bool isAdmin;
  final bool canOfferToLookAfter;
  final bool canManage;
  final int version;

  /// True when this viewer sees only the outside view of a private branch.
  bool get isOutsideView => isPrivate && !isMember;

  String name(bool nepali) {
    final picked = _pickName(nameNepali, nameEnglish, nepali: nepali);
    return picked.isNotEmpty ? picked : (nepali ? 'शाखा' : 'Branch');
  }
}

class FamilyBranchesList {
  const FamilyBranchesList({
    required this.familyId,
    required this.branches,
    required this.canCreate,
  });

  factory FamilyBranchesList.fromJson(Map<dynamic, dynamic> json) =>
      FamilyBranchesList(
        familyId: '${json['familyId']}',
        branches: [
          for (final row in (json['branches'] as List?) ?? const [])
            if (row is Map) FamilyBranch.fromJson(row),
        ],
        canCreate: json['canCreate'] == true,
      );

  final String familyId;
  final List<FamilyBranch> branches;
  final bool canCreate;
}

class FamilyBranchDetail extends FamilyBranch {
  const FamilyBranchDetail({
    required super.branchId,
    required super.familyId,
    super.nameNepali,
    super.nameEnglish,
    required super.isPrivate,
    super.firstAncestor,
    super.peopleCount,
    required super.isMember,
    super.admins = const [],
    required super.needsSecondAdmin,
    required super.isAdmin,
    required super.canOfferToLookAfter,
    required super.canManage,
    required super.version,
    this.members = const [],
    this.changeId,
  });

  factory FamilyBranchDetail.fromJson(Map<dynamic, dynamic> json) {
    final base = FamilyBranch.fromJson(json);
    return FamilyBranchDetail(
      changeId: json['changeId'] as String?,
      branchId: base.branchId,
      familyId: base.familyId,
      nameNepali: base.nameNepali,
      nameEnglish: base.nameEnglish,
      isPrivate: base.isPrivate,
      firstAncestor: base.firstAncestor,
      peopleCount: base.peopleCount,
      isMember: base.isMember,
      admins: base.admins,
      needsSecondAdmin: base.needsSecondAdmin,
      isAdmin: base.isAdmin,
      canOfferToLookAfter: base.canOfferToLookAfter,
      canManage: base.canManage,
      version: base.version,
      members: [
        for (final row in (json['members'] as List?) ?? const [])
          if (row is Map) FamilyBranchPerson.fromJson(row),
      ],
    );
  }

  final List<FamilyBranchPerson> members;
  final String? changeId;
}

class FamilyBranchPreviewChild extends FamilyBranchPerson {
  const FamilyBranchPreviewChild({
    required super.personId,
    required super.nameNepali,
    required super.nameEnglish,
    required this.peopleCount,
  });

  factory FamilyBranchPreviewChild.fromJson(Map<dynamic, dynamic> json) =>
      FamilyBranchPreviewChild(
        personId: '${json['personId']}',
        nameNepali: '${json['nameNepali'] ?? ''}',
        nameEnglish: '${json['nameEnglish'] ?? ''}',
        peopleCount: (json['peopleCount'] as num?)?.toInt() ?? 0,
      );

  final int peopleCount;
}

class FamilyBranchPreview {
  const FamilyBranchPreview({
    required this.peopleCount,
    required this.byChild,
  });

  factory FamilyBranchPreview.fromJson(Map<dynamic, dynamic> json) =>
      FamilyBranchPreview(
        peopleCount: (json['peopleCount'] as num?)?.toInt() ?? 0,
        byChild: [
          for (final row in (json['byChild'] as List?) ?? const [])
            if (row is Map) FamilyBranchPreviewChild.fromJson(row),
        ],
      );

  final int peopleCount;
  final List<FamilyBranchPreviewChild> byChild;
}

enum FamilyBranchChangeKind {
  create,
  move,
  join,
  archive,
  madePrivate,
  madeOpen,
  unknown;

  static FamilyBranchChangeKind parse(Object? raw) => switch (raw) {
        'CREATE' => create,
        'MOVE' => move,
        'JOIN' => join,
        'ARCHIVE' => archive,
        'MADE_PRIVATE' => madePrivate,
        'MADE_OPEN' => madeOpen,
        _ => unknown,
      };
}

class FamilyBranchChange {
  const FamilyBranchChange({
    required this.changeId,
    this.branchId,
    required this.kind,
    this.branchNameNepali,
    this.branchNameEnglish,
    this.otherBranchNameNepali,
    this.otherBranchNameEnglish,
    this.peopleCount,
    this.byNameNepali,
    this.byNameEnglish,
    required this.madeAt,
    required this.undoUntil,
    this.undoneAt,
    required this.canUndo,
  });

  factory FamilyBranchChange.fromJson(Map<dynamic, dynamic> json) =>
      FamilyBranchChange(
        changeId: '${json['changeId']}',
        branchId: json['branchId'] as String?,
        kind: FamilyBranchChangeKind.parse(json['kind']),
        branchNameNepali: json['branchNameNepali'] as String?,
        branchNameEnglish: json['branchNameEnglish'] as String?,
        otherBranchNameNepali: json['otherBranchNameNepali'] as String?,
        otherBranchNameEnglish: json['otherBranchNameEnglish'] as String?,
        peopleCount: (json['peopleCount'] as num?)?.toInt(),
        byNameNepali: json['byNameNepali'] as String?,
        byNameEnglish: json['byNameEnglish'] as String?,
        madeAt: '${json['madeAt'] ?? ''}',
        undoUntil: '${json['undoUntil'] ?? ''}',
        undoneAt: json['undoneAt'] as String?,
        canUndo: json['canUndo'] == true,
      );

  final String changeId;
  final String? branchId;
  final FamilyBranchChangeKind kind;
  final String? branchNameNepali;
  final String? branchNameEnglish;
  final String? otherBranchNameNepali;
  final String? otherBranchNameEnglish;
  final int? peopleCount;
  final String? byNameNepali;
  final String? byNameEnglish;
  final String madeAt;
  final String undoUntil;
  final String? undoneAt;
  final bool canUndo;

  String branchName(bool nepali) {
    final picked =
        _pickName(branchNameNepali, branchNameEnglish, nepali: nepali);
    return picked.isNotEmpty ? picked : (nepali ? 'शाखा' : 'Branch');
  }

  String? otherBranchName(bool nepali) {
    final picked = _pickName(otherBranchNameNepali, otherBranchNameEnglish,
        nepali: nepali);
    return picked.isEmpty ? null : picked;
  }

  String? byName(bool nepali) {
    final picked = _pickName(byNameNepali, byNameEnglish, nepali: nepali);
    return picked.isEmpty ? null : picked;
  }
}

class FamilyBranchAdminOffer {
  const FamilyBranchAdminOffer({
    required this.offerId,
    required this.nameNepali,
    required this.nameEnglish,
    required this.offeredAt,
  });

  factory FamilyBranchAdminOffer.fromJson(Map<dynamic, dynamic> json) =>
      FamilyBranchAdminOffer(
        offerId: '${json['offerId']}',
        nameNepali: '${json['nameNepali'] ?? ''}',
        nameEnglish: '${json['nameEnglish'] ?? ''}',
        offeredAt: '${json['offeredAt'] ?? ''}',
      );

  final String offerId;
  final String nameNepali;
  final String nameEnglish;
  final String offeredAt;

  String name(bool nepali) {
    final picked = _pickName(nameNepali, nameEnglish, nepali: nepali);
    return picked.isNotEmpty ? picked : (nepali ? 'सदस्य' : 'Member');
  }
}

// ---- API calls

Future<FamilyBranchesList> loadFamilyBranches(
  GenealogyApiService api,
  String familyId,
) async {
  final answer = await api.requestJson(
    '/families/${Uri.encodeComponent(familyId)}/branches',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map || answer['branches'] is! List) {
    throw const FormatException('Unexpected branches answer');
  }
  return FamilyBranchesList.fromJson(answer);
}

Future<FamilyBranchDetail> loadFamilyBranch(
  GenealogyApiService api,
  String branchId,
) async {
  final answer = await api.requestJson(
    '/family-branches/${Uri.encodeComponent(branchId)}',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map || answer['branchId'] is! String) {
    throw const FormatException('Unexpected branch answer');
  }
  return FamilyBranchDetail.fromJson(answer);
}

Future<FamilyBranchPreview> previewFamilyBranch(
  GenealogyApiService api,
  String familyId, {
  required String personId,
}) async {
  final answer = await api.requestJson(
    '/families/${Uri.encodeComponent(familyId)}/branches/preview',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {'personId': personId},
  );
  if (answer is! Map || answer['byChild'] is! List) {
    throw const FormatException('Unexpected branch preview answer');
  }
  return FamilyBranchPreview.fromJson(answer);
}

Future<FamilyBranchDetail> createFamilyBranch(
  GenealogyApiService api,
  String familyId, {
  required String personId,
  String? nameNepali,
  String? nameEnglish,
  List<String>? adminPersonIds,
}) async {
  final ne = nameNepali?.trim();
  final en = nameEnglish?.trim();
  final answer = await api.requestJson(
    '/families/${Uri.encodeComponent(familyId)}/branches',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      'personId': personId,
      if (ne != null && ne.isNotEmpty) 'nameNepali': ne,
      if (en != null && en.isNotEmpty) 'nameEnglish': en,
      if (adminPersonIds != null && adminPersonIds.isNotEmpty)
        'adminPersonIds': adminPersonIds,
    },
  );
  if (answer is! Map || answer['branchId'] is! String) {
    throw const FormatException('Unexpected branch answer');
  }
  return FamilyBranchDetail.fromJson(answer);
}

Future<FamilyBranchDetail> renameFamilyBranch(
  GenealogyApiService api,
  String branchId, {
  String? nameNepali,
  String? nameEnglish,
  required int version,
}) async {
  final ne = nameNepali?.trim();
  final en = nameEnglish?.trim();
  final answer = await api.requestJson(
    '/family-branches/${Uri.encodeComponent(branchId)}',
    method: 'PATCH',
    boundAccountId: api.chatAccountId,
    data: {
      if (ne != null && ne.isNotEmpty) 'nameNepali': ne,
      if (en != null && en.isNotEmpty) 'nameEnglish': en,
      'version': version,
    },
  );
  if (answer is! Map || answer['branchId'] is! String) {
    throw const FormatException('Unexpected branch answer');
  }
  return FamilyBranchDetail.fromJson(answer);
}

Future<FamilyBranchDetail> addFamilyBranchAdmin(
  GenealogyApiService api,
  String branchId, {
  required String personId,
}) async {
  final answer = await api.requestJson(
    '/family-branches/${Uri.encodeComponent(branchId)}/admins',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {'personId': personId},
  );
  if (answer is! Map || answer['branchId'] is! String) {
    throw const FormatException('Unexpected branch answer');
  }
  return FamilyBranchDetail.fromJson(answer);
}

Future<FamilyBranchDetail> removeFamilyBranchAdmin(
  GenealogyApiService api,
  String branchId, {
  required String personId,
}) async {
  final answer = await api.requestJson(
    '/family-branches/${Uri.encodeComponent(branchId)}/admins/${Uri.encodeComponent(personId)}',
    method: 'DELETE',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map || answer['branchId'] is! String) {
    throw const FormatException('Unexpected branch answer');
  }
  return FamilyBranchDetail.fromJson(answer);
}

Future<FamilyBranchDetail> setFamilyBranchPrivacy(
  GenealogyApiService api,
  String branchId, {
  required bool isPrivate,
}) async {
  final answer = await api.requestJson(
    '/family-branches/${Uri.encodeComponent(branchId)}/privacy',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {'private': isPrivate},
  );
  if (answer is! Map || answer['branchId'] is! String) {
    throw const FormatException('Unexpected branch answer');
  }
  return FamilyBranchDetail.fromJson(answer);
}

Future<List<FamilyBranchChange>> loadFamilyBranchChanges(
  GenealogyApiService api,
  String familyId,
) async {
  final answer = await api.requestJson(
    '/families/${Uri.encodeComponent(familyId)}/branch-changes',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map || answer['changes'] is! List) {
    throw const FormatException('Unexpected branch changes answer');
  }
  return [
    for (final row in answer['changes'] as List)
      if (row is Map) FamilyBranchChange.fromJson(row),
  ];
}

Future<void> undoFamilyBranchChange(
  GenealogyApiService api,
  String changeId,
) async {
  await api.requestJson(
    '/family-branch-changes/${Uri.encodeComponent(changeId)}/undo',
    method: 'POST',
    boundAccountId: api.chatAccountId,
  );
}

Future<FamilyBranchDetail> offerToLookAfterBranch(
  GenealogyApiService api,
  String branchId,
) async {
  final answer = await api.requestJson(
    '/family-branches/${Uri.encodeComponent(branchId)}/admin-offers',
    method: 'POST',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map || answer['branchId'] is! String) {
    throw const FormatException('Unexpected branch answer');
  }
  return FamilyBranchDetail.fromJson(answer);
}

Future<List<FamilyBranchAdminOffer>> loadBranchAdminOffers(
  GenealogyApiService api,
  String branchId,
) async {
  final answer = await api.requestJson(
    '/family-branches/${Uri.encodeComponent(branchId)}/admin-offers',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map || answer['offers'] is! List) {
    throw const FormatException('Unexpected branch offers answer');
  }
  return [
    for (final row in answer['offers'] as List)
      if (row is Map) FamilyBranchAdminOffer.fromJson(row),
  ];
}

Future<FamilyBranchDetail> acceptBranchAdminOffer(
  GenealogyApiService api,
  String branchId,
  String offerId,
) async {
  final answer = await api.requestJson(
    '/family-branches/${Uri.encodeComponent(branchId)}/admin-offers/${Uri.encodeComponent(offerId)}/accept',
    method: 'POST',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map || answer['branchId'] is! String) {
    throw const FormatException('Unexpected branch answer');
  }
  return FamilyBranchDetail.fromJson(answer);
}

/// Finds the plain error message in one language for any branch refusal.
/// Never shows raw server text or error codes.
String familyBranchError(Object error, {required bool nepali}) {
  String say(String ne, String en) => nepali ? ne : en;
  if (error is ApiRequestException) {
    return switch (error.errorCode) {
      'BRANCH_PRIVATE' => say(
          'निजी शाखाका कारण यो काम मिल्दैन। पहिले त्यस शाखाका व्यवस्थापकले खुला गर्नुपर्छ।',
          'A private branch is in the way. Its admins need to open it first.',
        ),
      'BRANCH_PRIVACY_TOO_SOON' => say(
          'यो सेटिङ आजै बदलिसकिएको छ। २४ घण्टापछि फेरि प्रयास गर्नुहोस्।',
          'This setting was changed today. Try again after 24 hours.',
        ),
      'BRANCH_CHANGED' => say(
          'यो शाखा अरू कसैले फेर्नुभएको छ। फेरि हेरेर मात्र सुरक्षित गर्नुहोस्।',
          'This branch changed in the meantime. Look again before saving.',
        ),
      'BRANCH_CHANGED_SINCE' => say(
          'त्यसपछि केही विवरण फेरिएको छ। फिर्ता गर्दा त्यो हराउने भएकाले केही गरिएन।',
          'Something changed after this move. Undoing would lose that, so nothing was changed.',
        ),
      'UNDO_CLOSED' => say(
          'अब फिर्ता गर्न मिल्दैन। ७ दिनसम्म मात्र फिर्ता गर्न सकिन्छ।',
          'This can no longer be undone. Undo is open for 7 days.',
        ),
      'BRANCH_HAS_ADMIN' => say(
          'यो व्यवस्थापक नभएको निजी शाखाका लागि मात्र हो।',
          'This is only for a private branch without an admin.',
        ),
      'BRANCH_ADMINS_DECIDE' => say(
          'यो निजी शाखा हो। यसका व्यवस्थापक यसकै व्यवस्थापकले मात्र छान्नुहुन्छ।',
          'This branch is private. Only its own admins choose its admins.',
        ),
      'BRANCH_ADMIN_REQUIRED' => say(
          'यस शाखाका व्यवस्थापकले मात्र यो सेटिङ बदल्न सक्नुहुन्छ।',
          'Only an admin of this branch can change this setting.',
        ),
      'NOT_A_BRANCH_ADMIN' => say(
          'दुई शाखाका व्यवस्थापकमध्येबाट छान्नुहोस्।',
          'Choose from the admins of the two branches.',
        ),
      'NOT_A_BRANCH_MEMBER' => say(
          'आफ्नै खाताबाट जोडिएका यस शाखाका सदस्यले मात्र यो जिम्मा लिन सक्नुहुन्छ।',
          'Only someone in this branch who has joined with their own account can look after it.',
        ),
      'TOO_MANY_ADMINS' => say(
          'यस शाखामा पर्याप्त व्यवस्थापक हुनुहुन्छ।',
          'This branch already has enough admins.',
        ),
      'TOO_MANY_BRANCHES' => say(
          'यस परिवारमा पर्याप्त शाखा भइसकेका छन्।',
          'This family already has enough branches.',
        ),
      'BRANCH_FIRST_ANCESTOR' => say(
          'यस व्यक्तिबाट एउटा शाखा सुरु हुन्छ। बरु दुई शाखा व्यवस्थापक वेबसाइटबाट जोड्नुहोस्।',
          'A branch starts from this person. Join the two branches on the admin website instead.',
        ),
      'BRANCH_STARTS_THERE' => say(
          'यस व्यक्तिबाट एउटा शाखा पहिले नै सुरु भएको छ।',
          'A branch already starts from this person.',
        ),
      'BRANCH_NEEDS_DESCENDANTS' => say(
          'वंशवृक्षमा सन्तान भएका व्यक्तिबाट मात्र शाखा सुरु हुन्छ। अर्को पुर्खा छान्नुहोस् वा पहिले सदस्य थप्नुहोस्।',
          'A branch starts from someone with children in the tree. Choose another ancestor or add people first.',
        ),
      'SAME_BRANCH' => say(
          'दुई फरक शाखा छान्नुहोस्।',
          'Choose two different branches.',
        ),
      'NAME_REQUIRED' => say(
          'कम्तीमा एउटा भाषामा शाखाको नाम लेख्नुहोस्।',
          'Write a branch name in at least one language.',
        ),
      'NAME_INVALID' => say(
          'अक्षर, अंक र साधारण चिह्न भएको छोटो नाम लेख्नुहोस्।',
          'Use a short name with letters, numbers, and simple marks.',
        ),
      'PRIVATE_REQUIRED' => say(
          'निजी वा खुला छान्नुहोस्।',
          'Choose private or open.',
        ),
      'MINOR_NOT_ALLOWED' => say(
          'यो काम १८ वर्ष पुगेपछि मात्र गर्न सकिन्छ।',
          'This action is available from age 18.',
        ),
      'FAMILY_OWNER_REQUIRED' => say(
          'परिवार प्रमुखले मात्र यो काम गर्न सक्नुहुन्छ।',
          'Only the family owner can do this.',
        ),
      'FAMILY_BRANCH_NOT_FOUND' => say(
          'यो शाखा अहिले उपलब्ध छैन।',
          'This branch is not available right now.',
        ),
      'BRANCH_CHANGE_NOT_FOUND' => say(
          'यो परिवर्तन फेला परेन।',
          'This change was not found.',
        ),
      'BRANCH_OFFER_NOT_FOUND' => say(
          'यो प्रस्ताव अहिले उपलब्ध छैन।',
          'This offer is no longer available.',
        ),
      'PERSON_NOT_FOUND' => say(
          'यो व्यक्ति फेला पर्नुभएन।',
          'This person was not found.',
        ),
      'FAMILY_NOT_FOUND' => say(
          'यो परिवार अहिले उपलब्ध छैन।',
          'This family is not available right now.',
        ),
      _ => friendlyError(error, nepali: nepali),
    };
  }
  return friendlyError(error, nepali: nepali);
}

/// Suggestions only: the member may still search for any other visible person.
Future<List<FamilyBranchPerson>> familyBranchAncestors(
  GenealogyApiService api, String familyId,
) async {
  final data = await api.requestJson(
    '/families/${Uri.encodeComponent(familyId)}/branch-ancestors',
    boundAccountId: api.chatAccountId,
  );
  if (data is! Map || data['ancestors'] is! List) {
    throw const FormatException('Unexpected ancestors answer');
  }
  return [
    for (final row in data['ancestors'] as List)
      if (row is Map) FamilyBranchPerson.fromJson(row),
  ];
}
