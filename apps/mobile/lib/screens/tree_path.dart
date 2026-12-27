import 'dart:collection';

import '../models/person.dart';
import '../models/tree_node.dart';
import 'kinship_path_sheet.dart' show kinshipStepLabel;

/// A confirmed step-by-step path between two people inside the loaded tree.
/// Never walks through unconfirmed (waiting) additions and never guesses a
/// kinship term beyond the app's approved neutral words.
class LocalTreePath {
  const LocalTreePath({
    required this.personIds,
    required this.steps,
    required this.nodes,
  });

  /// Ordered person IDs from start (`fromId`) to end (`toId`).
  final List<String> personIds;

  /// One step label key per edge: `'parent'`, `'child'`, or `'spouse'`.
  /// Length is `personIds.length - 1`.
  final List<String> steps;

  /// Corresponding [TreeNode] objects for display names and recorded genders.
  final List<TreeNode> nodes;

  Set<String> get idSet => personIds.toSet();

  /// True when the undirected edge `(a, b)` lies directly on this path.
  bool containsEdge(String a, String b) {
    for (var i = 0; i < personIds.length - 1; i++) {
      final u = personIds[i];
      final v = personIds[i + 1];
      if ((u == a && v == b) || (u == b && v == a)) return true;
    }
    return false;
  }

  /// Plain step-by-step description in one language using the app's existing
  /// neutral relation words (`kinshipStepLabel`).
  String describe({
    required bool nepali,
    required String Function(TreeNode node) nameOf,
  }) {
    if (nodes.isEmpty) return '';
    if (nodes.length == 1) {
      return nepali ? 'तपाईं' : 'You';
    }
    final parts = <String>[nepali ? 'तपाईं' : 'You'];
    for (var i = 0; i < steps.length; i++) {
      final next = nodes[i + 1];
      final label = kinshipStepLabel(
        steps[i],
        nepali: nepali,
        gender: next.gender == Gender.other ? null : next.gender,
      );
      parts.add('$label (${nameOf(next)})');
    }
    return parts.join(' → ');
  }
}

/// Finds the shortest confirmed path between [fromId] and [toId] inside the
/// loaded [TreeNode] graph using BFS. Returns null when either person is not
/// in the loaded tree or no confirmed path connects them.
LocalTreePath? findTreePath(TreeNode root, String fromId, String toId) {
  final byId = <String, TreeNode>{};
  final adj = <String, List<(String, String)>>{};

  void addEdge(String a, String b, String kindAB, String kindBA) {
    adj.putIfAbsent(a, () => []).add((b, kindAB));
    adj.putIfAbsent(b, () => []).add((a, kindBA));
  }

  void walk(TreeNode node) {
    if (!byId.containsKey(node.id)) {
      byId[node.id] = node;
    }
    for (final spouse in node.spouses) {
      addEdge(node.id, spouse.id, 'spouse', 'spouse');
      walk(spouse);
    }
    for (final parent in node.ancestors) {
      addEdge(node.id, parent.id, 'parent', 'child');
      walk(parent);
    }
    for (final child in node.children) {
      addEdge(node.id, child.id, 'child', 'parent');
      walk(child);
    }
  }

  walk(root);
  if (!byId.containsKey(fromId) || !byId.containsKey(toId)) return null;
  if (fromId == toId) {
    return LocalTreePath(
      personIds: [fromId],
      steps: const [],
      nodes: [byId[fromId]!],
    );
  }

  final visited = <String>{fromId};
  final prev = <String, (String, String)>{};
  final queue = Queue<String>()..add(fromId);
  var found = false;

  while (queue.isNotEmpty && !found) {
    final current = queue.removeFirst();
    final neighbors = adj[current];
    if (neighbors == null) continue;
    for (final (next, kind) in neighbors) {
      if (!visited.add(next)) continue;
      prev[next] = (current, kind);
      if (next == toId) {
        found = true;
        break;
      }
      queue.add(next);
    }
  }

  if (!found) return null;

  final ids = <String>[];
  final steps = <String>[];
  var cursor = toId;
  while (true) {
    ids.add(cursor);
    final edge = prev[cursor];
    if (edge == null) break;
    steps.add(edge.$2);
    cursor = edge.$1;
  }
  final orderedIds = ids.reversed.toList(growable: false);
  final orderedSteps = steps.reversed.toList(growable: false);
  return LocalTreePath(
    personIds: orderedIds,
    steps: orderedSteps,
    nodes: [for (final id in orderedIds) byId[id]!],
  );
}
