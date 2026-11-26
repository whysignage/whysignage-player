import 'dart:async';

import '../../features/player/interactive_controller.dart';

enum EdgeSensorKind {
  visionAnonymous,
  voiceLocal,
  proximity,
  ambient,
}

String sensorKindWireName(EdgeSensorKind kind) {
  switch (kind) {
    case EdgeSensorKind.visionAnonymous:
      return 'vision_anonymous';
    case EdgeSensorKind.voiceLocal:
      return 'voice_local';
    case EdgeSensorKind.proximity:
      return 'proximity';
    case EdgeSensorKind.ambient:
      return 'ambient';
  }
}

class GdprViolationException implements Exception {
  final String forbiddenKey;
  const GdprViolationException(this.forbiddenKey);

  @override
  String toString() =>
      'GdprViolationException: forbidden PII attribute "$forbiddenKey"';
}

/// Strictly validates anonymous Edge AI / sensor telemetry to guarantee GDPR privacy-by-design.
class GdprPrivacyFilter {
  static const forbiddenPiiKeys = <String>{
    'face_image',
    'raw_audio',
    'person_name',
    'biometric_template',
    'email',
    'phone',
  };

  static const allowedKeys = <String>{
    'device_id',
    'zone_id',
    'sensor_kind',
    'occupancy_count',
    'dwell_ms_avg',
    'intent',
    'ambient_lux',
    'proximity_cm',
    'occurred_at_utc',
  };

  static Map<String, dynamic> sanitize(Map<String, dynamic> raw) {
    for (final k in raw.keys) {
      if (forbiddenPiiKeys.contains(k)) {
        throw GdprViolationException(k);
      }
    }
    return {
      for (final entry in raw.entries)
        if (allowedKeys.contains(entry.key)) entry.key: entry.value,
    };
  }
}

class AnonymousEdgeEvent {
  final String deviceId;
  final String zoneId;
  final EdgeSensorKind sensorKind;
  final int occupancyCount;
  final int dwellMsAvg;
  final String? intent;
  final double? ambientLux;
  final double? proximityCm;
  final DateTime occurredAtUtc;

  const AnonymousEdgeEvent({
    required this.deviceId,
    this.zoneId = 'main',
    required this.sensorKind,
    this.occupancyCount = 0,
    this.dwellMsAvg = 0,
    this.intent,
    this.ambientLux,
    this.proximityCm,
    required this.occurredAtUtc,
  });

  Map<String, dynamic> toJson() => {
        'device_id': deviceId,
        'zone_id': zoneId,
        'sensor_kind': sensorKindWireName(sensorKind),
        'occupancy_count': occupancyCount,
        'dwell_ms_avg': dwellMsAvg,
        if (intent != null && intent!.isNotEmpty) 'intent': intent,
        if (ambientLux != null) 'ambient_lux': ambientLux,
        if (proximityCm != null) 'proximity_cm': proximityCm,
        'occurred_at_utc': occurredAtUtc.toUtc().toIso8601String(),
      };
}

abstract class EdgeSensorPlugin {
  String get pluginId;
  EdgeSensorKind get kind;
  Future<void> start(void Function(Map<String, dynamic> rawEvent) emit);
  Future<void> stop();
}

/// Manages local AI Edge & sensor plugins (ONNX/OpenCV vision, Whisper/Ollama voice, hardware).
class EdgePluginRegistry {
  final List<EdgeSensorPlugin> _plugins = [];
  final StreamController<AnonymousEdgeEvent> _controller =
      StreamController<AnonymousEdgeEvent>.broadcast();

  Stream<AnonymousEdgeEvent> get events => _controller.stream;
  List<EdgeSensorPlugin> get registeredPlugins => List.unmodifiable(_plugins);

  void register(EdgeSensorPlugin plugin) {
    _plugins.add(plugin);
  }

  Future<void> startAll() async {
    for (final plugin in _plugins) {
      await plugin.start((raw) => ingestRaw(plugin.kind, raw));
    }
  }

  Future<void> stopAll() async {
    for (final plugin in _plugins) {
      await plugin.stop();
    }
  }

  AnonymousEdgeEvent ingestRaw(
    EdgeSensorKind kind,
    Map<String, dynamic> rawPayload,
  ) {
    final clean = GdprPrivacyFilter.sanitize(rawPayload);
    final ev = AnonymousEdgeEvent(
      deviceId: clean['device_id']?.toString() ?? 'local-device',
      zoneId: clean['zone_id']?.toString() ?? 'main',
      sensorKind: kind,
      occupancyCount: (clean['occupancy_count'] as num?)?.toInt() ?? 0,
      dwellMsAvg: (clean['dwell_ms_avg'] as num?)?.toInt() ?? 0,
      intent: clean['intent']?.toString(),
      ambientLux: (clean['ambient_lux'] as num?)?.toDouble(),
      proximityCm: (clean['proximity_cm'] as num?)?.toDouble(),
      occurredAtUtc: DateTime.tryParse(clean['occurred_at_utc']?.toString() ?? '') ??
          DateTime.now().toUtc(),
    );
    _controller.add(ev);
    return ev;
  }

  Future<void> dispose() async {
    await stopAll();
    await _controller.close();
  }
}

/// Translates offline local voice intents into allowlist-enforced whysignage:// actions.
class LocalVoiceIntentRouter {
  final InteractiveController interactiveController;

  const LocalVoiceIntentRouter(this.interactiveController);

  bool routeIntent(
    String intent, {
    String sourceZoneId = 'main',
    required List<String> allowedActions,
  }) {
    final trimmed = intent.trim();
    if (trimmed.startsWith('wayfinder:')) {
      final bldg = trimmed.substring('wayfinder:'.length).trim();
      return interactiveController.handleDeeplink(
        Uri.parse('whysignage://wayfinder/open?building=$bldg'),
        sourceZoneId: sourceZoneId,
        allowedActions: allowedActions,
      );
    }
    if (trimmed.startsWith('locale:')) {
      final lang = trimmed.substring('locale:'.length).trim();
      return interactiveController.handleDeeplink(
        Uri.parse('whysignage://locale/set?lang=$lang'),
        sourceZoneId: sourceZoneId,
        allowedActions: allowedActions,
      );
    }
    if (trimmed.startsWith('playlist:')) {
      final pid = trimmed.substring('playlist:'.length).trim();
      return interactiveController.handleDeeplink(
        Uri.parse('whysignage://playlist/switch?zone=$sourceZoneId&id=$pid'),
        sourceZoneId: sourceZoneId,
        allowedActions: allowedActions,
      );
    }
    return false;
  }
}
