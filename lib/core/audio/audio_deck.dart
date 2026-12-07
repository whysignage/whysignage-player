import 'dart:async';
import 'dart:math' as math;

import 'package:media_kit/media_kit.dart';

/// Abstraction over a single audio pipeline (Pipeline A primary music or Pipeline B overlay jingle).
abstract class AudioDeck {
  Stream<String> get icyTitleStream;
  Stream<bool> get completedStream;
  Stream<String> get errorStream;
  Stream<bool> get bufferingStream;

  double get volume;
  bool get isPaused;
  String? get currentSource;

  Future<void> openNetworkStream(String url, {Duration seekPosition = Duration.zero});
  Future<void> openLocalFile(String path, {Duration seekPosition = Duration.zero, double? loudnessLufs});
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> setVolume(double volumePercent);
  Future<void> rampVolume(
    double targetPercent,
    Duration duration, {
    bool equalPower = false,
  });
  Future<void> seek(Duration position);
  Future<void> seekToLiveEdge();
  Future<void> applyLoudnorm({double targetLufs = -16.0});
  Future<void> dispose();
}

/// libmpv-backed headless AudioDeck (no VideoController / GPU surface initialized).
class MediaKitAudioDeck implements AudioDeck {
  final bool enableRamBuffer;
  final Player _player;
  final StreamController<String> _icyTitleCtrl = StreamController<String>.broadcast();
  final StreamController<bool> _completedCtrl = StreamController<bool>.broadcast();
  final StreamController<String> _errorCtrl = StreamController<String>.broadcast();
  final StreamController<bool> _bufferingCtrl = StreamController<bool>.broadcast();

  StreamSubscription<bool>? _completedSub;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<bool>? _bufferingSub;

  double _volume = 75.0;
  bool _isPaused = false;
  bool _disposed = false;
  int _rampGeneration = 0;
  String? _currentSource;
  bool _configured = false;

  MediaKitAudioDeck({
    this.enableRamBuffer = true,
    Player? player,
  }) : _player = player ??
            Player(
              configuration: const PlayerConfiguration(
                vo: 'null',
                pitch: false,
              ),
            ) {
    _completedSub = _player.stream.completed.listen((done) {
      if (!_disposed) _completedCtrl.add(done);
    });
    _errorSub = _player.stream.error.listen((err) {
      if (!_disposed && err.trim().isNotEmpty) {
        _errorCtrl.add(err);
      }
    });
    _bufferingSub = _player.stream.buffering.listen((buf) {
      if (!_disposed) _bufferingCtrl.add(buf);
    });
    unawaited(_attachIcyObservers());
  }

  Future<void> _attachIcyObservers() async {
    try {
      final dynamic plat = _player.platform;
      if (plat == null) return;
      if (enableRamBuffer) {
        await plat.setProperty('cache', 'yes');
        await plat.setProperty('cache-pause', 'no');
        await plat.setProperty('demuxer-max-bytes', '32MiB');
        await plat.setProperty('demuxer-max-back-bytes', '8MiB');
      }
      _configured = true;
      await plat.observeProperty('metadata/by-key/icy-title', (String value) async {
        final clean = value.trim();
        if (!_disposed && clean.isNotEmpty) {
          _icyTitleCtrl.add(clean);
        }
      });
      await plat.observeProperty('media-title', (String value) async {
        final clean = value.trim();
        if (!_disposed && clean.isNotEmpty) {
          _icyTitleCtrl.add(clean);
        }
      });
    } catch (_) {
      // Ignore in widget/headless unit environments without native libmpv backend.
    }
  }

  Future<void> _ensureProperties() async {
    if (_configured) return;
    _configured = true;
    try {
      final dynamic plat = _player.platform;
      if (plat == null) return;
      if (enableRamBuffer) {
        await plat.setProperty('cache', 'yes');
        await plat.setProperty('cache-pause', 'no');
        await plat.setProperty('demuxer-max-bytes', '32MiB');
        await plat.setProperty('demuxer-max-back-bytes', '8MiB');
      }
    } catch (_) {}
  }

  @override
  Stream<String> get icyTitleStream => _icyTitleCtrl.stream;

  @override
  Stream<bool> get completedStream => _completedCtrl.stream;

  @override
  Stream<String> get errorStream => _errorCtrl.stream;

  @override
  Stream<bool> get bufferingStream => _bufferingCtrl.stream;

  @override
  double get volume => _volume;

  @override
  bool get isPaused => _isPaused;

  @override
  String? get currentSource => _currentSource;

  @override
  Future<void> applyLoudnorm({double targetLufs = -16.0}) async {
    try {
      final dynamic plat = _player.platform;
      if (plat == null) return;
      await plat.setProperty(
        'af',
        'lavfi=[loudnorm=I=${targetLufs.toStringAsFixed(1)}:TP=-1.5:LRA=11]',
      );
    } catch (_) {}
  }

  @override
  Future<void> openNetworkStream(
    String url, {
    Duration seekPosition = Duration.zero,
  }) async {
    if (_disposed) return;
    _currentSource = url;
    _isPaused = false;
    await _ensureProperties();
    await _player.open(Media(url), play: true);
    if (seekPosition > Duration.zero) {
      await _player.seek(seekPosition);
    }
    await setVolume(_volume);
  }

  @override
  Future<void> openLocalFile(
    String path, {
    Duration seekPosition = Duration.zero,
    double? loudnessLufs,
  }) async {
    if (_disposed) return;
    _currentSource = path;
    _isPaused = false;
    await _ensureProperties();
    await applyLoudnorm();
    await _player.open(Media(path), play: true);
    if (seekPosition > Duration.zero) {
      await _player.seek(seekPosition);
    }
    await setVolume(_volume);
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    _isPaused = false;
    await _player.play();
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    _isPaused = true;
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _isPaused = false;
    _currentSource = null;
    await _player.stop();
  }

  @override
  Future<void> setVolume(double volumePercent) async {
    _volume = volumePercent.clamp(0.0, 100.0);
    if (_disposed) return;
    try {
      // Uses NativePlayer.setProperty directly to avoid blocking NativePlayer.lock across video zones.
      final dynamic plat = _player.platform;
      if (plat != null) {
        await plat.setProperty('volume', _volume.toStringAsFixed(1));
        return;
      }
    } catch (_) {}
    await _player.setVolume(_volume);
  }

  @override
  Future<void> rampVolume(
    double targetPercent,
    Duration duration, {
    bool equalPower = false,
  }) async {
    final target = targetPercent.clamp(0.0, 100.0);
    final gen = ++_rampGeneration;
    if (duration <= Duration.zero || _disposed) {
      await setVolume(target);
      return;
    }
    final start = _volume;
    const steps = 10;
    final stepDelay = Duration(
      milliseconds: math.max(15, (duration.inMilliseconds / steps).round()),
    );
    for (var i = 1; i <= steps; i++) {
      if (_disposed || gen != _rampGeneration) return;
      final t = i / steps;
      final shaped = equalPower
          ? (target < start
              ? math.cos(t * math.pi / 2)
              : math.sin(t * math.pi / 2))
          : (target < start ? (1.0 - t) : t);
      final current = target < start
          ? target + (start - target) * shaped
          : start + (target - start) * shaped;
      await setVolume(current);
      if (i < steps) {
        await Future<void>.delayed(stepDelay);
      }
    }
    if (!_disposed && gen == _rampGeneration) {
      await setVolume(target);
    }
  }

  @override
  Future<void> seek(Duration position) async {
    if (_disposed) return;
    await _player.seek(position);
  }

  @override
  Future<void> seekToLiveEdge() async {
    if (_disposed) return;
    try {
      final dynamic plat = _player.platform;
      if (plat != null) {
        final dur = _player.state.duration;
        if (dur > Duration.zero) {
          await _player.seek(dur);
          return;
        }
        final cacheRaw = await plat.getProperty('demuxer-cache-duration');
        final cacheSec = double.tryParse(cacheRaw.toString()) ?? 0;
        if (cacheSec > 1.0) {
          await plat.setProperty('seek', '${cacheSec.toStringAsFixed(1)} relative');
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _rampGeneration++;
    await _completedSub?.cancel();
    await _errorSub?.cancel();
    await _bufferingSub?.cancel();
    await _icyTitleCtrl.close();
    await _completedCtrl.close();
    await _errorCtrl.close();
    await _bufferingCtrl.close();
    await _player.dispose();
  }
}

/// Pure in-memory/noop [AudioDeck] for Flutter widget/headless tests when `enableMediaKit` is false.
class NoopAudioDeck implements AudioDeck {
  final StreamController<String> _icy = StreamController<String>.broadcast();
  final StreamController<bool> _done = StreamController<bool>.broadcast();
  final StreamController<String> _err = StreamController<String>.broadcast();
  final StreamController<bool> _buf = StreamController<bool>.broadcast();
  double _volume = 75.0;
  bool _paused = false;
  String? _src;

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
  String? get currentSource => _src;

  @override
  Future<void> openNetworkStream(String url, {Duration seekPosition = Duration.zero}) async {
    _src = url;
    _paused = false;
  }

  @override
  Future<void> openLocalFile(String path, {Duration seekPosition = Duration.zero, double? loudnessLufs}) async {
    _src = path;
    _paused = false;
  }

  @override
  Future<void> play() async => _paused = false;
  @override
  Future<void> pause() async => _paused = true;
  @override
  Future<void> stop() async {
    _paused = false;
    _src = null;
  }

  @override
  Future<void> setVolume(double volumePercent) async {
    _volume = volumePercent.clamp(0.0, 100.0);
  }

  @override
  Future<void> rampVolume(double targetPercent, Duration duration, {bool equalPower = false}) async {
    _volume = targetPercent.clamp(0.0, 100.0);
  }

  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> seekToLiveEdge() async {}
  @override
  Future<void> applyLoudnorm({double targetLufs = -16.0}) async {}

  @override
  Future<void> dispose() async {
    await _icy.close();
    await _done.close();
    await _err.close();
    await _buf.close();
  }
}
