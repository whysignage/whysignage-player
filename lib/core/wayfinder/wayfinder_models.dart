import 'dart:convert';

/// Decodes a floor's SVG planimetry string from either raw XML or a data URI.
String? decodeFloorSvgXml(String? raw) {
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();
  const b64Prefix = 'data:image/svg+xml;base64,';
  const rawPrefix = 'data:image/svg+xml,';
  if (lower.startsWith(b64Prefix)) {
    try {
      final decoded = utf8.decode(base64Decode(trimmed.substring(b64Prefix.length)));
      return decoded.toLowerCase().contains('<svg') ? decoded : null;
    } catch (_) {
      return null;
    }
  }
  if (lower.startsWith(rawPrefix)) {
    try {
      final decoded = Uri.decodeFull(trimmed.substring(rawPrefix.length));
      return decoded.toLowerCase().contains('<svg') ? decoded : null;
    } catch (_) {
      return null;
    }
  }
  return lower.contains('<svg') ? trimmed : null;
}

class WayfinderFloor {
  final String id;
  final int level;
  final String label;
  final String? svgAssetSha256;
  final String? svgData;
  final double widthM;
  final double heightM;

  const WayfinderFloor({
    required this.id,
    required this.level,
    required this.label,
    this.svgAssetSha256,
    this.svgData,
    required this.widthM,
    required this.heightM,
  });

  factory WayfinderFloor.fromJson(Map<String, dynamic> json) => WayfinderFloor(
        id: json['id'] as String? ?? '',
        level: (json['level'] as num?)?.toInt() ?? 0,
        label: json['label'] as String? ?? '',
        svgAssetSha256: json['svg_asset_sha256'] as String?,
        svgData: json['svg_data'] as String?,
        widthM: (json['width_m'] as num?)?.toDouble() ?? 60.0,
        heightM: (json['height_m'] as num?)?.toDouble() ?? 40.0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'level': level,
        'label': label,
        if (svgAssetSha256 != null) 'svg_asset_sha256': svgAssetSha256,
        if (svgData != null && svgData!.isNotEmpty) 'svg_data': svgData,
        'width_m': widthM,
        'height_m': heightM,
      };
}

class WayfinderNode {
  final String id;
  final String floorId;
  final double x;
  final double y;
  final String kind;
  final bool accessible;
  final String? label;

  const WayfinderNode({
    required this.id,
    required this.floorId,
    required this.x,
    required this.y,
    required this.kind,
    required this.accessible,
    this.label,
  });

  factory WayfinderNode.fromJson(Map<String, dynamic> json) => WayfinderNode(
        id: json['id'] as String? ?? '',
        floorId: json['floor_id'] as String? ?? '',
        x: (json['x'] as num?)?.toDouble() ?? 0,
        y: (json['y'] as num?)?.toDouble() ?? 0,
        kind: json['kind'] as String? ?? 'corridor',
        accessible: json['accessible'] as bool? ?? true,
        label: json['label'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'floor_id': floorId,
        'x': x,
        'y': y,
        'kind': kind,
        'accessible': accessible,
        if (label != null) 'label': label,
      };
}

class WayfinderEdge {
  final String id;
  final String fromNodeId;
  final String toNodeId;
  final double distanceM;
  final bool accessible;
  final bool bidirectional;
  final String kind;

  const WayfinderEdge({
    required this.id,
    required this.fromNodeId,
    required this.toNodeId,
    required this.distanceM,
    required this.accessible,
    required this.bidirectional,
    this.kind = 'walk',
  });

  factory WayfinderEdge.fromJson(Map<String, dynamic> json) => WayfinderEdge(
        id: json['id'] as String? ?? '',
        fromNodeId: json['from_node_id'] as String? ?? '',
        toNodeId: json['to_node_id'] as String? ?? '',
        distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0,
        accessible: json['accessible'] as bool? ?? true,
        bidirectional: json['bidirectional'] as bool? ?? true,
        kind: json['kind'] as String? ?? 'walk',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'from_node_id': fromNodeId,
        'to_node_id': toNodeId,
        'distance_m': distanceM,
        'accessible': accessible,
        'bidirectional': bidirectional,
        'kind': kind,
      };
}

class WayfinderPoi {
  final String id;
  final String nodeId;
  final String floorId;
  final String name;
  final String category;
  final String? description;
  final Map<String, String> i18nNames;

  const WayfinderPoi({
    required this.id,
    required this.nodeId,
    required this.floorId,
    required this.name,
    required this.category,
    this.description,
    this.i18nNames = const {},
  });

  factory WayfinderPoi.fromJson(Map<String, dynamic> json) => WayfinderPoi(
        id: json['id'] as String? ?? '',
        nodeId: json['node_id'] as String? ?? '',
        floorId: json['floor_id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        category: json['category'] as String? ?? 'general',
        description: json['description'] as String?,
        i18nNames: (json['i18n_names'] as Map?)
                ?.map((k, v) => MapEntry(k.toString(), v.toString())) ??
            const {},
      );

  String localizedName(String locale) => i18nNames[locale] ?? name;

  Map<String, dynamic> toJson() => {
        'id': id,
        'node_id': nodeId,
        'floor_id': floorId,
        'name': name,
        'category': category,
        if (description != null) 'description': description,
        if (i18nNames.isNotEmpty) 'i18n_names': i18nNames,
      };
}

class WayfinderBuilding {
  final String id;
  final String name;
  final String defaultLocale;
  final List<WayfinderFloor> floors;
  final List<WayfinderNode> nodes;
  final List<WayfinderEdge> edges;
  final List<WayfinderPoi> pois;

  const WayfinderBuilding({
    required this.id,
    required this.name,
    this.defaultLocale = 'it',
    required this.floors,
    required this.nodes,
    required this.edges,
    required this.pois,
  });

  factory WayfinderBuilding.fromJson(Map<String, dynamic> json) =>
      WayfinderBuilding(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        defaultLocale: json['default_locale'] as String? ?? 'it',
        floors: (json['floors'] as List? ?? [])
            .map((e) => WayfinderFloor.fromJson(e as Map<String, dynamic>))
            .toList(),
        nodes: (json['nodes'] as List? ?? [])
            .map((e) => WayfinderNode.fromJson(e as Map<String, dynamic>))
            .toList(),
        edges: (json['edges'] as List? ?? [])
            .map((e) => WayfinderEdge.fromJson(e as Map<String, dynamic>))
            .toList(),
        pois: (json['pois'] as List? ?? [])
            .map((e) => WayfinderPoi.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'default_locale': defaultLocale,
        'floors': floors.map((f) => f.toJson()).toList(),
        'nodes': nodes.map((n) => n.toJson()).toList(),
        'edges': edges.map((e) => e.toJson()).toList(),
        'pois': pois.map((p) => p.toJson()).toList(),
      };
}

class WayfinderRouteStep {
  final String fromNodeId;
  final String toNodeId;
  final String floorId;
  final String toFloorId;
  final String kind;
  final double distanceM;
  final String instruction;

  const WayfinderRouteStep({
    required this.fromNodeId,
    required this.toNodeId,
    required this.floorId,
    required this.toFloorId,
    required this.kind,
    required this.distanceM,
    required this.instruction,
  });
}

class WayfinderRouteResult {
  final String buildingId;
  final String fromNodeId;
  final String toNodeId;
  final bool accessibleOnly;
  final String locale;
  final List<String> nodeIds;
  final List<WayfinderRouteStep> steps;
  final List<String> floorsTraversed;
  final double totalDistanceM;
  final int estimatedWalkSec;

  const WayfinderRouteResult({
    required this.buildingId,
    required this.fromNodeId,
    required this.toNodeId,
    required this.accessibleOnly,
    required this.locale,
    required this.nodeIds,
    required this.steps,
    required this.floorsTraversed,
    required this.totalDistanceM,
    required this.estimatedWalkSec,
  });
}
