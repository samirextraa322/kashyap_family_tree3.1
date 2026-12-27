import '../screens/new_family/family_pages_models.dart';
import 'genealogy_api_service.dart';

/// Client helpers for PLACE-46 (`/distant-join/*`).
/// Every call is gated behind the `familyDistantJoin` capability.

/// Said before the tap when a single admin decides alone.
const aloneNoticeNe =
    'अहिले पुष्टि गर्ने अर्को व्यक्ति छैन, त्यसैले तपाईंको स्वीकृति पुग्छ। ७ दिनभित्र फिर्ता लिन सकिन्छ।';
const aloneNoticeEn =
    'Nobody else can confirm yet, so your yes is enough. You can undo it for 7 days.';

/// Would this admin's yes be enough to place the waiting person? With
/// [personId], for that record; without, for adding with relatives. False
/// where the server cannot say: it decides again on the tap.
Future<bool> placingAlone(GenealogyApiService api, String unplacedId,
    [String? personId]) async {
  try {
    final answer = await api.requestJson(
      '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/alone'
      '${personId == null ? '' : '?personId=${Uri.encodeQueryComponent(personId)}'}',
      boundAccountId: api.chatAccountId,
    );
    return answer is Map && answer['alone'] == true;
  } catch (_) {
    return false;
  }
}

String _pickName(String? ne, String? en, {required bool nepali}) {
  final a = (nepali ? ne : en)?.trim() ?? '';
  final b = (nepali ? en : ne)?.trim() ?? '';
  return a.isNotEmpty ? a : b;
}

class DistantJoinRequestItem {
  const DistantJoinRequestItem({
    required this.id,
    required this.familyId,
    required this.targetPersonId,
    this.personNameNe,
    this.personNameEn,
    this.fatherNameNe,
    this.fatherNameEn,
    this.place,
    this.familyNameNe,
    this.familyNameEn,
    required this.inviterUserId,
    this.inviterNameNe,
    this.inviterNameEn,
    required this.way,
    required this.status,
    this.pathSteps = const [],
    this.isExpired = false,
    this.alreadyAnswered = false,
    this.alone = false,
  });

  factory DistantJoinRequestItem.fromJson(Map<dynamic, dynamic> json) {
    final rawSteps = (json['relationPath'] as List?) ?? const [];
    return DistantJoinRequestItem(
      id: '${json['id']}',
      familyId: '${json['familyId']}',
      targetPersonId: '${json['targetPersonId']}',
      personNameNe: json['personNameNe'] as String?,
      personNameEn: json['personNameEn'] as String?,
      fatherNameNe: json['fatherNameNe'] as String?,
      fatherNameEn: json['fatherNameEn'] as String?,
      place: json['place'] as String?,
      familyNameNe: json['familyNameNe'] as String?,
      familyNameEn: json['familyNameEn'] as String?,
      inviterUserId: '${json['inviterUserId']}',
      inviterNameNe: json['inviterNameNe'] as String?,
      inviterNameEn: json['inviterNameEn'] as String?,
      way: '${json['way'] ?? 'LINK'}',
      status: '${json['status'] ?? 'WAITING_SECOND'}',
      isExpired: json['isExpired'] == true,
      alreadyAnswered: json['alreadyAnswered'] == true,
      alone: json['alone'] == true,
      pathSteps: [
        for (final step in rawSteps)
          if (step is Map)
            RelationPathStep(
              name: step['name'] as String?,
              relationLabel: step['relationLabel'] as String?,
              isViewer: step['isViewer'] == true,
              isInTree: step['isInTree'] == true,
              isTarget: step['isTarget'] == true,
              fillInLater: step['fillInLater'] == true,
            ),
      ],
    );
  }

  final String id;
  final String familyId;
  final String targetPersonId;
  final String? personNameNe;
  final String? personNameEn;
  final String? fatherNameNe;
  final String? fatherNameEn;
  final String? place;
  final String? familyNameNe;
  final String? familyNameEn;
  final String inviterUserId;
  final String? inviterNameNe;
  final String? inviterNameEn;
  final String way;
  final String status;
  final List<RelationPathStep> pathSteps;
  final bool isExpired;
  final bool alreadyAnswered;
  final bool alone;

  SecondYesInfo toSecondYesInfo({required bool nepali}) {
    final personName = _pickName(personNameNe, personNameEn, nepali: nepali);
    final inviterName = _pickName(inviterNameNe, inviterNameEn, nepali: nepali);
    final fatherName = _pickName(fatherNameNe, fatherNameEn, nepali: nepali);
    final familyName = _pickName(familyNameNe, familyNameEn, nepali: nepali);
    return SecondYesInfo(
      personName: personName.isNotEmpty
          ? personName
          : (nepali ? 'नाम थाहा छैन' : 'Name not known'),
      inviterName: inviterName.isNotEmpty
          ? inviterName
          : (nepali ? 'परिवारका सदस्य' : 'Family member'),
      fatherName: fatherName.isNotEmpty ? fatherName : null,
      place: place,
      familyName: familyName.isNotEmpty ? familyName : null,
      pathSteps: pathSteps,
      isViaQr: way == 'QR',
      isExpired: isExpired,
      alreadyAnswered: alreadyAnswered,
      alone: alone,
    );
  }
}

class UnplacedInvitedItem {
  const UnplacedInvitedItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.createdAt,
    this.startsAt,
  });

  factory UnplacedInvitedItem.fromJson(Map<dynamic, dynamic> json) =>
      UnplacedInvitedItem(
        id: '${json['id']}',
        kind: '${json['kind'] ?? 'POST'}',
        title: '${json['title'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
        startsAt: json['startsAt'] as String?,
      );

  final String id;
  final String kind;
  final String title;
  final String createdAt;
  final String? startsAt;
}

class UnplacedChatMessage {
  const UnplacedChatMessage({
    required this.id,
    required this.senderId,
    required this.isMine,
    required this.text,
    required this.createdAt,
  });

  factory UnplacedChatMessage.fromJson(Map<dynamic, dynamic> json) =>
      UnplacedChatMessage(
        id: '${json['id']}',
        senderId: '${json['senderId']}',
        isMine: json['isMine'] == true,
        text: '${json['text'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );

  final String id;
  final String senderId;
  final bool isMine;
  final String text;
  final String createdAt;
}

class UnplacedChatThreadItem {
  const UnplacedChatThreadItem({
    this.threadKey,
    this.conversationId,
    required this.otherUserId,
    required this.role,
    this.nameNe,
    this.nameEn,
    this.lastMessageText,
    this.lastMessageAt,
    this.messageCount = 0,
    this.blocked = false,
    this.blockedByMe = false,
    this.canWrite = true,
  });

  factory UnplacedChatThreadItem.fromJson(Map<dynamic, dynamic> json) =>
      UnplacedChatThreadItem(
        threadKey: json['threadKey'] as String?,
        conversationId: json['conversationId'] as String?,
        otherUserId: '${json['otherUserId']}',
        role: json['role'] == 'FAMILY_ADMIN'
            ? UnplacedChatRole.familyAdmin
            : UnplacedChatRole.inviter,
        nameNe: json['nameNe'] as String?,
        nameEn: json['nameEn'] as String?,
        lastMessageText: json['lastMessageText'] as String?,
        lastMessageAt: json['lastMessageAt'] as String?,
        messageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
        blocked: json['blocked'] == true,
        blockedByMe: json['blockedByMe'] == true,
        canWrite: json['canWrite'] != false,
      );

  final String? threadKey;
  final String? conversationId;
  final String otherUserId;
  final UnplacedChatRole role;
  final String? nameNe;
  final String? nameEn;
  final String? lastMessageText;
  final String? lastMessageAt;
  final int messageCount;
  final bool blocked;
  final bool blockedByMe;
  final bool canWrite;

  String displayName({required bool nepali}) {
    final picked = _pickName(nameNe, nameEn, nepali: nepali);
    if (picked.isNotEmpty) return picked;
    return role == UnplacedChatRole.inviter
        ? (nepali ? 'निम्ता पठाउने' : 'Inviter')
        : (nepali ? 'परिवार व्यवस्थापक' : 'Family admin');
  }

  PlaceNotKnownChatThread toViewModel({required bool nepali}) =>
      PlaceNotKnownChatThread(
        otherUserId: otherUserId,
        threadKey: threadKey,
        role: role,
        displayName: _pickName(nameNe, nameEn, nepali: nepali).isEmpty
            ? null
            : _pickName(nameNe, nameEn, nepali: nepali),
        lastMessageText: lastMessageText,
        blocked: blocked,
        blockedByMe: blockedByMe,
        canWrite: canWrite,
      );
}

class UnplacedChatDetail {
  const UnplacedChatDetail({
    this.conversationId,
    required this.otherUserId,
    required this.otherRole,
    this.otherNameNe,
    this.otherNameEn,
    this.blocked = false,
    this.blockedByMe = false,
    this.canWrite = true,
    this.messages = const [],
  });

  factory UnplacedChatDetail.fromJson(Map<dynamic, dynamic> json) {
    final rawMessages = (json['messages'] as List?) ?? const [];
    return UnplacedChatDetail(
      conversationId: json['conversationId'] as String?,
      otherUserId: '${json['otherUserId'] ?? ''}',
      otherRole: json['otherRole'] == 'FAMILY_ADMIN'
          ? UnplacedChatRole.familyAdmin
          : UnplacedChatRole.inviter,
      otherNameNe: json['otherNameNe'] as String?,
      otherNameEn: json['otherNameEn'] as String?,
      blocked: json['blocked'] == true,
      blockedByMe: json['blockedByMe'] == true,
      canWrite: json['canWrite'] != false,
      messages: [
        for (final row in rawMessages)
          if (row is Map) UnplacedChatMessage.fromJson(row),
      ],
    );
  }

  final String? conversationId;
  final String otherUserId;
  final UnplacedChatRole otherRole;
  final String? otherNameNe;
  final String? otherNameEn;
  final bool blocked;
  final bool blockedByMe;
  final bool canWrite;
  final List<UnplacedChatMessage> messages;

  String? counterpartName({required bool nepali}) {
    final picked = _pickName(otherNameNe, otherNameEn, nepali: nepali);
    return picked.isEmpty ? null : picked;
  }
}

class UnplacedMeData {
  const UnplacedMeData({
    required this.id,
    required this.familyId,
    this.familyNameNe,
    this.familyNameEn,
    required this.viewerName,
    required this.inviterUserId,
    this.inviterNameNe,
    this.inviterNameEn,
    this.inviterAvailable = true,
    required this.status,
    this.inviteCount = 0,
  });

  factory UnplacedMeData.fromJson(Map<dynamic, dynamic> json) => UnplacedMeData(
        id: '${json['id']}',
        familyId: '${json['familyId']}',
        familyNameNe: json['familyNameNe'] as String?,
        familyNameEn: json['familyNameEn'] as String?,
        viewerName: '${json['viewerName'] ?? ''}',
        inviterUserId: '${json['inviterUserId']}',
        inviterNameNe: json['inviterNameNe'] as String?,
        inviterNameEn: json['inviterNameEn'] as String?,
        inviterAvailable: json['inviterAvailable'] != false,
        status: '${json['status'] ?? 'WAITING'}',
        inviteCount: (json['inviteCount'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String familyId;
  final String? familyNameNe;
  final String? familyNameEn;
  final String viewerName;
  final String inviterUserId;
  final String? inviterNameNe;
  final String? inviterNameEn;
  final bool inviterAvailable;
  final String status;
  final int inviteCount;

  PlaceNotKnownInfo toInfo({required bool nepali}) {
    final familyName = _pickName(familyNameNe, familyNameEn, nepali: nepali);
    final inviterName = _pickName(inviterNameNe, inviterNameEn, nepali: nepali);
    return PlaceNotKnownInfo(
      viewerName: viewerName.isNotEmpty
          ? viewerName
          : (nepali ? 'सदस्य' : 'Member'),
      familyName: familyName.isNotEmpty
          ? familyName
          : (nepali ? 'परिवार' : 'Family'),
      inviterName: inviterName.isNotEmpty ? inviterName : null,
      inviterAvailable: inviterAvailable,
      inviteCount: inviteCount,
    );
  }
}

class UnplacedAdminQueue {
  const UnplacedAdminQueue({
    required this.familyId,
    this.familyNameNe,
    this.familyNameEn,
    this.members = const [],
  });

  factory UnplacedAdminQueue.fromJson(Map<dynamic, dynamic> json) {
    final rawMembers = (json['members'] as List?) ?? const [];
    return UnplacedAdminQueue(
      familyId: '${json['familyId']}',
      familyNameNe: json['familyNameNe'] as String?,
      familyNameEn: json['familyNameEn'] as String?,
      members: [
        for (final row in rawMembers)
          if (row is Map)
            WaitingMemberInfo(
              id: '${row['id']}',
              name: '${row['name'] ?? ''}',
              invitedByName: _pickName(
                row['inviterNameNe'] as String?,
                row['inviterNameEn'] as String?,
                nepali: false,
              ).isEmpty
                  ? null
                  : _pickName(
                      row['inviterNameNe'] as String?,
                      row['inviterNameEn'] as String?,
                      nepali: false,
                    ),
              daysAgo: (row['daysAgo'] as num?)?.toInt(),
              status: row['status'] == 'MIT_FRIEND'
                  ? WaitingMemberStatus.mitOrFriend
                  : WaitingMemberStatus.needsPlace,
            ),
      ],
    );
  }

  final String familyId;
  final String? familyNameNe;
  final String? familyNameEn;
  final List<WaitingMemberInfo> members;

  String familyName(bool nepali) {
    final picked = _pickName(familyNameNe, familyNameEn, nepali: nepali);
    return picked.isNotEmpty ? picked : (nepali ? 'परिवार' : 'Family');
  }
}

Future<List<DistantJoinRequestItem>> loadPendingSecondYes(
  GenealogyApiService api,
) async {
  final answer = await api.requestJson(
    '/distant-join/second-yes',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! List) return const [];
  return [
    for (final row in answer)
      if (row is Map) DistantJoinRequestItem.fromJson(row),
  ];
}

Future<void> answerSecondYes(
  GenealogyApiService api,
  String id, {
  required String decision,
  bool moveToUnplaced = false,
}) async {
  await api.requestJson(
    '/distant-join/second-yes/${Uri.encodeComponent(id)}/answer',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      'decision': decision,
      if (moveToUnplaced) 'moveToUnplaced': true,
    },
  );
}

Future<Map<String, dynamic>> issueUnplacedInvite(
  GenealogyApiService api, {
  String kind = 'NEEDS_PLACE',
}) async {
  final answer = await api.requestJson(
    '/distant-join/unplaced/invites',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {'kind': kind},
  );
  return answer is Map ? Map<String, dynamic>.from(answer) : const {};
}

Future<Map<String, dynamic>> issueDistantInvite(
  GenealogyApiService api, {
  required String targetPersonId,
  String way = 'LINK',
  List<Map<String, dynamic>>? relationPath,
}) async {
  final answer = await api.requestJson(
    '/distant-join/invites',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      'targetPersonId': targetPersonId,
      'way': way,
      if (relationPath != null) 'relationPath': relationPath,
    },
  );
  return answer is Map ? Map<String, dynamic>.from(answer) : const {};
}

Future<Map<String, dynamic>> placeExistingMember(
  GenealogyApiService api,
  String unplacedId,
  String personId,
) async {
  final answer = await api.requestJson(
    '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/place-existing',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {'personId': personId},
  );
  return answer is Map ? Map<String, dynamic>.from(answer) : const {};
}

/// The answer's `joined` says the people were added and the place given.
Future<Map<String, dynamic>> placeUnplacedPath(
  GenealogyApiService api,
  String unplacedId, {
  String? targetName,
  required List<Map<String, dynamic>> steps,
}) async {
  final answer = await api.requestJson(
    '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/place-path',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      if (targetName != null && targetName.trim().isNotEmpty)
        'targetName': targetName.trim(),
      'steps': steps,
    },
  );
  return answer is Map ? Map<String, dynamic>.from(answer) : const {};
}

Future<void> submitRelationPath(
  GenealogyApiService api, {
  String? targetName,
  required List<Map<String, dynamic>> steps,
}) async {
  await api.requestJson(
    '/distant-join/paths/submit',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      if (targetName != null && targetName.trim().isNotEmpty)
        'targetName': targetName.trim(),
      'steps': steps,
    },
  );
}

Future<void> saveRelationPathDraft(
  GenealogyApiService api, {
  String? targetName,
  required List<Map<String, dynamic>> steps,
}) async {
  await api.requestJson(
    '/distant-join/paths/drafts',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      if (targetName != null && targetName.trim().isNotEmpty)
        'targetName': targetName.trim(),
      'steps': steps,
    },
  );
}

Future<UnplacedMeData> loadUnplacedMe(GenealogyApiService api) async {
  final answer = await api.requestJson(
    '/distant-join/unplaced/me',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map) throw const FormatException('Unexpected answer');
  return UnplacedMeData.fromJson(answer);
}

Future<List<UnplacedInvitedItem>> loadUnplacedInvites(
  GenealogyApiService api,
) async {
  final answer = await api.requestJson(
    '/distant-join/unplaced/me/invites',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map || answer['items'] is! List) return const [];
  return [
    for (final row in answer['items'] as List)
      if (row is Map) UnplacedInvitedItem.fromJson(row),
  ];
}

Future<List<UnplacedChatThreadItem>> loadUnplacedChatThreads(
  GenealogyApiService api,
) async {
  final answer = await api.requestJson(
    '/distant-join/unplaced/me/chats',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map || answer['threads'] is! List) return const [];
  return [
    for (final row in answer['threads'] as List)
      if (row is Map) UnplacedChatThreadItem.fromJson(row),
  ];
}

Future<UnplacedChatDetail> loadUnplacedChat(
  GenealogyApiService api, {
  String? unplacedId,
  String? withUserId,
}) async {
  final path = unplacedId == null
      ? withUserId == null
          ? '/distant-join/unplaced/me/chat'
          : '/distant-join/unplaced/me/chat?with=${Uri.encodeComponent(withUserId)}'
      : '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/chat';
  final answer = await api.requestJson(
    path,
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map) throw const FormatException('Unexpected chat answer');
  return UnplacedChatDetail.fromJson(answer);
}

Future<UnplacedChatMessage> sendUnplacedChat(
  GenealogyApiService api,
  String text, {
  String? unplacedId,
  String? withUserId,
}) async {
  final path = unplacedId == null
      ? '/distant-join/unplaced/me/chat'
      : '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/chat';
  final answer = await api.requestJson(
    path,
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      'text': text,
      if (unplacedId == null && withUserId != null) 'withUserId': withUserId,
    },
  );
  if (answer is! Map) throw const FormatException('Unexpected chat answer');
  return UnplacedChatMessage.fromJson(answer);
}

Future<void> blockUnplacedChat(
  GenealogyApiService api, {
  String? unplacedId,
  String? withUserId,
}) async {
  final path = unplacedId == null
      ? '/distant-join/unplaced/me/chat/block'
      : '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/chat/block';
  await api.requestJson(
    path,
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      if (unplacedId == null && withUserId != null) 'withUserId': withUserId,
    },
  );
}

Future<void> unblockUnplacedChat(
  GenealogyApiService api, {
  String? unplacedId,
  String? withUserId,
}) async {
  final path = unplacedId == null
      ? '/distant-join/unplaced/me/chat/unblock'
      : '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/chat/unblock';
  await api.requestJson(
    path,
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      if (unplacedId == null && withUserId != null) 'withUserId': withUserId,
    },
  );
}

Future<void> reportUnplacedChatMessage(
  GenealogyApiService api,
  String messageId,
  String reason, {
  String? unplacedId,
  String? withUserId,
}) async {
  final path = unplacedId == null
      ? '/distant-join/unplaced/me/chat/messages/${Uri.encodeComponent(messageId)}/report'
      : '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/chat/messages/${Uri.encodeComponent(messageId)}/report';
  await api.requestJson(
    path,
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      'reason': reason,
      if (unplacedId == null && withUserId != null) 'withUserId': withUserId,
    },
  );
}

Future<void> leaveUnplaced(GenealogyApiService api) async {
  await api.requestJson(
    '/distant-join/unplaced/me/leave',
    method: 'POST',
    boundAccountId: api.chatAccountId,
  );
}

Future<UnplacedAdminQueue> loadUnplacedAdminQueue(
  GenealogyApiService api,
  String familyId,
) async {
  final answer = await api.requestJson(
    '/distant-join/families/${Uri.encodeComponent(familyId)}/unplaced',
    boundAccountId: api.chatAccountId,
  );
  if (answer is! Map) throw const FormatException('Unexpected queue answer');
  return UnplacedAdminQueue.fromJson(answer);
}

Future<void> endUnplacedMember(
  GenealogyApiService api,
  String unplacedId, {
  String? reason,
}) async {
  await api.requestJson(
    '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/end',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    },
  );
}

Future<void> markUnplacedMit(
  GenealogyApiService api,
  String unplacedId, {
  required bool mitOrFriend,
}) async {
  await api.requestJson(
    '/distant-join/unplaced/${Uri.encodeComponent(unplacedId)}/mark-mit',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {'mitOrFriend': mitOrFriend},
  );
}
