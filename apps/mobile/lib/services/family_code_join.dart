import 'package:flutter/foundation.dart';

import 'friendly_error.dart';
import 'genealogy_api_service.dart';

/// Standard family code character length (matches existing `XXXX-XXXX` format).
const familyCodeLength = 8;

/// Strips spaces, dashes and punctuation, uppercases, and keeps up to 8 chars.
String normalizeFamilyCodeInput(String raw) {
  final stripped = raw
      .replaceAll(RegExp(r'[\s\-–—_.,:/]+'), '')
      .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
      .toUpperCase();
  return stripped.length > familyCodeLength
      ? stripped.substring(0, familyCodeLength)
      : stripped;
}

/// Formats an 8-character normalized code as `XXXX-XXXX`.
String formatFamilyCode(String raw) {
  final clean = normalizeFamilyCodeInput(raw);
  if (clean.length <= 4) return clean;
  return '${clean.substring(0, 4)}-${clean.substring(4)}';
}

/// Extracts an 8-character family code (with optional dash/space) from pasted text.
String? extractFamilyCode(String text) {
  final spaced = RegExp(
    r'(?<![A-Za-z0-9])[2-9A-HJ-NP-Za-hj-np-z]{4}[\s\-–—]?[2-9A-HJ-NP-Za-hj-np-z]{4}(?![A-Za-z0-9])',
  ).firstMatch(text);
  if (spaced != null) {
    return formatFamilyCode(spaced.group(0)!);
  }
  return null;
}

/// Neutral relation values accepted by `POST /family-code-join/requests` and `decide`.
enum FamilyCodeJoinRelation {
  child('CHILD'),
  sibling('SIBLING'),
  parent('PARENT'),
  spouse('SPOUSE');

  const FamilyCodeJoinRelation(this.wire);
  final String wire;

  static FamilyCodeJoinRelation? fromWire(Object? value) {
    for (final r in values) {
      if (r.wire == value) return r;
    }
    return null;
  }

  /// Neutral display word for the relation option (no invented kinship terms).
  String optionLabel({required bool nepali}) => switch (this) {
        child => nepali ? 'छोरा वा छोरी' : 'Child',
        sibling => nepali ? 'दाजुभाइ वा दिदीबहिनी' : 'Brother or sister',
        parent => nepali ? 'आमा वा बुबा' : 'Parent',
        spouse => nepali ? 'जीवनसाथी' : 'Husband or wife',
      };

  /// Short neutral phrase used inside sentences ("I am Hari's child").
  String inlineLabel({required bool nepali}) => switch (this) {
        child => nepali ? 'सन्तान' : 'child',
        sibling => nepali ? 'दाजुभाइ/दिदीबहिनी' : 'brother or sister',
        parent => nepali ? 'आमाबुबा' : 'parent',
        spouse => nepali ? 'जीवनसाथी' : 'spouse',
      };
}

enum FamilyCodeTreeNodeState {
  joined('JOINED'),
  free('FREE'),
  waiting('WAITING'),
  closedBranch('CLOSED_BRANCH');

  const FamilyCodeTreeNodeState(this.wire);
  final String wire;

  static FamilyCodeTreeNodeState fromWire(Object? value) =>
      values.firstWhere((e) => e.wire == value, orElse: () => joined);
}

enum FamilyCodeJoinStatus {
  waiting('WAITING'),
  approved('APPROVED'),
  declined('DECLINED'),
  withdrawn('WITHDRAWN'),
  endedCodeRevoked('ENDED_CODE_REVOKED'),
  endedPlaceTaken('ENDED_PLACE_TAKEN'),
  endedAccountClosed('ENDED_ACCOUNT_CLOSED');

  const FamilyCodeJoinStatus(this.wire);
  final String wire;

  static FamilyCodeJoinStatus fromWire(Object? value) =>
      values.firstWhere((e) => e.wire == value, orElse: () => waiting);

  bool get isWaiting => this == waiting;
  bool get isApproved => this == approved;
  bool get isEnded =>
      this == declined ||
      this == withdrawn ||
      this == endedCodeRevoked ||
      this == endedPlaceTaken ||
      this == endedAccountClosed;
}

enum FamilyCodeJoinReviewState {
  waitingFirstApproval('WAITING_FIRST_APPROVAL'),
  oneMoreAdminNeeded('ONE_MORE_ADMIN_NEEDED'),
  completed('COMPLETED');

  const FamilyCodeJoinReviewState(this.wire);
  final String wire;

  static FamilyCodeJoinReviewState fromWire(Object? value) =>
      values.firstWhere(
        (e) => e.wire == value,
        orElse: () => waitingFirstApproval,
      );
}

class FamilyCodeJoinFirstPlacement {
  const FamilyCodeJoinFirstPlacement({
    required this.decision,
    this.existingPersonId,
    this.relativePersonId,
    this.relationToRelative,
    this.proposedName,
    this.proposedNameLanguage,
  });

  final String decision;
  final String? existingPersonId;
  final String? relativePersonId;
  final FamilyCodeJoinRelation? relationToRelative;
  final String? proposedName;
  final String? proposedNameLanguage;

  factory FamilyCodeJoinFirstPlacement.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodeJoinFirstPlacement(
        decision: '${json['decision'] ?? 'APPROVE'}',
        existingPersonId: json['existingPersonId'] as String?,
        relativePersonId: json['relativePersonId'] as String?,
        relationToRelative:
            FamilyCodeJoinRelation.fromWire(json['relationToRelative']),
        proposedName: json['proposedName'] as String?,
        proposedNameLanguage: json['proposedNameLanguage'] as String?,
      );
}

class FamilyCodePreview {
  const FamilyCodePreview({
    required this.familyId,
    this.familyNameNepali,
    this.familyNameEnglish,
    this.inviterFirstName,
    required this.peopleCount,
    required this.stage,
    this.waitingRequestId,
  });

  final String familyId;
  final String? familyNameNepali;
  final String? familyNameEnglish;
  final String? inviterFirstName;
  final int peopleCount;
  final String stage;
  final String? waitingRequestId;

  String familyName({required bool nepali}) {
    final preferred = nepali ? familyNameNepali : familyNameEnglish;
    final fallback = nepali ? familyNameEnglish : familyNameNepali;
    final picked = (preferred ?? fallback)?.trim();
    if (picked != null && picked.isNotEmpty) return picked;
    return nepali ? 'परिवार' : 'Family';
  }

  factory FamilyCodePreview.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodePreview(
        familyId: '${json['familyId'] ?? ''}',
        familyNameNepali: json['familyNameNepali'] as String?,
        familyNameEnglish: json['familyNameEnglish'] as String?,
        inviterFirstName: json['inviterFirstName'] as String?,
        peopleCount: (json['peopleCount'] as num?)?.toInt() ?? 0,
        stage: '${json['stage'] ?? 'STAGE_0'}',
        waitingRequestId: json['waitingRequestId'] as String?,
      );
}

class FamilyCodeTreeNode {
  const FamilyCodeTreeNode({
    required this.id,
    required this.name,
    required this.state,
    this.generation,
    this.parentIds = const [],
    this.spouseIds = const [],
    this.requestId,
    this.relationToRelative,
    this.branchId,
    this.branchNameNepali,
    this.branchNameEnglish,
  });

  final String id;
  final String name;
  final FamilyCodeTreeNodeState state;
  final int? generation;
  final List<String> parentIds;
  final List<String> spouseIds;
  final String? requestId;
  final FamilyCodeJoinRelation? relationToRelative;
  final String? branchId;
  final String? branchNameNepali;
  final String? branchNameEnglish;

  String firstName() {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.split(RegExp(r'\s+')).first;
  }

  String branchName({required bool nepali}) {
    final preferred = nepali ? branchNameNepali : branchNameEnglish;
    final fallback = nepali ? branchNameEnglish : branchNameNepali;
    final picked = (preferred ?? fallback ?? name).trim();
    if (picked.isNotEmpty) return picked;
    return nepali ? 'निजी शाखा' : 'Private branch';
  }

  factory FamilyCodeTreeNode.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodeTreeNode(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        state: FamilyCodeTreeNodeState.fromWire(json['state']),
        generation: (json['generation'] as num?)?.toInt(),
        parentIds: [
          for (final p in (json['parentIds'] as List?) ?? const []) '$p',
        ],
        spouseIds: [
          for (final s in (json['spouseIds'] as List?) ?? const []) '$s',
        ],
        requestId: json['requestId'] as String?,
        relationToRelative:
            FamilyCodeJoinRelation.fromWire(json['relationToRelative']),
        branchId: json['branchId'] as String?,
        branchNameNepali: json['branchNameNepali'] as String?,
        branchNameEnglish: json['branchNameEnglish'] as String?,
      );
}

class FamilyCodeNamesTree {
  const FamilyCodeNamesTree({
    required this.familyId,
    this.familyNameNepali,
    this.familyNameEnglish,
    required this.peopleCount,
    required this.nodes,
  });

  final String familyId;
  final String? familyNameNepali;
  final String? familyNameEnglish;
  final int peopleCount;
  final List<FamilyCodeTreeNode> nodes;

  String familyName({required bool nepali}) {
    final preferred = nepali ? familyNameNepali : familyNameEnglish;
    final fallback = nepali ? familyNameEnglish : familyNameNepali;
    final picked = (preferred ?? fallback)?.trim();
    if (picked != null && picked.isNotEmpty) return picked;
    return nepali ? 'परिवार' : 'Family';
  }

  factory FamilyCodeNamesTree.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodeNamesTree(
        familyId: '${json['familyId'] ?? ''}',
        familyNameNepali: json['familyNameNepali'] as String?,
        familyNameEnglish: json['familyNameEnglish'] as String?,
        peopleCount: (json['peopleCount'] as num?)?.toInt() ?? 0,
        nodes: [
          for (final n in (json['nodes'] as List?) ?? const [])
            if (n is Map) FamilyCodeTreeNode.fromJson(n),
        ],
      );
}

class FamilyCodeJoinRequest {
  const FamilyCodeJoinRequest({
    required this.id,
    required this.familyId,
    this.familyNameNepali,
    this.familyNameEnglish,
    required this.codeId,
    required this.accountId,
    required this.kind,
    required this.status,
    this.reviewState = FamilyCodeJoinReviewState.waitingFirstApproval,
    this.firstApprovalAt,
    this.firstApprovalPlacement,
    this.targetPersonId,
    this.targetPersonName,
    this.applicantName,
    this.relativePersonId,
    this.relativePersonName,
    this.relationToRelative,
    this.proposedName,
    this.proposedNameLanguage,
    this.note,
    this.issuerPersonId,
    this.issuerFirstName,
    this.placedPersonId,
    this.placedByOtherPlace = false,
    this.decisionReason,
    this.alreadyAnswered,
    this.undoUntil,
    required this.createdAt,
    this.decidedAt,
    this.endedAt,
  });

  final String id;
  final String familyId;
  final String? familyNameNepali;
  final String? familyNameEnglish;
  final String codeId;
  final String accountId;
  final String kind;
  final FamilyCodeJoinStatus status;
  final FamilyCodeJoinReviewState reviewState;
  final String? firstApprovalAt;
  final FamilyCodeJoinFirstPlacement? firstApprovalPlacement;
  final String? targetPersonId;
  final String? targetPersonName;

  /// The name given at sign-up; only sent to an admin who decides.
  final String? applicantName;
  final String? relativePersonId;
  final String? relativePersonName;
  final FamilyCodeJoinRelation? relationToRelative;
  final String? proposedName;
  final String? proposedNameLanguage;
  final String? note;
  final String? issuerPersonId;
  final String? issuerFirstName;
  final String? placedPersonId;
  final bool placedByOtherPlace;
  final String? decisionReason;
  final Map? alreadyAnswered;
  final String? undoUntil;
  final String createdAt;
  final String? decidedAt;
  final String? endedAt;

  bool get isClaimExisting => kind == 'CLAIM_EXISTING';
  bool get isAddSelf => kind == 'ADD_SELF';
  bool get needsOneMoreAdmin =>
      status.isWaiting &&
      reviewState == FamilyCodeJoinReviewState.oneMoreAdminNeeded;

  String familyName({required bool nepali}) {
    final preferred = nepali ? familyNameNepali : familyNameEnglish;
    final fallback = nepali ? familyNameEnglish : familyNameNepali;
    final picked = (preferred ?? fallback)?.trim();
    if (picked != null && picked.isNotEmpty) return picked;
    return nepali ? 'परिवार' : 'Family';
  }

  /// Display name of the person asking to join.
  String requesterDisplayName({required bool nepali}) {
    final p = proposedName?.trim();
    if (p != null && p.isNotEmpty) return p;
    // Who is asking, not whom they say they are.
    final a = applicantName?.trim();
    if (a != null && a.isNotEmpty) return a;
    final t = targetPersonName?.trim();
    if (t != null && t.isNotEmpty) return t;
    return nepali ? 'नयाँ सदस्य' : 'New member';
  }

  String requesterFirstName({required bool nepali}) =>
      requesterDisplayName(nepali: nepali).split(RegExp(r'\s+')).first;

  /// What the waiting page needs when the server cannot be asked.
  Map<String, dynamic> toSavedCopy() => {
        'id': id,
        'familyId': familyId,
        'familyNameNepali': familyNameNepali,
        'familyNameEnglish': familyNameEnglish,
        'codeId': codeId,
        'accountId': accountId,
        'kind': kind,
        'status': status.wire,
        'reviewState': reviewState.wire,
        'targetPersonName': targetPersonName,
        'applicantName': applicantName,
        'proposedName': proposedName,
        'createdAt': createdAt,
      };

  factory FamilyCodeJoinRequest.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodeJoinRequest(
        id: '${json['id'] ?? ''}',
        familyId: '${json['familyId'] ?? ''}',
        familyNameNepali: json['familyNameNepali'] as String?,
        familyNameEnglish: json['familyNameEnglish'] as String?,
        codeId: '${json['codeId'] ?? ''}',
        accountId: '${json['accountId'] ?? ''}',
        kind: '${json['kind'] ?? 'CLAIM_EXISTING'}',
        status: FamilyCodeJoinStatus.fromWire(json['status']),
        reviewState: FamilyCodeJoinReviewState.fromWire(json['reviewState']),
        firstApprovalAt: json['firstApprovalAt'] as String?,
        firstApprovalPlacement: json['firstApprovalPlacement'] is Map
            ? FamilyCodeJoinFirstPlacement.fromJson(
                json['firstApprovalPlacement'] as Map,
              )
            : null,
        targetPersonId: json['targetPersonId'] as String?,
        targetPersonName: json['targetPersonName'] as String?,
        applicantName: json['applicantName'] as String?,
        relativePersonId: json['relativePersonId'] as String?,
        relativePersonName: json['relativePersonName'] as String?,
        relationToRelative:
            FamilyCodeJoinRelation.fromWire(json['relationToRelative']),
        proposedName: json['proposedName'] as String?,
        proposedNameLanguage: json['proposedNameLanguage'] as String?,
        note: json['note'] as String?,
        issuerPersonId: json['issuerPersonId'] as String?,
        issuerFirstName: json['issuerFirstName'] as String?,
        placedPersonId: json['placedPersonId'] as String?,
        placedByOtherPlace: json['placedByOtherPlace'] == true,
        decisionReason: json['decisionReason'] as String?,
        alreadyAnswered: json['alreadyAnswered'] is Map ? json['alreadyAnswered'] as Map : null,
        undoUntil: json['undoUntil'] as String?,
        createdAt: '${json['createdAt'] ?? ''}',
        decidedAt: json['decidedAt'] as String?,
        endedAt: json['endedAt'] as String?,
      );
}

class FamilyCodeJoinFeedPost {
  const FamilyCodeJoinFeedPost({
    required this.id,
    required this.title,
    required this.content,
    required this.category,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String content;
  final String category;
  final String createdAt;
  final String updatedAt;

  factory FamilyCodeJoinFeedPost.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodeJoinFeedPost(
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        content: '${json['content'] ?? ''}',
        category: '${json['category'] ?? 'DISCUSSION'}',
        createdAt: '${json['createdAt'] ?? ''}',
        updatedAt: '${json['updatedAt'] ?? ''}',
      );
}

class FamilyCodeJoinEvent {
  const FamilyCodeJoinEvent({
    required this.id,
    required this.title,
    this.description,
    this.startsAt,
    this.endsAt,
    this.dateBs,
    this.location,
    required this.lifecycleState,
  });

  final String id;
  final String title;
  final String? description;
  final String? startsAt;
  final String? endsAt;
  final String? dateBs;
  final String? location;
  final String lifecycleState;

  factory FamilyCodeJoinEvent.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodeJoinEvent(
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        description: json['description'] as String?,
        startsAt: json['startsAt'] as String?,
        endsAt: json['endsAt'] as String?,
        dateBs: json['dateBs'] as String?,
        location: json['location'] as String?,
        lifecycleState: '${json['lifecycleState'] ?? 'ACTIVE'}',
      );
}

class FamilyCodeJoinChatThread {
  const FamilyCodeJoinChatThread({
    required this.otherUserId,
    this.nameNe,
    this.nameEn,
    this.conversationId,
    this.lastMessageText,
    this.lastMessageAt,
    required this.messageCount,
    required this.blocked,
    required this.blockedByMe,
    required this.canWrite,
  });

  final String otherUserId;
  final String? nameNe;
  final String? nameEn;
  final String? conversationId;
  final String? lastMessageText;
  final String? lastMessageAt;
  final int messageCount;
  final bool blocked;
  final bool blockedByMe;
  final bool canWrite;

  String displayName({required bool nepali}) {
    final preferred = nepali ? nameNe : nameEn;
    final fallback = nepali ? nameEn : nameNe;
    final picked = (preferred ?? fallback)?.trim();
    if (picked != null && picked.isNotEmpty) return picked;
    return nepali ? 'व्यवस्थापक' : 'Admin';
  }

  factory FamilyCodeJoinChatThread.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodeJoinChatThread(
        otherUserId: '${json['otherUserId'] ?? ''}',
        nameNe: json['nameNe'] as String?,
        nameEn: json['nameEn'] as String?,
        conversationId: json['conversationId'] as String?,
        lastMessageText: json['lastMessageText'] as String?,
        lastMessageAt: json['lastMessageAt'] as String?,
        messageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
        blocked: json['blocked'] == true,
        blockedByMe: json['blockedByMe'] == true,
        canWrite: json['canWrite'] == true,
      );
}

class FamilyCodeJoinChatMessage {
  const FamilyCodeJoinChatMessage({
    required this.id,
    required this.senderId,
    required this.isMine,
    required this.text,
    required this.createdAt,
  });

  final String id;
  final String senderId;
  final bool isMine;
  final String text;
  final String createdAt;

  factory FamilyCodeJoinChatMessage.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodeJoinChatMessage(
        id: '${json['id'] ?? ''}',
        senderId: '${json['senderId'] ?? ''}',
        isMine: json['isMine'] == true,
        text: '${json['text'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class FamilyCodeJoinChatDetail {
  const FamilyCodeJoinChatDetail({
    this.conversationId,
    required this.otherUserId,
    this.otherNameNe,
    this.otherNameEn,
    required this.blocked,
    required this.blockedByMe,
    required this.canWrite,
    required this.messages,
  });

  final String? conversationId;
  final String otherUserId;
  final String? otherNameNe;
  final String? otherNameEn;
  final bool blocked;
  final bool blockedByMe;
  final bool canWrite;
  final List<FamilyCodeJoinChatMessage> messages;

  String otherName({required bool nepali}) {
    final preferred = nepali ? otherNameNe : otherNameEn;
    final fallback = nepali ? otherNameEn : otherNameNe;
    final picked = (preferred ?? fallback)?.trim();
    if (picked != null && picked.isNotEmpty) return picked;
    return nepali ? 'व्यवस्थापक' : 'Admin';
  }

  factory FamilyCodeJoinChatDetail.fromJson(Map<dynamic, dynamic> json) =>
      FamilyCodeJoinChatDetail(
        conversationId: json['conversationId'] as String?,
        otherUserId: '${json['otherUserId'] ?? ''}',
        otherNameNe: json['otherNameNe'] as String?,
        otherNameEn: json['otherNameEn'] as String?,
        blocked: json['blocked'] == true,
        blockedByMe: json['blockedByMe'] == true,
        canWrite: json['canWrite'] == true,
        messages: [
          for (final m in (json['messages'] as List?) ?? const [])
            if (m is Map) FamilyCodeJoinChatMessage.fromJson(m),
        ],
      );
}

// --- API functions ---

/// Shared notifier bumped whenever Stage 1 status changes (e.g. from push or request submit).
final familyCodeJoinStatusPulse = ValueNotifier<int>(0);

Future<FamilyCodePreview> previewFamilyCode(
  GenealogyApiService api,
  String code,
) async {
  final raw = await api.requestJson(
    '/family-code-join/preview',
    method: 'POST',
    data: {'code': formatFamilyCode(code)},
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected preview response');
  return FamilyCodePreview.fromJson(raw);
}

Future<FamilyCodeNamesTree> loadFamilyCodeTree(
  GenealogyApiService api, {
  String? familyId,
}) async {
  final query = familyId == null
      ? ''
      : '?familyId=${Uri.encodeQueryComponent(familyId)}';
  final raw = await api.requestJson(
    '/family-code-join/tree$query',
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected tree response');
  return FamilyCodeNamesTree.fromJson(raw);
}

Future<FamilyCodeJoinRequest> submitFamilyCodeClaim(
  GenealogyApiService api, {
  required String targetPersonId,
  String? note,
}) async {
  final raw = await api.requestJson(
    '/family-code-join/requests',
    method: 'POST',
    data: {
      'kind': 'CLAIM_EXISTING',
      'targetPersonId': targetPersonId,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    },
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected request response');
  return FamilyCodeJoinRequest.fromJson(raw);
}

Future<FamilyCodeJoinRequest> submitFamilyCodeAddSelf(
  GenealogyApiService api, {
  required String relativePersonId,
  required FamilyCodeJoinRelation relationToRelative,
  required String proposedName,
  required String proposedNameLanguage,
  String? note,
}) async {
  final raw = await api.requestJson(
    '/family-code-join/requests',
    method: 'POST',
    data: {
      'kind': 'ADD_SELF',
      'relativePersonId': relativePersonId,
      'relationToRelative': relationToRelative.wire,
      'proposedName': proposedName.trim(),
      'proposedNameLanguage': proposedNameLanguage,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    },
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected request response');
  return FamilyCodeJoinRequest.fromJson(raw);
}

Future<List<FamilyCodeJoinRequest>> loadMyFamilyCodeJoinRequests(
  GenealogyApiService api,
) async {
  try {
    final raw = await api.requestJson(
      '/family-code-join/me',
      boundAccountId: api.chatAccountId,
    );
    if (raw is! Map || raw['items'] is! List) return const [];
    return [
      for (final row in raw['items'] as List)
        if (row is Map) FamilyCodeJoinRequest.fromJson(row),
    ];
  } on ApiRequestException catch (error) {
    // Older servers without these routes must never break the app.
    if (error.statusCode == 404 || error.statusCode == 403) return const [];
    rethrow;
  }
}

Future<FamilyCodeJoinRequest> withdrawFamilyCodeJoinRequest(
  GenealogyApiService api,
  String requestId,
) async {
  final raw = await api.requestJson(
    '/family-code-join/requests/${Uri.encodeComponent(requestId)}/withdraw',
    method: 'POST',
    data: const {},
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected withdraw response');
  return FamilyCodeJoinRequest.fromJson(raw);
}

Future<int?> remindFamilyCodeJoinAdmin(
  GenealogyApiService api,
  String requestId,
) async {
  final raw = await api.requestJson(
    '/family-code-join/requests/${Uri.encodeComponent(requestId)}/remind',
    method: 'POST',
    data: const {},
    boundAccountId: api.chatAccountId,
  );
  return raw is Map && raw['adminsTold'] is num
      ? (raw['adminsTold'] as num).toInt() : null;
}

Future<({List<FamilyCodeJoinFeedPost> items, int total})>
    loadFamilyCodeJoinFeed(
  GenealogyApiService api,
  String requestId, {
  int limit = 20,
  int offset = 0,
}) async {
  final raw = await api.requestJson(
    '/family-code-join/requests/${Uri.encodeComponent(requestId)}/feed?limit=$limit&offset=$offset',
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) return (items: const <FamilyCodeJoinFeedPost>[], total: 0);
  final items = [
    for (final row in (raw['items'] as List?) ?? const [])
      if (row is Map) FamilyCodeJoinFeedPost.fromJson(row),
  ];
  final total = (raw['total'] as num?)?.toInt() ?? items.length;
  return (items: items, total: total);
}

Future<List<FamilyCodeJoinEvent>> loadFamilyCodeJoinEvents(
  GenealogyApiService api,
  String requestId,
) async {
  final raw = await api.requestJson(
    '/family-code-join/requests/${Uri.encodeComponent(requestId)}/events',
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) return const [];
  return [
    for (final row in (raw['items'] as List?) ?? const [])
      if (row is Map) FamilyCodeJoinEvent.fromJson(row),
  ];
}

// --- Stage 1 Chat ---

Future<List<FamilyCodeJoinChatThread>> loadFamilyCodeJoinChats(
  GenealogyApiService api,
  String requestId,
) async {
  final raw = await api.requestJson(
    '/family-code-join/requests/${Uri.encodeComponent(requestId)}/chats',
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) return const [];
  return [
    for (final row in (raw['threads'] as List?) ?? const [])
      if (row is Map) FamilyCodeJoinChatThread.fromJson(row),
  ];
}

Future<FamilyCodeJoinChatDetail> loadFamilyCodeJoinChatDetail(
  GenealogyApiService api,
  String requestId, {
  String? withUserId,
}) async {
  final query = withUserId == null
      ? ''
      : '?with=${Uri.encodeQueryComponent(withUserId)}';
  final raw = await api.requestJson(
    '/family-code-join/requests/${Uri.encodeComponent(requestId)}/chat$query',
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected chat response');
  return FamilyCodeJoinChatDetail.fromJson(raw);
}

Future<FamilyCodeJoinChatMessage> sendFamilyCodeJoinChatMessage(
  GenealogyApiService api,
  String requestId, {
  required String text,
  String? withUserId,
}) async {
  final raw = await api.requestJson(
    '/family-code-join/requests/${Uri.encodeComponent(requestId)}/chat',
    method: 'POST',
    data: {
      'text': text.trim(),
      if (withUserId != null) 'withUserId': withUserId,
    },
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected message response');
  return FamilyCodeJoinChatMessage.fromJson(raw);
}

Future<void> blockFamilyCodeJoinChat(
  GenealogyApiService api,
  String requestId, {
  required bool block,
  String? withUserId,
}) async {
  await api.requestJson(
    '/family-code-join/requests/${Uri.encodeComponent(requestId)}/chat/${block ? 'block' : 'unblock'}',
    method: 'POST',
    data: {
      if (withUserId != null) 'withUserId': withUserId,
    },
    boundAccountId: api.chatAccountId,
  );
}

Future<void> reportFamilyCodeJoinMessage(
  GenealogyApiService api,
  String requestId,
  String messageId, {
  required String reason,
  String? withUserId,
}) async {
  await api.requestJson(
    '/family-code-join/requests/${Uri.encodeComponent(requestId)}/chat/messages/${Uri.encodeComponent(messageId)}/report',
    method: 'POST',
    data: {
      'reason': reason.trim(),
      if (withUserId != null) 'withUserId': withUserId,
    },
    boundAccountId: api.chatAccountId,
  );
}

// --- Admin review ---

Future<List<FamilyCodeJoinRequest>> loadAdminFamilyCodeJoinRequests(
  GenealogyApiService api,
  String familyId, {
  bool refused = false,
}) async {
  try {
    final raw = await api.requestJson(
      '/family-code-join/admin/families/${Uri.encodeComponent(familyId)}/requests${refused ? '?refused=true' : ''}',
      boundAccountId: api.chatAccountId,
    );
    if (raw is! Map || raw['items'] is! List) return const [];
    return [
      for (final row in raw['items'] as List)
        if (row is Map) FamilyCodeJoinRequest.fromJson(row),
    ];
  } on ApiRequestException catch (error) {
    if (const {400, 403, 404}.contains(error.statusCode)) return const [];
    rethrow;
  }
}

Future<FamilyCodeJoinRequest> loadAdminFamilyCodeJoinDetail(
  GenealogyApiService api,
  String requestId,
) async {
  final raw = await api.requestJson(
    '/family-code-join/admin/requests/${Uri.encodeComponent(requestId)}',
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected detail response');
  return FamilyCodeJoinRequest.fromJson(raw);
}

Future<FamilyCodeJoinRequest> undoAdminFamilyCodeJoinDecline(
  GenealogyApiService api, String requestId,
) async {
  final raw = await api.requestJson(
    '/family-code-join/admin/requests/${Uri.encodeComponent(requestId)}/undo-decline',
    method: 'POST', data: const {}, boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected undo response');
  return FamilyCodeJoinRequest.fromJson(raw);
}

Future<FamilyCodeJoinRequest> decideAdminFamilyCodeJoin(
  GenealogyApiService api,
  String requestId, {
  required String decision,
  String? existingPersonId,
  String? relativePersonId,
  FamilyCodeJoinRelation? relationToRelative,
  String? proposedName,
  String? proposedNameLanguage,
  String? reason,
}) async {
  final raw = await api.requestJson(
    '/family-code-join/admin/requests/${Uri.encodeComponent(requestId)}/decide',
    method: 'POST',
    data: {
      'decision': decision,
      if (existingPersonId != null) 'existingPersonId': existingPersonId,
      if (relativePersonId != null) 'relativePersonId': relativePersonId,
      if (relationToRelative != null)
        'relationToRelative': relationToRelative.wire,
      if (proposedName != null && proposedName.trim().isNotEmpty)
        'proposedName': proposedName.trim(),
      if (proposedNameLanguage != null)
        'proposedNameLanguage': proposedNameLanguage,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    },
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected decision response');
  return FamilyCodeJoinRequest.fromJson(raw);
}

Future<FamilyCodeJoinChatDetail> loadAdminFamilyCodeJoinChat(
  GenealogyApiService api,
  String requestId,
) async {
  final raw = await api.requestJson(
    '/family-code-join/admin/requests/${Uri.encodeComponent(requestId)}/chat',
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected chat response');
  return FamilyCodeJoinChatDetail.fromJson(raw);
}

Future<FamilyCodeJoinChatMessage> sendAdminFamilyCodeJoinChat(
  GenealogyApiService api,
  String requestId, {
  required String text,
}) async {
  final raw = await api.requestJson(
    '/family-code-join/admin/requests/${Uri.encodeComponent(requestId)}/chat',
    method: 'POST',
    data: {'text': text.trim()},
    boundAccountId: api.chatAccountId,
  );
  if (raw is! Map) throw const FormatException('Unexpected message response');
  return FamilyCodeJoinChatMessage.fromJson(raw);
}

Future<void> blockAdminFamilyCodeJoinChat(
  GenealogyApiService api,
  String requestId, {
  required bool block,
}) async {
  await api.requestJson(
    '/family-code-join/admin/requests/${Uri.encodeComponent(requestId)}/chat/${block ? 'block' : 'unblock'}',
    method: 'POST',
    data: const {},
    boundAccountId: api.chatAccountId,
  );
}

Future<void> reportAdminFamilyCodeJoinMessage(
  GenealogyApiService api,
  String requestId,
  String messageId, {
  required String reason,
}) async {
  await api.requestJson(
    '/family-code-join/admin/requests/${Uri.encodeComponent(requestId)}/chat/messages/${Uri.encodeComponent(messageId)}/report',
    method: 'POST',
    data: {'reason': reason.trim()},
    boundAccountId: api.chatAccountId,
  );
}

// --- Error copy helpers ---

/// Friendly wait time string for 429 `Retry-After` headers.
String retryWaitText(int? seconds, {required bool nepali}) {
  if (seconds == null || seconds <= 0) {
    return nepali
        ? 'धेरै पटक प्रयास भयो। केही बेरपछि फेरि प्रयास गर्नुहोस्।'
        : 'Too many tries. Please try again in a little while.';
  }
  if (seconds < 90) {
    return nepali
        ? 'धेरै पटक प्रयास भयो। करिब $seconds सेकेन्डपछि फेरि प्रयास गर्नुहोस्।'
        : 'Too many tries. Please try again in about $seconds seconds.';
  }
  final minutes = (seconds / 60).ceil();
  return nepali
      ? 'धेरै पटक प्रयास भयो। करिब $minutes मिनेटपछि फेरि प्रयास गर्नुहोस्।'
      : 'Too many tries. Please try again in about $minutes ${minutes == 1 ? 'minute' : 'minutes'}.';
}

/// Kind sentence for any error during family-code preview/submit/review.
String familyCodeJoinErrorText(Object error, {required bool nepali}) {
  if (error is ApiRequestException) {
    if (error.statusCode == 429) {
      if (error.errorCode == 'REMIND_TOO_SOON') {
        return nepali
            ? 'तपाईंले आज व्यवस्थापकलाई सम्झाइसक्नुभएको छ। भोलि फेरि प्रयास गर्नुहोस्।'
            : 'You already reminded an admin today. You can try again tomorrow.';
      }
      return retryWaitText(error.retryAfterSeconds, nepali: nepali);
    }
    return switch (error.errorCode) {
      'UNDO_EXPIRED' => nepali
          ? 'अस्वीकार फिर्ता लिने सात दिनको समय सकियो।'
          : 'The seven days to undo this refusal have passed.',
      'REQUEST_NOT_DECLINED' => nepali
          ? 'यो अस्वीकार अब फिर्ता लिन मिल्दैन।'
          : 'This refusal can no longer be undone.',
      'CODE_CLOSED' => nepali
          ? 'पुरानो कोड अब चल्दैन। उहाँले नयाँ कोडबाट अनुरोध गर्नुपर्छ।'
          : 'The old code is no longer available. They need to ask again with a new code.',
      'PLACE_TAKEN' => nepali
          ? 'वृक्षको यो ठाउँ अब उपलब्ध छैन।'
          : 'This place in the tree is no longer available.',
      'HAS_OTHER_REQUEST' => nepali
          ? 'यो खाताको अर्को अनुरोध पर्खाइमा छ वा परिवारमा जोडिसकिएको छ।'
          : 'This account has another waiting request or has already joined this family.',
      'FAMILY_CODE_INVALID' => nepali
          ? 'यो पारिवारिक कोड चलेन। अक्षर जाँच्नुहोस्, वा आफन्तसँग नयाँ कोड माग्नुहोस्।'
          : 'This family code did not work. Check the letters, or ask your relative for a new one.',
      'ALREADY_JOINED' || 'PERSON_ALREADY_CLAIMED' || 'PERSON_ALREADY_LINKED' =>
        nepali
            ? 'यो व्यक्ति पहिले नै जोडिसक्नुभएको छ।'
            : 'This person has already joined.',
      'ACCOUNT_ALREADY_LINKED' => nepali
          ? 'तपाईंको खाता पहिले नै परिवारमा जोडिएको छ।'
          : 'Your account is already connected to a family.',
      'REQUEST_ALREADY_ANSWERED' ||
      'INVALID_REQUEST_STATE' ||
      'ALREADY_DECIDED' ||
      'REQUEST_ALREADY_DECIDED' =>
        nepali
            ? 'अर्को व्यवस्थापकले यसको जवाफ दिइसक्नुभएको छ।'
            : 'Another admin has already answered this request.',
      'CHILD_REVIEW_REQUIRED' => error.reason == 'NO_OTHER_CONFIRMING_ACCOUNT'
          ? (nepali
              ? '१८ वर्षमुनिका व्यक्तिका लागि अर्को व्यवस्थापक वा खाता भएका आमाबुबा चाहिन्छ। अहिले पुष्टि गर्ने अरू कोही हुनुहुन्न।'
              : 'A person under 18 needs a second admin or a recorded parent with an account. No one else can confirm right now.')
          : (nepali
              ? '१८ वर्षमुनिका व्यक्तिका लागि सक्रिय व्यवस्थापक वा अभिलेख भएका आमाबुबाले पुष्टि गर्नुपर्छ।'
              : 'An active admin or a recorded parent must confirm because this person is under 18.'),
      'SECOND_REVIEWER_MUST_DIFFER' => nepali
          ? 'तपाईंले पहिलो पटक ‘हो’ भनिसक्नुभयो। दोस्रो पटक अर्को व्यवस्थापक वा अभिलेख भएका आमाबुबाले ‘हो’ भन्नुपर्छ।'
          : 'You already gave the first yes. Another admin or a recorded parent must give the second yes.',
      'CHILD_PLACEMENT_CHANGED' => nepali
          ? 'दुवै व्यवस्थापकले वृक्षमा एउटै ठाउँ छान्नुपर्छ। ठाउँ फेर्न उहाँले अनुरोध फिर्ता लिएर फेरि पठाउनुपर्छ।'
          : 'Both admins must choose the same place in the tree. To change it, the person can withdraw and ask again.',
      'WITHDRAW_FAMILY_CODE_REQUEST_FIRST' => nepali
          ? 'तपाईंले पारिवारिक कोडबाट जोडिन अनुरोध गरिसक्नुभएको छ। आफ्नै परिवार सुरु गर्न पहिले त्यो अनुरोध फिर्ता लिनुहोस्।'
          : 'You already asked to join a family with a code. Withdraw that request first to start your own family.',
      'TOO_MANY_WAITING' || 'FAMILY_WAITING_LIMIT' => nepali
          ? 'अहिले धेरै अनुरोध प्रतीक्षामा छन्। कृपया पछि प्रयास गर्नुहोस्।'
          : 'Too many requests are waiting right now. Please try again later.',
      _ => friendlyError(error, nepali: nepali),
    };
  }
  return friendlyError(error, nepali: nepali);
}

/// Small initials for round tree faces (max 2 letters / Devanagari clusters).
String faceInitials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) {
    final chars = parts.first.runes.toList();
    return String.fromCharCodes(chars.take(chars.length >= 2 ? 2 : 1))
        .toUpperCase();
  }
  final first = String.fromCharCodes(parts.first.runes.take(1));
  final last = String.fromCharCodes(parts.last.runes.take(1));
  return '$first$last'.toUpperCase();
}

/// The people refused in the last seven days, whose refusal can be undone.
/// An older server answers with the people waiting, who are left out here.
Future<List<FamilyCodeJoinRequest>> loadRefusedCodeJoins(
    GenealogyApiService api, String familyId) async {
  try {
    if (!(await api.capabilities()).familyCodeJoin) return const [];
    return [
      for (final item in await loadAdminFamilyCodeJoinRequests(api, familyId,
          refused: true))
        if (item.status == FamilyCodeJoinStatus.declined) item
    ];
  } catch (_) {
    return const [];
  }
}

/// The people waiting after using a family code. Empty when this server has no
/// such list or it cannot be read just now, so the page around it still works.
Future<List<FamilyCodeJoinRequest>> loadWaitingCodeJoins(
    GenealogyApiService api, String familyId) async {
  try {
    if (!(await api.capabilities()).familyCodeJoin) return const [];
    return [
      for (final item in await loadAdminFamilyCodeJoinRequests(api, familyId))
        if (item.status.isWaiting) item
    ];
  } catch (_) {
    return const [];
  }
}
