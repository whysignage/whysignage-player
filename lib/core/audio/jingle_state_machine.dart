import 'dart:async';

import '../models/manifest.dart';

enum JingleState {
  idle,
  armed,
  pauseAndBuffer,
  playingJingle,
  resumeTimeshift,
}

typedef JingleDuckRunner = Future<String?> Function(
  JingleRuleSpec rule,
  String resolvedStrategy,
);

/// Deterministic Jingle State Machine implementing:
/// - `ducking` (Voice-Over attenuation)
/// - `crossfade` (equal-power fade-out/in with 400ms early jingle entry)
/// - `icy_boundary_timeshift` (`IDLE -> ARMED -> PAUSE_AND_BUFFER -> PLAYING_JINGLE -> RESUME_TIMESHIFT`)
class JingleStateMachine {
  final int debounceMs;
  final int maxTimeshiftLagSec;
  final double silenceThresholdDb;
  final DateTime Function() _nowUtc;

  final Future<void> Function(
    double targetVolume,
    Duration duration, {
    bool equalPower,
  }) rampPrimary;
  final Future<void> Function() pausePrimary;
  final Future<void> Function() resumePrimary;
  final Future<void> Function() seekLiveEdge;
  final double Function() getPrimaryVolume;

  /// Returns `true` if jingle played cleanly, `false` if skipped (e.g., TAMPER_DETECTED).
  final Future<bool> Function(
    JingleRuleSpec rule,
    String strategyUsed,
    void Function(Duration remaining)? schedulePreResume,
  ) playVerifiedJingle;

  final void Function(JingleRuleSpec rule, String strategyUsed, int playedMs)?
      onJingleCompleted;
  final StreamController<JingleState> _stateCtrl =
      StreamController<JingleState>.broadcast();

  JingleState _state = JingleState.idle;
  JingleRuleSpec? _armedRule;
  Timer? _waitTimeoutTimer;
  Timer? _preResumeTimer;
  DateTime? _lastBoundaryAtUtc;
  DateTime? _pausedAtUtc;
  String _lastNormalizedTitle = '';
  int _timeshiftLagSec = 0;
  bool _pendingSilenceAlign = false;
  bool _disposed = false;

  JingleStateMachine({
    this.debounceMs = 1500,
    this.maxTimeshiftLagSec = 180,
    this.silenceThresholdDb = -35.0,
    DateTime Function()? nowUtc,
    required this.rampPrimary,
    required this.pausePrimary,
    required this.resumePrimary,
    required this.seekLiveEdge,
    required this.getPrimaryVolume,
    required this.playVerifiedJingle,
    this.onJingleCompleted,
  }) : _nowUtc = nowUtc ?? (() => DateTime.now().toUtc());

  JingleState get state => _state;
  Stream<JingleState> get stateStream => _stateCtrl.stream;
  JingleRuleSpec? get armedRule => _armedRule;
  int get timeshiftLagSec => _timeshiftLagSec;
  bool get needsLiveEdgeResync => _timeshiftLagSec >= maxTimeshiftLagSec;

  void _setState(JingleState next) {
    if (_disposed) return;
    _state = next;
    _stateCtrl.add(next);
  }

  /// Records current live ICY title at startup so initial title doesn't spuriously trigger boundary.
  void seedCurrentTitle(String rawTitle) {
    final norm = rawTitle.trim().toLowerCase();
    if (norm.isNotEmpty) {
      _lastNormalizedTitle = norm;
    }
  }

  Future<void> triggerRule(JingleRuleSpec rule) async {
    if (_disposed || _state != JingleState.idle) return;
    final strategy = rule.transition.strategy.trim().toLowerCase();
    if (strategy == 'icy_boundary_timeshift') {
      _armedRule = rule;
      _pendingSilenceAlign = false;
      _setState(JingleState.armed);
      _waitTimeoutTimer?.cancel();
      _waitTimeoutTimer = Timer(
        Duration(seconds: rule.transition.maxWaitTimeoutSec),
        () {
          unawaited(_handleWaitTimeout());
        },
      );
      return;
    }
    if (strategy == 'crossfade') {
      await _executeCrossfade(rule, strategyUsed: 'crossfade');
      return;
    }
    await _executeDucking(rule, strategyUsed: 'ducking');
  }

  Future<void> _handleWaitTimeout() async {
    if (_disposed || _state != JingleState.armed || _armedRule == null) return;
    final rule = _armedRule!;
    _armedRule = null;
    final fb = rule.transition.fallbackStrategy.trim().toLowerCase();
    if (fb == 'crossfade') {
      await _executeCrossfade(rule, strategyUsed: 'crossfade_timeout_fallback');
    } else {
      await _executeDucking(rule, strategyUsed: 'ducking_timeout_fallback');
    }
  }

  /// Processes an incoming `icy-title` / `media-title` update with 1500ms debounce.
  Future<void> notifyIcyTitle(String rawTitle, {bool waitForSilenceLookahead = false}) async {
    if (_disposed) return;
    final norm = rawTitle.trim().toLowerCase();
    if (norm.isEmpty || norm == _lastNormalizedTitle) return;

    final now = _nowUtc();
    if (_lastBoundaryAtUtc != null &&
        now.difference(_lastBoundaryAtUtc!).inMilliseconds < debounceMs) {
      return;
    }

    _lastNormalizedTitle = norm;
    _lastBoundaryAtUtc = now;

    if (_state != JingleState.armed || _armedRule == null) {
      if (needsLiveEdgeResync) {
        await resyncLiveEdge();
      }
      return;
    }

    if (waitForSilenceLookahead) {
      _pendingSilenceAlign = true;
      return;
    }

    _waitTimeoutTimer?.cancel();
    final rule = _armedRule!;
    _armedRule = null;
    await _executeIcyTimeshift(rule);
  }

  /// Optional RMS silence-drop alignment hook immediately adjacent to an ICY title change.
  Future<void> notifyAudioEnergyDb(double rmsDb) async {
    if (_disposed || !_pendingSilenceAlign) return;
    if (rmsDb > silenceThresholdDb) return;
    _pendingSilenceAlign = false;
    if (_state != JingleState.armed || _armedRule == null) return;
    _waitTimeoutTimer?.cancel();
    final rule = _armedRule!;
    _armedRule = null;
    await _executeIcyTimeshift(rule);
  }

  Future<void> _executeDucking(
    JingleRuleSpec rule, {
    required String strategyUsed,
  }) async {
    final restoreVol = getPrimaryVolume();
    final duckPct = rule.transition.duckLevelPercent.clamp(0, 100);
    final duckVol = restoreVol * (duckPct / 100.0);

    _setState(JingleState.playingJingle);
    await rampPrimary(
      duckVol,
      Duration(milliseconds: rule.transition.fadeOutMs),
      equalPower: false,
    );

    final startedAt = _nowUtc();
    final ok = await playVerifiedJingle(rule, strategyUsed, null);
    final elapsedMs = _nowUtc().difference(startedAt).inMilliseconds;

    await rampPrimary(
      restoreVol,
      Duration(milliseconds: rule.transition.fadeInMs),
      equalPower: false,
    );
    _setState(JingleState.idle);

    if (ok) {
      onJingleCompleted?.call(rule, strategyUsed, elapsedMs);
    }
  }

  Future<void> _executeCrossfade(
    JingleRuleSpec rule, {
    required String strategyUsed,
  }) async {
    final restoreVol = getPrimaryVolume();
    final fadeOutMs = rule.transition.fadeOutMs;
    _setState(JingleState.playingJingle);

    final startedAt = _nowUtc();
    bool played = false;
    if (fadeOutMs > 400) {
      await rampPrimary(
        0.0,
        Duration(milliseconds: fadeOutMs - 400),
        equalPower: true,
      );
      unawaited(
        rampPrimary(0.0, const Duration(milliseconds: 400), equalPower: true),
      );
      played = await playVerifiedJingle(rule, strategyUsed, null);
    } else {
      await rampPrimary(
        0.0,
        Duration(milliseconds: fadeOutMs),
        equalPower: true,
      );
      played = await playVerifiedJingle(rule, strategyUsed, null);
    }
    final elapsedMs = _nowUtc().difference(startedAt).inMilliseconds;

    await rampPrimary(
      restoreVol,
      Duration(milliseconds: rule.transition.fadeInMs),
      equalPower: true,
    );
    _setState(JingleState.idle);

    if (played) {
      onJingleCompleted?.call(rule, strategyUsed, elapsedMs);
    }
  }

  Future<void> _executeIcyTimeshift(JingleRuleSpec rule) async {
    final restoreVol = getPrimaryVolume();
    _setState(JingleState.pauseAndBuffer);
    await rampPrimary(
      0.0,
      Duration(milliseconds: rule.transition.fadeOutMs),
      equalPower: true,
    );
    await pausePrimary();
    _pausedAtUtc = _nowUtc();

    _setState(JingleState.playingJingle);
    var resumedEarly = false;

    Future<void> resumeMusic() async {
      if (_disposed || resumedEarly) return;
      resumedEarly = true;
      _setState(JingleState.resumeTimeshift);
      final pausedAt = _pausedAtUtc;
      if (pausedAt != null) {
        _timeshiftLagSec += _nowUtc().difference(pausedAt).inSeconds;
        _pausedAtUtc = null;
      }
      await resumePrimary();
      unawaited(
        rampPrimary(
          restoreVol,
          Duration(milliseconds: rule.transition.fadeInMs),
          equalPower: true,
        ),
      );
    }

    final startedAt = _nowUtc();
    final played = await playVerifiedJingle(
      rule,
      'icy_boundary_timeshift',
      (Duration remaining) {
        _preResumeTimer?.cancel();
        if (remaining <= const Duration(milliseconds: 500)) {
          unawaited(resumeMusic());
        } else {
          _preResumeTimer = Timer(
            remaining - const Duration(milliseconds: 500),
            () => unawaited(resumeMusic()),
          );
        }
      },
    );
    _preResumeTimer?.cancel();
    final elapsedMs = _nowUtc().difference(startedAt).inMilliseconds;

    if (!resumedEarly) {
      await resumeMusic();
    }

    _setState(JingleState.idle);
    if (played) {
      onJingleCompleted?.call(rule, 'icy_boundary_timeshift', elapsedMs);
    }
  }

  Future<void> resyncLiveEdge() async {
    if (_disposed) return;
    await seekLiveEdge();
    _timeshiftLagSec = 0;
  }

  Future<void> dispose() async {
    _disposed = true;
    _waitTimeoutTimer?.cancel();
    _preResumeTimer?.cancel();
    await _stateCtrl.close();
  }
}
