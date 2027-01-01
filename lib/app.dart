// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/analytics/pop_recorder.dart';
import 'core/audio/audio_deck.dart';
import 'core/audio/audio_engine.dart';
import 'core/cache/html5_bundle_server.dart';
import 'core/cache/offline_cache.dart';
import 'core/cache/boot_clock_watch.dart';
import 'core/config/appliance_init.dart';
import 'core/config/player_version.dart';
import 'core/crypto/pqc_envelope.dart';
import 'core/crypto/signage_crypto.dart';
import 'core/ota/staged_ota_manager.dart';
import 'core/diagnostics/support_bundle.dart';
import 'core/edge_ai/edge_plugin_sdk.dart';
import 'core/i18n/app_localizations.dart';
import 'core/kiosk/kiosk_window_controller.dart';
import 'core/location/device_geolocation.dart';
import 'core/matchday/matchday_client.dart';
import 'core/models/device_identity.dart';
import 'core/models/manifest.dart';
import 'core/network/device_ws_client.dart';
import 'core/network/pairing_service.dart';
import 'core/network/identity_vault.dart';
import 'core/network/server_connector.dart';
import 'core/network/supervisor_bridge.dart';
import 'core/sync/ntp_clock.dart';
import 'core/sync/playback_priority.dart';
import 'core/system/device_capabilities.dart';
import 'core/system/eco_power_controller.dart';
import 'core/system/system_telemetry.dart';
import 'core/triggers/hardware_trigger_watcher.dart';
import 'core/triggers/local_trigger_listener.dart';
import 'core/triggers/scan_and_check_controller.dart';
import 'core/ui/brand_logo.dart';
import 'core/videowall/bezel_viewport.dart';
import 'core/wayfinder/wayfinder_models.dart';
import 'features/demo/offline_demo_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/player/interactive_controller.dart';
import 'features/player/multizone_stage.dart';
import 'features/player/screenshot_capturer.dart';
import 'features/player/signage_webview.dart';
import 'features/player/videowall_tile_view.dart';
import 'features/poc_linux/linux_multizone_poc.dart';
import 'features/wayfinder/wayfinder_view.dart';

const WayfinderBuilding _fallbackWayfinderBuilding = WayfinderBuilding(
  id: 'default',
  name: 'WhySignage Wayfinder',
  defaultLocale: 'it',
  floors: [
    WayfinderFloor(
        id: 'f0', level: 0, label: 'Piano Terra', widthM: 60, heightM: 40),
  ],
  nodes: [
    WayfinderNode(
      id: 'kiosk',
      floorId: 'f0',
      x: 10,
      y: 20,
      kind: 'kiosk',
      accessible: true,
      label: 'Reception',
    ),
    WayfinderNode(
      id: 'info',
      floorId: 'f0',
      x: 45,
      y: 20,
      kind: 'poi',
      accessible: true,
      label: 'Info Point',
    ),
  ],
  edges: [
    WayfinderEdge(
      id: 'e1',
      fromNodeId: 'kiosk',
      toNodeId: 'info',
      distanceM: 35,
      accessible: true,
      bidirectional: true,
      kind: 'walk',
    ),
  ],
  pois: [
    WayfinderPoi(
      id: 'poi-info',
      nodeId: 'info',
      floorId: 'f0',
      name: 'Info Point',
      category: 'info',
    ),
  ],
);

class WhySignageApp extends StatefulWidget {
  final bool startInPoc;
  final bool forceAudioOnly;
  final bool enableMediaKit;
  final VideowallLayout? videowallLayout;
  final int videowallRow;
  final int videowallCol;
  final int rotationDegrees;
  final Map<String, String> gpioPaths;
  final List<String> serialPaths;
  final String profileName;
  final String displayOutput;
  final String initFilePath;
  final String initialDeeplink;
  final IdentityVault identityVault;

  const WhySignageApp({
    super.key,
    this.startInPoc = false,
    this.forceAudioOnly = false,
    this.enableMediaKit = true,
    this.videowallLayout,
    this.videowallRow = 0,
    this.videowallCol = 0,
    this.rotationDegrees = 0,
    this.gpioPaths = const {},
    this.serialPaths = const [],
    this.profileName = '',
    this.displayOutput = '',
    this.initFilePath = '',
    this.initialDeeplink = '',
    this.identityVault = const PlatformIdentityVault(),
  });

  static int compareSemver(String a, String b) {
    List<int> parseParts(String raw) {
      var clean = raw.trim();
      if (clean.startsWith('v') || clean.startsWith('V')) {
        clean = clean.substring(1);
      }
      clean = clean.split('+').first.split('-').first;
      final segs = clean.split('.');
      return [
        segs.isNotEmpty ? (int.tryParse(segs[0]) ?? 0) : 0,
        segs.length > 1 ? (int.tryParse(segs[1]) ?? 0) : 0,
        segs.length > 2 ? (int.tryParse(segs[2]) ?? 0) : 0,
      ];
    }

    final pa = parseParts(a);
    final pb = parseParts(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
    }
    return 0;
  }

  @override
  State<WhySignageApp> createState() => _WhySignageAppState();
}

class _WhySignageAppState extends State<WhySignageApp> {
  late final PairingService _pairingService;
  final NtpClock _clock = NtpClock();
  final SupervisorBridge _supervisor = SupervisorBridge();
  final GlobalKey _screenshotKey = GlobalKey();
  final FocusNode _hidFocusNode = FocusNode();
  final EdgePluginRegistry _edgeRegistry = EdgePluginRegistry();
  final List<Map<String, dynamic>> _edgeAiQueue = [];
  final WindowControlBridge _windowControl = const WindowControlBridge();
  final DeviceGeolocationBridge _geolocation = const DeviceGeolocationBridge();
  final KioskEscapeDetector _escapeDetector = KioskEscapeDetector();
  final KioskEnableDetector _kioskEnableDetector = KioskEnableDetector();

  DeviceIdentity? _identity;
  bool _identityVaultUnavailable = false;
  bool _manifestSyncInFlight = false;
  String? _confirmationCode;
  String? _errorMsg;
  String? _pairingStatusMsg;
  bool _busy = false;
  bool _showPoc = false;
  bool _showOfflineDemo = false;
  bool _initialLocationAttempted = false;
  bool _locatingInFlight = false;
  String _detectedResolution = '';

  SignedManifestEnvelope? _envelope;
  Manifest? _manifest;
  PlaybackManifestTrust? _manifestTrust;
  PrePlaybackGate? _gate;
  OfflineCache? _cache;
  PqcSequenceStore? _pqcSeqStore;
  DeviceCapabilitiesEnvelope? _deviceCaps;
  PopRecorder? _popRecorder;
  AudioEngine? _audioEngine;
  bool _mutedByEmergency = false;
  final Set<String> _activeAudioZones = <String>{};
  InteractiveController? _interactiveCtrl;
  LocalTriggerListener? _hidListener;
  ScanAndCheckController? _scanAndCheckCtrl;
  EcoPowerController? _ecoPowerCtrl;
  double _ecoBlackoutOpacity = 0.0;
  HardwareTriggerWatcher? _hwWatcher;
  StreamSubscription<AnonymousEdgeEvent>? _edgeSub;
  WayfinderBuilding? _activeWayfinderBuilding;
  String? _loadedBuildingId;
  DeviceWsClient? _wsClient;
  Timer? _pollTimer;
  Timer? _manifestSyncTimer;
  Timer? _manifestExpiryTimer;
  BootClockWatch? _bootClockWatch;
  Timer? _analyticsTimer;
  Timer? _telemetryTimer;
  Timer? _watchdogTimer;
  String _lastNtpServer = '';
  int _lastNetLatencyMs = 0;
  Timer? _previewTimer;
  Timer? _liveStreamTimer;
  Timer? _liveStreamStopTimer;
  Timer? _scheduleEvalTimer;
  Timer? _otaTimer;
  Timer? _supervisorProbeTimer;
  int _activePreviewIntervalSec = 300;
  String? _activeStreamId;
  int _liveFrameSeq = 0;
  bool _displayStandby = false;
  bool? _manualStandbyOverride;
  bool? _lastScheduledPowerOn;
  int _scheduleTickMinute = -1;
  int _cacheRevision = 0;
  String? _lastAppliedOtaReleaseId;
  int _decodeErrorCount = 0;
  String _lastDecodeError = '';
  FallbackSpec? _cachedBranding;
  WindowModeState _activeWindowMode = WindowModeState.normal;
  String _lastRemoteWindowSig = WindowModeState.normal.signature;
  bool _localKioskEscapeActive = false;
  bool _localKioskOverride = false;
  bool _kioskUnlockDialogOpen = false;
  String? _kioskUnlockError;
  final TextEditingController _kioskPasswordCtrl = TextEditingController();
  final FocusNode _kioskPasswordFocus = FocusNode();
  String _onboardingLocale = 'it';
  final SystemTelemetryCollector _sysTelemetry = SystemTelemetryCollector();
  final LocalWebhookEdgeSensorPlugin _localWebhookSensor = LocalWebhookEdgeSensorPlugin();
  final LocalVoiceKioskClient _voiceKioskClient = LocalVoiceKioskClient();
  final List<Map<String, dynamic>> _playerLogs = [];
  bool _logsSubscribed = false;
  final Map<String, String> _standaloneShellCwd = {};
  final Map<String, Process> _activeShellProcesses = {};
  final Map<String, Timer> _activePtyTimers = {};
  ServerConnector? _relayProxyConn;
  DeviceMatchdayClient? _matchdayClient;
  static const MethodChannel _platformChannel = MethodChannel('whysignage/window_control');

  void _recordPlayerLog(String level, String source, String message) {
    final entry = <String, dynamic>{
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'level': level,
      'source': source,
      'message': message,
    };
    _playerLogs.add(entry);
    if (_playerLogs.length > 200) {
      _playerLogs.removeAt(0);
    }
    if (_logsSubscribed) {
      _wsClient?.sendJson('device_log', {
        'entries': [entry]
      });
    }
  }
  final DateTime _startedAt = DateTime.now().toUtc();
  String? _pendingDeeplink;

  @override
  void initState() {
    super.initState();
    _pairingService = PairingService(profileName: widget.profileName, vault: widget.identityVault);
    _showPoc = widget.startInPoc;
    _platformChannel.setMethodCallHandler((call) async {
      if (call.method == 'onDeeplink') {
        final raw = call.arguments?.toString() ?? '';
        await _handleIncomingDeeplink(raw);
      }
      return null;
    });
    HardwareKeyboard.instance.addHandler(_handleGlobalKeyEvent);
    _hidListener = LocalTriggerListener(
      onScan: (code) => unawaited(_handleHidScan(code)),
    );
    _scanAndCheckCtrl = ScanAndCheckController(
      onLookup: _handleScanAndCheckLookup,
      onIdleTimeout: () {
        SignageWebView.emitGlobalEvent('scan_idle', const <String, dynamic>{});
      },
    );
    if (widget.gpioPaths.isNotEmpty || widget.serialPaths.isNotEmpty) {
      final watcher = HardwareTriggerWatcher(
        gpioPaths: widget.gpioPaths,
        onTrigger: (ev) => unawaited(_handleHardwareTrigger(ev)),
      )..start();
      for (final sp in widget.serialPaths) {
        unawaited(watcher.watchSerialDevice(sp));
      }
      _hwWatcher = watcher;
    }
    _edgeRegistry.register(_localWebhookSensor);
    LocalHtml5BundleServer.instance.edgeSensorToken = Platform.environment['WHYSIGNAGE_EDGE_SENSOR_TOKEN'];
    LocalHtml5BundleServer.instance.onEdgeSensorEvent = (ev) {
      _localWebhookSensor.pushRawSample(ev);
    };
    if (widget.enableMediaKit) {
      unawaited(LocalHtml5BundleServer.instance.ensureStarted().catchError((_) => Uri()));
    }
    _edgeSub = _edgeRegistry.events.listen((ev) {
      _edgeAiQueue.add(ev.toJson());
      _handleEdgeAiEvent(ev);
    });
    _bootstrap();
  }

  AnonymousEdgeEvent? _lastEdgeEvent;
  int? _applianceDisplayRotation;
  final Map<String, Map<String, dynamic>> _latestSensorsByKind = <String, Map<String, dynamic>>{};

  List<String> _collectAllowedZoneActions() {
    final allowed = <String>{};
    final zones = _manifest?.template.zones ?? const [];
    for (final z in zones) {
      allowed.addAll(z.allowedActions);
    }
    if (allowed.isEmpty) {
      allowed.addAll(const ['locale.set', 'wayfinder.open', 'playlist.switch']);
    }
    return allowed.toList();
  }

  void _handleEdgeAiEvent(AnonymousEdgeEvent ev) {
    _lastEdgeEvent = ev;
    _latestSensorsByKind[sensorKindWireName(ev.sensorKind)] = ev.toJson();
    EdgeAiReactiveBridge.handleEvent(
      ev,
      controller: _interactiveCtrl,
      allowedActions: _collectAllowedZoneActions(),
    );
  }

  Future<dynamic> _handleWebBridgeRequest(
    String action,
    Map<String, dynamic> params,
  ) async {
    switch (action) {
      case 'ai.getTelemetry':
        final ev = _lastEdgeEvent;
        return <String, dynamic>{
          'active': ev != null || _edgeRegistry.registeredPlugins.isNotEmpty,
          'occupancy_count': ev?.occupancyCount ?? 0,
          'dwell_ms_avg': ev?.dwellMsAvg ?? 0,
          if (ev != null) 'last_event': ev.toJson(),
          'occurred_at_utc': ev?.occurredAtUtc.toUtc().toIso8601String(),
        };
      case 'ai.voice.recordStart':
        await _voiceKioskClient.recorder.start();
        return <String, dynamic>{'recording': _voiceKioskClient.recorder.isRecording};
      case 'ai.voice.recordStop':
        final audioBytes = await _voiceKioskClient.recorder.stop();
        final whisperUri = Uri.tryParse(
          (params['whisper_endpoint'] ?? 'http://127.0.0.1:8088/transcribe').toString(),
        );
        final ollamaUri = Uri.tryParse(
          (params['ollama_endpoint'] ?? 'http://127.0.0.1:11434').toString(),
        );
        if (whisperUri == null || ollamaUri == null) {
          throw ArgumentError('Invalid local Whisper/Ollama endpoint');
        }
        final res = await _voiceKioskClient.processVoiceAudio(
          audioBytes: audioBytes,
          whisperEndpoint: whisperUri,
          ollamaEndpoint: ollamaUri,
          model: (params['ollama_model'] ?? 'llama3.2:1b').toString(),
          locale: (params['locale'] ?? _interactiveCtrl?.activeLocale ?? 'it').toString(),
          router: _interactiveCtrl != null ? LocalVoiceIntentRouter(_interactiveCtrl!) : null,
          allowedActions: (params['_trusted_zone_actions'] as List?)?.whereType<String>().toList() ?? const [],
        );
        return res.toJson();
      case 'ai.voice.ask':
        final question = (params['question'] ?? '').toString();
        final ollamaUri = Uri.tryParse(
          (params['ollama_endpoint'] ?? 'http://127.0.0.1:11434').toString(),
        );
        if (ollamaUri == null || question.trim().isEmpty) {
          throw ArgumentError('question and local ollama_endpoint required');
        }
        final res = await _voiceKioskClient.processTextQuestion(
          question: question,
          ollamaEndpoint: ollamaUri,
          model: (params['ollama_model'] ?? 'llama3.2:1b').toString(),
          locale: (params['locale'] ?? _interactiveCtrl?.activeLocale ?? 'it').toString(),
          router: _interactiveCtrl != null ? LocalVoiceIntentRouter(_interactiveCtrl!) : null,
          allowedActions: (params['_trusted_zone_actions'] as List?)?.whereType<String>().toList() ?? const [],
        );
        return res.toJson();
      case 'sensors.getState':
        return <String, dynamic>{
          'sensors': Map<String, Map<String, dynamic>>.from(_latestSensorsByKind),
          'registered_plugins':
              _edgeRegistry.registeredPlugins.map((p) => p.pluginId).toList(),
        };
      case 'videowall.syncStatus':
        final tile = _manifest?.videowallTile;
        return <String, dynamic>{
          'synced': _clock.lastMeasuredAt != null,
          'offset_ms': _clock.offsetMs,
          'clock_utc_ms': _clock.nowUtcMs(),
          if (tile != null) ...<String, dynamic>{
            'wall_name': tile.wallName,
            'row': tile.row,
            'col': tile.col,
            'crop_x': tile.cropX,
            'crop_y': tile.cropY,
            'crop_w': tile.cropW,
            'crop_h': tile.cropH,
          },
        };
      case 'audio.getNowPlaying':
        return _audioEngine?.nowPlaying ??
            const <String, dynamic>{
              'source_id': '',
              'status': 'idle',
              'title': '',
              'artist': '',
              'raw_title': '',
            };
      default:
        return SignageWebView.handleDefaultBridgeRequest(action, params);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKeyEvent);
    unawaited(_audioEngine?.dispose());
    _kioskPasswordCtrl.dispose();
    _kioskPasswordFocus.dispose();
    if (_activeWindowMode.isLocked) {
      unawaited(_windowControl.exitKioskMode());
    }
    _pollTimer?.cancel();
    _bootClockWatch?.cancel();
    _manifestExpiryTimer?.cancel();
    _manifestSyncTimer?.cancel();
    _analyticsTimer?.cancel();
    _telemetryTimer?.cancel();
    _watchdogTimer?.cancel();
    _previewTimer?.cancel();
    _scheduleEvalTimer?.cancel();
    _otaTimer?.cancel();
    _supervisorProbeTimer?.cancel();
    for (final t in _activePtyTimers.values) {
      t.cancel();
    }
    _activePtyTimers.clear();
    if (_relayProxyConn != null) {
      unawaited(_relayProxyConn!.close());
      _relayProxyConn = null;
    }
    if (_matchdayClient != null) {
      unawaited(_matchdayClient!.close());
      _matchdayClient = null;
    }
    for (final p in _activeShellProcesses.values) {
      p.kill();
    }
    _activeShellProcesses.clear();
    if (LocalHtml5BundleServer.instance.onEdgeSensorEvent != null) {
      LocalHtml5BundleServer.instance.onEdgeSensorEvent = null;
    }
    _stopLiveStream();
    if (_hwWatcher != null) {
      unawaited(_hwWatcher!.dispose());
    }
    if (_cache != null) {
      unawaited(_cache!.stopTamperWatch());
    }
    if (_wsClient != null) {
      unawaited(_wsClient!.dispose());
    }
    _edgeSub?.cancel();
    unawaited(_voiceKioskClient.dispose());
    unawaited(_edgeRegistry.dispose());
    _hidFocusNode.dispose();
    _scanAndCheckCtrl?.dispose();
    _interactiveCtrl?.dispose();
    super.dispose();
  }

  void _handleScanAndCheckLookup(ScanLookupResult res) {
    final code = res.barcode.trim();
    if (code.isEmpty) return;
    final payload = <String, dynamic>{
      'barcode': code,
      'found': res.found,
      'latency_us': res.latencyUs,
      if (res.item != null) ...<String, dynamic>{
        'sku': res.item!.sku,
        'name': res.item!.name,
        'price_cents': res.item!.priceCents,
        'promo_price_cents': res.item!.promoPriceCents,
        'stock_qty': res.item!.stockQty,
      },
    };
    SignageWebView.emitGlobalEvent('barcode_scanned', payload);
    SignageWebView.emitGlobalEvent('scan_result', payload);
    unawaited(_handleHidScan(code));
  }

  Future<void> _handleHidScan(String code) async {
    final id = _identity;
    if (id == null || id.pairingState != PairingState.approved) return;
    final conn = ServerConnector(identity: id);
    try {
      await conn.reportHidTrigger(code);
      await _syncManifestAndAssets();
    } catch (_) {
      // Ignore transient network errors for local HID triggers
    } finally {
      await conn.close();
    }
  }

  Future<void> _handleHardwareTrigger(HardwareTriggerEvent ev) async {
    if (ev.value.trim().isNotEmpty) {
      _scanAndCheckCtrl?.lookupCode(ev.value);
    }
    final id = _identity;
    if (id == null || id.pairingState != PairingState.approved) return;
    final conn = ServerConnector(identity: id);
    try {
      await conn.reportHidTrigger('${ev.channel}:${ev.value}', kind: ev.source);
      await _syncManifestAndAssets();
    } catch (_) {
      // Ignore transient network errors for local GPIO/serial triggers
    } finally {
      await conn.close();
    }
  }

  Future<void> _loadWayfinderIfNeeded(String buildingId) async {
    if (_loadedBuildingId == buildingId) return;
    _loadedBuildingId = buildingId;
    final inManifest = _manifest?.wayfinderBuildings
        .where((b) => b.id == buildingId)
        .firstOrNull;
    if (inManifest != null) {
      if (mounted) {
        setState(() => _activeWayfinderBuilding = inManifest);
      }
      return;
    }
    final id = _identity;
    if (id == null || id.pairingState != PairingState.approved) return;
    final conn = ServerConnector(identity: id);
    try {
      final fetched = await conn.fetchWayfinderBuilding(buildingId);
      if (fetched != null && mounted) {
        setState(() => _activeWayfinderBuilding = fetched);
      }
    } catch (_) {
      // Retain offline fallback building
    } finally {
      await conn.close();
    }
  }

  Future<void> _handleIncomingDeeplink(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    if (_identity == null) {
      // Cold start: keep the link until the device identity is loaded.
      _pendingDeeplink = trimmed;
      return;
    }
    final qrPayload = OnboardingScreen.parseOnboardingUri(trimmed);
    if (qrPayload != null &&
        _identity!.pairingState == PairingState.unpaired &&
        (qrPayload.serverId.isNotEmpty ||
            qrPayload.serverUrl.isNotEmpty ||
            qrPayload.relayUrl.isNotEmpty)) {
      await _handlePairSubmit(
        serverId: qrPayload.serverId.isNotEmpty ? qrPayload.serverId : 'default',
        serverUrl: qrPayload.serverUrl,
        relayUrl: qrPayload.relayUrl,
        enrollmentToken: qrPayload.enrollmentToken,
      );
      return;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.scheme == 'whysignage') {
      _interactiveCtrl?.handleDeeplink(
        uri,
        sourceZoneId: 'deeplink',
        allowedActions: _manifest?.allowedActions ?? const [],
      );
    }
  }

  void _configureProxyFor(DeviceIdentity devId) {
    if (devId.pairingState != PairingState.approved || devId.deviceId == null) {
      final prevMatchday = _matchdayClient;
      _matchdayClient = null;
      if (prevMatchday != null) {
        unawaited(prevMatchday.close());
      }
      return;
    }
    final parsedUri = (devId.serverUrl != null && devId.serverUrl!.trim().isNotEmpty)
        ? Uri.tryParse(devId.serverUrl!.trim())
        : null;
    final hasRelay = devId.relayUrl != null && devId.relayUrl!.trim().isNotEmpty;
    if (parsedUri == null && !hasRelay) return;

    final prevMatchday = _matchdayClient;
    _matchdayClient = DeviceMatchdayClient(identity: devId);
    if (prevMatchday != null) {
      unawaited(prevMatchday.close());
    }

    if (hasRelay) {
      final oldConn = _relayProxyConn;
      if (oldConn != null) {
        unawaited(oldConn.close());
      }
      _relayProxyConn = ServerConnector(identity: devId);
    }
    final relayConn = _relayProxyConn;

    LocalHtml5BundleServer.instance.configureDeviceProxy(
      upstreamServerUri: parsedUri,
      signHeaders: (method, path, body) async {
        final ts = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
        final sig = await SignageCrypto.signDeviceRequest(
          ed25519SeedB64: devId.ed25519SeedB64,
          method: method,
          path: path,
          timestampSec: ts,
          body: body,
        );
        return {
          'X-Device-ID': devId.deviceId!,
          'X-Device-Timestamp': ts.toString(),
          'X-Device-Signature': sig,
        };
      },
      relayFallback: relayConn == null
          ? null
          : (method, pathWithQuery, headers, bodyBytes) async {
              final resp = await relayConn.send(
                method: method,
                path: pathWithQuery,
                headers: headers,
                body: bodyBytes ?? const [],
                signAsDevice: true,
              );
              final multiHeaders = <String, List<String>>{};
              resp.headers.forEach((k, v) {
                multiHeaders[k] = [v];
              });
              return (
                statusCode: resp.statusCode,
                headers: multiHeaders,
                bodyBytes: resp.bodyBytes,
              );
            },
    );
  }

  Future<void> _bootstrap() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedOtaId = prefs.getString('whysignage_last_ota_release_id');
      if (savedOtaId != null && savedOtaId.isNotEmpty) {
        _lastAppliedOtaReleaseId = savedOtaId;
      }
    } catch (_) {}
    late DeviceIdentity id;
    try {
      id = await _pairingService.loadOrCreateIdentity();
    } catch (_) {
      if (mounted) setState(() => _identityVaultUnavailable = true);
      return;
    }
    try {
      final detected = await DeviceCapabilitiesEnvelope.detect(
        pqcHybridV2: id.mldsa65PublicB64 != null,
      );
      _deviceCaps = detected;
    } catch (_) {}
    if (id.pairingState == PairingState.unpaired) {
      try {
        final verifiedInit = await ApplianceInitLoader.discoverAndVerify(
          explicitPath: widget.initFilePath,
        );
        if (verifiedInit != null &&
            (verifiedInit.payload.serverUrl.isNotEmpty ||
                verifiedInit.payload.relayUrl.isNotEmpty)) {
          if (verifiedInit.payload.ntpServer.isNotEmpty) {
            unawaited(
              _clock
                  .syncFromSpec(verifiedInit.payload.ntpServer)
                  .catchError((_) => 0),
            );
          }
          if (verifiedInit.payload.displayRotation != 0) {
            _applianceDisplayRotation = verifiedInit.payload.displayRotation;
          }
          if ((id.pinnedServerPubEd25519B64 == null ||
                  id.pinnedServerPubEd25519B64!.isEmpty) &&
              verifiedInit.serverPublicKeyB64.isNotEmpty) {
            id = id.copyWith(
              pinnedServerPubEd25519B64: verifiedInit.serverPublicKeyB64,
            );
            await _pairingService.saveIdentity(id);
          }
          final startRes = await _pairingService.requestPairing(
            identity: id,
            serverId: verifiedInit.payload.serverId.isNotEmpty
                ? verifiedInit.payload.serverId
                : 'default',
            serverUrl: verifiedInit.payload.serverUrl,
            relayUrl: verifiedInit.payload.relayUrl.isNotEmpty
                ? verifiedInit.payload.relayUrl
                : null,
            enrollmentToken: verifiedInit.payload.enrollmentToken.isNotEmpty
                ? verifiedInit.payload.enrollmentToken
                : null,
            resolution: _detectedResolution.isNotEmpty ? _detectedResolution : '1920x1080',
            deviceMode: widget.forceAudioOnly ? 'audio_only' : 'signage',
          );
          id = startRes.identity;
          _recordPlayerLog(
            'info',
            'appliance',
            'Zero-touch init loaded from ${verifiedInit.sourcePath}',
          );
        }
      } catch (e) {
        _recordPlayerLog('warn', 'appliance', 'Init bundle rejected: $e');
      }
    }
    Directory appSupport;
    try {
      appSupport = await getApplicationSupportDirectory();
    } catch (_) {
      appSupport = Directory.systemTemp;
    }
    final trimmedProfile = widget.profileName.trim();
    final storageDir = trimmedProfile.isEmpty
        ? appSupport
        : (Directory('${appSupport.path}/profiles/$trimmedProfile')..createSync(recursive: true));
    // Overlap the local supervisor probe with verified cache loading.
    final pendingSync = _supervisor.fetchSyncStatus();
    final cache = OfflineCache(storageDir);
    await cache.init();
    _pqcSeqStore = PqcSequenceStore(
      backingFile: File('${storageDir.path}/pqc_seq_store_v2.json'),
    );
    final savedBranding = await cache.loadCachedBranding();
    if (savedBranding != null && mounted) {
      setState(() => _cachedBranding = savedBranding);
    }

    final bootClock = BootClockWatch();
    SignedManifestEnvelope? rejectedCache;
    PlaybackManifestTrust? initialManifestTrust;
    SignedManifestEnvelope? initialEnvelope;
    Manifest? initialManifest;
    if (id.pairingState == PairingState.approved && id.pinnedServerPubEd25519B64 != null) {
      try {
        final rawCached = await cache.loadCachedManifestJson();
        if (rawCached != null && rawCached.isNotEmpty) {
          final parsedEnv = SignedManifestEnvelope.fromJson(
            jsonDecode(rawCached) as Map<String, dynamic>,
          );
          rejectedCache = parsedEnv;
          initialManifest = (await SignageCrypto.verifyBoundDeviceManifest(
            parsedEnv, id, sequenceStore: _pqcSeqStore!, fromCache: true,
          )).forDisplayOutput(widget.displayOutput);
          initialEnvelope = parsedEnv;
          initialManifestTrust = _playbackTrustFor(id, base64Decode(id.pinnedServerPubEd25519B64!));
        }
      } catch (_) {
        // Ignore corrupt cached manifest and fetch fresh copy from server
      }
    }
    unawaited(
      cache.startTamperWatch(
        onBlobTampered: (expected, actual, qPath) async {
          AssetSpec? matched;
          for (final a in _manifest?.assets ?? const <AssetSpec>[]) {
            if (a.sha256Hash.trim().toLowerCase() == expected) {
              matched = a;
              break;
            }
          }
          final asset = matched ??
              AssetSpec(
                id: expected,
                filename: expected,
                mimeType: 'application/octet-stream',
                sizeBytes: 0,
                durationMs: 0,
                sha256Hash: expected,
                downloadPath: '/api/v1/device/blobs/$expected',
              );
          final event = TamperEvent(
            assetId: asset.id,
            expectedSha256: expected,
            actualSha256: actual,
            quarantinedPath: qPath,
            detectedAtUtc: DateTime.now().toUtc(),
          );
          await _handleTamperDetected(event, asset);
        },
      ),
    );

    final recorder = PopRecorder(storageDir);
    await recorder.load();

    final supSync = await pendingSync;
    if (supSync != null) {
      _clock.applyExternalOffset(supSync.ntpOffsetMs);
    } else {
      unawaited(_clock.sync().catchError((_) => 0));
    }
    if (_supervisor.isAvailable && mounted) {
      unawaited(
        _supervisor.sendWatchdogHeartbeat(
          deviceId: id.deviceId,
          templateId: _manifest?.template.id,
        ),
      );
      _watchdogTimer?.cancel();
      _watchdogTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) => unawaited(
          _supervisor.sendWatchdogHeartbeat(
            deviceId: _identity?.deviceId,
            templateId: _manifest?.template.id,
          ),
        ),
      );
    } else if (mounted) {
      _supervisorProbeTimer?.cancel();
      _supervisorProbeTimer = Timer.periodic(const Duration(seconds: 60), (_) async {
        if (_supervisor.isAvailable) {
          _supervisorProbeTimer?.cancel();
          return;
        }
        if (await _supervisor.probe() && mounted) {
          _supervisorProbeTimer?.cancel();
          _watchdogTimer?.cancel();
          _watchdogTimer = Timer.periodic(
            const Duration(seconds: 15),
            (_) => unawaited(
              _supervisor.sendWatchdogHeartbeat(
                deviceId: _identity?.deviceId,
                templateId: _manifest?.template.id,
              ),
            ),
          );
        }
      });
    }

    final gate = PrePlaybackGate(
      cache: cache,
      onTamperDetected: (ev) async {
        if (_identity != null && _identity!.pairingState == PairingState.approved) {
          final conn = ServerConnector(identity: _identity!);
          try {
            await conn.reportTamperAlert(ev);
          } finally {
            await conn.close();
          }
        }
      },
    );

    final interactive = InteractiveController(
      defaultLocale: 'it',
      inactivityTimeoutSec: 60,
      recorder: recorder,
      deviceId: id.deviceId ?? '',
      onCustomEvent: (zoneId, name, meta) {
        if (name == 'ai.vision.anonymous' || name == 'ai.voice.local') {
          try {
            final qp = Uri.splitQueryString(meta);
            final rawMap = <String, dynamic>{
              'zone_id': zoneId,
              if (qp['occupancy_count'] != null)
                'occupancy_count': num.tryParse(qp['occupancy_count']!) ?? 0,
              if (qp['dwell_ms_avg'] != null)
                'dwell_ms_avg': num.tryParse(qp['dwell_ms_avg']!) ?? 0,
              if (qp['intent'] != null) 'intent': qp['intent'],
            };
            _edgeRegistry.ingestRaw(
              name == 'ai.voice.local'
                  ? EdgeSensorKind.voiceLocal
                  : EdgeSensorKind.visionAnonymous,
              rawMap,
            );
          } catch (_) {}
        }
        _wsClient?.sendJson('plugin_event', {
          'zone_id': zoneId,
          'name': name,
          'meta': meta,
          'occurred_at_utc': DateTime.now().toUtc().toIso8601String(),
        });
      },
    );

    final audioEngine = AudioEngine(
      primaryDeck: widget.enableMediaKit
          ? MediaKitAudioDeck(enableRamBuffer: true)
          : NoopAudioDeck(),
      jingleDeck: widget.enableMediaKit
          ? MediaKitAudioDeck(enableRamBuffer: false)
          : NoopAudioDeck(),
      clock: _clock,
      popRecorder: recorder,
      offlineCache: cache,
      prePlaybackGate: gate,
      deviceId: id.deviceId ?? '',
      onTamperDetected: (ev, asset) => _handleTamperDetected(ev, asset),
      onTrackChanged: (payload) =>
          SignageWebView.emitGlobalEvent('audio.track_changed', payload),
    );
    _audioEngine = audioEngine;
    final ecoCaps = (_deviceCaps?.capabilities) ?? const DeviceCapabilitiesSpec();
    _ecoPowerCtrl = EcoPowerController(
      capabilities: ecoCaps,
      hardwareExecutor: (proto, action, brightnessPct) async {
        if (proto == 'hdmi_cec' && _supervisor.isAvailable) {
          await _supervisor.setDisplayPower(action != 'power_off');
          return true;
        }
        return false;
      },
    );
    if (initialManifest != null &&
        initialEnvelope != null &&
        id.pinnedServerPubEd25519B64 != null) {
      unawaited(
        audioEngine.applyManifest(
          initialManifest,
          envelope: initialEnvelope,
          manifestTrust: initialManifestTrust,
          pinnedServerPubKey: base64Decode(id.pinnedServerPubEd25519B64!),
        ),
      );
    }

    final resolution = _windowControl.detectScreenResolution();
    await _edgeRegistry.startAll();
    final detectedRes = await resolution;
    if (detectedRes != null && detectedRes.isNotEmpty) {
      _detectedResolution = detectedRes;
    }

    if (!mounted) return;
    _configureProxyFor(id);
    setState(() {
      _identity = id;
      _cache = cache;
      _gate = gate;
      _popRecorder = recorder;
      _interactiveCtrl = interactive;
      if (initialEnvelope != null && initialManifest != null) {
        _envelope = initialEnvelope;
        _manifestTrust = initialManifestTrust;
        _manifest = initialManifest;
      }
    });
    if (initialEnvelope != null && initialManifest != null) {
      _scheduleManifestExpiry(initialEnvelope, initialManifest);
    } else if (rejectedCache != null) {
      final candidate = rejectedCache;
      _bootClockWatch = bootClock;
      bootClock.start(() => unawaited(_retryBootCache(id, candidate, bootClock)));
    }
    _configureProxyFor(id);
    final pendingDeeplink = _pendingDeeplink ?? widget.initialDeeplink;
    _pendingDeeplink = null;
    if (pendingDeeplink.trim().isNotEmpty) {
      unawaited(_handleIncomingDeeplink(pendingDeeplink));
    }

    if (id.pairingState == PairingState.approved) {
      unawaited(_syncManifestAndAssets());
      unawaited(_sendTelemetry());
      _startDeviceWs(id);
      _startApprovedTimers();
    } else if (id.pairingState == PairingState.pendingApproval) {
      _startPairingPoller();
    }
  }

  Future<void> _sendTelemetry() async {
    final id = _identity;
    if (id == null || id.pairingState != PairingState.approved) return;
    final conn = ServerConnector(identity: id);
    try {
      final supTel = await _supervisor.fetchTelemetry();
      final localTel = await _sysTelemetry.collect();
      if (supTel != null) {
        _clock.applyExternalOffset(supTel.ntpOffsetMs);
      } else {
        final lastNtp = _clock.lastMeasuredAt;
        if (lastNtp == null ||
            DateTime.now().toUtc().difference(lastNtp) > const Duration(minutes: 5)) {
          unawaited(_clock.syncFromSpec(_manifest?.deviceConfig?.ntpServer ?? '').catchError((_) => 0));
        }
      }
      final freshRes = await _windowControl.detectScreenResolution();
      if (freshRes != null && freshRes.isNotEmpty) {
        _detectedResolution = freshRes;
      }
      final fallbackUptime = DateTime.now().toUtc().difference(_startedAt).inSeconds;
      final cpuPct = (supTel != null && supTel.cpuPercent > 0)
          ? supTel.cpuPercent
          : localTel.cpuPercent;
      final memFreeMb = (supTel != null && supTel.memoryFreeMb > 0)
          ? supTel.memoryFreeMb
          : localTel.memoryFreeMb;
      final diskFreeMb = (supTel != null && supTel.diskFreeMb > 0)
          ? supTel.diskFreeMb
          : localTel.diskFreeMb;
      final socTempC = (supTel != null && supTel.socTempC > 0)
          ? supTel.socTempC
          : localTel.socTempC;
      final uptimeSec = supTel != null
          ? supTel.uptimeSec
          : (localTel.uptimeSec > 0 ? localTel.uptimeSec : (fallbackUptime < 0 ? 0 : fallbackUptime));

      final sw = Stopwatch()..start();
      final localNow = DateTime.now();
      final hashes = OfflineCache.telemetryHashes(
        _manifest?.assets.map((a) => a.sha256Hash) ?? const <String>[],
      );
      final totalAssets = hashes.length;
      final cachedAssets = (_cache != null && totalAssets > 0)
          ? await _cache!.countVerifiedBlobs(hashes)
          : 0;
      final cacheStatus = totalAssets == 0
          ? 'empty'
          : (cachedAssets >= totalAssets ? 'synced' : 'syncing');
      final supportsHevc = await _sysTelemetry.detectSupportsHevc();
      final caps = await DeviceCapabilitiesEnvelope.detect(
        supportsHevc: supportsHevc,
        diskFreeMb: diskFreeMb > 0 ? diskFreeMb : 4096,
        pqcHybridV2: id.mldsa65PublicB64 != null,
      );
      _deviceCaps = caps;
      final displayOutputs = await _sysTelemetry.detectDisplayOutputs(
        fallbackPort: widget.displayOutput.trim().isNotEmpty
            ? widget.displayOutput.trim()
            : 'HDMI-1',
        fallbackResolution: _detectedResolution,
      );
      await conn.uploadTelemetry({
        'cpu_percent': cpuPct,
        'memory_free_mb': memFreeMb,
        'disk_free_mb': diskFreeMb,
        'soc_temp_c': socTempC,
        'net_latency_ms': _lastNetLatencyMs,
        'ntp_offset_ms': supTel != null ? supTel.ntpOffsetMs : _clock.offsetMs,
        'uptime_sec': uptimeSec,
        'app_version': kPlayerAppVersion,
        'supports_hevc': supportsHevc,
        'device_capabilities': caps.toJson(),
        'template_id': _manifest?.template.id ?? '',
        'timezone_name': localNow.timeZoneName,
        'utc_offset_min': localNow.timeZoneOffset.inMinutes,
        'cached_assets': cachedAssets,
        'total_assets': totalAssets,
        'cache_status': cacheStatus,
        'decode_errors': _decodeErrorCount,
        if (_lastDecodeError.isNotEmpty) 'last_decode_error': _lastDecodeError,
        if (_detectedResolution.isNotEmpty)
          'screen_resolution': _detectedResolution,
        if (displayOutputs.isNotEmpty) 'display_outputs': displayOutputs,
      });
      _lastNetLatencyMs = sw.elapsedMilliseconds;
    } catch (e) {
      _recordPlayerLog('warn', 'network', 'telemetry upload failed: $e');
    } finally {
      await conn.close();
    }
  }

  Future<void> _flushAnalytics() async {
    final id = _identity;
    final rec = _popRecorder;
    if (id == null || rec == null || id.pairingState != PairingState.approved) return;
    final conn = ServerConnector(identity: id);
    try {
      await rec.flush(
        sendPop: conn.uploadProofOfPlay,
        sendTouch: conn.uploadInteractions,
      );
      if (_edgeAiQueue.isNotEmpty) {
        final batch = List<Map<String, dynamic>>.from(_edgeAiQueue);
        await conn.uploadEdgeAiEvents(batch);
        _edgeAiQueue.removeRange(0, batch.length);
      }
    } catch (_) {
      // Keep queued offline
    } finally {
      await conn.close();
    }
  }

  Future<void> captureAndUploadScreenshot({double pixelRatio = 0.75}) async {
    final id = _identity;
    if (id == null || id.pairingState != PairingState.approved) return;
    final b64 =
        await ScreenshotCapturer.captureBase64(_screenshotKey, pixelRatio: pixelRatio);
    if (b64 == null) return;
    final conn = ServerConnector(identity: id);
    try {
      await conn.uploadScreenshot(b64);
    } finally {
      await conn.close();
    }
  }

  void _configurePreviewTimer(int intervalSec) {
    _previewTimer?.cancel();
    _previewTimer = null;
    _activePreviewIntervalSec = intervalSec;
    if (intervalSec < 30) return;
    _previewTimer = Timer.periodic(
      Duration(seconds: intervalSec),
      (_) => unawaited(captureAndUploadScreenshot(pixelRatio: 0.75)),
    );
  }

  void _startLiveStream({
    required String streamId,
    int fps = 2,
    int maxDurationSec = 120,
    String quality = 'medium',
  }) {
    _stopLiveStream();
    _activeStreamId = streamId;
    _liveFrameSeq = 0;
    final clampedFps = fps.clamp(1, 5);
    final periodMs = 1000 ~/ clampedFps;
    final pixelRatio = quality == 'high'
        ? 0.85
        : quality == 'low'
            ? 0.35
            : 0.55;

    _liveStreamTimer = Timer.periodic(Duration(milliseconds: periodMs), (_) async {
      final id = _identity;
      if (id == null || id.pairingState != PairingState.approved || _activeStreamId != streamId) {
        return;
      }
      final b64 = await ScreenshotCapturer.captureBase64(
        _screenshotKey,
        pixelRatio: pixelRatio,
      );
      if (b64 == null || b64.isEmpty) return;
      _liveFrameSeq++;
      final frame = <String, dynamic>{
        'stream_id': streamId,
        'seq': _liveFrameSeq,
        'captured_at': DateTime.now().toUtc().toIso8601String(),
        'mime_type': 'image/png',
        'frame_b64': b64,
      };
      if (_wsClient?.isConnected == true) {
        _wsClient!.sendJson('live_frame', frame);
      } else {
        final conn = ServerConnector(identity: id);
        try {
          await conn.uploadLiveFrame(frame);
        } catch (_) {
          // Drop single live frame on transient network error
        } finally {
          await conn.close();
        }
      }
    });

    _liveStreamStopTimer = Timer(
      Duration(seconds: maxDurationSec.clamp(15, 600)),
      _stopLiveStream,
    );
  }

  void _stopLiveStream() {
    _liveStreamTimer?.cancel();
    _liveStreamTimer = null;
    _liveStreamStopTimer?.cancel();
    _liveStreamStopTimer = null;
    _activeStreamId = null;
  }

  void _startPairingPoller() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) => _pollNow());
  }

  void _startApprovedTimers() {
    _manifestSyncTimer?.cancel();
    _manifestSyncTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => unawaited(_syncManifestAndAssets()),
    );
    _analyticsTimer?.cancel();
    _analyticsTimer =
        Timer.periodic(const Duration(seconds: 30), (_) => _flushAnalytics());
    _telemetryTimer?.cancel();
    _telemetryTimer =
        Timer.periodic(const Duration(seconds: 60), (_) => _sendTelemetry());
    _scheduleEvalTimer?.cancel();
    _scheduleEvalTimer =
        Timer.periodic(const Duration(seconds: 15), (_) => _evaluateLiveSchedules());
    _otaTimer?.cancel();
    _otaTimer =
        Timer.periodic(const Duration(minutes: 30), (_) => unawaited(_checkAndApplyOta()));
    _configurePreviewTimer(_activePreviewIntervalSec);
  }

  Future<void> _pollNow() async {
    if (_identity == null) return;
    try {
      final updated = await _pairingService.pollPairingStatus(_identity!);
      if (!mounted) return;
      if (updated.pairingState == PairingState.approved) {
        _interactiveCtrl?.deviceId = updated.deviceId ?? '';
        _configureProxyFor(updated);
      }
      setState(() => _identity = updated);
      if (updated.pairingState == PairingState.approved) {
        _pollTimer?.cancel();
        _startDeviceWs(updated);
        _startApprovedTimers();
        unawaited(_sendTelemetry());
        await _syncManifestAndAssets();
      }
    } catch (_) {
      // Keep polling silently
    }
  }

  void _startDeviceWs(DeviceIdentity id) {
    if (_wsClient != null) {
      unawaited(_wsClient!.dispose());
    }
    final client = DeviceWsClient(
      identity: id,
      onMessage: _handleWsMessage,
      allowRemoteShell: const {'macos', 'windows', 'linux'}.contains(Platform.operatingSystem) &&
          Platform.environment['WHYSIGNAGE_ENABLE_REMOTE_SHELL'] == '1',
      onConnected: () => unawaited(_syncManifestAndAssets()),
      audioTelemetryProvider: () => _audioEngine?.telemetrySnapshot.toJson(),
    );
    _wsClient = client;
    unawaited(client.connect());
  }

  void _performLocalKioskExit() {
    final cfg = _manifest?.deviceConfig;
    final targetRes = resolveTargetWindowResolution(
      config: cfg,
      template: _manifest?.template,
    );
    final transparentBg =
        cfg?.letterboxColor.toLowerCase() == 'transparent';
    final exitedMode = WindowModeState(
      targetWidth: targetRes?.width,
      targetHeight: targetRes?.height,
      transparentBackground: transparentBg,
    );
    unawaited(_windowControl.exitKioskMode(
      targetWidth: targetRes?.width,
      targetHeight: targetRes?.height,
      transparentBackground: transparentBg,
    ));
    if (mounted) {
      setState(() {
        _kioskUnlockDialogOpen = false;
        _kioskUnlockError = null;
        _kioskPasswordCtrl.clear();
        _localKioskEscapeActive = true;
        _localKioskOverride = false;
        _activeWindowMode = exitedMode;
      });
    }
  }

  void _openKioskUnlockDialog() {
    _kioskPasswordCtrl.clear();
    unawaited(_windowControl.setCursorVisible(true));
    if (mounted) {
      setState(() {
        _kioskUnlockDialogOpen = true;
        _kioskUnlockError = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _kioskUnlockDialogOpen) {
          _kioskPasswordFocus.requestFocus();
        }
      });
    }
  }

  void _closeKioskUnlockDialog() {
    _kioskPasswordCtrl.clear();
    if (mounted) {
      setState(() {
        _kioskUnlockDialogOpen = false;
        _kioskUnlockError = null;
      });
    }
    if (_activeWindowMode.kioskMode) {
      unawaited(_windowControl.setCursorVisible(false));
    }
  }

  void _submitKioskUnlockPassword() {
    final password = _kioskPasswordCtrl.text;
    final hash = (_manifest?.deviceConfig?.kioskUnlockPasswordHash ?? '').trim();
    if (hash.isEmpty || verifyKioskUnlockPassword(password, hash)) {
      _performLocalKioskExit();
      return;
    }
    _kioskPasswordCtrl.clear();
    final l10n = AppLocalizations(
      _interactiveCtrl?.activeLocale ?? _manifest?.locale ?? _onboardingLocale,
    );
    if (mounted) {
      setState(() {
        _kioskUnlockError = l10n.tr('kiosk_invalid_password');
      });
      _kioskPasswordFocus.requestFocus();
    }
  }

  bool _handleGlobalKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (_showPoc || _showOfflineDemo || _identity?.pairingState != PairingState.approved) {
      return false;
    }

    if (_kioskUnlockDialogOpen) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _closeKioskUnlockDialog();
        return true;
      }
      return false;
    }

    // 1. Silently re-enable Kiosk mode after 10 consecutive "K" presses within 10s (no password, no hints).
    if (!_activeWindowMode.kioskMode) {
      _escapeDetector.reset();
      final isK = event.logicalKey == LogicalKeyboardKey.keyK;
      final kRes = _kioskEnableDetector.recordKeyPress(isKKey: isK);
      if (kRes.triggered) {
        final cfg = _manifest?.deviceConfig;
        final targetRes = resolveTargetWindowResolution(
          config: cfg,
          template: _manifest?.template,
        );
        final nextMode = WindowModeState(
          fullscreen: true,
          alwaysOnTop: true,
          kioskMode: true,
          targetWidth: targetRes?.width,
          targetHeight: targetRes?.height,
          transparentBackground:
              cfg?.letterboxColor.toLowerCase() == 'transparent',
        );
        unawaited(_windowControl.applyWindowMode(
          nextMode,
          allowLocalEscape: isLocalServerUrl(_identity?.serverUrl),
        ));
        if (mounted) {
          setState(() {
            _localKioskEscapeActive = false;
            _localKioskOverride = true;
            _activeWindowMode = nextMode;
          });
        }
        return true;
      }
    } else {
      _kioskEnableDetector.reset();
    }

    // 2. Silently track 10 consecutive ESC presses within 10s (zero hints during countdown).
    final passwordHash =
        (_manifest?.deviceConfig?.kioskUnlockPasswordHash ?? '').trim();
    final hasPassword = passwordHash.isNotEmpty;
    final allowLocal = isLocalServerUrl(_identity?.serverUrl);
    if (!_activeWindowMode.isLocked || (!hasPassword && !allowLocal)) {
      return false;
    }

    final isEsc = event.logicalKey == LogicalKeyboardKey.escape;
    final res = _escapeDetector.recordKeyPress(isEscapeKey: isEsc);
    if (res.triggered) {
      if (hasPassword) {
        _openKioskUnlockDialog();
      } else {
        _performLocalKioskExit();
      }
      return true;
    }
    return false;
  }

  Future<void> _applyRemoteWindowConfig(
    DeviceConfigSpec? cfg, {
    TemplateSpec? activeTemplate,
    bool forceReapply = false,
  }) async {
    final targetRes = resolveTargetWindowResolution(
      config: cfg,
      template: activeTemplate,
    );
    final transparentBg = cfg?.letterboxColor.toLowerCase() == 'transparent';
    var desired = WindowModeState(
      fullscreen: cfg?.fullscreen ?? false,
      alwaysOnTop: cfg?.alwaysOnTop ?? false,
      kioskMode: cfg?.kioskMode ?? false,
      targetWidth: targetRes?.width,
      targetHeight: targetRes?.height,
      transparentBackground: transparentBg,
    );
    final sig = desired.signature;
    if (!desired.isLocked || forceReapply || sig != _lastRemoteWindowSig) {
      _localKioskEscapeActive = false;
    }
    if (forceReapply || sig != _lastRemoteWindowSig) {
      _localKioskOverride = false;
    }
    _lastRemoteWindowSig = sig;
    if (_localKioskEscapeActive) {
      return;
    }
    if (_localKioskOverride) {
      desired = desired.copyWith(
        fullscreen: true,
        alwaysOnTop: true,
        kioskMode: true,
      );
    }
    if (desired != _activeWindowMode || forceReapply) {
      _activeWindowMode = desired;
      _escapeDetector.reset();
      _kioskEnableDetector.reset();
      await _windowControl.applyWindowMode(
        desired,
        allowLocalEscape: isLocalServerUrl(_identity?.serverUrl),
      );
    }
  }

  void _handleWsMessage(String type, Map<String, dynamic> payload) {
    switch (type) {
      case 'playlist_switch':
        if (payload.isNotEmpty) {
          SignageWebView.emitGlobalEvent('playlist_switch', payload);
        }
        unawaited(_syncManifestAndAssets());
        break;
      case 'power_control':
      case 'dim_level':
        final targetDev = payload['device_id']?.toString();
        if (!EcoPowerController.matchesTargetDevice(
            targetDev, _identity?.deviceId)) {
          break;
        }
        final action = (payload['action'] as String?) ??
            (type == 'dim_level' ? 'dim' : 'dim');
        final bright = (payload['brightness_pct'] as num?)?.toInt() ?? 30;
        final ctrl = _ecoPowerCtrl ??
            EcoPowerController(
              capabilities: (_deviceCaps?.capabilities) ??
                  const DeviceCapabilitiesSpec(),
            );
        _ecoPowerCtrl = ctrl;
        unawaited(() async {
          final nextState = await ctrl.applyCommand(
            action: action,
            brightnessPct: bright,
          );
          final isStandby =
              nextState.mode == 'standby' || (nextState.mode == 'blackout_overlay' && nextState.blackoutOpacity >= 0.99);
          _manualStandbyOverride = isStandby ? true : (action == 'power_on' ? false : null);
          if (mounted) {
            setState(() {
              _displayStandby = isStandby;
              _ecoBlackoutOpacity = nextState.blackoutOpacity.clamp(0.0, 1.0);
            });
          }
          SignageWebView.emitGlobalEvent('eco.power_state', {
            'mode': nextState.mode,
            'protocol_used': nextState.protocolUsed,
            'brightness_pct': nextState.brightnessPct,
            'opacity': nextState.blackoutOpacity,
            'fallback_applied': nextState.fallbackApplied,
          });
        }());
        break;
      case 'manifest_update':
        unawaited(_syncManifestAndAssets(
          forceReapplyWindowMode: payload['reason'] == 'device_config_updated',
        ));
        break;
      case 'cache_purge':
        final rawHashes = (payload['sha256_hashes'] as List<dynamic>?) ?? const [];
        final hashes = rawHashes.map((e) => e.toString().trim().toLowerCase()).where((e) => e.isNotEmpty).toList();
        if (hashes.isNotEmpty) {
          unawaited(() async {
            await _cache?.purgeHashes(hashes);
            final current = _manifest;
            if (current != null &&
                current.assets.any((a) => hashes.contains(a.sha256Hash.trim().toLowerCase()))) {
              await _syncManifestAndAssets();
            }
          }());
        }
        break;
      case 'screenshot_request':
        unawaited(captureAndUploadScreenshot());
        break;
      case 'live_stream_start':
        _startLiveStream(
          streamId: (payload['stream_id'] as String?) ?? 'live',
          fps: (payload['fps'] as num?)?.toInt() ?? 2,
          maxDurationSec: (payload['max_duration_sec'] as num?)?.toInt() ?? 120,
          quality: (payload['quality'] as String?) ?? 'medium',
        );
        break;
      case 'live_stream_stop':
        _stopLiveStream();
        break;
      case 'shell_exec':
        final reqId = (payload['request_id'] as String?) ?? '';
        final cmd = (payload['command'] as String?) ?? '';
        final sessionId = (payload['session_id'] as String?) ?? 'default';
        final timeoutSec = (payload['timeout_sec'] as num?)?.toInt() ?? 10;
        if (reqId.isNotEmpty && cmd.isNotEmpty) {
          _recordPlayerLog('warn', 'ws', 'authorized remote shell request');
          unawaited(() async {
            final res = await _supervisor.execShellCommand(
              cmd,
              timeoutSec: timeoutSec,
              sessionId: sessionId,
            );
            if (res != null) {
              _wsClient?.sendJson('shell_output', {
                'request_id': reqId,
                'session_id': res['session_id'] ?? sessionId,
                if (res['cwd'] != null) 'cwd': res['cwd'],
                'exit_code': res['exit_code'] ?? 0,
                'stdout': res['stdout'] ?? '',
                'stderr': res['stderr'] ?? '',
                'duration_ms': res['duration_ms'] ?? 0,
                'truncated': res['truncated'] ?? false,
              });
            } else {
              // Standalone desktop fallback preserving cwd per session_id & supporting interrupt
              final sw = Stopwatch()..start();
              final prevCwd = _standaloneShellCwd[sessionId];
              const cwdMarker = '__WS_CWD__=';
              final wrapped = Platform.isWindows
                  ? '$cmd & echo $cwdMarker%CD%'
                  : '$cmd; __ws_ec=\$?; printf "\\n$cwdMarker%s\\n" "\$PWD"; exit \$__ws_ec';
              try {
                final proc = await Process.start(
                  Platform.isWindows ? 'cmd' : 'sh',
                  [Platform.isWindows ? '/C' : '-c', wrapped],
                  workingDirectory: prevCwd,
                );
                _activeShellProcesses[sessionId] = proc;
                final stdoutFuture = proc.stdout.transform(utf8.decoder).join();
                final stderrFuture = proc.stderr.transform(utf8.decoder).join();
                final exitCode = await proc.exitCode.timeout(
                  Duration(seconds: timeoutSec),
                  onTimeout: () {
                    proc.kill();
                    return 124;
                  },
                );
                var stdoutStr = await stdoutFuture;
                final stderrStr = await stderrFuture;
                if (_activeShellProcesses[sessionId] == proc) {
                  _activeShellProcesses.remove(sessionId);
                }
                var cwdOut = prevCwd ?? Directory.current.path;
                final idx = stdoutStr.lastIndexOf(cwdMarker);
                if (idx >= 0) {
                  cwdOut = stdoutStr.substring(idx + cwdMarker.length).trim();
                  stdoutStr = stdoutStr.substring(0, idx);
                  _standaloneShellCwd[sessionId] = cwdOut;
                }
                _wsClient?.sendJson('shell_output', {
                  'request_id': reqId,
                  'session_id': sessionId,
                  'cwd': cwdOut,
                  'exit_code': exitCode,
                  'stdout': stdoutStr,
                  'stderr': stderrStr,
                  'duration_ms': sw.elapsedMilliseconds,
                });
              } catch (e) {
                _activeShellProcesses.remove(sessionId);
                _wsClient?.sendJson('shell_output', {
                  'request_id': reqId,
                  'session_id': sessionId,
                  'exit_code': 124,
                  'stdout': '',
                  'stderr': e.toString(),
                  'duration_ms': sw.elapsedMilliseconds,
                });
              }
            }
          }());
        }
        break;
      case 'shell_interrupt':
        final intSession = (payload['session_id'] as String?) ?? 'default';
        _recordPlayerLog('warn', 'ws', 'remote shell_interrupt ($intSession)');
        final activeProc = _activeShellProcesses.remove(intSession);
        if (activeProc != null) {
          activeProc.kill(ProcessSignal.sigint);
        }
        unawaited(_supervisor.interruptShell(sessionId: intSession));
        break;
      case 'shell_pty_open':
        final ptySess = (payload['session_id'] as String?)?.trim().isNotEmpty == true
            ? (payload['session_id'] as String).trim()
            : 'pty-${DateTime.now().millisecondsSinceEpoch}';
        final ptyCols = (payload['cols'] as num?)?.toInt() ?? 80;
        final ptyRows = (payload['rows'] as num?)?.toInt() ?? 24;
        final openReqId = (payload['request_id'] as String?) ?? '';
        unawaited(() async {
          final opened = await _supervisor.openPty(
            sessionId: ptySess,
            cols: ptyCols,
            rows: ptyRows,
          );
          final sid = (opened?['session_id'] as String?) ?? ptySess;
          _wsClient?.sendJson('shell_pty_opened', {
            if (openReqId.isNotEmpty) 'request_id': openReqId,
            'session_id': sid,
            'ok': opened != null,
          });
          if (opened != null) {
            _activePtyTimers.remove(sid)?.cancel();
            _activePtyTimers[sid] = Timer.periodic(
              const Duration(milliseconds: 100),
              (timer) async {
                if (!mounted) {
                  timer.cancel();
                  _activePtyTimers.remove(sid);
                  return;
                }
                final polled = await _supervisor.pollPty(sid);
                if (polled == null) return;
                final chunk = (polled['data'] ?? polled['output'] ?? polled['stdout'] ?? '')
                    .toString();
                final closed = polled['closed'] == true || polled['eof'] == true;
                if (chunk.isNotEmpty || closed) {
                  _wsClient?.sendJson('shell_pty_output', {
                    'session_id': sid,
                    'data': chunk,
                    if (closed) 'closed': true,
                    if (polled['exit_code'] != null) 'exit_code': polled['exit_code'],
                  });
                }
                if (closed) {
                  timer.cancel();
                  _activePtyTimers.remove(sid);
                }
              },
            );
          }
        }());
        break;
      case 'shell_pty_input':
        final inSess = (payload['session_id'] as String?) ?? '';
        final inData = (payload['data'] ?? payload['input'] ?? '').toString();
        if (inSess.isNotEmpty) {
          unawaited(_supervisor.writePty(inSess, inData));
        }
        break;
      case 'shell_pty_resize':
        final rsSess = (payload['session_id'] as String?) ?? '';
        final rsCols = (payload['cols'] as num?)?.toInt() ?? 80;
        final rsRows = (payload['rows'] as num?)?.toInt() ?? 24;
        if (rsSess.isNotEmpty) {
          unawaited(_supervisor.resizePty(rsSess, cols: rsCols, rows: rsRows));
        }
        break;
      case 'shell_pty_close':
        final clSess = (payload['session_id'] as String?) ?? '';
        if (clSess.isNotEmpty) {
          _activePtyTimers.remove(clSess)?.cancel();
          unawaited(_supervisor.closePty(clSess));
        }
        break;
      case 'logs_subscribe':
        _logsSubscribed = true;
        final tail = (payload['tail'] as num?)?.toInt() ?? 200;
        unawaited(() async {
          final helperLogs = await _supervisor.fetchLogs(tail: tail);
          final combined = <Map<String, dynamic>>[
            ..._playerLogs,
            if (helperLogs != null) ...helperLogs,
          ];
          _wsClient?.sendJson('device_log', {'entries': combined});
        }());
        break;
      case 'logs_unsubscribe':
        _logsSubscribed = false;
        break;
      case 'support_bundle_request':
        final reqId = (payload['request_id'] as String?) ?? '';
        if (reqId.isNotEmpty) {
          unawaited(() async {
            var bytes = await _supervisor.fetchSupportBundleBytes();
            bytes ??= PureDartZipBuilder.buildZip({
              'logs/player_logs.json': Uint8List.fromList(utf8.encode(jsonEncode(_playerLogs))),
              'meta/device_info.json': Uint8List.fromList(
                utf8.encode(
                  jsonEncode({
                    'device_id': _identity?.deviceId ?? '',
                    'app_version': kPlayerAppVersion,
                    'os': Platform.operatingSystem,
                    'display_output': widget.displayOutput,
                    'started_at': _startedAt.toIso8601String(),
                  }),
                ),
              ),
            });
            _wsClient?.sendJson('support_bundle_ready', {
              'request_id': reqId,
              'filename': 'support-bundle-${_identity?.deviceId ?? "node"}.zip',
              'zip_b64': base64Encode(bytes),
            });
          }());
        }
        break;
      case 'command':
        final cmd = (payload['command'] ?? payload['action']) as String?;
        if (cmd == 'refresh_manifest' || cmd == 'sync') {
          unawaited(_syncManifestAndAssets());
        } else if (cmd == 'screenshot' || cmd == 'screenshot_request') {
          unawaited(captureAndUploadScreenshot());
        } else if (cmd == 'display_on' || cmd == 'display_off') {
          final isOff = cmd == 'display_off';
          _manualStandbyOverride = isOff;
          unawaited(_supervisor.setDisplayPower(
            !isOff,
            input: payload['input'] as String?,
          ));
          if (mounted) {
            setState(() => _displayStandby = isOff);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                unawaited(captureAndUploadScreenshot());
              }
            });
          }
        } else if (cmd == 'check_ota' || cmd == 'ota_update') {
          unawaited(_checkAndApplyOta());
        } else if (cmd == 'locate_device') {
          unawaited(_performGeolocation(force: true));
        } else if (cmd == 'reset_session') {
          final ctrl = _interactiveCtrl;
          if (ctrl != null) unawaited(ctrl.resetSession());
        } else if (cmd == 'reboot') {
          unawaited(_handleRemoteReboot(mode: (payload['mode'] as String?) ?? 'os'));
        } else if (cmd == 'navigate') {
          final rawUrl = (payload['url'] ?? payload['deeplink']) as String?;
          if (rawUrl != null && rawUrl.isNotEmpty) {
            final uri = Uri.tryParse(rawUrl);
            if (uri != null && uri.scheme == 'whysignage') {
              _interactiveCtrl?.handleDeeplink(
                uri,
                sourceZoneId: 'ws_remote',
                allowedActions: const ['*'],
              );
            }
          }
        } else if (cmd == 'audio_set_volume') {
          final vol = (payload['volume_percent'] as num?)?.toInt();
          if (vol != null && _audioEngine != null) {
            unawaited(() async {
              await _audioEngine!.setMasterVolume(vol);
              _wsClient?.sendHeartbeatNow();
            }());
          }
        } else if (cmd == 'audio_mute' || cmd == 'audio_unmute') {
          final muted = payload['muted'] as bool? ?? (cmd == 'audio_mute');
          if (_audioEngine != null) {
            unawaited(() async {
              await _audioEngine!.setMuted(muted);
              _wsClient?.sendHeartbeatNow();
            }());
          }
        } else if (cmd == 'audio_trigger_jingle') {
          final jid = (payload['jingle_id'] as String?) ?? '';
          if (jid.isNotEmpty && _audioEngine != null) {
            unawaited(_audioEngine!.triggerJingleById(jid));
          }
        }
        break;
      case 'emergency_alert':
        if (payload['mute_radio'] != false && _audioEngine != null) {
          _mutedByEmergency = true;
          unawaited(() async {
            await _audioEngine!.setMuted(true);
            _wsClient?.sendHeartbeatNow();
          }());
        }
        SignageWebView.emitGlobalEvent('emergency.activated', payload);
        unawaited(_syncManifestAndAssets());
        break;
      case 'emergency_cleared':
        if (_mutedByEmergency && _audioEngine != null) {
          _mutedByEmergency = false;
          unawaited(() async {
            await _audioEngine!.setMuted(false);
            _wsClient?.sendHeartbeatNow();
          }());
        }
        SignageWebView.emitGlobalEvent('emergency.cleared', payload);
        unawaited(_syncManifestAndAssets());
        break;
      case 'device_revoked':
        _bootClockWatch?.cancel();
        _manifestExpiryTimer?.cancel();
        LocalHtml5BundleServer.instance.clearDeviceProxy();
        if (_wsClient != null) {
          unawaited(_wsClient!.dispose());
          _wsClient = null;
        }
        _manifestSyncTimer?.cancel();
        _manifestSyncTimer = null;
        _analyticsTimer?.cancel();
        _analyticsTimer = null;
        _telemetryTimer?.cancel();
        _telemetryTimer = null;
        _watchdogTimer?.cancel();
        _watchdogTimer = null;
        _previewTimer?.cancel();
        _previewTimer = null;
        _scheduleEvalTimer?.cancel();
        _scheduleEvalTimer = null;
        _otaTimer?.cancel();
        _otaTimer = null;
        _manualStandbyOverride = null;
        _lastScheduledPowerOn = null;
        _stopLiveStream();
        _localKioskEscapeActive = false;
        _localKioskOverride = false;
        _initialLocationAttempted = false;
        _activeWindowMode = WindowModeState.normal;
        _lastRemoteWindowSig = WindowModeState.normal.signature;
        _escapeDetector.reset();
        _kioskEnableDetector.reset();
        unawaited(_windowControl.exitKioskMode());
        final current = _identity;
        if (current != null && mounted) {
          final revoked = current.copyWith(pairingState: PairingState.revoked);
          unawaited(_pairingService.saveIdentity(revoked));
          _configureProxyFor(revoked);
          setState(() {
            _identity = revoked;
            _manifest = null;
            _envelope = null;
            _manifestTrust = null;
            _kioskUnlockDialogOpen = false;
            _kioskUnlockError = null;
            _kioskPasswordCtrl.clear();
          });
        }
        break;
    }
  }

  void _evaluateLiveSchedules() {
    final man = _manifest;
    if (man == null || !mounted) return;
    final nowUtc =
        DateTime.fromMillisecondsSinceEpoch(_clock.nowUtcMs(), isUtc: true);
    var hasEmergency = false;
    if (man.zoneOverrides.isNotEmpty) {
      final globalDec = PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: nowUtc,
        zoneId: '*',
        overrides: man.zoneOverrides,
      );
      if (globalDec.override != null &&
          globalDec.override!.priority == 1 &&
          (globalDec.override!.type == 'emergency' ||
              globalDec.override!.type == 'alert')) {
        hasEmergency = true;
      }
    }

    var standbyChanged = false;
    final pwr = man.powerSchedule;
    if (pwr != null && pwr.enabled) {
      final scheduledOn = PlaybackPriorityEngine.isPowerScheduleOn(
        nowUtc: nowUtc,
        schedule: pwr,
      );
      if (_lastScheduledPowerOn != null && _lastScheduledPowerOn != scheduledOn) {
        _manualStandbyOverride = null;
      }
      _lastScheduledPowerOn = scheduledOn;
      final desiredStandby =
          hasEmergency ? false : (_manualStandbyOverride ?? !scheduledOn);
      if (desiredStandby != _displayStandby) {
        standbyChanged = true;
        _displayStandby = desiredStandby;
        unawaited(_supervisor.setDisplayPower(
          !desiredStandby,
          input: pwr.defaultInput.isNotEmpty ? pwr.defaultInput : null,
        ));
      }
    } else if (hasEmergency && _displayStandby) {
      standbyChanged = true;
      _displayStandby = false;
      unawaited(_supervisor.setDisplayPower(true));
    }

    final curMinute = nowUtc.millisecondsSinceEpoch ~/ 60000;
    final minuteAdvanced = curMinute != _scheduleTickMinute;
    if (minuteAdvanced) {
      _scheduleTickMinute = curMinute;
    }
    if (standbyChanged || minuteAdvanced) {
      setState(() {});
    }
  }

  PlaybackManifestTrust _playbackTrustFor(DeviceIdentity id, List<int> ed25519) =>
      PlaybackManifestTrust(
        ed25519PublicKey: ed25519,
        mldsa65PublicKey: id.pinnedServerPubMldsa65B64u,
        keyId: id.pinnedServerKeyId,
        minCryptoProfile: id.minCryptoProfile,
      );

  Future<void> _retryBootCache(DeviceIdentity id, SignedManifestEnvelope env,
      BootClockWatch watch) async {
    bool waiting() => mounted && identical(_identity, id) &&
        identical(_bootClockWatch, watch) && _manifest == null &&
        id.pairingState == PairingState.approved;
    if (!waiting()) return;
    final Manifest verified;
    try {
      verified = (await SignageCrypto.verifyBoundDeviceManifest(
        env, id, sequenceStore: _pqcSeqStore!, fromCache: true,
      )).forDisplayOutput(widget.displayOutput);
    } catch (_) {
      // A time correction cannot make an invalid signature or stale sequence valid.
      return;
    }
    if (!waiting()) return;
    final pinned = base64Decode(id.pinnedServerPubEd25519B64!);
    final trust = _playbackTrustFor(id, pinned);
    setState(() {
      _envelope = env;
      _manifestTrust = trust;
      _manifest = verified;
    });
    _scheduleManifestExpiry(env, verified);
    unawaited(_audioEngine?.applyManifest(verified, envelope: env,
        manifestTrust: trust, pinnedServerPubKey: pinned));
  }

  void _scheduleManifestExpiry(SignedManifestEnvelope envelope, Manifest manifest) {
    _bootClockWatch?.cancel();
    _bootClockWatch = null;
    _manifestExpiryTimer?.cancel();
    final hybrid = envelope.envelopeV2;
    final limit = hybrid == null
        ? DateTime.tryParse(manifest.issuedAtUtc)?.add(const Duration(hours: 24))
        : DateTime.tryParse((hybrid['expires_at_utc'] as String?) ?? '');
    final remaining = limit?.difference(DateTime.now()) ?? Duration.zero;
    _manifestExpiryTimer = Timer(remaining, () {
      if (!mounted || !identical(_envelope, envelope)) return;
      _stopLiveStream();
      unawaited(_audioEngine?.applyManifest(null));
      setState(() {
        _envelope = null;
        _manifest = null;
        _manifestTrust = null;
      });
    });
  }

  Future<void> _syncManifestAndAssets({
    bool forceReapplyWindowMode = false,
  }) async {
    final id = _identity;
    final cache = _cache;
    if (_manifestSyncInFlight || id == null || id.pairingState != PairingState.approved ||
        cache == null || id.pinnedServerPubEd25519B64 == null) return;
    _manifestSyncInFlight = true;

    final conn = ServerConnector(identity: id);
    try {
      final env = await conn.fetchSignedManifest(displayOutput: widget.displayOutput);
      final pinnedPub = base64Decode(id.pinnedServerPubEd25519B64!);
      final verified = (await SignageCrypto.verifyBoundDeviceManifest(
        env, id, sequenceStore: _pqcSeqStore!, fromCache: false,
      )).forDisplayOutput(widget.displayOutput);
      if (!mounted || !identical(id, _identity)) return;
      final manifestTrust = _playbackTrustFor(id, pinnedPub);
      if (env.keyRotationCert != null &&
          id.pinnedServerPubMldsa65B64u != null &&
          id.pinnedServerPubMldsa65B64u!.isNotEmpty) {
        try {
          final currentBundle = PublicBundleV2(
            keyId: id.pinnedServerKeyId ?? '',
            ed25519PubB64u: encodeBase64UrlNoPad(pinnedPub),
            mldsa65PubB64u: id.pinnedServerPubMldsa65B64u!,
          );
          final rot = verifyKeyRotationCert(
            SignedEnvelopeV2.fromJson(env.keyRotationCert!),
            currentBundle,
          );
          final newBundle = rot.toNewPublicBundle();
          final rotatedId = id.copyWith(
            pinnedServerKeyId: newBundle.keyId,
            pinnedServerPubEd25519B64:
                base64Encode(decodeBase64UrlStrict(newBundle.ed25519PubB64u)),
            pinnedServerPubMldsa65B64u: newBundle.mldsa65PubB64u,
          );
          _identity = rotatedId;
          _configureProxyFor(rotatedId);
          await _pairingService.saveIdentity(rotatedId);
        } catch (_) {}
      }

      if (verified.purgedAssetHashes.isNotEmpty) {
        await cache.purgeHashes(verified.purgedAssetHashes);
      }

      final pinnedHashes =
          verified.assets.map((a) => a.sha256Hash.trim().toLowerCase()).toSet();
      var incomingBytes = 0;
      for (final asset in verified.assets) {
        if (!await cache.hasVerifiedBlob(asset.sha256Hash)) {
          incomingBytes += asset.sizeBytes > 0 ? asset.sizeBytes : 0;
        }
      }
      await cache.enforceSpaceBudget(
        pinnedHashes: pinnedHashes,
        incomingBytes: incomingBytes,
      );

      final emergencyMediaIds = <String>{
        for (final ov in verified.zoneOverrides)
          if (ov.enabled &&
              ov.priority == PlaybackPriorityEngine.priorityEmergency &&
              ov.mediaId != null &&
              ov.mediaId!.isNotEmpty)
            ov.mediaId!,
      };
      final syncNowUtc =
          DateTime.fromMillisecondsSinceEpoch(_clock.nowUtcMs(), isUtc: true);
      for (final asset in verified.assets) {
        final isEmerg = emergencyMediaIds.contains(asset.id);
        if (!PlaybackPriorityEngine.canDownloadNow(
          nowUtc: syncNowUtc,
          policy: verified.bandwidthPolicy,
          isEmergency: isEmerg,
        )) {
          continue;
        }
        final maxRate = PlaybackPriorityEngine.effectiveDownloadBytesPerSec(
          policy: verified.bandwidthPolicy,
          deviceConfig: verified.deviceConfig,
          isEmergency: isEmerg,
        );
        await conn.downloadAssetToCache(
          asset,
          cache,
          maxBytesPerSec: maxRate,
          edgeCacheUrl: verified.deviceConfig?.edgeCacheUrl,
          edgeCacheToken: verified.deviceConfig?.edgeCacheToken,
        );
      }
      await cache.enforceSpaceBudget(pinnedHashes: pinnedHashes);
      await cache.gcExtractedHtml5Bundles(pinnedHashes);
      if (!mounted || _identity?.pairingState != PairingState.approved ||
          _identity?.deviceId != id.deviceId || _identity?.serverId != id.serverId) return;
      if (verified.fallback != null) {
        unawaited(cache.saveCachedBranding(verified.fallback!));
        _cachedBranding = verified.fallback;
      }
      setState(() {
        _envelope = env;
        _manifestTrust = manifestTrust;
        _manifest = verified;
      });
      unawaited(
        _audioEngine?.applyManifest(
          verified,
          envelope: env,
          pinnedServerPubKey: pinnedPub,
          manifestTrust: manifestTrust,
        ),
      );
      _scheduleManifestExpiry(env, verified);
      await cache.saveManifestJson(jsonEncode(env.toJson()));
      _recordPlayerLog('info', 'manifest', 'Verified manifest ${verified.manifestId}');
      _evaluateLiveSchedules();
      final cfgInterval = verified.deviceConfig?.screenshotIntervalSec ?? 300;
      if (cfgInterval != _activePreviewIntervalSec) {
        _configurePreviewTimer(cfgInterval);
      }
      unawaited(_applyRemoteWindowConfig(
        verified.deviceConfig,
        activeTemplate: verified.template,
        forceReapply: forceReapplyWindowMode,
      ));
      if (verified.hasLocation) {
        _initialLocationAttempted = true;
      } else if (!_initialLocationAttempted) {
        _initialLocationAttempted = true;
        unawaited(_performGeolocation(force: false));
      }
      final ntpSrv = verified.deviceConfig?.ntpServer ?? '';
      if (ntpSrv.isNotEmpty && ntpSrv != _lastNtpServer) {
        _lastNtpServer = ntpSrv;
        unawaited(_supervisor.setNtpServer(ntpSrv));
        if (!_supervisor.isAvailable) {
          unawaited(_clock.syncFromSpec(ntpSrv).catchError((_) => 0));
        }
      }
      if (verified.bandwidthPolicy != null) {
        unawaited(_supervisor.updateDownloadPolicy(verified.bandwidthPolicy!));
      }
      if (verified.powerSchedule != null) {
        unawaited(_supervisor.updatePowerSchedule(verified.powerSchedule!));
      }
      var maxZoneTimeout = 0;
      String? returnTemplateId;
      for (final z in verified.template.zones) {
        if (z.inactivityTimeoutSec > maxZoneTimeout) {
          maxZoneTimeout = z.inactivityTimeoutSec;
        }
        if (returnTemplateId == null &&
            z.returnTemplateId != null &&
            z.returnTemplateId!.isNotEmpty) {
          returnTemplateId = z.returnTemplateId;
        }
      }
      _interactiveCtrl?.reconfigure(
        defaultLocale: verified.locale,
        inactivityTimeoutSec: maxZoneTimeout > 0 ? maxZoneTimeout : 60,
        returnTemplateId: returnTemplateId,
      );
    } catch (e) {
      // Offline-First: retain last verified manifest
      debugPrint('Manifest sync failed: $e');
    } finally {
      _manifestSyncInFlight = false;
      await conn.close();
    }
  }

  Future<void> _performGeolocation({required bool force}) async {
    if (_locatingInFlight) return;
    final id = _identity;
    if (id == null || id.pairingState != PairingState.approved) return;
    _locatingInFlight = true;
    final conn = ServerConnector(identity: id);
    try {
      final fix = await _geolocation.getCurrentLocation();
      // Automatic initial check updates server only when OS fix is precise (<= 150m);
      // on-demand server requests always report status/accuracy back so the UI can notify.
      if (!force && !fix.isPrecise()) {
        return;
      }
      await conn.reportDeviceLocation(fix, force: force);
    } catch (_) {
      // Non-fatal geolocation failure never disrupts signage playback
    } finally {
      _locatingInFlight = false;
      await conn.close();
    }
  }

  Future<void> _checkAndApplyOta() async {
    final id = _identity;
    if (id == null ||
        id.pairingState != PairingState.approved ||
        id.pinnedServerPubEd25519B64 == null) {
      return;
    }
    final conn = ServerConnector(identity: id);
    try {
      final ver = Platform.version.toLowerCase();
      final arch = (ver.contains('arm64') || ver.contains('aarch64')) ? 'arm64' : 'amd64';
      final env = await conn.fetchLatestOtaEnvelope(
        osType: Platform.operatingSystem,
        arch: arch,
        supportsStaging: true,
        currentVersion: kPlayerAppVersion,
      );
      if (env == null) return;
      final stagingBase = await getTemporaryDirectory();
      final mgr = StagedOtaManager(
        stagingDir: Directory('${stagingBase.path}${Platform.pathSeparator}whysignage_ota_staging'),
        currentVersion: kPlayerAppVersion,
      );
      await mgr.processSignedEnvelope(
        envelope: env,
        pinnedServerPubB64: id.pinnedServerPubEd25519B64!,
        pinnedServerPubMldsa65B64u: id.pinnedServerPubMldsa65B64u,
        pinnedServerKeyId: id.pinnedServerKeyId,
        minCryptoProfile: id.minCryptoProfile,
        sequenceStore: _pqcSeqStore,
        lastAppliedReleaseId: _lastAppliedOtaReleaseId ?? '',
        downloadBinary: (dlPath) => conn.downloadBlobBytes(
          dlPath,
          edgeCacheUrl: _manifest?.deviceConfig?.edgeCacheUrl,
          edgeCacheToken: _manifest?.deviceConfig?.edgeCacheToken,
        ),
        applyToSupervisor: ({
          required envelope,
          required pinnedServerPubB64,
          required binaryBytes,
        }) =>
            _supervisor.applyOtaUpdate(
          envelope: envelope,
          pinnedServerPubB64: pinnedServerPubB64,
          pinnedServerPubMldsa65B64u: id.pinnedServerPubMldsa65B64u,
          pinnedServerKeyId: id.pinnedServerKeyId,
          minCryptoProfile: id.minCryptoProfile,
          binaryBytes: binaryBytes,
        ),
        reportStatus: ({
          required releaseId,
          required state,
          rolloutId,
          reportedVersion,
          errorMessage,
        }) async {
          await conn.reportOtaStatus(
            releaseId: releaseId,
            rolloutId: rolloutId,
            state: state,
            reportedVersion: reportedVersion,
            errorMessage: errorMessage,
          );
        },
        reportTamper: (tamperEvent) async {
          _wsClient?.sendJson('tamper_alert', {
            'asset_id': tamperEvent.assetId,
            'expected_sha256': tamperEvent.expectedSha256,
            'actual_sha256': tamperEvent.actualSha256,
            'quarantined_at': tamperEvent.quarantinedPath,
          });
          await conn.reportTamperAlert(tamperEvent);
        },
        onAppliedPersist: (releaseId) async {
          _lastAppliedOtaReleaseId = releaseId;
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('whysignage_last_ota_release_id', releaseId);
          } catch (_) {}
        },
      );
    } catch (_) {
      // Non-fatal OTA check failure
    } finally {
      await conn.close();
    }
  }

  Future<void> _handleRemoteReboot({required String mode}) async {
    final supervisorHandled = await _supervisor.requestReboot(mode: mode);
    if (!supervisorHandled || mode == 'player') {
      final ctrl = _interactiveCtrl;
      if (ctrl != null) {
        await ctrl.resetSession();
      }
      if (mounted) {
        setState(() => _displayStandby = false);
      }
      await _syncManifestAndAssets(forceReapplyWindowMode: true);
    }
  }

  void _handleDecodeError(String err) {
    final clean = err.trim();
    if (clean.isEmpty) return;
    _decodeErrorCount++;
    _lastDecodeError = clean.length > 200 ? clean.substring(0, 200) : clean;
    _recordPlayerLog('error', 'decode', _lastDecodeError);
  }

  Future<void> _handleTamperDetected(TamperEvent event, AssetSpec asset) async {
    final id = _identity;
    final cache = _cache;
    if (id == null) return;
    _wsClient?.sendJson('tamper_alert', {
      'asset_id': event.assetId,
      'expected_sha256': event.expectedSha256,
      'actual_sha256': event.actualSha256,
      'quarantined_at': event.quarantinedPath,
    });
    final conn = ServerConnector(identity: id);
    try {
      await conn.reportTamperAlert(event);
      if (cache != null) {
        await conn.downloadAssetToCache(
          asset,
          cache,
          edgeCacheUrl: _manifest?.deviceConfig?.edgeCacheUrl,
          edgeCacheToken: _manifest?.deviceConfig?.edgeCacheToken,
        );
        if (await cache.hasVerifiedBlob(asset.sha256Hash) && mounted) {
          setState(() => _cacheRevision++);
        }
      }
    } catch (_) {
      // Retry on next manifest sync if offline
    } finally {
      await conn.close();
    }
  }

  void _handleCancelPairing() {
    _pollTimer?.cancel();
    _pollTimer = null;
    final current = _identity;
    if (current != null) {
      final reset = current.copyWith(pairingState: PairingState.unpaired);
      unawaited(_pairingService.saveIdentity(reset));
      _configureProxyFor(reset);
      setState(() {
        _identity = reset;
        _confirmationCode = null;
        _errorMsg = null;
        _busy = false;
      });
    } else {
      setState(() {
        _confirmationCode = null;
        _errorMsg = null;
        _busy = false;
      });
    }
  }

  Future<void> _handlePairSubmit({
    required String serverId,
    required String serverUrl,
    required String relayUrl,
    required String enrollmentToken,
  }) async {
    if (_identity == null) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
      _pairingStatusMsg = serverUrl.trim().isEmpty
          ? 'Ricerca server sulla rete locale...'
          : 'Connessione al server...';
    });
    try {
      final detectedRes = await _windowControl.detectScreenResolution();
      if (detectedRes != null && detectedRes.isNotEmpty) {
        _detectedResolution = detectedRes;
      }
      final res = await _pairingService.requestPairing(
        identity: _identity!,
        serverId: serverId,
        serverUrl: serverUrl,
        relayUrl: relayUrl,
        enrollmentToken: enrollmentToken,
        resolution: _detectedResolution.isNotEmpty
            ? _detectedResolution
            : '1920x1080',
        deviceMode: widget.forceAudioOnly ? 'audio_only' : 'signage',
      );
      if (!mounted) return;
      setState(() {
        _identity = res.identity;
        _confirmationCode = res.confirmationCode;
      });
      _startPairingPoller();
      await _pollNow();
    } catch (e) {
      if (mounted) {
        setState(() => _errorMsg = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _pairingStatusMsg = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final trimmedProfile = widget.profileName.trim();
    return MaterialApp(
      title: trimmedProfile.isEmpty
          ? 'WhySignage Player'
          : 'WhySignage Player ($trimmedProfile)',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: _buildHome(),
    );
  }

  Widget _wrapVideowallIfConfigured(Widget stage) {
    final man = _manifest;
    if (man != null && man.zoneOverrides.isNotEmpty) {
      final nowUtc = DateTime.fromMillisecondsSinceEpoch(_clock.nowUtcMs(), isUtc: true);
      final globalDecision = PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: nowUtc,
        zoneId: '*',
        overrides: man.zoneOverrides,
      );
      if (globalDecision.override != null &&
          globalDecision.override!.priority == 1 &&
          (globalDecision.override!.type == 'emergency' ||
              globalDecision.override!.type == 'alert')) {
        return stage;
      }
    }
    Widget current = stage;
    final vw = widget.videowallLayout;
    final manifestTile = _manifest?.videowallTile;
    if (vw != null) {
      final viewport =
          TileViewport.compute(vw, widget.videowallRow, widget.videowallCol);
      current = VideowallTileView(viewport: viewport, child: current);
    } else if (manifestTile != null &&
        manifestTile.cropW > 0 &&
        manifestTile.cropH > 0) {
      final viewport = TileViewport(
        row: manifestTile.row,
        col: manifestTile.col,
        cropX: manifestTile.cropX,
        cropY: manifestTile.cropY,
        cropW: manifestTile.cropW,
        cropH: manifestTile.cropH,
        totalCanvasWidthMm: manifestTile.totalCanvasWidthMm,
        totalCanvasHeightMm: manifestTile.totalCanvasHeightMm,
        tileWidthPx: manifestTile.tileWidthPx,
        tileHeightPx: manifestTile.tileHeightPx,
      );
      current = VideowallTileView(viewport: viewport, child: current);
    }
    final effectiveRotation =
        _manifest?.deviceConfig?.rotationDegrees ??
        _applianceDisplayRotation ??
        widget.rotationDegrees;
    if (effectiveRotation % 360 != 0) {
      current = RotatedBox(
        quarterTurns: (effectiveRotation ~/ 90) % 4,
        child: current,
      );
    }
    return current;
  }

  Widget _withWindowOverlays(Widget child) {
    final hasDimOverlay = _ecoBlackoutOpacity > 0.0 && !_displayStandby;
    if (!_kioskUnlockDialogOpen && !hasDimOverlay) return child;
    final baseChild = hasDimOverlay
        ? Stack(
            children: [
              child,
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    color: Colors.black.withValues(alpha: _ecoBlackoutOpacity),
                  ),
                ),
              ),
            ],
          )
        : child;
    if (!_kioskUnlockDialogOpen) return baseChild;
    final l10n = AppLocalizations(
      _interactiveCtrl?.activeLocale ?? _manifest?.locale ?? _onboardingLocale,
    );
    return Stack(
      children: [
        baseChild,
        Positioned.fill(
          child: Directionality(
            textDirection: l10n.textDirection,
            child: Material(
              color: Colors.black.withValues(alpha: 0.78),
              child: Center(
                child: Container(
                  width: 380,
                  margin: const EdgeInsets.all(24),
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131821),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.lock_outline, color: Color(0xFF60A5FA), size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              l10n.tr('kiosk_unlock_title'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        l10n.tr('kiosk_unlock_subtitle'),
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _kioskPasswordCtrl,
                        focusNode: _kioskPasswordFocus,
                        autofocus: true,
                        obscureText: true,
                        onSubmitted: (_) => _submitKioskUnlockPassword(),
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: InputDecoration(
                          hintText: l10n.tr('kiosk_password_hint'),
                          hintStyle: const TextStyle(color: Color(0xFF64748B)),
                          filled: true,
                          fillColor: const Color(0xFF0C0F15),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFF334155)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFF334155)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFF3B82F6)),
                          ),
                        ),
                      ),
                      if (_kioskUnlockError != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _kioskUnlockError!,
                          style: const TextStyle(
                            color: Color(0xFFFCA5A5),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: _closeKioskUnlockDialog,
                            child: Text(
                              l10n.tr('cancel'),
                              style: const TextStyle(color: Color(0xFFCBD5E1)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            onPressed: _submitKioskUnlockPassword,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF2563EB),
                              foregroundColor: Colors.white,
                            ),
                            child: Text(l10n.tr('unlock')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHome() {
    if (_identityVaultUnavailable) {
      return const Scaffold(
        body: Center(child: Text('Secure device identity storage is unavailable. Unlock the system vault and restart.')),
      );
    }
    if (_showPoc) {
      return LinuxMultizonePocScreen(
        enableMediaKit: widget.enableMediaKit,
        onBack: () => setState(() => _showPoc = false),
      );
    }
    if (_showOfflineDemo) {
      return OfflineDemoScreen(
        localeCode: _onboardingLocale,
        enableMediaKit: widget.enableMediaKit,
        onExit: () => setState(() => _showOfflineDemo = false),
      );
    }

    final id = _identity;
    if (id == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0B101B),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              WhySignageBrandLogo(
                variant: BrandLogoVariant.full,
                height: 96,
                borderRadius: 0,
                customLogoUrl: _cachedBranding?.logoUrl,
              ),
              if (_cachedBranding?.label.trim().isNotEmpty == true &&
                  _cachedBranding!.label.trim() != 'WhySignage') ...[
                const SizedBox(height: 12),
                Text(
                  _cachedBranding!.label.trim(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              CircularProgressIndicator(
                color: parseAccentColorHex(_cachedBranding?.primaryColor),
              ),
            ],
          ),
        ),
      );
    }

    if (id.pairingState == PairingState.approved && id.pinnedServerPubEd25519B64 != null) {
      if (widget.forceAudioOnly || _manifest?.deviceMode == 'audio_only') {
        return _withWindowOverlays(
          AudioOnlyStatusView(
            telemetryStream: _audioEngine?.telemetryStream,
            initialTelemetry:
                _audioEngine?.telemetrySnapshot ?? const AudioTelemetrySnapshot(),
            manifest: _manifest,
          ),
        );
      }
      final ctrl = _interactiveCtrl;
      if (ctrl == null) {
        return _withWindowOverlays(
          _wrapVideowallIfConfigured(
            MultizoneStage(
              manifest: _manifest,
              signedEnvelope: _envelope,
              pinnedServerPubKey: base64Decode(id.pinnedServerPubEd25519B64!),
              manifestTrust: _manifestTrust,
              pinnedServerPubMldsa65B64u: id.pinnedServerPubMldsa65B64u,
              pinnedServerKeyId: id.pinnedServerKeyId,
              minCryptoProfile: id.minCryptoProfile,
              gate: _gate,
              matchdayClient:
                  (_envelope != null && _manifest != null) ? _matchdayClient : null,
              clock: _clock,
              enableMediaKit: widget.enableMediaKit,
              displayStandby: _displayStandby,
              cacheRevision: _cacheRevision,
              pwaBaseUrl: id.serverUrl ?? 'https://signage.local',
              cachedBranding: _cachedBranding,
              onBridgeRequest: _handleWebBridgeRequest,
              onTamperDetected: _handleTamperDetected,
              onDecodeError: _handleDecodeError,
              onWebError: (err) => _recordPlayerLog('error', 'webview', err),
              onZoneAudioActiveChanged: _handleZoneAudioActiveChanged,
            ),
          ),
        );
      }
      return _withWindowOverlays(
        KeyboardListener(
        focusNode: _hidFocusNode,
        autofocus: true,
        onKeyEvent: (event) {
          if (_kioskUnlockDialogOpen) return;
          if (event is KeyDownEvent) {
            final isEnter = event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter;
            if (_scanAndCheckCtrl != null) {
              _scanAndCheckCtrl!.handleKey(
                character: event.character,
                isEnter: isEnter,
              );
            } else {
              _hidListener?.handleKey(
                character: event.character,
                isEnter: isEnter,
              );
            }
          }
        },
        child: ListenableBuilder(
          listenable: ctrl,
          builder: (context, _) {
            final wfId = ctrl.activeWayfinderBuildingId;
            if (wfId != null) {
              unawaited(_loadWayfinderIfNeeded(wfId));
            }
            final stage = _wrapVideowallIfConfigured(
              MultizoneStage(
                manifest: _manifest,
                signedEnvelope: _envelope,
                pinnedServerPubKey: base64Decode(id.pinnedServerPubEd25519B64!),
                manifestTrust: _manifestTrust,
                pinnedServerPubMldsa65B64u: id.pinnedServerPubMldsa65B64u,
                pinnedServerKeyId: id.pinnedServerKeyId,
                minCryptoProfile: id.minCryptoProfile,
                gate: _gate,
                matchdayClient:
                    (_envelope != null && _manifest != null) ? _matchdayClient : null,
                clock: _clock,
                enableMediaKit: widget.enableMediaKit,
                interactiveController: ctrl,
                popRecorder: _popRecorder,
                screenshotBoundaryKey: _screenshotKey,
                displayStandby: _displayStandby,
                cacheRevision: _cacheRevision,
                pwaBaseUrl: id.serverUrl ?? 'https://signage.local',
                cachedBranding: _cachedBranding,
                onBridgeRequest: _handleWebBridgeRequest,
                onTamperDetected: _handleTamperDetected,
                onDecodeError: _handleDecodeError,
                onWebError: (err) => _recordPlayerLog('error', 'webview', err),
                onZoneAudioActiveChanged: _handleZoneAudioActiveChanged,
              ),
            );
            if (wfId == null) return stage;
            final manifestBuilding = _manifest?.wayfinderBuildings
                .where((b) => b.id == wfId)
                .firstOrNull;
            final bldg = _activeWayfinderBuilding ??
                manifestBuilding ??
                _fallbackWayfinderBuilding;
            final kioskNodeId =
                bldg.nodes.where((n) => n.kind == 'kiosk').firstOrNull?.id ??
                    (bldg.nodes.isNotEmpty ? bldg.nodes.first.id : 'kiosk');
            return Stack(
              children: [
                stage,
                Positioned.fill(
                  child: WayfinderView(
                    building: bldg,
                    kioskNodeId: kioskNodeId,
                    initialDestinationId: ctrl.activeWayfinderDestId,
                    pwaBaseUrl: id.serverUrl ?? 'https://signage.local',
                    locale: ctrl.activeLocale,
                    cache: _cache,
                    onLocaleChanged: ctrl.setLocale,
                    sessionResetVersion: ctrl.sessionResetVersion,
                    onInteraction: () => ctrl.touchActivity(
                      zoneId: 'wayfinder',
                      eventType: 'wayfinder_interact',
                    ),
                    onRouteSelected: (selectedBldg, poi, route) {
                      ctrl.touchActivity(
                        zoneId: 'wayfinder',
                        contentId: '${selectedBldg.name} → ${poi.name}',
                        eventType: 'wayfinder_route',
                        deeplinkUri:
                            'whysignage://wayfinder/route?building=${Uri.encodeQueryComponent(selectedBldg.id)}&dest=${Uri.encodeQueryComponent(poi.name)}',
                      );
                    },
                    onClose: ctrl.closeWayfinder,
                  ),
                ),
              ],
            );
          },
        ),
      ),
      );
    }

    return OnboardingScreen(
      identity: id,
      confirmationCode: _confirmationCode,
      errorMessage: _errorMsg,
      statusMessage: _pairingStatusMsg,
      busy: _busy,
      localeCode: _onboardingLocale,
      onLocaleChanged: (loc) => setState(() => _onboardingLocale = loc),
      profileName: widget.profileName,
      branding: _cachedBranding,
      showPocButton: kDebugMode || widget.startInPoc,
      isTvMode: _deviceCaps?.isTv ?? false,
      onPairSubmit: _handlePairSubmit,
      onPollNow: _pollNow,
      onCancelPairing: _handleCancelPairing,
      onOpenLinuxPoc: () => setState(() => _showPoc = true),
      onStartOfflineDemo: () => setState(() => _showOfflineDemo = true),
    );
  }

  void _handleZoneAudioActiveChanged(String zoneId, bool active) {
    if (active) {
      _activeAudioZones.add(zoneId);
    } else {
      _activeAudioZones.remove(zoneId);
    }
    unawaited(_audioEngine?.setVideoZoneAudioActive(_activeAudioZones.isNotEmpty));
  }
}

/// Lightweight diagnostic screen shown in `audio_only` / headless mode when a display is attached.
class AudioOnlyStatusView extends StatelessWidget {
  final Stream<AudioTelemetrySnapshot>? telemetryStream;
  final AudioTelemetrySnapshot initialTelemetry;
  final Manifest? manifest;

  const AudioOnlyStatusView({
    super.key,
    this.telemetryStream,
    this.initialTelemetry = const AudioTelemetrySnapshot(),
    this.manifest,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0C10),
      body: StreamBuilder<AudioTelemetrySnapshot>(
        stream: telemetryStream,
        initialData: initialTelemetry,
        builder: (context, snapshot) {
          final tel = snapshot.data ?? initialTelemetry;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: const Color(0xFF131821),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF222938)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      tel.muted ? Icons.volume_off : Icons.radio,
                      color: tel.muted
                          ? const Color(0xFFF43F5E)
                          : const Color(0xFF38BDF8),
                      size: 40,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'WhySignage Audio Point (Headless)',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tel.currentTrackTitle.isNotEmpty
                          ? tel.currentTrackTitle
                          : 'Waiting for audio stream...',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFCBD5E1),
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        _chip('Status: ${tel.status.toUpperCase()}'),
                        _chip('Vol: ${tel.muted ? 'MUTED' : '${tel.volumePercent}%'}'),
                        if (tel.timeshiftLagSec > 0)
                          _chip('Buffer: +${tel.timeshiftLagSec}s'),
                        if (tel.sourceId.isNotEmpty) _chip(tel.sourceId),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _chip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFF0C0F15),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0xFF313B50)),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Color(0xFF94A3B8),
            fontSize: 12,
            fontFamily: 'monospace',
          ),
        ),
      );
}
