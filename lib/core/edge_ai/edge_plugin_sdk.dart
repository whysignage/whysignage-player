import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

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

EdgeSensorKind? parseSensorKindWireName(String? raw) {
  switch ((raw ?? '').trim().toLowerCase()) {
    case 'vision_anonymous':
    case 'vision':
      return EdgeSensorKind.visionAnonymous;
    case 'voice_local':
    case 'voice':
      return EdgeSensorKind.voiceLocal;
    case 'proximity':
      return EdgeSensorKind.proximity;
    case 'ambient':
      return EdgeSensorKind.ambient;
    default:
      return null;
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
    final resolvedKind =
        parseSensorKindWireName(clean['sensor_kind']?.toString()) ?? kind;
    final ev = AnonymousEdgeEvent(
      deviceId: clean['device_id']?.toString() ?? 'local-device',
      zoneId: clean['zone_id']?.toString() ?? 'main',
      sensorKind: resolvedKind,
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
      final raw = trimmed.substring('wayfinder:'.length).trim();
      final parts = raw.split(':');
      final bldg = Uri.encodeQueryComponent(parts.first.trim());
      final dest = parts.length > 1 ? parts.sublist(1).join(':').trim() : '';
      final destQuery =
          dest.isNotEmpty ? '&dest=${Uri.encodeQueryComponent(dest)}' : '';
      return interactiveController.handleDeeplink(
        Uri.parse('whysignage://wayfinder/open?building=$bldg$destQuery'),
        sourceZoneId: sourceZoneId,
        allowedActions: allowedActions,
      );
    }
    if (trimmed.startsWith('locale:')) {
      final lang = Uri.encodeQueryComponent(trimmed.substring('locale:'.length).trim());
      return interactiveController.handleDeeplink(
        Uri.parse('whysignage://locale/set?lang=$lang'),
        sourceZoneId: sourceZoneId,
        allowedActions: allowedActions,
      );
    }
    if (trimmed.startsWith('playlist:')) {
      final pid = Uri.encodeQueryComponent(trimmed.substring('playlist:'.length).trim());
      return interactiveController.handleDeeplink(
        Uri.parse(
          'whysignage://playlist/switch?zone=${Uri.encodeQueryComponent(sourceZoneId)}&id=$pid',
        ),
        sourceZoneId: sourceZoneId,
        allowedActions: allowedActions,
      );
    }
    return false;
  }
}

/// Dispatches GDPR-safe local Edge AI voice intents and anonymous proximity/presence events into InteractiveController.
class EdgeAiReactiveBridge {
  const EdgeAiReactiveBridge._();

  static bool handleEvent(
    AnonymousEdgeEvent event, {
    required InteractiveController? controller,
    required List<String> allowedActions,
  }) {
    if (controller == null) return false;
    final intent = (event.intent ?? '').trim();
    if (intent.isNotEmpty) {
      return LocalVoiceIntentRouter(controller).routeIntent(
        intent,
        sourceZoneId: event.zoneId,
        allowedActions: allowedActions,
      );
    }
    if ((event.sensorKind == EdgeSensorKind.proximity ||
            event.sensorKind == EdgeSensorKind.visionAnonymous) &&
        event.occupancyCount > 0) {
      controller.touchActivity(zoneId: event.zoneId, eventType: 'edge_presence');
      return true;
    }
    return false;
  }
}

/// EdgeSensorPlugin adapter for local edge sensors & AI processes (GDPR-sanitized before telemetry).
class LocalWebhookEdgeSensorPlugin implements EdgeSensorPlugin {
  @override
  final String pluginId;
  @override
  final EdgeSensorKind kind;

  void Function(Map<String, dynamic> rawEvent)? _emit;

  LocalWebhookEdgeSensorPlugin({
    this.pluginId = 'whysignage-local-edge',
    this.kind = EdgeSensorKind.proximity,
  });

  @override
  Future<void> start(void Function(Map<String, dynamic> rawEvent) emit) async {
    _emit = emit;
  }

  void pushRawSample(Map<String, dynamic> rawEvent) {
    _emit?.call(rawEvent);
  }

  @override
  Future<void> stop() async {
    _emit = null;
  }
}

/// Validates that an endpoint targets only loopback or RFC1918 LAN addresses (no cloud egress).
bool isLocalOnlyEndpoint(Uri? uri) {
  if (uri == null) return false;
  if (uri.scheme != 'http' && uri.scheme != 'https') return false;
  var host = uri.host.trim().toLowerCase();
  if (host.isEmpty) return false;
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
    return true;
  }
  final parsed = InternetAddress.tryParse(host);
  if (parsed == null) return false;
  final raw = parsed.rawAddress;
  if (parsed.type == InternetAddressType.IPv4 && raw.length == 4) {
    if (raw[0] == 10) return true;
    if (raw[0] == 172 && raw[1] >= 16 && raw[1] <= 31) return true;
    if (raw[0] == 192 && raw[1] == 168) return true;
    if (raw[0] == 127) return true;
    return false;
  }
  if (parsed.type == InternetAddressType.IPv6 && raw.length == 16) {
    final isLoopback = raw.take(15).every((b) => b == 0) && raw[15] == 1;
    if (isLoopback) return true;
    if ((raw[0] & 0xfe) == 0xfc) return true; // ULA fc00::/7
  }
  return false;
}

class VoiceKioskResult {
  final String transcript;
  final String answer;
  final String? intent;
  final bool intentExecuted;

  const VoiceKioskResult({
    required this.transcript,
    required this.answer,
    this.intent,
    this.intentExecuted = false,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'transcript': transcript,
        'answer': answer,
        if (intent != null && intent!.isNotEmpty) 'intent': intent,
        'intent_executed': intentExecuted,
      };
}

abstract class VoiceAudioRecorder {
  bool get isRecording;
  Future<void> start();
  Future<Uint8List> stop();
  Future<void> dispose();
}

/// Captures push-to-talk 16 kHz mono WAV audio into an ephemeral temp file deleted right after stop().
class ProcessVoiceAudioRecorder implements VoiceAudioRecorder {
  Process? _proc;
  File? _tempFile;
  bool _recording = false;

  @override
  bool get isRecording => _recording;

  @override
  Future<void> start() async {
    if (_recording) return;
    final tmpDir = await Directory.systemTemp.createTemp('ws_voice_');
    final wav = File('${tmpDir.path}/capture.wav');
    _tempFile = wav;

    Process? proc;
    if (Platform.isLinux) {
      proc = await _tryStart('arecord', ['-f', 'S16_LE', '-r', '16000', '-c', '1', wav.path]);
      proc ??= await _tryStart('ffmpeg', ['-y', '-f', 'alsa', '-i', 'default', '-ar', '16000', '-ac', '1', wav.path]);
    } else if (Platform.isMacOS) {
      proc = await _tryStart('ffmpeg', ['-y', '-f', 'avfoundation', '-i', ':0', '-ar', '16000', '-ac', '1', wav.path]);
      proc ??= await _tryStart('rec', ['-r', '16000', '-c', '1', wav.path]);
    }
    if (proc == null) {
      await _cleanupTemp();
      throw StateError('No local microphone capture utility available (arecord/ffmpeg/rec)');
    }
    _proc = proc;
    _recording = true;
  }

  Future<Process?> _tryStart(String exe, List<String> args) async {
    try {
      return await Process.start(exe, args);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List> stop() async {
    final proc = _proc;
    _proc = null;
    _recording = false;
    if (proc != null) {
      proc.kill(ProcessSignal.sigint);
      try {
        await proc.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {
        proc.kill(ProcessSignal.sigkill);
      }
    }
    try {
      final file = _tempFile;
      if (file != null && await file.exists()) {
        return await file.readAsBytes();
      }
      return Uint8List(0);
    } finally {
      await _cleanupTemp();
    }
  }

  Future<void> _cleanupTemp() async {
    final file = _tempFile;
    _tempFile = null;
    if (file != null) {
      try {
        await file.parent.delete(recursive: true);
      } catch (_) {}
    }
  }

  @override
  Future<void> dispose() async {
    if (_recording) {
      await stop();
    } else {
      await _cleanupTemp();
    }
  }
}

/// Requests Android runtime permissions (`CAMERA` / `RECORD_AUDIO`) over `whysignage/window_control`.
class DeviceMediaPermissionBridge {
  static const MethodChannel defaultChannel =
      MethodChannel('whysignage/window_control');

  final MethodChannel _channel;
  final bool? isAndroidOverride;

  const DeviceMediaPermissionBridge([
    MethodChannel? channel,
    this.isAndroidOverride,
  ]) : _channel = channel ?? defaultChannel;

  Future<bool> ensurePermissions({
    bool camera = false,
    bool microphone = false,
  }) async {
    if (!camera && !microphone) return true;
    if (!(isAndroidOverride ?? Platform.isAndroid)) return true;
    final requested = <String>[
      if (camera) 'camera',
      if (microphone) 'microphone',
    ];
    try {
      final res = await _channel.invokeMapMethod<Object?, Object?>(
        'requestMediaPermissions',
        <String, dynamic>{'permissions': requested},
      );
      return res != null && res['granted'] == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// Native Android push-to-talk audio capture over MethodChannel `whysignage/window_control`.
class MethodChannelVoiceAudioRecorder implements VoiceAudioRecorder {
  static const MethodChannel defaultChannel =
      MethodChannel('whysignage/window_control');

  final MethodChannel _channel;
  bool _recording = false;

  MethodChannelVoiceAudioRecorder([MethodChannel? channel])
      : _channel = channel ?? defaultChannel;

  @override
  bool get isRecording => _recording;

  @override
  Future<void> start() async {
    if (_recording) return;
    await _channel.invokeMethod<dynamic>('startVoiceRecording');
    _recording = true;
  }

  @override
  Future<Uint8List> stop() async {
    if (!_recording) return Uint8List(0);
    _recording = false;
    final raw = await _channel.invokeMethod<dynamic>('stopVoiceRecording');
    if (raw is Uint8List) return raw;
    if (raw is List<int>) return Uint8List.fromList(raw);
    if (raw is List) {
      return Uint8List.fromList(raw.whereType<num>().map((n) => n.toInt()).toList());
    }
    return Uint8List(0);
  }

  @override
  Future<void> dispose() async {
    if (_recording) {
      try {
        await stop();
      } catch (_) {
        _recording = false;
      }
    }
  }
}

VoiceAudioRecorder createPlatformVoiceAudioRecorder({
  MethodChannel? channel,
  bool? isAndroidOverride,
}) {
  if (isAndroidOverride ?? Platform.isAndroid) {
    return MethodChannelVoiceAudioRecorder(channel);
  }
  return ProcessVoiceAudioRecorder();
}

/// Executes push-to-talk local Whisper transcription + local Ollama Q&A/intent routing with zero cloud egress.
class LocalVoiceKioskClient {
  final VoiceAudioRecorder recorder;
  final http.Client httpClient;
  final LocalVoiceIntentRouter? intentRouter;

  LocalVoiceKioskClient({
    VoiceAudioRecorder? recorder,
    http.Client? httpClient,
    this.intentRouter,
  })  : recorder = recorder ?? createPlatformVoiceAudioRecorder(),
        httpClient = httpClient ?? http.Client();

  Future<String> transcribeAudio({
    required Uint8List audioBytes,
    required Uri whisperEndpoint,
    String filename = 'kiosk-audio.wav',
  }) async {
    if (!isLocalOnlyEndpoint(whisperEndpoint)) {
      throw StateError('Blocked non-local Whisper endpoint: $whisperEndpoint');
    }
    final req = http.MultipartRequest('POST', whisperEndpoint)
      ..files.add(http.MultipartFile.fromBytes('file', audioBytes, filename: filename));
    final streamed = await httpClient.send(req).timeout(const Duration(seconds: 15));
    final resp = await http.Response.fromStream(streamed);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError('Local Whisper HTTP ${resp.statusCode}');
    }
    final body = resp.body.trim();
    if (body.isEmpty) return '';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        return (decoded['intent'] ?? decoded['text'] ?? '').toString().trim();
      }
    } catch (_) {}
    return body;
  }

  Future<({String answer, String? intent})> askOllama({
    required String question,
    required Uri ollamaEndpoint,
    String model = 'llama3.2:1b',
    String locale = 'it',
  }) async {
    if (!isLocalOnlyEndpoint(ollamaEndpoint)) {
      throw StateError('Blocked non-local Ollama endpoint: $ollamaEndpoint');
    }
    final target = ollamaEndpoint.replace(
      path: '/api/generate',
      query: null,
      fragment: null,
    );
    final prompt =
        'Reply strictly as JSON {"answer":"short reply in $locale","intent":"wayfinder:<poi>|locale:<code>|playlist:<id>|none"} for kiosk question: ${jsonEncode(question)}';
    final resp = await httpClient
        .post(
          target,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{
            'model': model,
            'prompt': prompt,
            'stream': false,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError('Local Ollama HTTP ${resp.statusCode}');
    }
    var raw = resp.body.trim();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['response'] != null) {
        raw = decoded['response'].toString().trim();
      }
    } catch (_) {}

    String answer = raw;
    String? intent;
    final match = RegExp(r'\{[\s\S]*\}').firstMatch(raw);
    if (match != null) {
      try {
        final obj = jsonDecode(match.group(0)!);
        if (obj is Map) {
          if (obj['answer'] != null) answer = obj['answer'].toString().trim();
          final rawIntent = (obj['intent'] ?? '').toString().trim();
          if (rawIntent.isNotEmpty && rawIntent != 'none' && rawIntent.contains(':')) {
            intent = rawIntent;
          }
        }
      } catch (_) {}
    }
    return (answer: answer, intent: intent);
  }

  Future<VoiceKioskResult> processTextQuestion({
    required String question,
    required Uri ollamaEndpoint,
    String model = 'llama3.2:1b',
    String locale = 'it',
    LocalVoiceIntentRouter? router,
    String sourceZoneId = 'main',
    List<String> allowedActions = const [],
  }) async {
    final trimmed = question.trim();
    final activeRouter = router ?? intentRouter;
    if (trimmed.startsWith('wayfinder:') ||
        trimmed.startsWith('locale:') ||
        trimmed.startsWith('playlist:')) {
      final ok = activeRouter?.routeIntent(
            trimmed,
            sourceZoneId: sourceZoneId,
            allowedActions: allowedActions,
          ) ??
          false;
      return VoiceKioskResult(
        transcript: trimmed,
        answer: trimmed,
        intent: trimmed,
        intentExecuted: ok,
      );
    }
    final qa = await askOllama(
      question: trimmed,
      ollamaEndpoint: ollamaEndpoint,
      model: model,
      locale: locale,
    );
    var executed = false;
    if (qa.intent != null && activeRouter != null) {
      executed = activeRouter.routeIntent(
        qa.intent!,
        sourceZoneId: sourceZoneId,
        allowedActions: allowedActions,
      );
    }
    return VoiceKioskResult(
      transcript: trimmed,
      answer: qa.answer,
      intent: qa.intent,
      intentExecuted: executed,
    );
  }

  Future<VoiceKioskResult> processVoiceAudio({
    required Uint8List audioBytes,
    required Uri whisperEndpoint,
    required Uri ollamaEndpoint,
    String model = 'llama3.2:1b',
    String locale = 'it',
    LocalVoiceIntentRouter? router,
    String sourceZoneId = 'main',
    List<String> allowedActions = const [],
  }) async {
    final transcript = await transcribeAudio(
      audioBytes: audioBytes,
      whisperEndpoint: whisperEndpoint,
    );
    if (transcript.isEmpty) {
      return const VoiceKioskResult(transcript: '', answer: '');
    }
    return processTextQuestion(
      question: transcript,
      ollamaEndpoint: ollamaEndpoint,
      model: model,
      locale: locale,
      router: router,
      sourceZoneId: sourceZoneId,
      allowedActions: allowedActions,
    );
  }

  Future<void> dispose() async {
    await recorder.dispose();
    httpClient.close();
  }
}
