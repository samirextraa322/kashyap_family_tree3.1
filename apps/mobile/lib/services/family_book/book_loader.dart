import '../../models/tree_node.dart';
import '../genealogy_api_service.dart';
import 'book_graph.dart';

/// Someone the book can start from.
class BookStart {
  const BookStart(
      {required this.id,
      required this.nameNe,
      required this.nameEn,
      required this.stepsUp});

  final String id, nameNe, nameEn;

  /// Parent steps above the person the tree was showing; 0 is that person.
  final int stepsUp;
}

/// The member stopped the work, or left the page.
class BookCancelled implements Exception {
  const BookCancelled();
}

/// Reads a whole lineage through the tree the app already has. Nothing else is
/// asked of the server, so the book holds only what the tree would show.
class BookLoader {
  BookLoader(this.api,
      {this.maxPeople = 600,
      this.maxRequests = 60,
      this.pause = const Duration(milliseconds: 250),
      this.busyWait = const Duration(seconds: 20),
      this.cancelled});

  final GenealogyApiService api;
  final int maxPeople, maxRequests;
  final Duration pause, busyWait;
  final bool Function()? cancelled;

  /// The server allows ten generations per question; smaller ones are tried when
  /// the family is too large for one answer.
  static const _depths = [10, 5, 3, 2, 1];
  static const _upHops = 3;

  int _requests = 0;
  int _depthIndex = 0;

  void _check() {
    if (cancelled?.call() ?? false) throw const BookCancelled();
  }

  Future<TreeNode> _ask(String id, {required int up, required int down}) async {
    for (var attempt = 0;; attempt++) {
      _check();
      if (_requests > 0) await Future<void>.delayed(pause);
      _check();
      _requests++;
      try {
        final node = await api.getTree(id, ancestors: up, descendants: down);
        _check();
        return node;
      } on TreeLoadFailed catch (error) {
        if (error.status != 429 || attempt > 0) rethrow;
        await Future<void>.delayed(busyWait);
      }
    }
  }

  /// The known ancestors of [focusId], the top of the line first. Fathers come
  /// before others at the same height, as a vanshawali follows that line; the
  /// member can choose another start.
  Future<List<BookStart>> starts(String focusId) async {
    final found = <String, BookStart>{};
    final male = <String, bool>{};
    var frontier = <(String, int)>[(focusId, 0)];
    for (var hop = 0; hop < _upHops && frontier.isNotEmpty; hop++) {
      final next = <(String, int)>[];
      for (final (id, base) in frontier.take(4)) {
        if (_requests >= maxRequests ~/ 2) break;
        final root = await _ask(id, up: 10, down: 0);
        final queue = <(TreeNode, int, bool)>[(root, base, true)];
        for (var i = 0; i < queue.length; i++) {
          final (node, steps, paternal) = queue[i];
          if (!found.containsKey(node.id)) {
            found[node.id] = BookStart(
                id: node.id,
                nameNe: node.nameNepali,
                nameEn: node.nameEnglish ?? '',
                stepsUp: steps);
            male[node.id] = paternal;
          }
          if (node.hasMoreAncestors && node.ancestors.isEmpty && steps > base) {
            next.add((node.id, steps));
          }
          for (final parent in node.ancestors) {
            queue.add((
              parent,
              steps + 1,
              paternal && parent.gender.name == 'male'
            ));
          }
        }
      }
      frontier = next;
    }
    final list = found.values.toList();
    final order = {for (var i = 0; i < list.length; i++) list[i].id: i};
    list.sort((a, b) {
      final height = b.stepsUp.compareTo(a.stepsUp);
      if (height != 0) return height;
      final line = (male[b.id]! ? 1 : 0) - (male[a.id]! ? 1 : 0);
      return line != 0 ? line : order[a.id]!.compareTo(order[b.id]!);
    });
    return list;
  }

  /// Everyone below [rootId], with their spouses.
  Future<BookGraph> load(String rootId, {void Function(int)? onProgress}) async {
    final graph = BookGraph(rootId: rootId, maxPeople: maxPeople);
    final asked = <String>{};
    // People whose own family is still to be asked for.
    final waiting = <String>[rootId];
    final edgeOnly = <String>[];
    var first = true;
    while (waiting.isNotEmpty || edgeOnly.isNotEmpty) {
      final id =
          waiting.isNotEmpty ? waiting.removeAt(0) : edgeOnly.removeAt(0);
      if (!asked.add(id)) continue;
      if (_requests >= maxRequests || graph.people.length >= maxPeople) {
        graph.truncated = true;
        break;
      }
      TreeNode? node;
      var depth = 0;
      while (node == null) {
        depth = _depths[_depthIndex];
        try {
          node = await _ask(id, up: 0, down: depth);
        } on TreeLoadFailed catch (error) {
          // 400: more people than one answer may hold.
          if (error.status == 400 && _depthIndex < _depths.length - 1) {
            _depthIndex++;
          } else if (!first && (error.status == 403 || error.status == 404)) {
            break;
          } else {
            rethrow;
          }
        }
      }
      if (node == null) continue;
      if (first) graph.rootId = node.id;
      first = false;
      graph.merge(node);
      // Those at the edge of this answer have neither children nor spouses in it.
      final queue = <(TreeNode, int)>[(node, 0)];
      for (var i = 0; i < queue.length; i++) {
        final (current, level) = queue[i];
        for (final child in current.children) {
          queue.add((child, level + 1));
        }
        if (asked.contains(current.id)) continue;
        // A big family is folded in the middle of an answer, not only at its edge.
        if (current.hasMoreDescendants) {
          waiting.add(current.id);
        } else if (level >= depth && current.spouses.isEmpty) {
          edgeOnly.add(current.id);
        }
      }
      onProgress?.call(graph.people.length);
    }
    for (final id in waiting) {
      final person = graph.people[id];
      if (person != null && !asked.contains(id)) person.moreNotLoaded = true;
    }
    if (waiting.any((id) => !asked.contains(id))) graph.truncated = true;
    return graph;
  }
}
