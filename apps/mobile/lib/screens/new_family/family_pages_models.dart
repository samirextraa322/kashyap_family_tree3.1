// Plain, immutable data models for the family-connection and place screens
// (pages 7, 8, 9, 10, 16, 17, 18, and 19).
//
// No server code, saving, network access, or sample data lives here.

// Details shown on Screen 7 before asking two families to connect.
class ConnectionRequestInfo {
  const ConnectionRequestInfo({
    required this.firstFamilyName,
    required this.secondFamilyName,
    required this.firstPersonName,
    required this.secondPersonName,
    this.isPending = false,
  });

  final String firstFamilyName;
  final String secondFamilyName;
  final String firstPersonName;
  final String secondPersonName;
  final bool isPending;
}

/// One partner's consent state on Screen 8.
class ConnectionPartnerStatus {
  const ConnectionPartnerStatus({
    required this.name,
    required this.hasAgreed,
    this.isViewer = false,
    this.hasAccount = true,
  });

  final String name;
  final bool hasAgreed;
  final bool isViewer;
  final bool hasAccount;
}

/// Details shown on Screen 8 while answering a family connection request.
class ConnectionAnswerInfo {
  const ConnectionAnswerInfo({
    required this.firstFamilyName,
    required this.secondFamilyName,
    required this.firstPartner,
    required this.secondPartner,
    this.isOpen = true,
  });

  final String firstFamilyName;
  final String secondFamilyName;
  final ConnectionPartnerStatus firstPartner;
  final ConnectionPartnerStatus secondPartner;
  final bool isOpen;

  bool get otherPartnerNeedsAdmin =>
      (!firstPartner.isViewer && !firstPartner.hasAccount) ||
      (!secondPartner.isViewer && !secondPartner.hasAccount);
}

/// One family group the viewer belongs to on Screen 9.
class FamilyChoice {
  const FamilyChoice({
    required this.id,
    required this.name,
    required this.memberCount,
  });

  final String id;
  final String name;
  final int memberCount;
}

/// Choice returned by Screen 9 when the viewer picks where to share a post.
class FamilySwitcherSelection {
  FamilySwitcherSelection({
    required List<String> familyIds,
    this.shareWithAll = false,
  }) : familyIds = List.unmodifiable(familyIds);

  final List<String> familyIds;
  final bool shareWithAll;
}

/// One side of a possible-duplicate comparison on Screen 10.
///
/// Every field is nullable so hidden details are never exposed to a viewer who
/// may not see them. A null or blank [name] is displayed as "someone in the
/// other family".
class DuplicateCandidateSide {
  const DuplicateCandidateSide({
    this.name,
    this.familyName,
    this.birthYear,
    this.fatherName,
    this.place,
  });

  final String? name;
  final String? familyName;
  final String? birthYear;
  final String? fatherName;
  final String? place;
}

/// Pair of records compared on Screen 10.
class PossibleDuplicateInfo {
  PossibleDuplicateInfo({
    required this.first,
    required this.second,
    List<String> reasons = const [],
  }) : reasons = List.unmodifiable(reasons);

  final DuplicateCandidateSide first;
  final DuplicateCandidateSide second;
  final List<String> reasons;
}

/// One step in a step-by-step relation path on Screens 16 and 17.
///
/// A null or blank [name] is shown as "Name not known".
class RelationPathStep {
  const RelationPathStep({
    this.name,
    this.relationLabel,
    this.isViewer = false,
    this.isInTree = false,
    this.isTarget = false,
    this.fillInLater = false,
  });

  final String? name;
  final String? relationLabel;
  final bool isViewer;
  final bool isInTree;
  final bool isTarget;
  final bool fillInLater;
}

/// Path state displayed on Screen 16.
class HowRelatedPathInfo {
  HowRelatedPathInfo({
    this.targetName,
    List<RelationPathStep> steps = const [],
    this.currentStep = 1,
    this.totalSteps = 1,
    this.warningMessage,
  }) : steps = List.unmodifiable(steps);

  final String? targetName;
  final List<RelationPathStep> steps;
  final int currentStep;
  final int totalSteps;
  final String? warningMessage;

  int get existingCount => steps.where((step) => step.isInTree).length;

  int get toAddCount => steps.where((step) => !step.isInTree).length;
}

/// Details shown on Screen 17 when a closer relative confirms a distant one.
class SecondYesInfo {
  SecondYesInfo({
    required this.personName,
    required this.inviterName,
    this.fatherName,
    this.place,
    this.familyName,
    List<RelationPathStep> pathSteps = const [],
    this.isViaQr = true,
    this.isExpired = false,
    this.alreadyAnswered = false,
    this.alone = false,
  }) : pathSteps = List.unmodifiable(pathSteps);

  /// Nobody else can confirm: this viewer's yes is enough.
  final bool alone;
  final String personName;
  final String inviterName;
  final String? fatherName;
  final String? place;
  final String? familyName;
  final List<RelationPathStep> pathSteps;
  final bool isViaQr;
  final bool isExpired;
  final bool alreadyAnswered;
}

/// Role label for a counterpart in an unplaced member chat thread.
enum UnplacedChatRole {
  inviter,
  familyAdmin,
}

/// One separate chat thread displayed on Screen 18 (one per writer).
class PlaceNotKnownChatThread {
  const PlaceNotKnownChatThread({
    required this.otherUserId,
    this.threadKey,
    required this.role,
    this.displayName,
    this.lastMessageText,
    this.blocked = false,
    this.blockedByMe = false,
    this.canWrite = true,
  });

  final String otherUserId;
  final String? threadKey;
  final UnplacedChatRole role;
  final String? displayName;
  final String? lastMessageText;
  final bool blocked;
  final bool blockedByMe;
  final bool canWrite;
}

/// Details shown on Screen 18 for a member without a tree place yet.
class PlaceNotKnownInfo {
  const PlaceNotKnownInfo({
    required this.viewerName,
    required this.familyName,
    this.inviterName,
    this.inviterAvailable = true,
    this.inviteCount = 0,
  });

  final String viewerName;
  final String familyName;
  final String? inviterName;
  final bool inviterAvailable;
  final int inviteCount;
}

/// Status of a member shown in the admin queue on Screen 19.
enum WaitingMemberStatus {
  needsPlace,
  mitOrFriend,
}

/// One member row shown on Screen 19.
class WaitingMemberInfo {
  const WaitingMemberInfo({
    required this.id,
    required this.name,
    this.invitedByName,
    this.daysAgo,
    this.status = WaitingMemberStatus.needsPlace,
  });

  final String id;
  final String name;
  final String? invitedByName;
  final int? daysAgo;
  final WaitingMemberStatus status;
}
