import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'tree_layout.dart';

/// Spatial grid index for O(visible) viewport culling and O(1) hit-testing.
/// Cell size matches the canvas demo (320 px in world space).
class TreeSpatialGrid {
  TreeSpatialGrid({
    required this.nodeIds,
    required this.nodeRects,
    required this.lines,
    required this.chipIds,
    required this.chipRects,
    this.cellSize = defaultCellSize,
  })  : _nodeSeen = Int32List(nodeIds.length),
        _lineSeen = Int32List(lines.length),
        _chipSeen = Int32List(chipIds.length) {
    for (var i = 0; i < nodeRects.length; i++) {
      _insertRect(_nodeCells, nodeRects[i], i);
    }
    for (var i = 0; i < lines.length; i++) {
      final pts = lines[i].points;
      if (pts.isEmpty) continue;
      var minX = pts.first.dx;
      var maxX = minX;
      var minY = pts.first.dy;
      var maxY = minY;
      for (var p = 1; p < pts.length; p++) {
        final pt = pts[p];
        if (pt.dx < minX) minX = pt.dx;
        if (pt.dx > maxX) maxX = pt.dx;
        if (pt.dy < minY) minY = pt.dy;
        if (pt.dy > maxY) maxY = pt.dy;
      }
      _insertRect(
        _lineCells,
        Rect.fromLTRB(minX - 6, minY - 6, maxX + 6, maxY + 6),
        i,
      );
    }
    for (var i = 0; i < chipRects.length; i++) {
      _insertRect(_chipCells, chipRects[i].inflate(8), i);
    }
  }

  static const double defaultCellSize = 320.0;

  final double cellSize;
  final List<String> nodeIds;
  final List<Rect> nodeRects;
  final List<TreeLine> lines;
  final List<String> chipIds;
  final List<Rect> chipRects;

  final Map<int, List<int>> _nodeCells = {};
  final Map<int, List<int>> _lineCells = {};
  final Map<int, List<int>> _chipCells = {};

  final Int32List _nodeSeen;
  final Int32List _lineSeen;
  final Int32List _chipSeen;
  int _epoch = 0;

  /// Builds a spatial grid from a [TreePlan] and optional chip rects.
  factory TreeSpatialGrid.fromPlan(
    TreePlan plan, {
    Map<String, Rect> chips = const {},
    double cellSize = defaultCellSize,
  }) {
    final nodeIds = <String>[];
    final nodeRects = <Rect>[];
    for (final entry in plan.cards.entries) {
      nodeIds.add(entry.key);
      nodeRects.add(entry.value);
    }
    final chipIds = <String>[];
    final chipRects = <Rect>[];
    for (final entry in chips.entries) {
      chipIds.add(entry.key);
      chipRects.add(entry.value);
    }
    return TreeSpatialGrid(
      nodeIds: nodeIds,
      nodeRects: nodeRects,
      lines: plan.lines,
      chipIds: chipIds,
      chipRects: chipRects,
      cellSize: cellSize,
    );
  }

  /// Packs integer grid coordinates `(gx, gy)` into a single 64-bit map key
  /// without allocating a String on every query.
  static int _pack(int gx, int gy) =>
      ((gx & 0xFFFFFFFF) << 32) | (gy & 0xFFFFFFFF);

  int _cellCoord(double value) => (value / cellSize).floor();

  void _insertRect(Map<int, List<int>> map, Rect rect, int index) {
    final gx0 = _cellCoord(rect.left);
    final gx1 = _cellCoord(rect.right);
    final gy0 = _cellCoord(rect.top);
    final gy1 = _cellCoord(rect.bottom);
    for (var gx = gx0; gx <= gx1; gx++) {
      for (var gy = gy0; gy <= gy1; gy++) {
        map.putIfAbsent(_pack(gx, gy), () => <int>[]).add(index);
      }
    }
  }

  int _nextEpoch() {
    _epoch++;
    if (_epoch >= 0x3FFFFFFF) {
      _nodeSeen.fillRange(0, _nodeSeen.length, 0);
      _lineSeen.fillRange(0, _lineSeen.length, 0);
      _chipSeen.fillRange(0, _chipSeen.length, 0);
      _epoch = 1;
    }
    return _epoch;
  }

  /// Returns indices of nodes whose rect intersects [worldViewport].
  List<int> queryNodes(Rect worldViewport) {
    final result = <int>[];
    final epoch = _nextEpoch();
    final gx0 = _cellCoord(worldViewport.left);
    final gx1 = _cellCoord(worldViewport.right);
    final gy0 = _cellCoord(worldViewport.top);
    final gy1 = _cellCoord(worldViewport.bottom);
    for (var gx = gx0; gx <= gx1; gx++) {
      for (var gy = gy0; gy <= gy1; gy++) {
        final bucket = _nodeCells[_pack(gx, gy)];
        if (bucket == null) continue;
        for (var i = 0; i < bucket.length; i++) {
          final idx = bucket[i];
          if (_nodeSeen[idx] == epoch) continue;
          _nodeSeen[idx] = epoch;
          if (nodeRects[idx].overlaps(worldViewport)) {
            result.add(idx);
          }
        }
      }
    }
    return result;
  }

  /// Returns indices of lines whose bounding box intersects [worldViewport].
  List<int> queryLines(Rect worldViewport) {
    final result = <int>[];
    final epoch = _nextEpoch();
    final gx0 = _cellCoord(worldViewport.left);
    final gx1 = _cellCoord(worldViewport.right);
    final gy0 = _cellCoord(worldViewport.top);
    final gy1 = _cellCoord(worldViewport.bottom);
    for (var gx = gx0; gx <= gx1; gx++) {
      for (var gy = gy0; gy <= gy1; gy++) {
        final bucket = _lineCells[_pack(gx, gy)];
        if (bucket == null) continue;
        for (var i = 0; i < bucket.length; i++) {
          final idx = bucket[i];
          if (_lineSeen[idx] == epoch) continue;
          _lineSeen[idx] = epoch;
          result.add(idx);
        }
      }
    }
    return result;
  }

  /// Returns indices of chips whose rect intersects [worldViewport].
  List<int> queryChips(Rect worldViewport) {
    final result = <int>[];
    final epoch = _nextEpoch();
    final gx0 = _cellCoord(worldViewport.left);
    final gx1 = _cellCoord(worldViewport.right);
    final gy0 = _cellCoord(worldViewport.top);
    final gy1 = _cellCoord(worldViewport.bottom);
    for (var gx = gx0; gx <= gx1; gx++) {
      for (var gy = gy0; gy <= gy1; gy++) {
        final bucket = _chipCells[_pack(gx, gy)];
        if (bucket == null) continue;
        for (var i = 0; i < bucket.length; i++) {
          final idx = bucket[i];
          if (_chipSeen[idx] == epoch) continue;
          _chipSeen[idx] = epoch;
          if (chipRects[idx].overlaps(worldViewport)) {
            result.add(idx);
          }
        }
      }
    }
    return result;
  }

  /// Hit-tests chips first (with generous >= 48 screen-px touch target padding),
  /// then nodes. Returns `null` if nothing is hit.
  TreeHit? hitTest(Offset worldPos, {double scale = 1.0}) {
    final safeScale = math.max(0.05, scale);
    final minTouchWorld = 48.0 / safeScale;

    // 1. Chips first (using expanded touch target so small chips stay easy to tap).
    final chipSearch = math.max(8.0, minTouchWorld / 2);
    final chipArea = Rect.fromCenter(
      center: worldPos,
      width: chipSearch * 2,
      height: chipSearch * 2,
    );
    final chipCandidates = queryChips(chipArea);
    String? bestChipId;
    var bestChipDist = double.infinity;
    for (var i = 0; i < chipCandidates.length; i++) {
      final idx = chipCandidates[i];
      final rect = chipRects[idx];
      final padX = math.max(4.0, (minTouchWorld - rect.width) / 2);
      final padY = math.max(4.0, (minTouchWorld - rect.height) / 2);
      final hitRect = Rect.fromLTRB(
        rect.left - padX,
        rect.top - padY,
        rect.right + padX,
        rect.bottom + padY,
      );
      if (hitRect.contains(worldPos)) {
        final dist = (rect.center - worldPos).distanceSquared;
        if (dist < bestChipDist) {
          bestChipDist = dist;
          bestChipId = chipIds[idx];
        }
      }
    }
    if (bestChipId != null) {
      return TreeHit(kind: TreeHitKind.chip, id: bestChipId);
    }

    // 2. Nodes (slight 4 px world pad for comfortable thumb taps).
    final nodeArea = Rect.fromCenter(
      center: worldPos,
      width: math.max(12.0, minTouchWorld * 0.6),
      height: math.max(12.0, minTouchWorld * 0.6),
    );
    final nodeCandidates = queryNodes(nodeArea);
    for (var i = nodeCandidates.length - 1; i >= 0; i--) {
      final idx = nodeCandidates[i];
      if (nodeRects[idx].inflate(4).contains(worldPos)) {
        return TreeHit(kind: TreeHitKind.node, id: nodeIds[idx]);
      }
    }

    return null;
  }
}

enum TreeHitKind { node, chip }

class TreeHit {
  const TreeHit({required this.kind, required this.id});

  final TreeHitKind kind;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is TreeHit && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}
