import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/audio/audio_deck.dart';
import 'package:whysignage_player/core/audio/audio_engine.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';

class _TestEmergencyDeck implements AudioDeck {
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
    _src = null;
    _paused = true;
  }

  @override
  Future<void> setVolume(double volumePercent) async => _volume = volumePercent.clamp(0.0, 100.0);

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

void main() {
  test('emergency_alert mutes In-Store Radio primary and jingle decks and restores on clear', () async {
    final primary = _TestEmergencyDeck();
    final jingle = _TestEmergencyDeck();
    final engine = AudioEngine(
      primaryDeck: primary,
      jingleDeck: jingle,
      clock: NtpClock(),
      networkProbeOverride: () => true,
    );

    final manifest = Manifest(
      version: 1,
      manifestId: 'man-emerg-1',
      workspaceId: 'ws-test',
      deviceId: 'dev-test',
      issuedAtUtc: '2026-12-07T10:00:00Z',
      template: TemplateSpec(
        id: 'tpl-1',
        name: 'Default',
        width: 1920,
        height: 1080,
        zones: const [],
      ),
      playlists: const [],
      assets: const [],
      deviceMode: 'hybrid',
      audioLayer: AudioLayerSpec(
        enabled: true,
        masterVolume: 75,
        daypartingSchedules: [
          AudioDaypartingScheduleSpec(
            id: 'day-free',
            daysOfWeek: const [1, 2, 3, 4, 5, 6, 7],
            startTime: '00:00',
            endTime: '23:59',
            volumePercent: 75,
            source: AudioSourceSpec(
              type: 'plugin_stream',
              pluginId: 'com.whysignage.radio-granellik',
              channelId: 'main-free',
              streamUrl: 'https://radiogranellik.it/stream',
              mode: 'icy_live',
            ),
          ),
        ],
      ),
    );

    await engine.applyManifest(manifest);
    expect(primary.volume, 75.0);

    // Simulate WS emergency_alert with mute_radio: true
    await engine.setMuted(true);
    expect(primary.volume, 0.0);
    expect(jingle.volume, 0.0);

    // Simulate WS emergency_cleared
    await engine.setMuted(false);
    expect(primary.volume, 75.0);

    await engine.dispose();
  });
}
