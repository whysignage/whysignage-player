import 'dart:ui' show Color;

import '../wayfinder/wayfinder_models.dart';

class ChromaKeySpec {
  final bool enabled;
  final String color;
  final double tolerance;
  final double softness;

  const ChromaKeySpec({
    this.enabled = false,
    this.color = '#00FF00',
    this.tolerance = 0.25,
    this.softness = 0.08,
  });

  Color get parsedColor {
    var clean = color.trim().replaceFirst('#', '');
    if (clean.length == 6) {
      clean = 'FF$clean';
    }
    final parsed = int.tryParse(clean, radix: 16);
    if (parsed == null) return const Color(0xFF00FF00);
    return Color(parsed);
  }

  factory ChromaKeySpec.fromJson(Map<String, dynamic> json) {
    return ChromaKeySpec(
      enabled: json['enabled'] as bool? ?? false,
      color: (json['color'] as String?)?.isNotEmpty == true
          ? (json['color'] as String)
          : '#00FF00',
      tolerance: (json['tolerance'] as num?)?.toDouble() ?? 0.25,
      softness: (json['softness'] as num?)?.toDouble() ?? 0.08,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'color': color,
        'tolerance': tolerance,
        'softness': softness,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChromaKeySpec &&
          enabled == other.enabled &&
          color == other.color &&
          tolerance == other.tolerance &&
          softness == other.softness;

  @override
  int get hashCode => Object.hash(enabled, color, tolerance, softness);
}

class SignedManifestEnvelope {
  final String manifestBytesB64;
  final String signatureB64;
  final String serverPublicKeyB64;
  final Map<String, dynamic>? envelopeV2;
  final Map<String, dynamic>? keyRotationCert;

  const SignedManifestEnvelope({
    required this.manifestBytesB64,
    required this.signatureB64,
    required this.serverPublicKeyB64,
    this.envelopeV2,
    this.keyRotationCert,
  });

  factory SignedManifestEnvelope.fromJson(Map<String, dynamic> json) {
    final ev2 = json['envelope_v2'];
    final krc = json['key_rotation_cert'];
    return SignedManifestEnvelope(
      manifestBytesB64: json['manifest_bytes_b64'] as String? ?? '',
      signatureB64: json['signature_b64'] as String? ?? '',
      serverPublicKeyB64: json['server_public_key_b64'] as String? ?? '',
      envelopeV2: ev2 is Map<String, dynamic> ? ev2 : null,
      keyRotationCert: krc is Map<String, dynamic> ? krc : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'manifest_bytes_b64': manifestBytesB64,
        'signature_b64': signatureB64,
        'server_public_key_b64': serverPublicKeyB64,
        if (envelopeV2 != null) 'envelope_v2': envelopeV2,
        if (keyRotationCert != null) 'key_rotation_cert': keyRotationCert,
      };
}

class ZoneOverrideSpec {
  final String id;
  final String name;
  final String zoneId;
  final String? mediaId;
  final String type;
  final String? url;
  final String? templateId;
  final String startTimeUtc;
  final String endTimeUtc;
  final String recurrenceRule;
  final String dailyStartHhmm;
  final String dailyEndHhmm;
  final String timeMode;
  final int priority;
  final bool enabled;

  const ZoneOverrideSpec({
    required this.id,
    this.name = '',
    required this.zoneId,
    this.mediaId,
    required this.type,
    this.url,
    this.templateId,
    this.startTimeUtc = '',
    this.endTimeUtc = '',
    this.recurrenceRule = '',
    this.dailyStartHhmm = '',
    this.dailyEndHhmm = '',
    this.timeMode = 'utc',
    this.priority = 3,
    this.enabled = true,
  });

  factory ZoneOverrideSpec.fromJson(Map<String, dynamic> json) {
    final rawMode = (json['time_mode'] as String?)?.trim().toLowerCase() ?? '';
    return ZoneOverrideSpec(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      zoneId: json['zone_id'] as String? ?? '',
      mediaId: json['media_id'] as String?,
      type: json['type'] as String? ?? 'image',
      url: json['url'] as String?,
      templateId: (json['template_id'] as String?)?.trim().isNotEmpty == true
          ? (json['template_id'] as String).trim()
          : null,
      startTimeUtc: json['start_time_utc'] as String? ?? '',
      endTimeUtc: json['end_time_utc'] as String? ?? '',
      recurrenceRule: json['recurrence_rule'] as String? ?? '',
      dailyStartHhmm: json['daily_start_hhmm'] as String? ?? '',
      dailyEndHhmm: json['daily_end_hhmm'] as String? ?? '',
      timeMode: rawMode == 'local' ? 'local' : 'utc',
      priority: (json['priority'] as num?)?.toInt() ?? 3,
      enabled: json['enabled'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (name.isNotEmpty) 'name': name,
        'zone_id': zoneId,
        if (mediaId != null) 'media_id': mediaId,
        'type': type,
        if (url != null) 'url': url,
        if (templateId != null && templateId!.isNotEmpty) 'template_id': templateId,
        if (startTimeUtc.isNotEmpty) 'start_time_utc': startTimeUtc,
        if (endTimeUtc.isNotEmpty) 'end_time_utc': endTimeUtc,
        if (recurrenceRule.isNotEmpty) 'recurrence_rule': recurrenceRule,
        if (dailyStartHhmm.isNotEmpty) 'daily_start_hhmm': dailyStartHhmm,
        if (dailyEndHhmm.isNotEmpty) 'daily_end_hhmm': dailyEndHhmm,
        if (timeMode.isNotEmpty) 'time_mode': timeMode,
        'priority': priority,
        'enabled': enabled,
      };
}

class DeviceConfigSpec {
  final int rotationDegrees;
  final int masterVolume;
  final int bandwidthKbps;
  final int screenshotIntervalSec;
  final String resolution;
  final String ntpServer;
  final bool fullscreen;
  final bool alwaysOnTop;
  final bool kioskMode;
  final bool forceTemplateResolution;
  final String displayFit;
  final String letterboxColor;
  final String kioskUnlockPasswordHash;
  final String emergencyArrowDirection;
  final String edgeCacheUrl;
  final String edgeCacheToken;

  const DeviceConfigSpec({
    this.rotationDegrees = 0,
    this.masterVolume = 100,
    this.bandwidthKbps = 0,
    this.screenshotIntervalSec = 300,
    this.resolution = '',
    this.ntpServer = '',
    this.fullscreen = false,
    this.alwaysOnTop = false,
    this.kioskMode = false,
    this.forceTemplateResolution = false,
    this.displayFit = 'contain',
    this.letterboxColor = '#000000',
    this.kioskUnlockPasswordHash = '',
    this.emergencyArrowDirection = '',
    this.edgeCacheUrl = '',
    this.edgeCacheToken = '',
  });

  factory DeviceConfigSpec.fromJson(Map<String, dynamic> json) {
    final rawFit = (json['display_fit'] as String?)?.trim() ?? '';
    final rawColor = (json['letterbox_color'] as String?)?.trim() ?? '';
    return DeviceConfigSpec(
      rotationDegrees: (json['rotation_degrees'] as num?)?.toInt() ?? 0,
      masterVolume: (json['master_volume'] as num?)?.toInt() ?? 100,
      bandwidthKbps: (json['bandwidth_kbps'] as num?)?.toInt() ?? 0,
      screenshotIntervalSec:
          (json['screenshot_interval_sec'] as num?)?.toInt() ?? 300,
      resolution: json['resolution'] as String? ?? '',
      ntpServer: json['ntp_server'] as String? ?? '',
      fullscreen: json['fullscreen'] as bool? ?? false,
      alwaysOnTop: json['always_on_top'] as bool? ?? false,
      kioskMode: json['kiosk_mode'] as bool? ?? false,
      forceTemplateResolution:
          json['force_template_resolution'] as bool? ?? false,
      displayFit: rawFit.isNotEmpty ? rawFit : 'contain',
      letterboxColor: rawColor.isNotEmpty ? rawColor : '#000000',
      kioskUnlockPasswordHash:
          json['kiosk_unlock_password_hash'] as String? ?? '',
      emergencyArrowDirection:
          (json['emergency_arrow_direction'] as String?)?.trim() ?? '',
      edgeCacheUrl: (json['edge_cache_url'] as String?)?.trim() ?? '',
      edgeCacheToken: (json['edge_cache_token'] as String?)?.trim() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'rotation_degrees': rotationDegrees,
        'master_volume': masterVolume,
        'bandwidth_kbps': bandwidthKbps,
        'screenshot_interval_sec': screenshotIntervalSec,
        if (resolution.isNotEmpty) 'resolution': resolution,
        if (ntpServer.isNotEmpty) 'ntp_server': ntpServer,
        if (fullscreen) 'fullscreen': fullscreen,
        if (alwaysOnTop) 'always_on_top': alwaysOnTop,
        if (kioskMode) 'kiosk_mode': kioskMode,
        if (forceTemplateResolution)
          'force_template_resolution': forceTemplateResolution,
        if (displayFit.isNotEmpty && displayFit != 'contain')
          'display_fit': displayFit,
        if (letterboxColor.isNotEmpty && letterboxColor != '#000000')
          'letterbox_color': letterboxColor,
        if (kioskUnlockPasswordHash.isNotEmpty)
          'kiosk_unlock_password_hash': kioskUnlockPasswordHash,
        if (emergencyArrowDirection.isNotEmpty)
          'emergency_arrow_direction': emergencyArrowDirection,
        if (edgeCacheUrl.isNotEmpty) 'edge_cache_url': edgeCacheUrl,
        if (edgeCacheToken.isNotEmpty) 'edge_cache_token': edgeCacheToken,
      };
}

class TemplateScheduleSpec {
  final String id;
  final String name;
  final String templateId;
  final String startDate;
  final String endDate;
  final List<int> daysOfWeek;
  final String startHhmm;
  final String endHhmm;
  final String timeMode;
  final int priority;
  final bool enabled;

  const TemplateScheduleSpec({
    this.id = '',
    this.name = '',
    required this.templateId,
    this.startDate = '',
    this.endDate = '',
    this.daysOfWeek = const [],
    this.startHhmm = '',
    this.endHhmm = '',
    this.timeMode = 'utc',
    this.priority = 4,
    this.enabled = true,
  });

  factory TemplateScheduleSpec.fromJson(Map<String, dynamic> json) {
    final rawMode = (json['time_mode'] as String?)?.trim().toLowerCase() ?? '';
    return TemplateScheduleSpec(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      templateId: json['template_id'] as String? ?? '',
      startDate: json['start_date'] as String? ?? '',
      endDate: json['end_date'] as String? ?? '',
      daysOfWeek: ((json['days_of_week'] as List<dynamic>?) ?? const [])
          .map((e) => (e as num).toInt())
          .toList(),
      startHhmm: json['start_hhmm'] as String? ?? '',
      endHhmm: json['end_hhmm'] as String? ?? '',
      timeMode: rawMode == 'local' ? 'local' : 'utc',
      priority: (json['priority'] as num?)?.toInt() ?? 4,
      enabled: json['enabled'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        if (id.isNotEmpty) 'id': id,
        if (name.isNotEmpty) 'name': name,
        'template_id': templateId,
        if (startDate.isNotEmpty) 'start_date': startDate,
        if (endDate.isNotEmpty) 'end_date': endDate,
        if (daysOfWeek.isNotEmpty) 'days_of_week': daysOfWeek,
        if (startHhmm.isNotEmpty) 'start_hhmm': startHhmm,
        if (endHhmm.isNotEmpty) 'end_hhmm': endHhmm,
        if (timeMode.isNotEmpty) 'time_mode': timeMode,
        'priority': priority,
        'enabled': enabled,
      };
}

class BandwidthPolicySpec {
  final String windowStartHhmm;
  final String windowEndHhmm;
  final String timeMode;
  final int maxBytesPerSec;
  final bool bypassForEmergency;
  final bool pauseOutsideWindow;

  const BandwidthPolicySpec({
    this.windowStartHhmm = '',
    this.windowEndHhmm = '',
    this.timeMode = '',
    this.maxBytesPerSec = 0,
    this.bypassForEmergency = true,
    this.pauseOutsideWindow = false,
  });

  factory BandwidthPolicySpec.fromJson(Map<String, dynamic> json) {
    return BandwidthPolicySpec(
      windowStartHhmm: json['window_start_hhmm'] as String? ?? '',
      windowEndHhmm: json['window_end_hhmm'] as String? ?? '',
      timeMode: (json['time_mode'] as String?)?.trim().toLowerCase() ?? '',
      maxBytesPerSec: (json['max_bytes_per_sec'] as num?)?.toInt() ?? 0,
      bypassForEmergency: json['bypass_for_emergency'] as bool? ?? true,
      pauseOutsideWindow: json['pause_outside_window'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        if (windowStartHhmm.isNotEmpty) 'window_start_hhmm': windowStartHhmm,
        if (windowEndHhmm.isNotEmpty) 'window_end_hhmm': windowEndHhmm,
        if (timeMode.isNotEmpty) 'time_mode': timeMode,
        'max_bytes_per_sec': maxBytesPerSec,
        'bypass_for_emergency': bypassForEmergency,
        'pause_outside_window': pauseOutsideWindow,
      };
}

class PowerScheduleSpec {
  final bool enabled;
  final String wakeHhmm;
  final String sleepHhmm;
  final List<int> daysOfWeek;
  final String timeMode;
  final String defaultInput;

  const PowerScheduleSpec({
    this.enabled = false,
    this.wakeHhmm = '',
    this.sleepHhmm = '',
    this.daysOfWeek = const [],
    this.timeMode = '',
    this.defaultInput = '',
  });

  factory PowerScheduleSpec.fromJson(Map<String, dynamic> json) {
    final rawDays = (json['days_of_week'] as List<dynamic>?) ??
        (json['days'] as List<dynamic>?) ??
        const [];
    return PowerScheduleSpec(
      enabled: json['enabled'] as bool? ?? false,
      wakeHhmm: (json['wake_hhmm'] ?? json['on_hhmm'] ?? '') as String,
      sleepHhmm: (json['sleep_hhmm'] ?? json['off_hhmm'] ?? '') as String,
      daysOfWeek: rawDays.map((e) => (e as num).toInt()).toList(),
      timeMode: (json['time_mode'] as String?)?.trim().toLowerCase() ?? '',
      defaultInput: json['default_input'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        if (wakeHhmm.isNotEmpty) 'wake_hhmm': wakeHhmm,
        if (sleepHhmm.isNotEmpty) 'sleep_hhmm': sleepHhmm,
        if (daysOfWeek.isNotEmpty) 'days_of_week': daysOfWeek,
        if (timeMode.isNotEmpty) 'time_mode': timeMode,
        if (defaultInput.isNotEmpty) 'default_input': defaultInput,
      };
}

class Manifest {
  final int version;
  final String manifestId;
  final String workspaceId;
  final String deviceId;
  final String issuedAtUtc;
  final String locale;
  final TemplateSpec template;
  final List<TemplateSpec> extraTemplates;
  final List<TemplateScheduleSpec> templateSchedules;
  final List<PlaylistSpec> playlists;
  final List<AssetSpec> assets;
  final List<ZoneOverrideSpec> zoneOverrides;
  final DeviceConfigSpec? deviceConfig;
  final BandwidthPolicySpec? bandwidthPolicy;
  final PowerScheduleSpec? powerSchedule;
  final FallbackSpec? fallback;
  final List<DataSourceSnapshotSpec> dataSources;
  final VideowallTileSpec? videowallTile;
  final List<WayfinderBuilding> wayfinderBuildings;
  final List<String> allowedActions;
  final List<String> purgedAssetHashes;
  final bool hasLocation;
  final String deviceMode;
  final AudioLayerSpec? audioLayer;
  final List<DisplayOutputSpec> displayOutputs;

  const Manifest({
    required this.version,
    required this.manifestId,
    required this.workspaceId,
    required this.deviceId,
    required this.issuedAtUtc,
    this.locale = 'it',
    required this.template,
    this.extraTemplates = const [],
    this.templateSchedules = const [],
    required this.playlists,
    required this.assets,
    this.zoneOverrides = const [],
    this.deviceConfig,
    this.bandwidthPolicy,
    this.powerSchedule,
    this.fallback,
    this.dataSources = const [],
    this.videowallTile,
    this.wayfinderBuildings = const [],
    this.allowedActions = const [],
    this.purgedAssetHashes = const [],
    this.hasLocation = false,
    this.deviceMode = 'signage',
    this.audioLayer,
    this.displayOutputs = const [],
  });

  DisplayOutputSpec? findDisplayOutput(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    for (final o in displayOutputs) {
      if (o.outputPort.toLowerCase() == lower || o.id == trimmed) {
        return o;
      }
    }
    return null;
  }

  TemplateSpec? templateById(String id) {
    if (id.isEmpty) return null;
    if (template.id == id) return template;
    for (final t in extraTemplates) {
      if (t.id == id) return t;
    }
    return null;
  }

  Manifest forDisplayOutput(String? displayOutput) {
    final q = displayOutput?.trim() ?? '';
    if (q.isEmpty) return this;
    final out = findDisplayOutput(q);
    if (out == null || !out.enabled) return this;

    TemplateSpec target = template;
    if (out.templateId.isNotEmpty) {
      final matched = templateById(out.templateId);
      if (matched != null) {
        target = matched;
      }
    } else if (out.playlistId.isNotEmpty) {
      var outW = template.width;
      var outH = template.height;
      final resParts = out.resolution.toLowerCase().split('x');
      if (resParts.length == 2) {
        outW = int.tryParse(resParts[0].trim()) ?? outW;
        outH = int.tryParse(resParts[1].trim()) ?? outH;
      }
      target = TemplateSpec(
        id: 'output-${out.id}-playlist-${out.playlistId}',
        name: out.name.isNotEmpty ? out.name : out.outputPort,
        width: outW,
        height: outH,
        zones: [
          ZoneSpec(
            id: 'zone-${out.outputPort}',
            name: out.outputPort,
            x: 0,
            y: 0,
            w: 1,
            h: 1,
            zIndex: 0,
            audioEnabled: true,
            volume: 80,
            interactive: false,
            playlistId: out.playlistId,
          ),
        ],
      );
    }

    VideowallTileSpec? resolvedTile = videowallTile;
    if (out.mode == 'extended_videowall') {
      var tileW = 1920;
      var tileH = 1080;
      final resParts = out.resolution.toLowerCase().split('x');
      if (resParts.length == 2) {
        tileW = int.tryParse(resParts[0].trim()) ?? tileW;
        tileH = int.tryParse(resParts[1].trim()) ?? tileH;
      }
      if (out.cropW > 0 && out.cropH > 0) {
        resolvedTile = VideowallTileSpec(
          wallId: 'output-${out.id}',
          wallName: out.name,
          row: 0,
          col: 0,
          orientation: out.orientation,
          tileWidthPx: tileW,
          tileHeightPx: tileH,
          cropX: out.cropX.clamp(0.0, 1.0),
          cropY: out.cropY.clamp(0.0, 1.0),
          cropW: out.cropW.clamp(0.0, 1.0),
          cropH: out.cropH.clamp(0.0, 1.0),
        );
      } else if (resolvedTile == null) {
        final hGapPx = (((out.bezelConfig?.leftMm ?? 0) + (out.bezelConfig?.rightMm ?? 0)) * 3.0).round();
        final vGapPx = (((out.bezelConfig?.topMm ?? 0) + (out.bezelConfig?.bottomMm ?? 0)) * 3.0).round();
        final totalW = (out.bezelConfig?.totalCanvasWidthPx ?? 0) > 0
            ? out.bezelConfig!.totalCanvasWidthPx
            : (out.xOffset + tileW + hGapPx).clamp(tileW, 65536);
        final totalH = (out.bezelConfig?.totalCanvasHeightPx ?? 0) > 0
            ? out.bezelConfig!.totalCanvasHeightPx
            : (out.yOffset + tileH + vGapPx).clamp(tileH, 65536);
        resolvedTile = VideowallTileSpec(
          wallId: 'output-${out.id}',
          wallName: out.name,
          row: 0,
          col: 0,
          orientation: out.orientation,
          tileWidthPx: tileW,
          tileHeightPx: tileH,
          cropX: (out.xOffset / totalW).clamp(0.0, 1.0),
          cropY: (out.yOffset / totalH).clamp(0.0, 1.0),
          cropW: (tileW / totalW).clamp(0.0, 1.0),
          cropH: (tileH / totalH).clamp(0.0, 1.0),
        );
      }
    } else {
      resolvedTile = null;
    }

    var effectiveConfig = deviceConfig;
    final orientRot = switch (out.orientation.trim().toLowerCase()) {
      'portrait' => 90,
      'landscape_inverted' => 180,
      'portrait_inverted' => 270,
      _ => 0,
    };
    if (orientRot != 0 || (deviceConfig != null && out.resolution.isNotEmpty)) {
      final base = deviceConfig ?? const DeviceConfigSpec();
      effectiveConfig = DeviceConfigSpec(
        rotationDegrees: orientRot != 0 ? orientRot : base.rotationDegrees,
        masterVolume: base.masterVolume,
        bandwidthKbps: base.bandwidthKbps,
        screenshotIntervalSec: base.screenshotIntervalSec,
        resolution: out.resolution.isNotEmpty ? out.resolution : base.resolution,
        ntpServer: base.ntpServer,
        fullscreen: base.fullscreen,
        alwaysOnTop: base.alwaysOnTop,
        kioskMode: base.kioskMode,
        forceTemplateResolution: base.forceTemplateResolution,
        displayFit: base.displayFit,
        letterboxColor: base.letterboxColor,
        kioskUnlockPasswordHash: base.kioskUnlockPasswordHash,
        emergencyArrowDirection: base.emergencyArrowDirection,
        edgeCacheUrl: base.edgeCacheUrl,
        edgeCacheToken: base.edgeCacheToken,
      );
    }

    return Manifest(
      version: version,
      manifestId: manifestId,
      workspaceId: workspaceId,
      deviceId: deviceId,
      issuedAtUtc: issuedAtUtc,
      locale: locale,
      template: target,
      extraTemplates: extraTemplates,
      templateSchedules: templateSchedules,
      playlists: playlists,
      assets: assets,
      zoneOverrides: zoneOverrides,
      deviceConfig: effectiveConfig,
      bandwidthPolicy: bandwidthPolicy,
      powerSchedule: powerSchedule,
      fallback: fallback,
      dataSources: dataSources,
      videowallTile: resolvedTile,
      wayfinderBuildings: wayfinderBuildings,
      allowedActions: allowedActions,
      purgedAssetHashes: purgedAssetHashes,
      hasLocation: hasLocation,
      deviceMode: deviceMode,
      audioLayer: audioLayer,
      displayOutputs: displayOutputs,
    );
  }

  factory Manifest.fromJson(Map<String, dynamic> json) {
    return Manifest(
      version: (json['version'] as num?)?.toInt() ?? 1,
      manifestId: json['manifest_id'] as String? ?? '',
      workspaceId: json['workspace_id'] as String? ?? '',
      deviceId: json['device_id'] as String? ?? '',
      issuedAtUtc: json['issued_at_utc'] as String? ?? '',
      locale: json['locale'] as String? ?? 'it',
      template: TemplateSpec.fromJson(
        (json['template'] as Map<String, dynamic>?) ?? const {},
      ),
      extraTemplates: ((json['extra_templates'] as List<dynamic>?) ?? const [])
          .map((e) => TemplateSpec.fromJson(e as Map<String, dynamic>))
          .toList(),
      templateSchedules:
          ((json['template_schedules'] as List<dynamic>?) ?? const [])
              .map((e) =>
                  TemplateScheduleSpec.fromJson(e as Map<String, dynamic>))
              .toList(),
      playlists: ((json['playlists'] as List<dynamic>?) ?? const [])
          .map((e) => PlaylistSpec.fromJson(e as Map<String, dynamic>))
          .toList(),
      assets: ((json['assets'] as List<dynamic>?) ?? const [])
          .map((e) => AssetSpec.fromJson(e as Map<String, dynamic>))
          .toList(),
      zoneOverrides: ((json['zone_overrides'] as List<dynamic>?) ?? const [])
          .map((e) => ZoneOverrideSpec.fromJson(e as Map<String, dynamic>))
          .toList(),
      deviceConfig: json['device_config'] != null
          ? DeviceConfigSpec.fromJson(
              json['device_config'] as Map<String, dynamic>,
            )
          : null,
      bandwidthPolicy: json['bandwidth_policy'] != null
          ? BandwidthPolicySpec.fromJson(
              json['bandwidth_policy'] as Map<String, dynamic>,
            )
          : null,
      powerSchedule: json['power_schedule'] != null
          ? PowerScheduleSpec.fromJson(
              json['power_schedule'] as Map<String, dynamic>,
            )
          : null,
      fallback: json['fallback'] != null
          ? FallbackSpec.fromJson(json['fallback'] as Map<String, dynamic>)
          : null,
      dataSources: ((json['data_sources'] as List<dynamic>?) ?? const [])
          .map((e) => DataSourceSnapshotSpec.fromJson(e as Map<String, dynamic>))
          .toList(),
      videowallTile: json['videowall_tile'] != null
          ? VideowallTileSpec.fromJson(
              json['videowall_tile'] as Map<String, dynamic>,
            )
          : null,
      wayfinderBuildings:
          ((json['wayfinder_buildings'] as List<dynamic>?) ?? const [])
              .map((e) => WayfinderBuilding.fromJson(e as Map<String, dynamic>))
              .toList(),
      allowedActions: ((json['allowed_actions'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      purgedAssetHashes:
          ((json['purged_asset_hashes'] as List<dynamic>?) ?? const [])
              .map((e) => e.toString())
              .toList(),
      hasLocation: json['has_location'] as bool? ?? false,
      deviceMode: (json['device_mode'] as String?)?.isNotEmpty == true
          ? (json['device_mode'] as String)
          : 'signage',
      audioLayer: json['audio_layer'] != null
          ? AudioLayerSpec.fromJson(
              json['audio_layer'] as Map<String, dynamic>,
            )
          : null,
      displayOutputs: ((json['display_outputs'] as List<dynamic>?) ?? const [])
          .map((e) => DisplayOutputSpec.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'manifest_id': manifestId,
        'workspace_id': workspaceId,
        'device_id': deviceId,
        'issued_at_utc': issuedAtUtc,
        'locale': locale,
        'template': template.toJson(),
        if (extraTemplates.isNotEmpty)
          'extra_templates': extraTemplates.map((t) => t.toJson()).toList(),
        if (templateSchedules.isNotEmpty)
          'template_schedules':
              templateSchedules.map((ts) => ts.toJson()).toList(),
        'playlists': playlists.map((p) => p.toJson()).toList(),
        'assets': assets.map((a) => a.toJson()).toList(),
        if (zoneOverrides.isNotEmpty)
          'zone_overrides': zoneOverrides.map((z) => z.toJson()).toList(),
        if (deviceConfig != null) 'device_config': deviceConfig!.toJson(),
        if (bandwidthPolicy != null)
          'bandwidth_policy': bandwidthPolicy!.toJson(),
        if (powerSchedule != null) 'power_schedule': powerSchedule!.toJson(),
        if (fallback != null) 'fallback': fallback!.toJson(),
        if (dataSources.isNotEmpty)
          'data_sources': dataSources.map((d) => d.toJson()).toList(),
        if (videowallTile != null) 'videowall_tile': videowallTile!.toJson(),
        if (wayfinderBuildings.isNotEmpty)
          'wayfinder_buildings':
              wayfinderBuildings.map((b) => b.toJson()).toList(),
        if (allowedActions.isNotEmpty) 'allowed_actions': allowedActions,
        if (purgedAssetHashes.isNotEmpty)
          'purged_asset_hashes': purgedAssetHashes,
        if (hasLocation) 'has_location': hasLocation,
        if (deviceMode.isNotEmpty && deviceMode != 'signage')
          'device_mode': deviceMode,
        if (audioLayer != null) 'audio_layer': audioLayer!.toJson(),
        if (displayOutputs.isNotEmpty)
          'display_outputs': displayOutputs.map((o) => o.toJson()).toList(),
      };
}

class VideowallTileSpec {
  final String wallId;
  final String wallName;
  final int row;
  final int col;
  final int rows;
  final int cols;
  final String orientation;
  final int rotation;
  final int tileWidthPx;
  final int tileHeightPx;
  final double tileWidthMm;
  final double tileHeightMm;
  final double cropX;
  final double cropY;
  final double cropW;
  final double cropH;
  final double totalCanvasWidthMm;
  final double totalCanvasHeightMm;

  const VideowallTileSpec({
    required this.wallId,
    this.wallName = '',
    required this.row,
    required this.col,
    this.rows = 1,
    this.cols = 1,
    this.orientation = 'landscape',
    this.rotation = 0,
    this.tileWidthPx = 0,
    this.tileHeightPx = 0,
    this.tileWidthMm = 0,
    this.tileHeightMm = 0,
    required this.cropX,
    required this.cropY,
    required this.cropW,
    required this.cropH,
    this.totalCanvasWidthMm = 0,
    this.totalCanvasHeightMm = 0,
  });

  factory VideowallTileSpec.fromJson(Map<String, dynamic> json) {
    return VideowallTileSpec(
      wallId: json['wall_id'] as String? ?? '',
      wallName: json['wall_name'] as String? ?? '',
      row: (json['row'] as num?)?.toInt() ?? 0,
      col: (json['col'] as num?)?.toInt() ?? 0,
      rows: (json['rows'] as num?)?.toInt() ?? 1,
      cols: (json['cols'] as num?)?.toInt() ?? 1,
      orientation: (json['orientation'] as String?)?.isNotEmpty == true
          ? (json['orientation'] as String)
          : 'landscape',
      rotation: (json['rotation'] as num?)?.toInt() ?? 0,
      tileWidthPx: (json['tile_width_px'] as num?)?.toInt() ?? 0,
      tileHeightPx: (json['tile_height_px'] as num?)?.toInt() ?? 0,
      tileWidthMm: (json['tile_width_mm'] as num?)?.toDouble() ?? 0.0,
      tileHeightMm: (json['tile_height_mm'] as num?)?.toDouble() ?? 0.0,
      cropX: (json['crop_x'] as num?)?.toDouble() ?? 0.0,
      cropY: (json['crop_y'] as num?)?.toDouble() ?? 0.0,
      cropW: (json['crop_w'] as num?)?.toDouble() ?? 1.0,
      cropH: (json['crop_h'] as num?)?.toDouble() ?? 1.0,
      totalCanvasWidthMm:
          (json['total_canvas_width_mm'] as num?)?.toDouble() ?? 0.0,
      totalCanvasHeightMm:
          (json['total_canvas_height_mm'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
        'wall_id': wallId,
        if (wallName.isNotEmpty) 'wall_name': wallName,
        'row': row,
        'col': col,
        'rows': rows,
        'cols': cols,
        if (orientation.isNotEmpty && orientation != 'landscape')
          'orientation': orientation,
        if (rotation != 0) 'rotation': rotation,
        if (tileWidthPx > 0) 'tile_width_px': tileWidthPx,
        if (tileHeightPx > 0) 'tile_height_px': tileHeightPx,
        if (tileWidthMm > 0) 'tile_width_mm': tileWidthMm,
        if (tileHeightMm > 0) 'tile_height_mm': tileHeightMm,
        'crop_x': cropX,
        'crop_y': cropY,
        'crop_w': cropW,
        'crop_h': cropH,
        if (totalCanvasWidthMm > 0)
          'total_canvas_width_mm': totalCanvasWidthMm,
        if (totalCanvasHeightMm > 0)
          'total_canvas_height_mm': totalCanvasHeightMm,
      };
}

class DataSourceSnapshotSpec {
  final String id;
  final String name;
  final String kind;
  final List<Map<String, dynamic>> cachedRows;
  final String syncedAt;

  const DataSourceSnapshotSpec({
    required this.id,
    this.name = '',
    this.kind = 'manual',
    this.cachedRows = const [],
    this.syncedAt = '',
  });

  factory DataSourceSnapshotSpec.fromJson(Map<String, dynamic> json) {
    final rawRows = (json['cached_rows'] as List<dynamic>?) ?? const [];
    return DataSourceSnapshotSpec(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      kind: json['kind'] as String? ?? 'manual',
      cachedRows: rawRows
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(),
      syncedAt: json['synced_at'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (name.isNotEmpty) 'name': name,
        if (kind.isNotEmpty) 'kind': kind,
        'cached_rows': cachedRows,
        if (syncedAt.isNotEmpty) 'synced_at': syncedAt,
      };
}

class FallbackSpec {
  final String mode;
  final String label;
  final String subtitle;
  final String logoUrl;
  final String primaryColor;
  final bool hidePoweredBy;

  const FallbackSpec({
    required this.mode,
    required this.label,
    this.subtitle = '',
    this.logoUrl = '',
    this.primaryColor = '',
    this.hidePoweredBy = false,
  });

  factory FallbackSpec.fromJson(Map<String, dynamic> json) {
    return FallbackSpec(
      mode: json['mode'] as String? ?? 'built_in_brand',
      label: json['label'] as String? ?? 'WhySignage',
      subtitle: json['subtitle'] as String? ?? '',
      logoUrl: json['logo_url'] as String? ?? '',
      primaryColor: json['primary_color'] as String? ?? '',
      hidePoweredBy: json['hide_powered_by'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'label': label,
        if (subtitle.isNotEmpty) 'subtitle': subtitle,
        if (logoUrl.isNotEmpty) 'logo_url': logoUrl,
        if (primaryColor.isNotEmpty) 'primary_color': primaryColor,
        if (hidePoweredBy) 'hide_powered_by': hidePoweredBy,
      };
}

class TemplateSpec {
  final String id;
  final String name;
  final int width;
  final int height;
  final List<ZoneSpec> zones;

  const TemplateSpec({
    required this.id,
    required this.name,
    required this.width,
    required this.height,
    required this.zones,
  });

  factory TemplateSpec.fromJson(Map<String, dynamic> json) {
    return TemplateSpec(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      width: (json['width'] as num?)?.toInt() ?? 1920,
      height: (json['height'] as num?)?.toInt() ?? 1080,
      zones: ((json['zones'] as List<dynamic>?) ?? const [])
          .map((e) => ZoneSpec.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'width': width,
        'height': height,
        'zones': zones.map((z) => z.toJson()).toList(),
      };
}

class ZoneSpec {
  final String id;
  final String name;
  final double x;
  final double y;
  final double w;
  final double h;
  final int zIndex;
  final double rotation;
  final bool audioEnabled;
  final int volume;
  final bool interactive;
  final String playlistId;
  final String? background;
  final String fit;
  final bool hasExplicitFit;
  final double opacity;
  final String? borderColor;
  final double borderWidth;
  final double borderRadius;
  final List<String> allowedActions;
  final String? ownerRoleId;
  final String? approvalPolicy;
  final int inactivityTimeoutSec;
  final String? returnTemplateId;
  final PlaylistItemSpec? fixedItem;

  const ZoneSpec({
    required this.id,
    required this.name,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.zIndex,
    this.rotation = 0,
    required this.audioEnabled,
    required this.volume,
    required this.interactive,
    required this.playlistId,
    this.background,
    this.fit = 'cover',
    this.hasExplicitFit = false,
    this.opacity = 1.0,
    this.borderColor,
    this.borderWidth = 0,
    this.borderRadius = 0,
    this.allowedActions = const [],
    this.ownerRoleId,
    this.approvalPolicy,
    this.inactivityTimeoutSec = 0,
    this.returnTemplateId,
    this.fixedItem,
  });

  factory ZoneSpec.fromJson(Map<String, dynamic> json) {
    final rawFit = (json['fit'] as String?)?.trim() ?? '';
    return ZoneSpec(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      x: (json['x'] as num?)?.toDouble() ?? 0,
      y: (json['y'] as num?)?.toDouble() ?? 0,
      w: (json['w'] as num?)?.toDouble() ?? 1,
      h: (json['h'] as num?)?.toDouble() ?? 1,
      zIndex: (json['z_index'] as num?)?.toInt() ?? 1,
      rotation: (json['rotation'] as num?)?.toDouble() ?? 0,
      audioEnabled: json['audio_enabled'] as bool? ?? false,
      volume: (json['volume'] as num?)?.toInt() ?? 0,
      interactive: json['interactive'] as bool? ?? false,
      playlistId: json['playlist_id'] as String? ?? '',
      background: json['background'] as String?,
      fit: rawFit.isNotEmpty ? rawFit : 'cover',
      hasExplicitFit: rawFit.isNotEmpty,
      opacity: ((json['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0),
      borderColor: json['border_color'] as String?,
      borderWidth: (json['border_width'] as num?)?.toDouble() ?? 0,
      borderRadius: (json['border_radius'] as num?)?.toDouble() ?? 0,
      allowedActions: ((json['allowed_actions'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      ownerRoleId: json['owner_role_id'] as String?,
      approvalPolicy: json['approval_policy'] as String?,
      inactivityTimeoutSec: (json['inactivity_timeout_sec'] as num?)?.toInt() ?? 0,
      returnTemplateId: json['return_template_id'] as String?,
      fixedItem: json['fixed_item'] != null
          ? PlaylistItemSpec.fromJson(
              json['fixed_item'] as Map<String, dynamic>,
            )
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'x': x,
        'y': y,
        'w': w,
        'h': h,
        'z_index': zIndex,
        'rotation': rotation,
        'audio_enabled': audioEnabled,
        'volume': volume,
        'interactive': interactive,
        'playlist_id': playlistId,
        if (background != null) 'background': background,
        if (fit != 'cover') 'fit': fit,
        if (opacity < 1.0) 'opacity': opacity,
        if (borderColor != null && borderColor!.isNotEmpty)
          'border_color': borderColor,
        if (borderWidth > 0) 'border_width': borderWidth,
        if (borderRadius > 0) 'border_radius': borderRadius,
        if (allowedActions.isNotEmpty) 'allowed_actions': allowedActions,
        if (ownerRoleId != null) 'owner_role_id': ownerRoleId,
        if (approvalPolicy != null) 'approval_policy': approvalPolicy,
        if (inactivityTimeoutSec > 0) 'inactivity_timeout_sec': inactivityTimeoutSec,
        if (returnTemplateId != null) 'return_template_id': returnTemplateId,
        if (fixedItem != null) 'fixed_item': fixedItem!.toJson(),
      };
}

class PlaylistSpec {
  final String id;
  final String name;
  final bool syncEnabled;
  final int epochAnchorMs;
  final String defaultTransition;
  final String defaultTransitionDirection;
  final List<PlaylistItemSpec> items;

  const PlaylistSpec({
    required this.id,
    required this.name,
    required this.syncEnabled,
    required this.epochAnchorMs,
    this.defaultTransition = 'fade',
    this.defaultTransitionDirection = 'left',
    required this.items,
  });

  factory PlaylistSpec.fromJson(Map<String, dynamic> json) {
    return PlaylistSpec(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      syncEnabled: json['sync_enabled'] as bool? ?? false,
      epochAnchorMs: (json['epoch_anchor_ms'] as num?)?.toInt() ?? 1767225600000,
      defaultTransition: (json['default_transition'] as String?)?.isNotEmpty == true
          ? (json['default_transition'] as String)
          : 'fade',
      defaultTransitionDirection:
          (json['default_transition_direction'] as String?)?.isNotEmpty == true
              ? (json['default_transition_direction'] as String)
              : 'left',
      items: ((json['items'] as List<dynamic>?) ?? const [])
          .map((e) => PlaylistItemSpec.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'sync_enabled': syncEnabled,
        'epoch_anchor_ms': epochAnchorMs,
        if (defaultTransition != 'fade') 'default_transition': defaultTransition,
        if (defaultTransitionDirection != 'left')
          'default_transition_direction': defaultTransitionDirection,
        'items': items.map((i) => i.toJson()).toList(),
      };
}

class ItemScheduleRule {
  final String startDate;
  final String endDate;
  final List<int> daysOfWeek;
  final String startHhmm;
  final String endHhmm;
  final String timeMode;

  const ItemScheduleRule({
    this.startDate = '',
    this.endDate = '',
    this.daysOfWeek = const [],
    this.startHhmm = '',
    this.endHhmm = '',
    this.timeMode = 'utc',
  });

  factory ItemScheduleRule.fromJson(Map<String, dynamic> json) {
    final rawMode = (json['time_mode'] as String?)?.trim().toLowerCase() ?? '';
    return ItemScheduleRule(
      startDate: json['start_date'] as String? ?? '',
      endDate: json['end_date'] as String? ?? '',
      daysOfWeek: ((json['days_of_week'] as List<dynamic>?) ?? const [])
          .map((e) => (e as num).toInt())
          .toList(),
      startHhmm: json['start_hhmm'] as String? ?? '',
      endHhmm: json['end_hhmm'] as String? ?? '',
      timeMode: rawMode == 'local' ? 'local' : 'utc',
    );
  }

  Map<String, dynamic> toJson() => {
        if (startDate.isNotEmpty) 'start_date': startDate,
        if (endDate.isNotEmpty) 'end_date': endDate,
        if (daysOfWeek.isNotEmpty) 'days_of_week': daysOfWeek,
        if (startHhmm.isNotEmpty) 'start_hhmm': startHhmm,
        if (endHhmm.isNotEmpty) 'end_hhmm': endHhmm,
        if (timeMode.isNotEmpty) 'time_mode': timeMode,
      };
}

class ClockConfigSpec {
  final String mode;
  final String style;
  final bool format24h;
  final bool showSeconds;
  final bool showDate;
  final String dateFormat;
  final String timezone;
  final String bgColor;
  final String textColor;
  final String accentColor;
  final String title;

  const ClockConfigSpec({
    this.mode = 'analog',
    this.style = 'classic',
    this.format24h = true,
    this.showSeconds = true,
    this.showDate = true,
    this.dateFormat = 'weekday_date',
    this.timezone = 'local',
    this.bgColor = '#0f172a',
    this.textColor = '#f8fafc',
    this.accentColor = '#38bdf8',
    this.title = '',
  });

  factory ClockConfigSpec.fromJson(Map<String, dynamic> json) {
    final m = (json['mode'] as String?)?.trim() ?? '';
    final st = (json['style'] as String?)?.trim() ?? '';
    final df = (json['date_format'] as String?)?.trim() ?? '';
    final tz = (json['timezone'] as String?)?.trim() ?? '';
    final bg = (json['bg_color'] as String?)?.trim() ?? '';
    final tc = (json['text_color'] as String?)?.trim() ?? '';
    final ac = (json['accent_color'] as String?)?.trim() ?? '';
    return ClockConfigSpec(
      mode: m.isNotEmpty ? m : 'analog',
      style: st.isNotEmpty ? st : 'classic',
      format24h: json['format_24h'] as bool? ?? true,
      showSeconds: json['show_seconds'] as bool? ?? true,
      showDate: json['show_date'] as bool? ?? true,
      dateFormat: df.isNotEmpty ? df : 'weekday_date',
      timezone: tz.isNotEmpty ? tz : 'local',
      bgColor: bg.isNotEmpty ? bg : '#0f172a',
      textColor: tc.isNotEmpty ? tc : '#f8fafc',
      accentColor: ac.isNotEmpty ? ac : '#38bdf8',
      title: json['title'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'style': style,
        'format_24h': format24h,
        'show_seconds': showSeconds,
        'show_date': showDate,
        'date_format': dateFormat,
        'timezone': timezone,
        'bg_color': bgColor,
        'text_color': textColor,
        'accent_color': accentColor,
        if (title.isNotEmpty) 'title': title,
      };
}

class PlaylistItemSpec {
  final String id;
  final String? mediaId;
  final String type;
  final int durationMs;
  final bool infinite;
  final int order;
  final String transition;
  final String transitionDirection;
  final bool transitionOverride;
  final bool? audioEnabled;
  final bool? interactiveOverride;
  final String? url;
  final String? dataSourceId;
  final String widgetLayout;
  final String? widgetTitle;
  final String? wayfinderBuildingId;
  final ItemScheduleRule? scheduleRule;
  final ClockConfigSpec? clockConfig;

  const PlaylistItemSpec({
    required this.id,
    this.mediaId,
    required this.type,
    required this.durationMs,
    this.infinite = false,
    required this.order,
    this.transition = '',
    this.transitionDirection = '',
    this.transitionOverride = false,
    this.audioEnabled,
    this.interactiveOverride,
    this.url,
    this.dataSourceId,
    this.widgetLayout = 'table',
    this.widgetTitle,
    this.wayfinderBuildingId,
    this.scheduleRule,
    this.clockConfig,
  });

  PlaylistItemSpec copyWith({bool? infinite}) => PlaylistItemSpec(
        id: id,
        mediaId: mediaId,
        type: type,
        durationMs: durationMs,
        infinite: infinite ?? this.infinite,
        order: order,
        transition: transition,
        transitionDirection: transitionDirection,
        transitionOverride: transitionOverride,
        audioEnabled: audioEnabled,
        interactiveOverride: interactiveOverride,
        url: url,
        dataSourceId: dataSourceId,
        widgetLayout: widgetLayout,
        widgetTitle: widgetTitle,
        wayfinderBuildingId: wayfinderBuildingId,
        scheduleRule: scheduleRule,
        clockConfig: clockConfig,
      );

  factory PlaylistItemSpec.fromJson(Map<String, dynamic> json) {
    final rawLayout = (json['widget_layout'] as String?)?.trim() ?? '';
    return PlaylistItemSpec(
      id: json['id'] as String? ?? '',
      mediaId: json['media_id'] as String?,
      type: json['type'] as String? ?? 'image',
      durationMs: (json['duration_ms'] as num?)?.toInt() ?? 10000,
      infinite: json['infinite'] as bool? ?? false,
      order: (json['order'] as num?)?.toInt() ?? 0,
      transition: json['transition'] as String? ?? '',
      transitionDirection: json['transition_direction'] as String? ?? '',
      transitionOverride: json['transition_override'] as bool? ?? false,
      audioEnabled: json['audio_enabled'] as bool?,
      interactiveOverride: json['interactive_override'] as bool?,
      url: json['url'] as String?,
      dataSourceId: json['data_source_id'] as String?,
      widgetLayout: rawLayout.isNotEmpty ? rawLayout : 'table',
      widgetTitle: json['widget_title'] as String?,
      wayfinderBuildingId: json['wayfinder_building_id'] as String?,
      scheduleRule: json['schedule_rule'] != null
          ? ItemScheduleRule.fromJson(
              json['schedule_rule'] as Map<String, dynamic>,
            )
          : null,
      clockConfig: json['clock_config'] != null
          ? ClockConfigSpec.fromJson(
              json['clock_config'] as Map<String, dynamic>,
            )
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (mediaId != null) 'media_id': mediaId,
        'type': type,
        'duration_ms': durationMs,
        if (infinite) 'infinite': true,
        'order': order,
        if (transition.isNotEmpty) 'transition': transition,
        if (transitionDirection.isNotEmpty)
          'transition_direction': transitionDirection,
        if (transitionOverride) 'transition_override': transitionOverride,
        if (audioEnabled != null) 'audio_enabled': audioEnabled,
        if (interactiveOverride != null)
          'interactive_override': interactiveOverride,
        if (url != null) 'url': url,
        if (dataSourceId != null && dataSourceId!.isNotEmpty)
          'data_source_id': dataSourceId,
        if (widgetLayout.isNotEmpty && widgetLayout != 'table')
          'widget_layout': widgetLayout,
        if (widgetTitle != null && widgetTitle!.isNotEmpty)
          'widget_title': widgetTitle,
        if (wayfinderBuildingId != null && wayfinderBuildingId!.isNotEmpty)
          'wayfinder_building_id': wayfinderBuildingId,
        if (scheduleRule != null) 'schedule_rule': scheduleRule!.toJson(),
        if (clockConfig != null) 'clock_config': clockConfig!.toJson(),
      };
}

class AssetSpec {
  final String id;
  final String filename;
  final String mimeType;
  final int sizeBytes;
  final int durationMs;
  final String sha256Hash;
  final String? sha384Hash;
  final String hashAlg;
  final String downloadPath;
  final List<String> tags;
  final bool hasAudio;
  final ChromaKeySpec? chromaKey;
  final String? validFrom;
  final String? expiresAt;
  final List<String> impressionUrls;
  final String? nurl;
  final Map<String, dynamic>? pluginWidgetContext;

  const AssetSpec({
    required this.id,
    required this.filename,
    required this.mimeType,
    required this.sizeBytes,
    required this.durationMs,
    required this.sha256Hash,
    this.sha384Hash,
    this.hashAlg = 'sha256',
    required this.downloadPath,
    this.tags = const [],
    this.hasAudio = false,
    this.chromaKey,
    this.validFrom,
    this.expiresAt,
    this.impressionUrls = const [],
    this.nurl,
    this.pluginWidgetContext,
  });

  factory AssetSpec.fromJson(Map<String, dynamic> json) {
    final rawAlg = (json['hash_alg'] as String?)?.trim().toLowerCase() ?? '';
    return AssetSpec(
      id: json['id'] as String? ?? '',
      filename: json['filename'] as String? ?? '',
      mimeType: json['mime_type'] as String? ?? 'application/octet-stream',
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      durationMs: (json['duration_ms'] as num?)?.toInt() ?? 0,
      sha256Hash: json['sha256_hash'] as String? ?? '',
      sha384Hash: (json['sha384_hash'] as String?)?.trim().isNotEmpty == true
          ? (json['sha384_hash'] as String).trim()
          : null,
      hashAlg: rawAlg.isNotEmpty ? rawAlg : 'sha256',
      downloadPath: json['download_path'] as String? ?? '',
      tags: ((json['tags'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      hasAudio: json['has_audio'] as bool? ?? false,
      chromaKey: json['chroma_key'] != null
          ? ChromaKeySpec.fromJson(json['chroma_key'] as Map<String, dynamic>)
          : null,
      validFrom: (json['valid_from'] as String?)?.trim().isNotEmpty == true
          ? (json['valid_from'] as String).trim()
          : null,
      expiresAt: (json['expires_at'] as String?)?.trim().isNotEmpty == true
          ? (json['expires_at'] as String).trim()
          : null,
      impressionUrls: ((json['impression_urls'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      pluginWidgetContext: json['plugin_widget_context'] is Map
          ? Map<String, dynamic>.from(json['plugin_widget_context'] as Map)
          : null,
      nurl: (json['nurl'] as String?)?.trim().isNotEmpty == true
          ? (json['nurl'] as String).trim()
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'filename': filename,
        'mime_type': mimeType,
        'size_bytes': sizeBytes,
        'duration_ms': durationMs,
        'sha256_hash': sha256Hash,
        if (sha384Hash != null && sha384Hash!.isNotEmpty) 'sha384_hash': sha384Hash,
        if (hashAlg != 'sha256') 'hash_alg': hashAlg,
        'download_path': downloadPath,
        if (tags.isNotEmpty) 'tags': tags,
        if (hasAudio) 'has_audio': hasAudio,
        if (chromaKey != null) 'chroma_key': chromaKey!.toJson(),
        if (validFrom != null && validFrom!.isNotEmpty) 'valid_from': validFrom,
        if (expiresAt != null && expiresAt!.isNotEmpty) 'expires_at': expiresAt,
        if (impressionUrls.isNotEmpty) 'impression_urls': impressionUrls,
        if (pluginWidgetContext != null)
          'plugin_widget_context': pluginWidgetContext,
        if (nurl != null && nurl!.isNotEmpty) 'nurl': nurl,
      };
}

class BezelConfigSpec {
  final double topMm;
  final double rightMm;
  final double bottomMm;
  final double leftMm;
  final int totalCanvasWidthPx;
  final int totalCanvasHeightPx;

  const BezelConfigSpec({
    this.topMm = 0,
    this.rightMm = 0,
    this.bottomMm = 0,
    this.leftMm = 0,
    this.totalCanvasWidthPx = 0,
    this.totalCanvasHeightPx = 0,
  });

  factory BezelConfigSpec.fromJson(Map<String, dynamic> json) {
    return BezelConfigSpec(
      topMm: (json['top_mm'] as num?)?.toDouble() ?? 0,
      rightMm: (json['right_mm'] as num?)?.toDouble() ?? 0,
      bottomMm: (json['bottom_mm'] as num?)?.toDouble() ?? 0,
      leftMm: (json['left_mm'] as num?)?.toDouble() ?? 0,
      totalCanvasWidthPx: (json['total_canvas_width_px'] as num?)?.toInt() ?? 0,
      totalCanvasHeightPx: (json['total_canvas_height_px'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        if (topMm != 0) 'top_mm': topMm,
        if (rightMm != 0) 'right_mm': rightMm,
        if (bottomMm != 0) 'bottom_mm': bottomMm,
        if (leftMm != 0) 'left_mm': leftMm,
        if (totalCanvasWidthPx != 0) 'total_canvas_width_px': totalCanvasWidthPx,
        if (totalCanvasHeightPx != 0)
          'total_canvas_height_px': totalCanvasHeightPx,
      };
}

class DisplayOutputSpec {
  final String id;
  final String outputPort;
  final String name;
  final String templateId;
  final String playlistId;
  final String resolution;
  final String orientation;
  final int xOffset;
  final int yOffset;
  final String mode;
  final BezelConfigSpec? bezelConfig;
  final bool enabled;
  final double cropX;
  final double cropY;
  final double cropW;
  final double cropH;

  const DisplayOutputSpec({
    required this.id,
    required this.outputPort,
    this.name = '',
    this.templateId = '',
    this.playlistId = '',
    this.resolution = '',
    this.orientation = 'landscape',
    this.xOffset = 0,
    this.yOffset = 0,
    this.mode = 'independent',
    this.bezelConfig,
    this.enabled = true,
    this.cropX = 0,
    this.cropY = 0,
    this.cropW = 0,
    this.cropH = 0,
  });

  factory DisplayOutputSpec.fromJson(Map<String, dynamic> json) {
    final rawMode = (json['mode'] as String?)?.trim() ?? '';
    return DisplayOutputSpec(
      id: json['id'] as String? ?? '',
      outputPort: json['output_port'] as String? ?? '',
      name: json['name'] as String? ?? '',
      templateId: json['template_id'] as String? ?? '',
      playlistId: json['playlist_id'] as String? ?? '',
      resolution: json['resolution'] as String? ?? '',
      orientation: json['orientation'] as String? ?? 'landscape',
      xOffset: (json['x_offset'] as num?)?.toInt() ?? 0,
      yOffset: (json['y_offset'] as num?)?.toInt() ?? 0,
      mode: rawMode.isNotEmpty ? rawMode : 'independent',
      bezelConfig: json['bezel_config'] != null
          ? BezelConfigSpec.fromJson(
              json['bezel_config'] as Map<String, dynamic>,
            )
          : null,
      enabled: json['enabled'] as bool? ?? true,
      cropX: (json['crop_x'] as num?)?.toDouble() ?? 0,
      cropY: (json['crop_y'] as num?)?.toDouble() ?? 0,
      cropW: (json['crop_w'] as num?)?.toDouble() ?? 0,
      cropH: (json['crop_h'] as num?)?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'output_port': outputPort,
        if (name.isNotEmpty) 'name': name,
        if (templateId.isNotEmpty) 'template_id': templateId,
        if (playlistId.isNotEmpty) 'playlist_id': playlistId,
        if (resolution.isNotEmpty) 'resolution': resolution,
        if (orientation.isNotEmpty) 'orientation': orientation,
        if (xOffset != 0) 'x_offset': xOffset,
        if (yOffset != 0) 'y_offset': yOffset,
        if (mode.isNotEmpty && mode != 'independent') 'mode': mode,
        if (bezelConfig != null) 'bezel_config': bezelConfig!.toJson(),
        'enabled': enabled,
        if (cropX != 0) 'crop_x': cropX,
        if (cropY != 0) 'crop_y': cropY,
        if (cropW != 0) 'crop_w': cropW,
        if (cropH != 0) 'crop_h': cropH,
      };
}

class VideoZoneDuckingSpec {
  final bool enabled;
  final int duckLevelPercent;
  final int fadeMs;

  const VideoZoneDuckingSpec({
    this.enabled = true,
    this.duckLevelPercent = 15,
    this.fadeMs = 800,
  });

  factory VideoZoneDuckingSpec.fromJson(Map<String, dynamic> json) =>
      VideoZoneDuckingSpec(
        enabled: json['enabled'] as bool? ?? true,
        duckLevelPercent:
            ((json['duck_level_percent'] as num?)?.toInt() ?? 15).clamp(0, 100),
        fadeMs: ((json['fade_ms'] as num?)?.toInt() ?? 800).clamp(50, 10000),
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'duck_level_percent': duckLevelPercent,
        'fade_ms': fadeMs,
      };
}

class AudioSourceSpec {
  final String type; // plugin_stream, stream, smart_feed, offline_playlist
  final String pluginId;
  final String channelId;
  final String streamUrl;
  final String smartFeedUrl;
  final String apiToken;
  final String mode; // icy_live, track_by_track, offline_fallback

  const AudioSourceSpec({
    this.type = 'stream',
    this.pluginId = '',
    this.channelId = '',
    this.streamUrl = '',
    this.smartFeedUrl = '',
    this.apiToken = '',
    this.mode = 'icy_live',
  });

  String get sourceIdentifier =>
      pluginId.isNotEmpty && channelId.isNotEmpty
          ? '$pluginId:$channelId'
          : (pluginId.isNotEmpty ? pluginId : streamUrl);

  factory AudioSourceSpec.fromJson(Map<String, dynamic> json) => AudioSourceSpec(
        type: (json['type'] as String?)?.isNotEmpty == true
            ? (json['type'] as String)
            : 'stream',
        pluginId: json['plugin_id'] as String? ?? '',
        channelId: json['channel_id'] as String? ?? '',
        streamUrl: json['stream_url'] as String? ?? '',
        smartFeedUrl: json['smart_feed_url'] as String? ?? '',
        apiToken: json['api_token'] as String? ?? '',
        mode: (json['mode'] as String?)?.isNotEmpty == true
            ? (json['mode'] as String)
            : 'icy_live',
      );

  Map<String, dynamic> toJson() => {
        'type': type,
        if (pluginId.isNotEmpty) 'plugin_id': pluginId,
        if (channelId.isNotEmpty) 'channel_id': channelId,
        if (streamUrl.isNotEmpty) 'stream_url': streamUrl,
        if (smartFeedUrl.isNotEmpty) 'smart_feed_url': smartFeedUrl,
        if (apiToken.isNotEmpty) 'api_token': apiToken,
        'mode': mode,
      };
}

class AudioDaypartingScheduleSpec {
  final String id;
  final List<int> daysOfWeek;
  final String startTime;
  final String endTime;
  final int? volumePercent;
  final AudioSourceSpec source;

  const AudioDaypartingScheduleSpec({
    required this.id,
    this.daysOfWeek = const [0, 1, 2, 3, 4, 5, 6],
    this.startTime = '00:00',
    this.endTime = '23:59',
    this.volumePercent,
    required this.source,
  });

  factory AudioDaypartingScheduleSpec.fromJson(Map<String, dynamic> json) =>
      AudioDaypartingScheduleSpec(
        id: json['id'] as String? ?? '',
        daysOfWeek: ((json['days_of_week'] as List<dynamic>?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
        startTime: json['start_time'] as String? ?? '00:00',
        endTime: json['end_time'] as String? ?? '23:59',
        volumePercent: (json['volume_percent'] as num?)?.toInt(),
        source: AudioSourceSpec.fromJson(
          (json['source'] as Map<String, dynamic>?) ?? const {},
        ),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'days_of_week': daysOfWeek,
        'start_time': startTime,
        'end_time': endTime,
        if (volumePercent != null) 'volume_percent': volumePercent,
        'source': source.toJson(),
      };
}

class JingleTriggerSpec {
  final String type; // interval | fixed_time
  final int everyMinutes;
  final List<String> activeWindow;
  final List<String> times;

  const JingleTriggerSpec({
    this.type = 'interval',
    this.everyMinutes = 20,
    this.activeWindow = const [],
    this.times = const [],
  });

  factory JingleTriggerSpec.fromJson(Map<String, dynamic> json) =>
      JingleTriggerSpec(
        type: (json['type'] as String?)?.isNotEmpty == true
            ? (json['type'] as String)
            : 'interval',
        everyMinutes: ((json['every_minutes'] as num?)?.toInt() ?? 20).clamp(1, 1440),
        activeWindow: ((json['active_window'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        times: ((json['times'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'type': type,
        if (everyMinutes > 0) 'every_minutes': everyMinutes,
        if (activeWindow.isNotEmpty) 'active_window': activeWindow,
        if (times.isNotEmpty) 'times': times,
      };
}

class JingleTransitionSpec {
  final String strategy; // ducking | crossfade | icy_boundary_timeshift
  final int maxWaitTimeoutSec;
  final String fallbackStrategy; // ducking | crossfade
  final int fadeOutMs;
  final int fadeInMs;
  final int duckLevelPercent;

  const JingleTransitionSpec({
    this.strategy = 'ducking',
    this.maxWaitTimeoutSec = 240,
    this.fallbackStrategy = 'ducking',
    this.fadeOutMs = 800,
    this.fadeInMs = 1000,
    this.duckLevelPercent = 18,
  });

  factory JingleTransitionSpec.fromJson(Map<String, dynamic> json) =>
      JingleTransitionSpec(
        strategy: (json['strategy'] as String?)?.isNotEmpty == true
            ? (json['strategy'] as String)
            : 'ducking',
        maxWaitTimeoutSec:
            ((json['max_wait_timeout_sec'] as num?)?.toInt() ?? 240).clamp(5, 1800),
        fallbackStrategy: (json['fallback_strategy'] as String?)?.isNotEmpty == true
            ? (json['fallback_strategy'] as String)
            : 'ducking',
        fadeOutMs: ((json['fade_out_ms'] as num?)?.toInt() ?? 800).clamp(0, 10000),
        fadeInMs: ((json['fade_in_ms'] as num?)?.toInt() ?? 1000).clamp(0, 10000),
        duckLevelPercent:
            ((json['duck_level_percent'] as num?)?.toInt() ?? 18).clamp(0, 100),
      );

  Map<String, dynamic> toJson() => {
        'strategy': strategy,
        'max_wait_timeout_sec': maxWaitTimeoutSec,
        'fallback_strategy': fallbackStrategy,
        'fade_out_ms': fadeOutMs,
        'fade_in_ms': fadeInMs,
        'duck_level_percent': duckLevelPercent,
      };
}

class JingleRuleSpec {
  final String id;
  final String assetId;
  final String sha256;
  final String url;
  final int durationMs;
  final double? loudnessLufs;
  final JingleTriggerSpec trigger;
  final JingleTransitionSpec transition;

  const JingleRuleSpec({
    required this.id,
    required this.assetId,
    required this.sha256,
    this.url = '',
    this.durationMs = 0,
    this.loudnessLufs,
    required this.trigger,
    required this.transition,
  });

  factory JingleRuleSpec.fromJson(Map<String, dynamic> json) => JingleRuleSpec(
        id: json['id'] as String? ?? '',
        assetId: json['asset_id'] as String? ?? '',
        sha256: json['sha256'] as String? ?? '',
        url: json['url'] as String? ?? '',
        durationMs: (json['duration_ms'] as num?)?.toInt() ?? 0,
        loudnessLufs: (json['loudness_lufs'] as num?)?.toDouble(),
        trigger: JingleTriggerSpec.fromJson(
          (json['trigger'] as Map<String, dynamic>?) ?? const {},
        ),
        transition: JingleTransitionSpec.fromJson(
          (json['transition'] as Map<String, dynamic>?) ?? const {},
        ),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'asset_id': assetId,
        'sha256': sha256,
        if (url.isNotEmpty) 'url': url,
        if (durationMs > 0) 'duration_ms': durationMs,
        if (loudnessLufs != null) 'loudness_lufs': loudnessLufs,
        'trigger': trigger.toJson(),
        'transition': transition.toJson(),
      };
}

class AudioFallbackTrackSpec {
  final String assetId;
  final String sha256;
  final String url;
  final int durationMs;
  final double? loudnessLufs;

  const AudioFallbackTrackSpec({
    required this.assetId,
    required this.sha256,
    this.url = '',
    this.durationMs = 0,
    this.loudnessLufs,
  });

  factory AudioFallbackTrackSpec.fromJson(Map<String, dynamic> json) =>
      AudioFallbackTrackSpec(
        assetId: json['asset_id'] as String? ?? '',
        sha256: json['sha256'] as String? ?? '',
        url: json['url'] as String? ?? '',
        durationMs: (json['duration_ms'] as num?)?.toInt() ?? 0,
        loudnessLufs: (json['loudness_lufs'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'asset_id': assetId,
        'sha256': sha256,
        if (url.isNotEmpty) 'url': url,
        if (durationMs > 0) 'duration_ms': durationMs,
        if (loudnessLufs != null) 'loudness_lufs': loudnessLufs,
      };
}

class OfflineFallbackSpec {
  final int triggerAfterOfflineSec;
  final int recoveryStableSec;
  final bool shuffle;
  final List<AudioFallbackTrackSpec> tracks;

  const OfflineFallbackSpec({
    this.triggerAfterOfflineSec = 8,
    this.recoveryStableSec = 10,
    this.shuffle = true,
    this.tracks = const [],
  });

  factory OfflineFallbackSpec.fromJson(Map<String, dynamic> json) =>
      OfflineFallbackSpec(
        triggerAfterOfflineSec:
            ((json['trigger_after_offline_sec'] as num?)?.toInt() ?? 8)
                .clamp(1, 300),
        recoveryStableSec:
            ((json['recovery_stable_sec'] as num?)?.toInt() ?? 10).clamp(1, 300),
        shuffle: json['shuffle'] as bool? ?? true,
        tracks: ((json['tracks'] as List<dynamic>?) ?? const [])
            .map((e) => AudioFallbackTrackSpec.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'trigger_after_offline_sec': triggerAfterOfflineSec,
        'recovery_stable_sec': recoveryStableSec,
        'shuffle': shuffle,
        if (tracks.isNotEmpty) 'tracks': tracks.map((t) => t.toJson()).toList(),
      };
}

class AudioLayerSpec {
  final bool enabled;
  final int masterVolume;
  final double targetLufs;
  final VideoZoneDuckingSpec? videoZoneDucking;
  final List<AudioDaypartingScheduleSpec> daypartingSchedules;
  final List<JingleRuleSpec> jingleRules;
  final OfflineFallbackSpec? offlineFallback;

  const AudioLayerSpec({
    this.enabled = false,
    this.masterVolume = 75,
    this.targetLufs = -16.0,
    this.videoZoneDucking,
    this.daypartingSchedules = const [],
    this.jingleRules = const [],
    this.offlineFallback,
  });

  factory AudioLayerSpec.fromJson(Map<String, dynamic> json) => AudioLayerSpec(
        enabled: json['enabled'] as bool? ?? false,
        masterVolume: ((json['master_volume'] as num?)?.toInt() ?? 75).clamp(0, 100),
        targetLufs: (json['target_lufs'] as num?)?.toDouble() ?? -16.0,
        videoZoneDucking: json['video_zone_ducking'] != null
            ? VideoZoneDuckingSpec.fromJson(
                json['video_zone_ducking'] as Map<String, dynamic>,
              )
            : null,
        daypartingSchedules:
            ((json['dayparting_schedules'] as List<dynamic>?) ?? const [])
                .map(
                  (e) => AudioDaypartingScheduleSpec.fromJson(
                    e as Map<String, dynamic>,
                  ),
                )
                .toList(),
        jingleRules: ((json['jingle_rules'] as List<dynamic>?) ?? const [])
            .map((e) => JingleRuleSpec.fromJson(e as Map<String, dynamic>))
            .toList(),
        offlineFallback: json['offline_fallback'] != null
            ? OfflineFallbackSpec.fromJson(
                json['offline_fallback'] as Map<String, dynamic>,
              )
            : null,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'master_volume': masterVolume,
        'target_lufs': targetLufs,
        if (videoZoneDucking != null)
          'video_zone_ducking': videoZoneDucking!.toJson(),
        if (daypartingSchedules.isNotEmpty)
          'dayparting_schedules':
              daypartingSchedules.map((d) => d.toJson()).toList(),
        if (jingleRules.isNotEmpty)
          'jingle_rules': jingleRules.map((j) => j.toJson()).toList(),
        if (offlineFallback != null)
          'offline_fallback': offlineFallback!.toJson(),
      };
}

class AudioTelemetrySnapshot {
  final String status; // playing_live | offline_fallback | smart_feed | paused | idle
  final String sourceId;
  final String currentTrackTitle;
  final int volumePercent;
  final bool muted;
  final int timeshiftLagSec;
  final bool offlineFallbackActive;
  final int streamReconnectCount24h;
  final String jingleState;

  const AudioTelemetrySnapshot({
    this.status = 'idle',
    this.sourceId = '',
    this.currentTrackTitle = '',
    this.volumePercent = 75,
    this.muted = false,
    this.timeshiftLagSec = 0,
    this.offlineFallbackActive = false,
    this.streamReconnectCount24h = 0,
    this.jingleState = 'idle',
  });

  Map<String, dynamic> toJson() => {
        'status': status,
        'source_id': sourceId,
        'current_track_title': currentTrackTitle,
        'volume_percent': volumePercent,
        'muted': muted,
        'timeshift_lag_sec': timeshiftLagSec,
        'offline_fallback_active': offlineFallbackActive,
        'stream_reconnect_count_24h': streamReconnectCount24h,
        'jingle_state': jingleState,
      };
}
