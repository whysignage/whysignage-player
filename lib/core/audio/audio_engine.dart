import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import '../analytics/pop_recorder.dart';
import '../cache/offline_cache.dart';
import '../crypto/signage_crypto.dart';
import '../models/manifest.dart';
import '../sync/ntp_clock.dart';
import 'audio_deck.dart';
import 'jingle_state_machine.dart';
import 'smart_feed_client.dart';

typedef AudioTamperCallback = Future<void> Function(
  TamperEvent event,
  AssetSpec asset,
);

/// Independent singleton-style background music & jingle engine decoupled from MultizoneStage
/// video layout transitions (0 ms audio interruption on template swaps).
class AudioEngine {
  final AudioDeck primaryDeck;
  final AudioDeck jingleDeck;
  final NtpClock clock;
  final PopRecorder? popRecorder;
  final OfflineCache? offlineCache;
  final PrePlaybackGate? prePlaybackGate;
  final SmartFeedClient? smartFeedClient;
  final String deviceId;
  final AudioTamperCallback? onTamperDetected;
  final void Function(Map<String, dynamic> eventPayload)? onTrackChanged;
  final math.Random _rng;
  final bool Function()? networkProbeOverride;

  late final JingleStateMachine _jingleMachine;
  final StreamController<Map<String, dynamic>> _trackChangedCtrl =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<AudioTelemetrySnapshot> _telemetryCtrl =
      StreamController<AudioTelemetrySnapshot>.broadcast();

  StreamSubscription<String>? _icySub;
  StreamSubscription<String>? _primaryErrSub;
  StreamSubscription<bool>? _primaryDoneSub;
  StreamSubscription<bool>? _jingleDoneSub;

  Timer? _schedulerTimer;
  Timer? _offlineWatchdogTimer;
  Timer? _reconnectTimer;
  Timer? _recoveryStableTimer;
  Timer? _smartFeedStepTimer;

  AudioLayerSpec? _spec;
  SignedManifestEnvelope? _signedEnvelope;
  List<int>? _pinnedServerPubKey;
  PlaybackManifestTrust? _manifestTrust;
  Map<String, AssetSpec> _assetsById = const {};
  String _configFingerprint = '';
  int _masterVolume = 75;
  int _activeScheduleVolume = 75;
  bool _muted = false;
  bool _videoZoneAudioActive = false;
  bool _offlineFallbackActive = false;
  bool _smartFeedActive = false;
  int _reconnectCount24h = 0;
  int _reconnectBackoffSec = 2;
  int _fallbackTrackIndex = 0;
  String _activeSourceId = '';
  String _currentTrackTitle = '';
  String _status = 'idle';
  String _activeStreamUrl = '';
  SmartFeedPlaylist? _activeSmartFeed;
  Map<String, File> _smartFeedLocalFiles = const {};
  Completer<void>? _activeJingleCompleter;
  final Map<String, DateTime> _lastIntervalJingleAt = {};
  final Set<String> _firedFixedTimeKeys = {};
  bool _disposed = false;

  AudioEngine({
    AudioDeck? primaryDeck,
    AudioDeck? jingleDeck,
    NtpClock? clock,
    this.popRecorder,
    this.offlineCache,
    this.prePlaybackGate,
    this.smartFeedClient,
    this.deviceId = '',
    this.onTamperDetected,
    this.onTrackChanged,
    math.Random? random,
    this.networkProbeOverride,
  })  : primaryDeck = primaryDeck ?? MediaKitAudioDeck(enableRamBuffer: true),
        jingleDeck = jingleDeck ?? MediaKitAudioDeck(enableRamBuffer: false),
        clock = clock ?? NtpClock(),
        _rng = random ?? math.Random() {
    _jingleMachine = JingleStateMachine(
      rampPrimary: (vol, dur, {bool equalPower = false}) =>
          this.primaryDeck.rampVolume(
                _effectiveTargetVolume(overrideBase: vol),
                dur,
                equalPower: equalPower,
              ),
      pausePrimary: () => this.primaryDeck.pause(),
      resumePrimary: () => this.primaryDeck.play(),
      seekLiveEdge: () => this.primaryDeck.seekToLiveEdge(),
      getPrimaryVolume: () => this.primaryDeck.volume,
      playVerifiedJingle: _playVerifiedJingle,
      onJingleCompleted: (rule, strategyUsed, playedMs) {
        final rec = popRecorder;
        if (rec != null) {
          final endedAt = DateTime.now().toUtc();
          final durMs = playedMs > 0 ? playedMs : rule.durationMs;
          final startedAt = endedAt.subtract(Duration(milliseconds: durMs));
          unawaited(
            rec.recordAudioJingle(
              deviceId: deviceId,
              jingleId: rule.id,
              assetId: rule.assetId,
              filename: _assetsById[rule.assetId]?.filename ?? '',
              startedAtUtc: startedAt,
              endedAtUtc: endedAt,
              playedMs: durMs,
              strategyUsed: strategyUsed,
            ),
          );
        }
      },
    );

    _icySub = this.primaryDeck.icyTitleStream.listen((title) {
      _handlePrimaryIcyTitle(title);
    });
    _primaryErrSub = this.primaryDeck.errorStream.listen((err) {
      _handlePrimaryStreamError(err);
    });
    _primaryDoneSub = this.primaryDeck.completedStream.listen((done) {
      if (done && _offlineFallbackActive) {
        unawaited(_playNextFallbackTrack());
      }
    });
    _jingleDoneSub = this.jingleDeck.completedStream.listen((done) {
      if (done && _activeJingleCompleter != null && !_activeJingleCompleter!.isCompleted) {
        _activeJingleCompleter!.complete();
      }
    });
  }

  Stream<Map<String, dynamic>> get trackChangedStream => _trackChangedCtrl.stream;
  Stream<AudioTelemetrySnapshot> get telemetryStream => _telemetryCtrl.stream;
  JingleState get jingleState => _jingleMachine.state;
  JingleStateMachine get jingleMachine => _jingleMachine;
  bool get isOfflineFallbackActive => _offlineFallbackActive;
  bool get isVideoDuckingActive => _videoZoneAudioActive;
  bool get isMuted => _muted;
  int get masterVolume => _masterVolume;
  int get timeshiftLagSec => _jingleMachine.timeshiftLagSec;

  Map<String, dynamic> get nowPlaying {
    final parsed = _parseTitleArtist(_currentTrackTitle);
    return <String, dynamic>{
      'source_id': _activeSourceId,
      'status': _status,
      'title': parsed.$2,
      'artist': parsed.$1,
      'raw_title': _currentTrackTitle,
      'offline_fallback_active': _offlineFallbackActive,
      'muted': _muted,
      'volume_percent': _masterVolume,
    };
  }

  AudioTelemetrySnapshot get telemetrySnapshot => AudioTelemetrySnapshot(
        status: _status,
        sourceId: _activeSourceId,
        currentTrackTitle: _currentTrackTitle,
        volumePercent: _masterVolume,
        muted: _muted,
        timeshiftLagSec: _jingleMachine.timeshiftLagSec,
        offlineFallbackActive: _offlineFallbackActive,
        streamReconnectCount24h: _reconnectCount24h,
        jingleState: _jingleMachine.state.name,
      );

  (String, String) _parseTitleArtist(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return ('', '');
    final sep = clean.indexOf(' - ');
    if (sep > 0) {
      return (clean.substring(0, sep).trim(), clean.substring(sep + 3).trim());
    }
    return ('', clean);
  }

  double _effectiveTargetVolume({double? overrideBase}) {
    if (_muted) return 0.0;
    var base = overrideBase ?? _activeScheduleVolume.toDouble();
    if (_videoZoneAudioActive && (_spec?.videoZoneDucking?.enabled ?? false)) {
      final duckPct = (_spec?.videoZoneDucking?.duckLevelPercent ?? 15).clamp(0, 100);
      base = base * (duckPct / 100.0);
    }
    return base.clamp(0.0, 100.0);
  }

  Future<void> applyManifest(
    Manifest? manifest, {
    SignedManifestEnvelope? envelope,
    List<int>? pinnedServerPubKey,
    PlaybackManifestTrust? manifestTrust,
  }) async {
    if (_disposed) return;
    _signedEnvelope = envelope;
    _pinnedServerPubKey = pinnedServerPubKey;
    _manifestTrust = manifestTrust;
    _assetsById = manifest == null
        ? const {}
        : {for (final a in manifest.assets) a.id: a};

    final layer = manifest?.audioLayer;
    if (layer == null || !layer.enabled) {
      if (_configFingerprint.isNotEmpty) {
        _configFingerprint = '';
        await _stopAll();
      }
      return;
    }

    final nextFp = '${manifest?.manifestId ?? ''}:${layer.toJson()}';
    // Fingerprint only of the audioLayer JSON itself so template/video swaps preserve music with 0 ms pause.
    final layerOnlyFp = layer.toJson().toString();
    _spec = layer;
    _masterVolume = manifest?.deviceConfig?.masterVolume ?? layer.masterVolume;

    if (layerOnlyFp == _configFingerprint && _status != 'idle') {
      // Zero interruption across layout switches! Just refresh non-destructive volume baseline.
      return;
    }
    _configFingerprint = layerOnlyFp;
    assert(nextFp.isNotEmpty);

    _startScheduler();
    await _evaluateDaypartingAndStart();
  }

  Future<void> _stopAll() async {
    _schedulerTimer?.cancel();
    _offlineWatchdogTimer?.cancel();
    _reconnectTimer?.cancel();
    _recoveryStableTimer?.cancel();
    _smartFeedStepTimer?.cancel();
    _status = 'idle';
    _offlineFallbackActive = false;
    _smartFeedActive = false;
    await primaryDeck.stop();
    await jingleDeck.stop();
    _emitTelemetry();
  }

  void _startScheduler() {
    _schedulerTimer?.cancel();
    _schedulerTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!_disposed) {
        unawaited(_tickScheduler());
      }
    });
  }

  Future<void> _tickScheduler() async {
    final spec = _spec;
    if (spec == null || !spec.enabled) return;

    final nowLocal = DateTime.now();
    for (final rule in spec.jingleRules) {
      if (!_isWithinActiveWindow(nowLocal, rule.trigger.activeWindow)) {
        continue;
      }
      if (rule.trigger.type == 'fixed_time') {
        final hhmm = _formatHhmm(nowLocal);
        if (rule.trigger.times.contains(hhmm)) {
          final key = '${rule.id}:${nowLocal.year}-${nowLocal.month}-${nowLocal.day}:$hhmm';
          if (!_firedFixedTimeKeys.contains(key)) {
            _firedFixedTimeKeys.add(key);
            unawaited(triggerJingle(rule));
            break;
          }
        }
      } else {
        final last = _lastIntervalJingleAt[rule.id];
        final every = Duration(minutes: math.max(1, rule.trigger.everyMinutes));
        if (last == null || nowLocal.difference(last) >= every) {
          _lastIntervalJingleAt[rule.id] = nowLocal;
          unawaited(triggerJingle(rule));
          break;
        }
      }
    }
  }

  AudioDaypartingScheduleSpec? _pickActiveSchedule(DateTime localNow) {
    final list = _spec?.daypartingSchedules ?? const [];
    if (list.isEmpty) return null;
    final weekday = localNow.weekday % 7; // Sunday=0 .. Saturday=6
    final nowMin = localNow.hour * 60 + localNow.minute;
    for (final sched in list) {
      if (sched.daysOfWeek.isNotEmpty && !sched.daysOfWeek.contains(weekday)) {
        continue;
      }
      final start = _parseHhmmMinutes(sched.startTime);
      final end = _parseHhmmMinutes(sched.endTime);
      if (start == null || end == null || (nowMin >= start && nowMin <= end)) {
        return sched;
      }
    }
    return list.first;
  }

  Future<void> _evaluateDaypartingAndStart() async {
    final sched = _pickActiveSchedule(DateTime.now());
    if (sched == null) return;
    _activeScheduleVolume = sched.volumePercent ?? _masterVolume;
    _activeSourceId = sched.source.sourceIdentifier;
    await primaryDeck.setVolume(_effectiveTargetVolume());

    if (sched.source.mode == 'track_by_track' &&
        sched.source.smartFeedUrl.isNotEmpty) {
      await _startSmartFeed(sched.source);
      return;
    }

    if (sched.source.streamUrl.isNotEmpty) {
      await _startLiveStream(sched.source.streamUrl);
    } else if (_spec?.offlineFallback?.tracks.isNotEmpty == true) {
      await activateOfflineFallback();
    }
  }

  Future<void> _startLiveStream(String streamUrl) async {
    _smartFeedActive = false;
    _smartFeedStepTimer?.cancel();
    if (_activeStreamUrl == streamUrl && _status == 'playing_live') {
      return;
    }
    _activeStreamUrl = streamUrl;
    _offlineWatchdogTimer?.cancel();
    _offlineWatchdogTimer = Timer(
      Duration(seconds: _spec?.offlineFallback?.triggerAfterOfflineSec ?? 8),
      () {
        _offlineWatchdogTimer = null;
        if (!_disposed && _status != 'playing_live') {
          unawaited(activateOfflineFallback());
        }
      },
    );
    try {
      await primaryDeck.openNetworkStream(streamUrl);
      _offlineWatchdogTimer?.cancel();
      _offlineWatchdogTimer = null;
      _offlineFallbackActive = false;
      _status = 'playing_live';
      _reconnectBackoffSec = 2;
      _emitTelemetry();
    } catch (e) {
      _handlePrimaryStreamError(e.toString());
    }
  }

  void _handlePrimaryIcyTitle(String rawTitle) {
    final clean = rawTitle.trim();
    if (clean.isEmpty) return;
    _currentTrackTitle = clean;
    _offlineWatchdogTimer?.cancel();
    _offlineWatchdogTimer = null;
    if (_status != 'offline_fallback') {
      _status = _smartFeedActive ? 'smart_feed' : 'playing_live';
    }
    _emitTrackChanged(clean);
    unawaited(_jingleMachine.notifyIcyTitle(clean));
    if (_jingleMachine.needsLiveEdgeResync) {
      unawaited(_jingleMachine.resyncLiveEdge());
    }
    _emitTelemetry();
  }

  void _handlePrimaryStreamError(String error) {
    if (_disposed || _status == 'offline_fallback') return;
    final afterSec = _spec?.offlineFallback?.triggerAfterOfflineSec ?? 8;
    if (_offlineWatchdogTimer != null && _offlineWatchdogTimer!.isActive) {
      return;
    }
    _offlineWatchdogTimer = Timer(Duration(seconds: afterSec), () {
      _offlineWatchdogTimer = null;
      if (!_disposed) {
        unawaited(activateOfflineFallback());
      }
    });
  }

  /// Switches immediately (or when the 8s watchdog expires) to verified local fallback tracks.
  Future<void> activateOfflineFallback() async {
    if (_disposed || _offlineFallbackActive) return;
    _offlineFallbackActive = true;
    _status = 'offline_fallback';
    _emitTrackChanged('Offline Fallback Mix');
    _emitTelemetry();
    await _playNextFallbackTrack();
    _scheduleReconnectAttempt();
  }

  Future<void> _playNextFallbackTrack() async {
    final tracks = _spec?.offlineFallback?.tracks ?? const [];
    if (tracks.isEmpty) return;
    final count = tracks.length;
    final startIdx = (_spec?.offlineFallback?.shuffle ?? true) && count > 1
        ? _rng.nextInt(count)
        : (_fallbackTrackIndex % count);
    for (var offset = 0; offset < count; offset++) {
      final idx = (startIdx + offset) % count;
      _fallbackTrackIndex = (idx + 1) % count;
      final track = tracks[idx];
      final verified = await verifyLocalAudioAsset(
        assetId: track.assetId,
        expectedSha256: track.sha256,
        fallbackUrl: track.url,
      );
      if (verified == null) continue;
      _currentTrackTitle =
          _assetsById[track.assetId]?.filename ?? 'Offline Track ${idx + 1}';
      await primaryDeck.openLocalFile(
        verified.path,
        loudnessLufs: track.loudnessLufs,
      );
      _emitTrackChanged(_currentTrackTitle);
      _emitTelemetry();
      return;
    }
  }

  void _scheduleReconnectAttempt() {
    if (_disposed || !_offlineFallbackActive || _activeStreamUrl.isEmpty) return;
    _reconnectTimer?.cancel();
    final delaySec = _reconnectBackoffSec;
    _reconnectBackoffSec = math.min(30, _reconnectBackoffSec * 2);
    _reconnectTimer = Timer(Duration(seconds: delaySec), () async {
      if (_disposed || !_offlineFallbackActive) return;
      final reachable = await _probeStreamReachable(_activeStreamUrl);
      if (!reachable) {
        _scheduleReconnectAttempt();
        return;
      }
      final stableSec = _spec?.offlineFallback?.recoveryStableSec ?? 10;
      _recoveryStableTimer?.cancel();
      _recoveryStableTimer = Timer(Duration(seconds: stableSec), () async {
        if (_disposed || !_offlineFallbackActive) return;
        final stillOk = await _probeStreamReachable(_activeStreamUrl);
        if (!stillOk) {
          _scheduleReconnectAttempt();
          return;
        }
        await _crossfadeBackToLive();
      });
    });
  }

  Future<bool> _probeStreamReachable(String rawUrl) async {
    if (networkProbeOverride != null) {
      return networkProbeOverride!();
    }
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(Uri.parse(rawUrl));
      final resp = await req.close();
      await resp.drain<void>();
      return resp.statusCode >= 200 && resp.statusCode < 500;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _crossfadeBackToLive() async {
    if (_disposed || _activeStreamUrl.isEmpty) return;
    final restoreVol = _effectiveTargetVolume();
    await primaryDeck.rampVolume(0.0, const Duration(milliseconds: 600), equalPower: true);
    _offlineFallbackActive = false;
    _reconnectCount24h++;
    _reconnectBackoffSec = 2;
    await primaryDeck.openNetworkStream(_activeStreamUrl);
    await primaryDeck.rampVolume(restoreVol, const Duration(milliseconds: 800), equalPower: true);
    _status = 'playing_live';
    _emitTelemetry();
  }

  Future<void> _startSmartFeed(AudioSourceSpec source) async {
    final client = smartFeedClient ??
        SmartFeedClient(
          cache: offlineCache,
          onTamperDetected: (ev) async {
            final asset = _assetsById[ev.assetId] ??
                AssetSpec(
                  id: ev.assetId,
                  filename: ev.assetId,
                  mimeType: 'audio/mp4',
                  sizeBytes: 0,
                  durationMs: 0,
                  sha256Hash: ev.expectedSha256,
                  downloadPath: '',
                );
            await onTamperDetected?.call(ev, asset);
          },
        );
    try {
      final feed = await client.fetchPlaylist(
        smartFeedUrl: source.smartFeedUrl,
        channelId: source.channelId,
        apiToken: source.apiToken,
      );
      _activeSmartFeed = feed;
      _smartFeedActive = true;
      _status = 'smart_feed';
      _smartFeedLocalFiles = await client.prefetchVerifiedTracks(feed);
      await _advanceSmartFeedTrack();
    } catch (_) {
      if (source.streamUrl.isNotEmpty) {
        await _startLiveStream(source.streamUrl);
      } else {
        await activateOfflineFallback();
      }
    }
  }

  Future<void> _advanceSmartFeedTrack() async {
    final feed = _activeSmartFeed;
    if (_disposed || feed == null) return;
    final pos = computeDeterministicSmartFeedPosition(
      feed,
      nowUtcMs: clock.nowUtcMs(),
    );
    if (pos == null) return;

    final track = pos.track;
    final localFile = _smartFeedLocalFiles[track.trackId];
    final targetVol = _effectiveTargetVolume();
    await primaryDeck.setVolume(targetVol);
    if (localFile != null && await localFile.exists()) {
      await primaryDeck.openLocalFile(
        localFile.path,
        seekPosition: Duration(milliseconds: pos.offsetInTrackMs),
        loudnessLufs: track.loudnessLufs,
      );
    } else {
      await primaryDeck.openNetworkStream(
        track.url,
        seekPosition: Duration(milliseconds: pos.offsetInTrackMs),
      );
    }
    _currentTrackTitle = track.artist.isNotEmpty
        ? '${track.artist} - ${track.title}'
        : track.title;
    _emitTrackChanged(_currentTrackTitle);
    _emitTelemetry();

    _smartFeedStepTimer?.cancel();
    _smartFeedStepTimer = Timer(
      Duration(milliseconds: math.max(500, pos.remainingToCueOutMs)),
      () {
        if (!_disposed && _smartFeedActive) {
          unawaited(_advanceSmartFeedTrack());
        }
      },
    );
  }

  /// Exposed helper to advance/start Smart Feed directly with a loaded playlist (great for unit tests & sync).
  Future<void> startSmartFeedPlaylist(SmartFeedPlaylist playlist) async {
    _activeSmartFeed = playlist;
    _smartFeedActive = true;
    _status = 'smart_feed';
    await _advanceSmartFeedTrack();
  }

  /// Enforces Pre-Playback Gate SHA-256 verification before any local jingle/fallback file opens.
  Future<File?> verifyLocalAudioAsset({
    required String assetId,
    required String expectedSha256,
    String fallbackUrl = '',
  }) async {
    final expected = expectedSha256.trim().toLowerCase();
    final asset = _assetsById[assetId] ??
        AssetSpec(
          id: assetId,
          filename: assetId,
          mimeType: 'audio/mpeg',
          sizeBytes: 0,
          durationMs: 0,
          sha256Hash: expected,
          downloadPath: fallbackUrl,
        );

    if (prePlaybackGate != null &&
        _signedEnvelope != null &&
        _pinnedServerPubKey != null) {
      try {
        return await prePlaybackGate!.verifyAndPrepare(
          envelope: _signedEnvelope!,
          pinnedServerPubKey: _pinnedServerPubKey!,
          manifestTrust: _manifestTrust,
          asset: asset,
        );
      } on TamperDetectedException catch (e) {
        await onTamperDetected?.call(e.event, asset);
        return null;
      } catch (_) {
        return null;
      }
    }

    final cache = offlineCache;
    if (cache == null || expected.length != 64) {
      return null;
    }
    final file = cache.blobFileFor(expected);
    if (!await file.exists()) return null;
    final actual = await SignageCrypto.sha256File(file);
    if (actual != expected) {
      final qPath = await cache.quarantineBlob(expected, reason: 'audio_pre_playback_tamper');
      final ev = TamperEvent(
        assetId: asset.id,
        expectedSha256: expected,
        actualSha256: actual,
        quarantinedPath: qPath,
        detectedAtUtc: DateTime.now().toUtc(),
      );
      await onTamperDetected?.call(ev, asset);
      return null;
    }
    return file;
  }

  Future<bool> _playVerifiedJingle(
    JingleRuleSpec rule,
    String strategyUsed,
    void Function(Duration remaining)? schedulePreResume,
  ) async {
    final file = await verifyLocalAudioAsset(
      assetId: rule.assetId,
      expectedSha256: rule.sha256,
      fallbackUrl: rule.url,
    );
    if (file == null) {
      return false;
    }
    if (_activeJingleCompleter != null && !_activeJingleCompleter!.isCompleted) {
      _activeJingleCompleter!.complete();
    }
    final completer = Completer<void>();
    _activeJingleCompleter = completer;

    await jingleDeck.setVolume(_muted ? 0.0 : 100.0);
    await jingleDeck.openLocalFile(
      file.path,
      loudnessLufs: rule.loudnessLufs,
    );

    if (schedulePreResume != null && rule.durationMs > 0) {
      schedulePreResume(Duration(milliseconds: rule.durationMs));
    }

    final timeoutMs = rule.durationMs > 0 ? rule.durationMs + 5000 : 120000;
    await completer.future.timeout(
      Duration(milliseconds: timeoutMs),
      onTimeout: () {},
    );
    await jingleDeck.stop();
    return true;
  }

  Future<void> triggerJingle(JingleRuleSpec rule) async {
    if (_disposed) return;
    await _jingleMachine.triggerRule(rule);
  }

  Future<void> triggerJingleById(String jingleId) async {
    final rules = _spec?.jingleRules ?? const [];
    for (final r in rules) {
      if (r.id == jingleId) {
        await triggerJingle(r);
        return;
      }
    }
  }

  Future<void> setMasterVolume(int percent) async {
    _masterVolume = percent.clamp(0, 100);
    _activeScheduleVolume = _masterVolume;
    await primaryDeck.rampVolume(
      _effectiveTargetVolume(),
      const Duration(milliseconds: 250),
    );
    _emitTelemetry();
  }

  Future<void> setMuted(bool muted) async {
    _muted = muted;
    await primaryDeck.setVolume(_effectiveTargetVolume());
    if (_muted) {
      await jingleDeck.setVolume(0.0);
    }
    _emitTrackChanged(_currentTrackTitle);
    _emitTelemetry();
  }

  Future<void> setVideoZoneAudioActive(bool active) async {
    if (_videoZoneAudioActive == active) return;
    _videoZoneAudioActive = active;
    final fadeMs = _spec?.videoZoneDucking?.fadeMs ?? 800;
    await primaryDeck.rampVolume(
      _effectiveTargetVolume(),
      Duration(milliseconds: fadeMs),
    );
    _emitTelemetry();
  }

  void _emitTrackChanged(String rawTitle) {
    final payload = nowPlaying;
    payload['raw_title'] = rawTitle;
    if (!_disposed) {
      _trackChangedCtrl.add(payload);
      onTrackChanged?.call(payload);
    }
  }

  void _emitTelemetry() {
    if (!_disposed) {
      _telemetryCtrl.add(telemetrySnapshot);
    }
  }

  static bool _isWithinActiveWindow(DateTime nowLocal, List<String> window) {
    if (window.length != 2) return true;
    final start = _parseHhmmMinutes(window[0]);
    final end = _parseHhmmMinutes(window[1]);
    if (start == null || end == null) return true;
    final cur = nowLocal.hour * 60 + nowLocal.minute;
    if (start <= end) return cur >= start && cur <= end;
    return cur >= start || cur <= end;
  }

  static int? _parseHhmmMinutes(String hhmm) {
    final parts = hhmm.trim().split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return h * 60 + m;
  }

  static String _formatHhmm(DateTime dt) =>
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

  Future<void> dispose() async {
    _disposed = true;
    _schedulerTimer?.cancel();
    _offlineWatchdogTimer?.cancel();
    _reconnectTimer?.cancel();
    _recoveryStableTimer?.cancel();
    _smartFeedStepTimer?.cancel();
    if (_activeJingleCompleter != null && !_activeJingleCompleter!.isCompleted) {
      _activeJingleCompleter!.complete();
    }
    await _icySub?.cancel();
    await _primaryErrSub?.cancel();
    await _primaryDoneSub?.cancel();
    await _jingleDoneSub?.cancel();
    await _jingleMachine.dispose();
    await _trackChangedCtrl.close();
    await _telemetryCtrl.close();
    await primaryDeck.dispose();
    await jingleDeck.dispose();
  }
}
