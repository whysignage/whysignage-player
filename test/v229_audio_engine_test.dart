import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/app.dart';
import 'package:whysignage_player/core/analytics/pop_recorder.dart';
import 'package:whysignage_player/core/audio/audio_deck.dart';
import 'package:whysignage_player/core/audio/audio_engine.dart';
import 'package:whysignage_player/core/audio/jingle_state_machine.dart';
import 'package:whysignage_player/core/audio/smart_feed_client.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';

class _RecordingAudioDeck implements AudioDeck {
  final StreamController<String> _icy = StreamController<String>.broadcast();
  final StreamController<bool> _done = StreamController<bool>.broadcast();
  final StreamController<String> _err = StreamController<String>.broadcast();
  final StreamController<bool> _buf = StreamController<bool>.broadcast();

  double _volume = 75.0;
  bool _paused = false;
  String? _currentSource;
  int networkOpenCount = 0;
  int localOpenCount = 0;
  int stopCount = 0;
  int seekLiveEdgeCount = 0;
  final List<String> ops = [];
  final List<double> volumeHistory = [];
  final List<Duration> seekHistory = [];

  @override
  Stream<String> get icyTitleStream => _icy.stream;
  @override
  Stream<bool> get completedStream => _done.stream;
  @override
  Stream<String> get errorStream => _err.stream;
  @override
  Stream<bool> get bufferingStream => _buf.stream;

  @override
  double get volume => _volume;
  @override
  bool get isPaused => _paused;
  @override
  String? get currentSource => _currentSource;

  void emitIcyTitle(String title) => _icy.add(title);
  void emitError(String err) => _err.add(err);
  void emitCompleted() => _done.add(true);

  @override
  Future<void> openNetworkStream(
    String url, {
    Duration seekPosition = Duration.zero,
  }) async {
    _currentSource = url;
    _paused = false;
    networkOpenCount++;
    ops.add('open_net:$url');
    if (seekPosition > Duration.zero) {
      seekHistory.add(seekPosition);
    }
  }

  @override
  Future<void> openLocalFile(
    String path, {
    Duration seekPosition = Duration.zero,
    double? loudnessLufs,
  }) async {
    _currentSource = path;
    _paused = false;
    localOpenCount++;
    ops.add('open_local:$path');
    if (seekPosition > Duration.zero) {
      seekHistory.add(seekPosition);
    }
  }

  @override
  Future<void> play() async {
    _paused = false;
    ops.add('play');
  }

  @override
  Future<void> pause() async {
    _paused = true;
    ops.add('pause');
  }

  @override
  Future<void> stop() async {
    _paused = false;
    _currentSource = null;
    stopCount++;
    ops.add('stop');
  }

  @override
  Future<void> setVolume(double volumePercent) async {
    _volume = volumePercent.clamp(0.0, 100.0);
    volumeHistory.add(_volume);
    ops.add('vol:${_volume.toStringAsFixed(1)}');
  }

  @override
  Future<void> rampVolume(
    double targetPercent,
    Duration duration, {
    bool equalPower = false,
  }) async {
    _volume = targetPercent.clamp(0.0, 100.0);
    volumeHistory.add(_volume);
    ops.add('ramp:${_volume.toStringAsFixed(1)}:${equalPower ? 'eq' : 'lin'}');
  }

  @override
  Future<void> seek(Duration position) async {
    seekHistory.add(position);
    ops.add('seek:${position.inMilliseconds}');
  }

  @override
  Future<void> seekToLiveEdge() async {
    seekLiveEdgeCount++;
    ops.add('seek_live_edge');
  }

  @override
  Future<void> applyLoudnorm({double targetLufs = -16.0}) async {
    ops.add('loudnorm:$targetLufs');
  }

  @override
  Future<void> dispose() async {
    await _icy.close();
    await _done.close();
    await _err.close();
    await _buf.close();
  }
}

Manifest _buildManifest({
  required String manifestId,
  required String templateId,
  String deviceMode = 'hybrid',
  required AudioLayerSpec audioLayer,
  List<AssetSpec> assets = const [],
}) {
  return Manifest(
    version: 1,
    manifestId: manifestId,
    workspaceId: 'ws-test',
    deviceId: 'dev-test',
    issuedAtUtc: '2026-12-07T10:00:00Z',
    template: TemplateSpec(
      id: templateId,
      name: 'Tpl $templateId',
      width: 1920,
      height: 1080,
      zones: const [],
    ),
    playlists: const [],
    assets: assets,
    deviceMode: deviceMode,
    audioLayer: audioLayer,
    displayOutputs: const [
      DisplayOutputSpec(
        id: 'out-1',
        outputPort: 'HDMI-1',
        name: 'HDMI 1',
        enabled: true,
      ),
    ],
  );
}

void main() {
  test('ducking and crossfade jingle transitions attenuate, play local asset, restore, and emit PoP',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws_audio_duck_');
    final cache = OfflineCache(tmpDir);
    await cache.init();
    final recorder = PopRecorder(tmpDir);
    await recorder.load();

    final jingleBytes = utf8.encode('fake-mp3-jingle-payload-valid');
    final jingleSha = SignageCrypto.sha256Hex(jingleBytes);
    final blob = cache.blobFileFor(jingleSha);
    await blob.parent.create(recursive: true);
    await blob.writeAsBytes(jingleBytes, flush: true);

    final primary = _RecordingAudioDeck();
    final jingle = _RecordingAudioDeck();
    final engine = AudioEngine(
      primaryDeck: primary,
      jingleDeck: jingle,
      offlineCache: cache,
      popRecorder: recorder,
      deviceId: 'dev-aud-1',
    );
    addTearDown(() async {
      await engine.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (tmpDir.existsSync()) {
        await tmpDir.delete(recursive: true);
      }
    });

    const layer = AudioLayerSpec(
      enabled: true,
      masterVolume: 80,
      daypartingSchedules: [
        AudioDaypartingScheduleSpec(
          id: 's1',
          source: AudioSourceSpec(
            type: 'plugin_stream',
            pluginId: 'com.whysignage.radio-granellik',
            channelId: 'main-free',
            streamUrl: 'https://stream.radiogranellik.it/live',
            mode: 'icy_live',
          ),
        ),
      ],
    );

    await engine.applyManifest(
      _buildManifest(
        manifestId: 'm1',
        templateId: 'tpl-a',
        audioLayer: layer,
      ),
    );
    expect(primary.volume, 80.0);

    final duckRule = JingleRuleSpec(
      id: 'jingle_duck',
      assetId: 'ast-jingle',
      sha256: jingleSha,
      durationMs: 2500,
      trigger: const JingleTriggerSpec(type: 'interval', everyMinutes: 20),
      transition: const JingleTransitionSpec(
        strategy: 'ducking',
        fadeOutMs: 10,
        fadeInMs: 10,
        duckLevelPercent: 20,
      ),
    );

    final duckFuture = engine.triggerJingle(duckRule);
    await Future<void>.delayed(const Duration(milliseconds: 25));
    jingle.emitCompleted();
    await duckFuture;

    expect(primary.ops, contains('ramp:16.0:lin'));
    expect(primary.ops, contains('ramp:80.0:lin'));
    expect(recorder.pendingPop.length, 1);
    expect(recorder.pendingPop.first.jingleId, 'jingle_duck');
    expect(recorder.pendingPop.first.strategyUsed, 'ducking');

    final crossRule = JingleRuleSpec(
      id: 'jingle_xfade',
      assetId: 'ast-jingle',
      sha256: jingleSha,
      durationMs: 2500,
      trigger: const JingleTriggerSpec(type: 'interval', everyMinutes: 20),
      transition: const JingleTransitionSpec(
        strategy: 'crossfade',
        fadeOutMs: 500,
        fadeInMs: 10,
      ),
    );

    final xfadeFuture = engine.triggerJingle(crossRule);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    jingle.emitCompleted();
    await xfadeFuture;

    expect(primary.ops, contains('ramp:0.0:eq'));
    expect(primary.ops, contains('ramp:80.0:eq'));
    expect(recorder.pendingPop.length, 2);
    expect(recorder.pendingPop[1].strategyUsed, 'crossfade');
  });

  test(
      'icy_boundary_timeshift full state machine: IDLE -> ARMED -> PAUSE_AND_BUFFER -> PLAYING_JINGLE -> RESUME_TIMESHIFT, 1500ms debounce, timeout fallback, and >180s live-edge resync',
      () async {
    var fakeClock = DateTime.utc(2026, 12, 7, 10, 0, 0);
    var simulatedJingleDuration = const Duration(milliseconds: 800);
    double primaryVol = 80.0;
    bool primaryPaused = false;
    var seekLiveEdgeCalls = 0;
    final states = <JingleState>[];
    final completedRecords = <String>[];

    final sm = JingleStateMachine(
      debounceMs: 1500,
      maxTimeshiftLagSec: 180,
      nowUtc: () => fakeClock,
      rampPrimary: (target, dur, {bool equalPower = false}) async {
        primaryVol = target;
      },
      pausePrimary: () async {
        primaryPaused = true;
      },
      resumePrimary: () async {
        primaryPaused = false;
      },
      seekLiveEdge: () async {
        seekLiveEdgeCalls++;
      },
      getPrimaryVolume: () => primaryVol,
      playVerifiedJingle: (rule, strategy, schedulePreResume) async {
        if (strategy == 'icy_boundary_timeshift') {
          expect(primaryPaused, isTrue);
        }
        fakeClock = fakeClock.add(simulatedJingleDuration);
        if (schedulePreResume != null) {
          schedulePreResume(const Duration(milliseconds: 400));
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        return true;
      },
      onJingleCompleted: (rule, strategy, playedMs) {
        completedRecords.add('${rule.id}:$strategy:$playedMs');
      },
    );
    addTearDown(() async => sm.dispose());
    final stateSub = sm.stateStream.listen(states.add);
    addTearDown(() async => stateSub.cancel());

    sm.seedCurrentTitle('Artist A - Track 1');

    const timeshiftRule = JingleRuleSpec(
      id: 'jingle_smart',
      assetId: 'ast-1',
      sha256: 'a',
      durationMs: 65000,
      trigger: JingleTriggerSpec(type: 'interval', everyMinutes: 20),
      transition: JingleTransitionSpec(
        strategy: 'icy_boundary_timeshift',
        maxWaitTimeoutSec: 10,
        fallbackStrategy: 'ducking',
        fadeOutMs: 0,
        fadeInMs: 0,
      ),
    );

    // 1. Arm the rule
    await sm.triggerRule(timeshiftRule);
    expect(sm.state, JingleState.armed);

    // 2. Identical or empty titles must NOT fire transition
    await sm.notifyIcyTitle('');
    await sm.notifyIcyTitle('Artist A - Track 1');
    expect(sm.state, JingleState.armed);

    // 3. First valid short boundary fires full cycle at t=+2s (takes 800ms -> t=+2.8s)
    fakeClock = fakeClock.add(const Duration(seconds: 2));
    await sm.notifyIcyTitle('Artist B - Track 2');
    await Future<void>.delayed(Duration.zero);
    expect(states, [
      JingleState.armed,
      JingleState.pauseAndBuffer,
      JingleState.playingJingle,
      JingleState.resumeTimeshift,
      JingleState.idle,
    ]);
    expect(primaryPaused, isFalse);
    expect(completedRecords.last, startsWith('jingle_smart:icy_boundary_timeshift'));

    // 4. Boundary within 1500ms debounce window (+400ms -> +1200ms since last boundary) is suppressed while armed
    await sm.triggerRule(timeshiftRule);
    expect(sm.state, JingleState.armed);
    fakeClock = fakeClock.add(const Duration(milliseconds: 400));
    await sm.notifyIcyTitle('Artist C - Too Fast');
    expect(sm.state, JingleState.armed);

    // 5. Three longer jingle cycles push timeshift_lag_sec >= 180s -> seekLiveEdge resync triggers on next title change
    simulatedJingleDuration = const Duration(seconds: 65);
    for (final nextTitle in ['Artist C - Valid', 'Artist D - Valid', 'Artist E - Valid']) {
      if (sm.state != JingleState.armed) {
        await sm.triggerRule(timeshiftRule);
      }
      fakeClock = fakeClock.add(const Duration(seconds: 3));
      await sm.notifyIcyTitle(nextTitle);
    }
    expect(sm.needsLiveEdgeResync, isTrue);
    fakeClock = fakeClock.add(const Duration(seconds: 3));
    await sm.notifyIcyTitle('Artist F - Reset Edge');
    expect(seekLiveEdgeCalls, 1);
    expect(sm.timeshiftLagSec, 0);

    // 6. Timeout max_wait_timeout_sec triggers fallbackStrategy ('ducking') automatically
    const shortTimeoutRule = JingleRuleSpec(
      id: 'jingle_timeout',
      assetId: 'ast-2',
      sha256: 'b',
      durationMs: 5000,
      trigger: JingleTriggerSpec(type: 'interval', everyMinutes: 20),
      transition: JingleTransitionSpec(
        strategy: 'icy_boundary_timeshift',
        maxWaitTimeoutSec: 1,
        fallbackStrategy: 'ducking',
        fadeOutMs: 0,
        fadeInMs: 0,
      ),
    );
    // Custom short timer verify using trigger with min allowed clamped timeout (5s) OR quick SM check:
    // JingleTransitionSpec.fromJson clamps min 5s, direct const constructor preserves 1s for fast tests!
    await sm.triggerRule(shortTimeoutRule);
    expect(sm.state, JingleState.armed);
    await Future<void>.delayed(const Duration(milliseconds: 1150));
    expect(sm.state, JingleState.idle);
    expect(completedRecords.last, startsWith('jingle_timeout:ducking_timeout_fallback'));
  });

  test(
      'SHA-256 Pre-Playback Gate quarantines tampered jingle/fallback, emits TAMPER_DETECTED, and skips to next valid track',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws_audio_tamper_');
    addTearDown(() async => tmpDir.delete(recursive: true));
    final cache = OfflineCache(tmpDir);
    await cache.init();
    final recorder = PopRecorder(tmpDir);
    await recorder.load();

    final corruptOriginal = utf8.encode('clean-jingle');
    final corruptExpectedSha = SignageCrypto.sha256Hex(corruptOriginal);
    final tamperedFile = cache.blobFileFor(corruptExpectedSha);
    await tamperedFile.parent.create(recursive: true);
    await tamperedFile.writeAsBytes(utf8.encode('TAMPERED-BYTES'), flush: true);

    final validBytes = utf8.encode('clean-fallback-2');
    final validSha = SignageCrypto.sha256Hex(validBytes);
    final validFile = cache.blobFileFor(validSha);
    await validFile.parent.create(recursive: true);
    await validFile.writeAsBytes(validBytes, flush: true);

    final tamperEvents = <TamperEvent>[];
    final primary = _RecordingAudioDeck();
    final jingle = _RecordingAudioDeck();
    final engine = AudioEngine(
      primaryDeck: primary,
      jingleDeck: jingle,
      offlineCache: cache,
      popRecorder: recorder,
      onTamperDetected: (ev, asset) async {
        tamperEvents.add(ev);
      },
    );
    addTearDown(() async => engine.dispose());

    await engine.applyManifest(
      _buildManifest(
        manifestId: 'm-tamper',
        templateId: 'tpl-1',
        audioLayer: AudioLayerSpec(
          enabled: true,
          masterVolume: 75,
          offlineFallback: OfflineFallbackSpec(
            triggerAfterOfflineSec: 8,
            recoveryStableSec: 10,
            shuffle: false,
            tracks: [
              AudioFallbackTrackSpec(assetId: 'fb-bad', sha256: corruptExpectedSha),
              AudioFallbackTrackSpec(assetId: 'fb-good', sha256: validSha),
            ],
          ),
        ),
      ),
    );

    // 1. Tampered jingle rejected and quarantined; no PoP written
    await engine.triggerJingle(
      JingleRuleSpec(
        id: 'jingle_bad',
        assetId: 'fb-bad',
        sha256: corruptExpectedSha,
        trigger: const JingleTriggerSpec(),
        transition: const JingleTransitionSpec(fadeOutMs: 0, fadeInMs: 0),
      ),
    );
    expect(jingle.localOpenCount, 0);
    expect(recorder.pendingPop, isEmpty);
    expect(tamperEvents.length, 1);
    expect(await tamperedFile.exists(), isFalse);
    expect(File(tamperEvents.first.quarantinedPath).existsSync(), isTrue);

    // 2. Activate offline fallback with first track missing/tampered -> seamlessly plays second valid track
    await engine.activateOfflineFallback();
    expect(primary.currentSource, validFile.path);
  });

  test('offline watchdog (1s test override) activates offline_fallback and crossfades back on stable recovery',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws_audio_watchdog_');
    addTearDown(() async => tmpDir.delete(recursive: true));
    final cache = OfflineCache(tmpDir);
    await cache.init();

    final fbBytes = utf8.encode('offline-mix-track');
    final fbSha = SignageCrypto.sha256Hex(fbBytes);
    final fbFile = cache.blobFileFor(fbSha);
    await fbFile.parent.create(recursive: true);
    await fbFile.writeAsBytes(fbBytes, flush: true);

    var networkUp = false;
    final primary = _RecordingAudioDeck();
    final engine = AudioEngine(
      primaryDeck: primary,
      jingleDeck: _RecordingAudioDeck(),
      offlineCache: cache,
      networkProbeOverride: () => networkUp,
    );
    addTearDown(() async => engine.dispose());

    await engine.applyManifest(
      Manifest(
        version: 1,
        manifestId: 'm-wd',
        workspaceId: 'ws',
        deviceId: 'd1',
        issuedAtUtc: '2026-12-07T10:00:00Z',
        template: const TemplateSpec(
          id: 't1',
          name: 'T1',
          width: 1920,
          height: 1080,
          zones: [],
        ),
        playlists: const [],
        assets: const [],
        audioLayer: AudioLayerSpec.fromJson({
          'enabled': true,
          'master_volume': 70,
          'dayparting_schedules': [
            {
              'id': 's1',
              'days_of_week': [0, 1, 2, 3, 4, 5, 6],
              'start_time': '00:00',
              'end_time': '23:59',
              'source': {
                'type': 'stream',
                'stream_url': 'https://stream.radiogranellik.it/live',
                'mode': 'icy_live',
              },
            },
          ],
          'offline_fallback': {
            'trigger_after_offline_sec': 1,
            'recovery_stable_sec': 1,
            'shuffle': false,
            'tracks': [
              {'asset_id': 'fb-1', 'sha256': fbSha},
            ],
          },
        }),
      ),
    );

    primary.emitError('socket disconnected');
    await Future<void>.delayed(const Duration(milliseconds: 1150));
    expect(engine.isOfflineFallbackActive, isTrue);
    expect(engine.telemetrySnapshot.status, 'offline_fallback');
    expect(primary.currentSource, fbFile.path);

    // Network comes back up -> backoff probes after 2s + 1s stable recovery -> crossfades back to live!
    networkUp = true;
    await Future<void>.delayed(const Duration(milliseconds: 3300));
    expect(engine.isOfflineFallbackActive, isFalse);
    expect(engine.telemetrySnapshot.status, 'playing_live');
    expect(engine.telemetrySnapshot.streamReconnectCount24h, 1);
  });

  test('video_zone_ducking attenuates/restores and video template switch keeps 0 ms music interruption',
      () async {
    final primary = _RecordingAudioDeck();
    final engine = AudioEngine(
      primaryDeck: primary,
      jingleDeck: _RecordingAudioDeck(),
    );
    addTearDown(() async => engine.dispose());

    const layer = AudioLayerSpec(
      enabled: true,
      masterVolume: 80,
      videoZoneDucking: VideoZoneDuckingSpec(
        enabled: true,
        duckLevelPercent: 15,
        fadeMs: 10,
      ),
      daypartingSchedules: [
        AudioDaypartingScheduleSpec(
          id: 's1',
          source: AudioSourceSpec(
            type: 'stream',
            streamUrl: 'https://stream.radiogranellik.it/live',
            mode: 'icy_live',
          ),
        ),
      ],
    );

    await engine.applyManifest(
      _buildManifest(
        manifestId: 'm-layout-1',
        templateId: 'tpl-morning',
        audioLayer: layer,
      ),
    );
    expect(primary.networkOpenCount, 1);
    expect(primary.stopCount, 0);

    // Layout switch to tpl-evening with unchanged audioLayer -> 0 ms interruption (no stop/reopen)
    await engine.applyManifest(
      _buildManifest(
        manifestId: 'm-layout-2',
        templateId: 'tpl-evening',
        audioLayer: layer,
      ),
    );
    expect(primary.networkOpenCount, 1);
    expect(primary.stopCount, 0);

    // Unmuted video zone activates auto-ducking -> 15% of 80 = 12.0, then restores 80.0
    await engine.setVideoZoneAudioActive(true);
    expect(engine.isVideoDuckingActive, isTrue);
    expect(primary.volume, closeTo(12.0, 0.01));

    await engine.setVideoZoneAudioActive(false);
    expect(engine.isVideoDuckingActive, isFalse);
    expect(primary.volume, closeTo(80.0, 0.01));
  });

  test('Smart Feed Track-by-Track parses cue_in/cue_out, prefetches verified SHA-256 blobs, and computes deterministic NTP multi-room sync',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws_smart_feed_');
    addTearDown(() async => tmpDir.delete(recursive: true));
    final cache = OfflineCache(tmpDir);
    await cache.init();

    final tr1Bytes = utf8.encode('track-1-m4a-bytes');
    final tr1Sha = SignageCrypto.sha256Hex(tr1Bytes);
    final rawFeed = jsonEncode({
      'channel_id': 'lounge-bar',
      'generated_at_utc': '2026-12-07T10:00:00Z',
      'sync_epoch_utc': '2026-12-07T00:00:00Z',
      'tracks': [
        {
          'track_id': 'rg_1',
          'title': 'Midnight Espresso',
          'artist': 'Granellik Studio',
          'url': 'https://cdn.radiogranellik.it/rg_1.m4a',
          'sha256': tr1Sha,
          'duration_ms': 200000,
          'cue_in_ms': 1000,
          'cue_out_ms': 191000,
          'loudness_lufs': -15.8,
        },
        {
          'track_id': 'rg_2',
          'title': 'Sunset Velvet',
          'artist': 'Granellik Studio',
          'url': 'https://cdn.radiogranellik.it/rg_2.m4a',
          'sha256': '0' * 64,
          'duration_ms': 180000,
          'cue_in_ms': 0,
          'cue_out_ms': 180000,
        },
      ],
    });

    final feed = parseSmartFeedJson(rawFeed);
    expect(feed.channelId, 'lounge-bar');
    expect(feed.tracks.first.effectiveDurationMs, 190000);

    // At epoch + 195_000 ms (5 seconds into track 2 for both synced rooms)
    final targetMs =
        DateTime.utc(2026, 12, 7, 0, 0, 0).millisecondsSinceEpoch + 195000;
    final roomA = computeDeterministicSmartFeedPosition(feed, nowUtcMs: targetMs);
    final roomB = computeDeterministicSmartFeedPosition(feed, nowUtcMs: targetMs);
    expect(roomA?.track.trackId, 'rg_2');
    expect(roomA?.offsetInTrackMs, 5000);
    expect(roomB?.offsetInTrackMs, roomA?.offsetInTrackMs);

    final client = SmartFeedClient(
      cache: cache,
      downloader: (_) async => tr1Bytes,
    );
    addTearDown(() => client.close(force: true));
    final cached = await client.prefetchVerifiedTracks(feed);
    expect(cached['rg_1']?.existsSync(), isTrue);
  });

  testWidgets('Manifest.forDisplayOutput preserves audioLayer/deviceMode and AudioOnlyStatusView renders headless UI without video widgets',
      (WidgetTester tester) async {
    final manifest = _buildManifest(
      manifestId: 'm-out',
      templateId: 'tpl-main',
      deviceMode: 'audio_only',
      audioLayer: const AudioLayerSpec(
        enabled: true,
        masterVolume: 72,
      ),
    );
    final scoped = manifest.forDisplayOutput('HDMI-1');
    expect(scoped.deviceMode, 'audio_only');
    expect(scoped.audioLayer?.enabled, isTrue);
    expect(scoped.audioLayer?.masterVolume, 72);

    await tester.pumpWidget(
      const MaterialApp(
        home: AudioOnlyStatusView(
          initialTelemetry: AudioTelemetrySnapshot(
            status: 'playing_live',
            sourceId: 'com.whysignage.radio-granellik:main-free',
            currentTrackTitle: 'Granellik Studio - Midnight Espresso',
            volumePercent: 72,
            muted: false,
            timeshiftLagSec: 9,
          ),
        ),
      ),
    );

    expect(find.text('WhySignage Audio Point (Headless)'), findsOneWidget);
    expect(find.text('Granellik Studio - Midnight Espresso'), findsOneWidget);
    expect(find.text('Status: PLAYING_LIVE'), findsOneWidget);
    expect(find.text('Vol: 72%'), findsOneWidget);
    expect(find.text('Buffer: +9s'), findsOneWidget);
  });
}
