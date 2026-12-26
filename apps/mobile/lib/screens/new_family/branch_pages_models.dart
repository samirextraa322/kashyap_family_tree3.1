// Plain, immutable data models for the branch management and privacy screens
// (pages 11, 12, 13, 14, and 15).
//
// No server code, saving, network access, or sample data lives here.

import 'package:flutter/painting.dart';

/// The family's chosen word for a branch. Defaults to "शाखा" / "branch".
class BranchWord {
  const BranchWord({
    this.singularNe = 'शाखा',
    this.singularEn = 'branch',
    this.pluralNe,
    this.pluralEn,
  });

  final String singularNe;
  final String singularEn;
  final String? pluralNe;
  final String? pluralEn;

  String singular({required bool nepali}) {
    final raw = nepali ? singularNe : singularEn;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? (nepali ? 'शाखा' : 'branch') : trimmed;
  }

  String plural({required bool nepali}) {
    final custom = nepali ? pluralNe : pluralEn;
    final trimmed = custom?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    final s = singular(nepali: nepali);
    if (nepali) return '$sहरू';
    final lower = s.toLowerCase();
    if (lower.endsWith('s') ||
        lower.endsWith('ch') ||
        lower.endsWith('sh') ||
        lower.endsWith('x') ||
        lower.endsWith('z')) {
      return '${s}es';
    }
    return '${s}s';
  }

  String capitalized({required bool nepali}) {
    final s = singular(nepali: nepali);
    if (nepali || s.isEmpty) return s;
    return s[0].toUpperCase() + s.substring(1);
  }
}

/// One branch card displayed on Screen 11.
///
/// When [canViewDetails] is `false` (a private branch viewed by an outside
/// member), the UI never renders [personCount] or [adminNames].
class BranchSummary {
  BranchSummary({
    required this.id,
    required this.name,
    this.isPrivate = false,
    this.canViewDetails = true,
    this.firstAncestorName,
    this.firstAncestorPhoto,
    this.personCount,
    List<String> adminNames = const [],
  }) : adminNames = List.unmodifiable(adminNames);

  final String id;
  final String name;
  final bool isPrivate;
  final bool canViewDetails;
  final String? firstAncestorName;
  final ImageProvider? firstAncestorPhoto;
  final int? personCount;
  final List<String> adminNames;
}

/// Family branches overview displayed on Screen 11.
class BranchesListInfo {
  BranchesListInfo({
    required this.familyName,
    List<BranchSummary> branches = const [],
    this.totalPeopleCount,
    this.canCreateBranch = false,
  }) : branches = List.unmodifiable(branches);

  final String familyName;
  final List<BranchSummary> branches;

  /// Null when hidden from the viewer (for example when a private branch count
  /// must not be revealed).
  final int? totalPeopleCount;

  /// True only for someone allowed to create or split branches (family owner).
  final bool canCreateBranch;
}

/// One direct child shown in the descendant preview on Screen 12.
class DescendantPreviewChild {
  const DescendantPreviewChild({
    required this.id,
    required this.name,
    this.belowCount,
    this.photo,
  });

  final String id;
  final String name;
  final int? belowCount;
  final ImageProvider? photo;
}

/// Chosen ancestor and move preview counts on Screen 12.
class BranchAncestorInfo {
  BranchAncestorInfo({
    required this.id,
    required this.name,
    this.place,
    this.familyName,
    this.photo,
    List<DescendantPreviewChild> directChildren = const [],
    required this.totalPeopleToMove,
  }) : directChildren = List.unmodifiable(directChildren);

  final String id;
  final String name;
  final String? place;
  final String? familyName;
  final ImageProvider? photo;
  final List<DescendantPreviewChild> directChildren;
  final int totalPeopleToMove;
}

/// State shown on Screen 12 while creating a branch from an ancestor.
class NewBranchFromAncestorInfo {
  NewBranchFromAncestorInfo({
    this.chosenAncestor,
    this.suggestedBranchName,
    List<String> existingBranchNames = const [],
    this.overlapsPrivateBranch = false,
  }) : existingBranchNames = List.unmodifiable(existingBranchNames);

  final BranchAncestorInfo? chosenAncestor;
  final String? suggestedBranchName;
  final List<String> existingBranchNames;
  final bool overlapsPrivateBranch;
}

/// Confirmation state shown on Screen 13 after a person or group is moved.
///
/// [undoDeadline] must be passed by the caller (never guessed by the screen).
/// Once [isUndoExpired], [changedSinceMove], or `!canUndo`, the Undo button is
/// hidden and the page displays who can help.
class MoveDoneUndoInfo {
  MoveDoneUndoInfo({
    required this.branchName,
    required this.movedCount,
    this.movedPersonName,
    this.firstAncestorName,
    List<String> adminNames = const [],
    this.membersNotified = false,
    this.notificationWarning,
    this.isPrivateBranch = false,
    this.canUndo = false,
    this.isUndoExpired = false,
    this.changedSinceMove = false,
    this.hasBeenUndone = false,
    this.undoDeadline,
    this.helpContactLabel,
  }) : adminNames = List.unmodifiable(adminNames);

  final String branchName;
  final int movedCount;

  /// Non-null when a single named person was moved.
  final String? movedPersonName;
  final String? firstAncestorName;
  final List<String> adminNames;
  final bool membersNotified;
  final String? notificationWarning;
  final bool isPrivateBranch;
  final bool canUndo;
  final bool isUndoExpired;
  final bool changedSinceMove;
  final bool hasBeenUndone;

  /// Last day undo is possible, supplied by the caller.
  final DateTime? undoDeadline;

  /// Who can help once undo is no longer available.
  final String? helpContactLabel;

  bool get undoAvailable =>
      canUndo && !isUndoExpired && !changedSinceMove && !hasBeenUndone;
}

/// Privacy switch details shown on Screen 14.
///
/// Only a branch admin ([isBranchAdmin] == `true`) sees the switch or save
/// button.
class BranchPrivacyInfo {
  BranchPrivacyInfo({
    required this.branchName,
    required this.firstAncestorName,
    this.isPrivate = false,
    this.isBranchAdmin = false,
    List<String> adminNames = const [],
    this.hasConnectedHouseholds = false,
    this.changedToday = false,
  }) : adminNames = List.unmodifiable(adminNames);

  final String branchName;
  final String firstAncestorName;
  final bool isPrivate;
  final bool isBranchAdmin;
  final List<String> adminNames;
  final bool hasConnectedHouseholds;
  final bool changedToday;
}

/// One household link that stays visible across a private branch wall on
/// Screen 15.
class ConnectedHouseholdLink {
  const ConnectedHouseholdLink({
    required this.id,
    required this.firstPersonName,
    required this.secondPersonName,
    this.relationNote,
    this.photo,
  });

  final String id;
  final String firstPersonName;
  final String secondPersonName;
  final String? relationNote;
  final ImageProvider? photo;
}

/// Strictly limited outside view of a private branch on Screen 15.
///
/// This model intentionally carries no hidden member count, no admin names,
/// and no posts or events. Only [connectedHouseholds] supplied by the caller
/// appear below the first ancestor.
class PrivateBranchOutsideInfo {
  PrivateBranchOutsideInfo({
    required this.branchName,
    this.viewerBranchName,
    required this.firstAncestorName,
    this.firstAncestorPhoto,
    this.askContactLabel,
    List<ConnectedHouseholdLink> connectedHouseholds = const [],
    this.isActive = true,
    this.justBecamePrivate = false,
  }) : connectedHouseholds = List.unmodifiable(connectedHouseholds);

  final String branchName;
  final String? viewerBranchName;
  final String firstAncestorName;
  final ImageProvider? firstAncestorPhoto;

  /// Neutral label describing who to ask for access or details.
  final String? askContactLabel;
  final List<ConnectedHouseholdLink> connectedHouseholds;
  final bool isActive;
  final bool justBecamePrivate;
}
