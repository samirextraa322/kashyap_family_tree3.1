import 'person.dart';

class TreeNode {
  final String id;
  final String nameNepali;
  final String? nameEnglish;
  final Gender gender;
  final LivingStatus livingStatus;
  final int? generation;
  final bool isClaimed;
  final String? avatarUrl;

  /// Set only when this account may see a photo of the person.
  final String? photoVersion;
  final List<TreeNode> spouses;
  final List<TreeNode> children;
  final List<TreeNode> ancestors;
  final bool hasMoreAncestors;
  final bool hasMoreDescendants;

  /// People this account may see who are not in this answer; null from an older server.
  final int? hiddenChildren;
  final int? hiddenAncestors;

  /// Someone further away in the family: a name and a generation, no page.
  final bool nameOnly;

  /// Optional real branch metadata when sent by the server. Null today; the
  /// tree never invents branches when these are absent.
  final String? branchId;
  final String? branchName;
  final String? branchNameEnglish;

  TreeNode({
    required this.id,
    required this.nameNepali,
    this.nameEnglish,
    required this.gender,
    required this.livingStatus,
    this.generation,
    this.isClaimed = false,
    this.avatarUrl,
    this.photoVersion,
    this.spouses = const [],
    this.children = const [],
    this.ancestors = const [],
    this.hasMoreAncestors = false,
    this.hasMoreDescendants = false,
    this.hiddenChildren,
    this.hiddenAncestors,
    this.nameOnly = false,
    this.branchId,
    this.branchName,
    this.branchNameEnglish,
  });

  String get fullNameNepali => nameNepali;
  String? get fullNameEnglish => nameEnglish;

  /// Real branch display name in the chosen language, or null when absent.
  String? branchDisplayName(bool nepali) {
    final en = branchNameEnglish?.trim() ?? '';
    final ne = branchName?.trim() ?? '';
    final chosen = nepali || en.isEmpty ? ne : en;
    return chosen.isEmpty ? null : chosen;
  }

  factory TreeNode.fromJson(Map<String, dynamic> json) {
    var spousesList = (json['spouses'] as List? ?? [])
        .map((s) => TreeNode.fromJson(s as Map<String, dynamic>))
        .toList();
    var childrenList = (json['children'] as List? ?? [])
        .map((c) => TreeNode.fromJson(c as Map<String, dynamic>))
        .toList();
    var ancestorsList = (json['ancestors'] as List? ?? [])
        .map((a) => TreeNode.fromJson(a as Map<String, dynamic>))
        .toList();

    return TreeNode(
      id: json['id'] ?? '',
      nameNepali: json['nameNepali'] ?? json['fullNameNepali'] ?? '',
      nameEnglish: json['nameEnglish'] ?? json['fullNameEnglish'],
      gender: parseGender(json['gender']),
      livingStatus: parseLivingStatus(json['livingStatus']),
      generation: json['generation'],
      isClaimed: json['isClaimed'] == true,
      avatarUrl: json['avatarUrl'],
      photoVersion: json['photoVersion'],
      spouses: spousesList,
      children: childrenList,
      ancestors: ancestorsList,
      hasMoreAncestors: json['hasMoreAncestors'] == true,
      hasMoreDescendants: json['hasMoreDescendants'] == true,
      hiddenChildren: json['hiddenChildren'],
      hiddenAncestors: json['hiddenAncestors'],
      nameOnly: json['nameOnly'] == true,
      branchId: json['branchId'] is String ? json['branchId'] as String : null,
      branchName: (json['branchName'] ?? json['branchNameNepali']) is String
          ? (json['branchName'] ?? json['branchNameNepali']) as String
          : null,
      branchNameEnglish: json['branchNameEnglish'] is String
          ? json['branchNameEnglish'] as String
          : null,
    );
  }
}
