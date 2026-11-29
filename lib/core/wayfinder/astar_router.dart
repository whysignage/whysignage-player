import 'dart:math' as math;

import 'wayfinder_models.dart';

class WayfinderRouteException implements Exception {
  final String message;
  const WayfinderRouteException(this.message);

  @override
  String toString() => 'WayfinderRouteException: $message';
}

class _AdjEdge {
  final String toNodeId;
  final double distanceM;
  final String kind;
  const _AdjEdge(this.toNodeId, this.distanceM, this.kind);
}

/// Pure-Dart multi-floor A* pathfinder mirroring whysignage-core/pkg/wayfinder.
class WayfinderRouter {
  static WayfinderRouteResult findRoute(
    WayfinderBuilding b, {
    required String fromNodeId,
    String? toNodeId,
    String? toPoiId,
    bool accessibleOnly = false,
    String? locale,
  }) {
    final loc = (locale ?? b.defaultLocale).toLowerCase();
    final nodesById = {for (final n in b.nodes) n.id: n};
    final floorLevel = {for (final f in b.floors) f.id: f.level};
    final floorLabel = {for (final f in b.floors) f.id: f.label};

    var destNodeId = toNodeId?.trim() ?? '';
    if (destNodeId.isEmpty && toPoiId != null && toPoiId.isNotEmpty) {
      for (final p in b.pois) {
        if (p.id == toPoiId) {
          destNodeId = p.nodeId;
          break;
        }
      }
    }

    final fromNode = nodesById[fromNodeId];
    final toNode = nodesById[destNodeId];
    if (fromNode == null || toNode == null) {
      throw const WayfinderRouteException('Invalid route endpoint');
    }
    if (accessibleOnly && (!fromNode.accessible || !toNode.accessible)) {
      throw const WayfinderRouteException('Endpoint is not accessible');
    }

    if (fromNode.id == toNode.id) {
      return WayfinderRouteResult(
        buildingId: b.id,
        fromNodeId: fromNode.id,
        toNodeId: toNode.id,
        accessibleOnly: accessibleOnly,
        locale: loc,
        nodeIds: [fromNode.id],
        steps: const [],
        floorsTraversed: [fromNode.floorId],
        totalDistanceM: 0,
        estimatedWalkSec: 0,
      );
    }

    final adj = <String, List<_AdjEdge>>{};
    for (final e in b.edges) {
      if (accessibleOnly && !e.accessible) continue;
      final fn = nodesById[e.fromNodeId];
      final tn = nodesById[e.toNodeId];
      if (fn == null || tn == null) continue;
      if (accessibleOnly && (!fn.accessible || !tn.accessible)) continue;
      final kind = e.kind.isEmpty ? 'walk' : e.kind;
      if (accessibleOnly &&
          (kind == 'stairs' || fn.kind == 'stairs' || tn.kind == 'stairs')) {
        continue;
      }
      adj.putIfAbsent(e.fromNodeId, () => []).add(_AdjEdge(e.toNodeId, e.distanceM, kind));
      if (e.bidirectional) {
        adj.putIfAbsent(e.toNodeId, () => []).add(_AdjEdge(e.fromNodeId, e.distanceM, kind));
      }
    }

    double heuristic(WayfinderNode a, WayfinderNode c) {
      final dx = a.x - c.x;
      final dy = a.y - c.y;
      final dFloor = ((floorLevel[a.floorId] ?? 0) - (floorLevel[c.floorId] ?? 0)).abs();
      return math.sqrt(dx * dx + dy * dy) + dFloor * 5.0;
    }

    final gScore = <String, double>{fromNode.id: 0};
    final fScore = <String, double>{fromNode.id: heuristic(fromNode, toNode)};
    final cameFrom = <String, String>{};
    final cameVia = <String, _AdjEdge>{};
    final open = <String>{fromNode.id};
    final closed = <String>{};

    var found = false;
    while (open.isNotEmpty) {
      String current = open.first;
      var bestF = fScore[current] ?? double.infinity;
      for (final candidate in open) {
        final f = fScore[candidate] ?? double.infinity;
        if (f < bestF) {
          bestF = f;
          current = candidate;
        }
      }

      if (current == toNode.id) {
        found = true;
        break;
      }

      open.remove(current);
      closed.add(current);

      final curG = gScore[current] ?? double.infinity;
      for (final edge in adj[current] ?? const <_AdjEdge>[]) {
        if (closed.contains(edge.toNodeId)) continue;
        final tentative = curG + edge.distanceM;
        final prevG = gScore[edge.toNodeId];
        if (prevG == null || tentative < prevG) {
          cameFrom[edge.toNodeId] = current;
          cameVia[edge.toNodeId] = edge;
          gScore[edge.toNodeId] = tentative;
          fScore[edge.toNodeId] = tentative + heuristic(nodesById[edge.toNodeId]!, toNode);
          open.add(edge.toNodeId);
        }
      }
    }

    if (!found) {
      throw const WayfinderRouteException('No route found');
    }

    final rev = <String>[];
    String? cursor = toNode.id;
    while (cursor != null) {
      rev.add(cursor);
      if (cursor == fromNode.id) break;
      cursor = cameFrom[cursor];
    }
    final nodeIds = rev.reversed.toList();

    final steps = <WayfinderRouteStep>[];
    final floorsTraversed = <String>[fromNode.floorId];
    var totalDist = 0.0;

    for (var i = 0; i + 1 < nodeIds.length; i++) {
      final u = nodesById[nodeIds[i]]!;
      final v = nodesById[nodeIds[i + 1]]!;
      final edge = cameVia[v.id]!;
      totalDist += edge.distanceM;
      if (!floorsTraversed.contains(v.floorId)) {
        floorsTraversed.add(v.floorId);
      }
      steps.add(WayfinderRouteStep(
        fromNodeId: u.id,
        toNodeId: v.id,
        floorId: u.floorId,
        toFloorId: v.floorId,
        kind: edge.kind,
        distanceM: (edge.distanceM * 10).round() / 10.0,
        instruction: _formatInstruction(loc, u, v, edge, floorLabel),
      ));
    }

    totalDist = (totalDist * 10).round() / 10.0;
    final walkSec = (totalDist / 1.2).ceil();

    return WayfinderRouteResult(
      buildingId: b.id,
      fromNodeId: fromNode.id,
      toNodeId: toNode.id,
      accessibleOnly: accessibleOnly,
      locale: loc,
      nodeIds: nodeIds,
      steps: steps,
      floorsTraversed: floorsTraversed,
      totalDistanceM: totalDist,
      estimatedWalkSec: walkSec,
    );
  }

  static String _formatInstruction(
    String locale,
    WayfinderNode from,
    WayfinderNode to,
    _AdjEdge edge,
    Map<String, String> floorLabel,
  ) {
    final targetName = (to.label != null && to.label!.isNotEmpty) ? to.label! : to.id;
    final toFloor = floorLabel[to.floorId] ?? to.floorId;
    final loc = locale.trim().replaceAll('_', '-').toLowerCase();
    if (loc.startsWith('en')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'Take elevator to $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        return 'Take ${edge.kind} to $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
      }
      return 'Proceed ${edge.distanceM.toStringAsFixed(1)}m to $targetName';
    }
    if (loc.startsWith('es')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'Toma el ascensor hasta $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        if (edge.kind == 'stairs') {
          return 'Sube o baja por las escaleras hasta $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        return 'Dirígete a $toFloor por ${edge.kind} (${edge.distanceM.toStringAsFixed(0)}m)';
      }
      return 'Avanza ${edge.distanceM.toStringAsFixed(1)}m hacia $targetName';
    }
    if (loc.startsWith('fr')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return "Prenez l'ascenseur jusqu'à $toFloor (${edge.distanceM.toStringAsFixed(0)}m)";
        }
        if (edge.kind == 'stairs') {
          return "Prenez les escaliers jusqu'à $toFloor (${edge.distanceM.toStringAsFixed(0)}m)";
        }
        return 'Rejoignez $toFloor via ${edge.kind} (${edge.distanceM.toStringAsFixed(0)}m)';
      }
      return 'Continuez sur ${edge.distanceM.toStringAsFixed(1)}m vers $targetName';
    }
    if (loc.startsWith('de')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'Nehmen Sie den Aufzug nach $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        if (edge.kind == 'stairs') {
          return 'Nehmen Sie die Treppe nach $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        return 'Wechseln Sie nach $toFloor über ${edge.kind} (${edge.distanceM.toStringAsFixed(0)}m)';
      }
      return 'Gehen Sie ${edge.distanceM.toStringAsFixed(1)}m weiter bis $targetName';
    }
    if (loc == 'pt-br') {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'Pegue o elevador até $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        if (edge.kind == 'stairs') {
          return 'Pegue as escadas até $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        return 'Siga até $toFloor por ${edge.kind} (${edge.distanceM.toStringAsFixed(0)}m)';
      }
      return 'Siga ${edge.distanceM.toStringAsFixed(1)}m até $targetName';
    }
    if (loc.startsWith('pt')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'Apanhe o elevador até $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        if (edge.kind == 'stairs') {
          return 'Suba ou desça pelas escadas até $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        return 'Aceda a $toFloor através de ${edge.kind} (${edge.distanceM.toStringAsFixed(0)}m)';
      }
      return 'Prossiga ${edge.distanceM.toStringAsFixed(1)}m até $targetName';
    }
    if (loc.startsWith('pl')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'Wjedź windą na $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        if (edge.kind == 'stairs') {
          return 'Wejdź po schodach na $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
        }
        return 'Przejdź na $toFloor przez ${edge.kind} (${edge.distanceM.toStringAsFixed(0)}m)';
      }
      return 'Idź ${edge.distanceM.toStringAsFixed(1)}m w kierunku $targetName';
    }
    if (loc.startsWith('ru')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'Поднимитесь на лифте на $toFloor (${edge.distanceM.toStringAsFixed(0)}м)';
        }
        if (edge.kind == 'stairs') {
          return 'Пройдите по лестнице на $toFloor (${edge.distanceM.toStringAsFixed(0)}м)';
        }
        return 'Перейдите на $toFloor (${edge.kind}, ${edge.distanceM.toStringAsFixed(0)}м)';
      }
      return 'Пройдите ${edge.distanceM.toStringAsFixed(1)}м до $targetName';
    }
    if (loc.startsWith('zh')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return '乘电梯前往 $toFloor（${edge.distanceM.toStringAsFixed(0)}米）';
        }
        if (edge.kind == 'stairs') {
          return '走楼梯前往 $toFloor（${edge.distanceM.toStringAsFixed(0)}米）';
        }
        return '通过 ${edge.kind} 前往 $toFloor（${edge.distanceM.toStringAsFixed(0)}米）';
      }
      return '直行 ${edge.distanceM.toStringAsFixed(1)}米 至 $targetName';
    }
    if (loc.startsWith('hi')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return '$toFloor तक लिफ्ट लें (${edge.distanceM.toStringAsFixed(0)}मी)';
        }
        if (edge.kind == 'stairs') {
          return '$toFloor तक सीढ़ियों से जाएँ (${edge.distanceM.toStringAsFixed(0)}मी)';
        }
        return '$toFloor पर ${edge.kind} से जाएँ (${edge.distanceM.toStringAsFixed(0)}मी)';
      }
      return '$targetName की ओर ${edge.distanceM.toStringAsFixed(1)}मी आगे बढ़ें';
    }
    if (loc.startsWith('ja')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'エレベーターで $toFloor へ移動（${edge.distanceM.toStringAsFixed(0)}m）';
        }
        if (edge.kind == 'stairs') {
          return '階段で $toFloor へ移動（${edge.distanceM.toStringAsFixed(0)}m）';
        }
        return '${edge.kind} で $toFloor へ移動（${edge.distanceM.toStringAsFixed(0)}m）';
      }
      return '$targetName まで ${edge.distanceM.toStringAsFixed(1)}m 進んでください';
    }
    if (loc.startsWith('ar')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'استخدم المصعد إلى $toFloor (${edge.distanceM.toStringAsFixed(0)}م)';
        }
        return 'انتقل إلى $toFloor (${edge.distanceM.toStringAsFixed(0)}م)';
      }
      return 'تابع السير ${edge.distanceM.toStringAsFixed(1)}م نحو $targetName';
    }
    if (loc.startsWith('he')) {
      if (from.floorId != to.floorId) {
        if (edge.kind == 'elevator') {
          return 'עלה במעלית אל $toFloor (${edge.distanceM.toStringAsFixed(0)}מ׳)';
        }
        if (edge.kind == 'stairs') {
          return 'עלה במדרגות אל $toFloor (${edge.distanceM.toStringAsFixed(0)}מ׳)';
        }
        return 'עבור אל $toFloor (${edge.distanceM.toStringAsFixed(0)}מ׳)';
      }
      return 'המשך ${edge.distanceM.toStringAsFixed(1)}מ׳ אל $targetName';
    }
    if (from.floorId != to.floorId) {
      if (edge.kind == 'elevator') {
        return "Prendi l'ascensore fino a $toFloor (${edge.distanceM.toStringAsFixed(0)}m)";
      }
      if (edge.kind == 'stairs') {
        return 'Prendi le scale fino a $toFloor (${edge.distanceM.toStringAsFixed(0)}m)';
      }
      return 'Raggiungi $toFloor tramite ${edge.kind} (${edge.distanceM.toStringAsFixed(0)}m)';
    }
    return 'Prosegui per ${edge.distanceM.toStringAsFixed(1)}m verso $targetName';
  }
}
