import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/server_connector.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';

void main() {
  test('DeviceConfigSpec parses screenshot_interval_sec with 300s safe default', () {
    final defCfg = DeviceConfigSpec.fromJson(const {});
    expect(defCfg.screenshotIntervalSec, equals(300));

    final custom = DeviceConfigSpec.fromJson(const {
      'rotation_degrees': 180,
      'master_volume': 50,
      'bandwidth_kbps': 2000,
      'screenshot_interval_sec': 60,
    });
    expect(custom.screenshotIntervalSec, equals(60));
    expect(custom.masterVolume, equals(50));
    expect(custom.toJson()['screenshot_interval_sec'], equals(60));
  });

  test('PlaybackPriorityEngine enforces PlaylistItemSpec schedule_rule dayparting', () {
    final pl = PlaylistSpec.fromJson({
      'id': 'pl-dp',
      'name': 'Dayparting',
      'sync_enabled': false,
      'epoch_anchor_ms': 0,
      'items': [
        {
          'id': 'morning-item',
          'media_id': 'm1',
          'type': 'image',
          'duration_ms': 10000,
          'order': 0,
          'schedule_rule': {
            'days_of_week': [4], // Thursday (Go weekday 4)
            'start_hhmm': '08:00',
            'end_hhmm': '11:00',
          },
        },
      ],
    });

    // 2026-11-26 is Thursday 09:30 UTC -> matches
    final inWindow = PlaybackPriorityEngine.resolveZonePlayback(
      nowUtc: DateTime.utc(2026, 11, 26, 9, 30),
      zoneId: 'main',
      overrides: const [],
      basePlaylist: pl,
    );
    expect(inWindow.priority, equals(PlaybackPriorityEngine.priorityBase));
    expect(inWindow.playlistItem?.id, equals('morning-item'));

    // 14:00 UTC -> outside window -> safe fallback Priority 5
    final outWindow = PlaybackPriorityEngine.resolveZonePlayback(
      nowUtc: DateTime.utc(2026, 11, 26, 14, 0),
      zoneId: 'main',
      overrides: const [],
      basePlaylist: pl,
    );
    expect(outWindow.priority, equals(PlaybackPriorityEngine.priorityFallback));
  });

  test('SignageWebView.parseBridgeMessage converts JS bridge JSON and checks allowlist', () {
    final uri = SignageWebView.parseBridgeMessage(
      jsonEncode({
        'action': 'playlist/switch',
        'params': {'zone': 'main', 'id': 'promo_2'},
      }),
    );
    expect(uri, isNotNull);
    expect(uri.toString(), contains('whysignage://playlist/switch'));
    expect(SignageWebView.isActionAllowed(uri!, const ['playlist.switch']), isTrue);
    expect(SignageWebView.isActionAllowed(uri, const ['zone.mute']), isFalse);
  });

  test('ServerConnector.uploadLiveFrame sends Ed25519 signed frame to /api/v1/device/live-frame',
      () async {
    final identity = (await SignageCrypto.generateIdentity()).copyWith(
      deviceId: 'dev-live-1',
      serverUrl: 'https://signage.example.local',
      pairingState: PairingState.approved,
    );

    late http.Request capturedReq;
    final mockClient = MockClient((req) async {
      capturedReq = req;
      return http.Response('{"status":"relayed"}', 202);
    });

    final conn = ServerConnector(identity: identity, httpClient: mockClient);
    addTearDown(conn.close);

    await conn.uploadLiveFrame({
      'stream_id': 'str-99',
      'seq': 1,
      'mime_type': 'image/png',
      'frame_b64': 'iVBORw0KGgoAAAANSUhEUg==',
    });

    expect(capturedReq.method, equals('POST'));
    expect(capturedReq.url.path, equals('/api/v1/device/live-frame'));
    expect(capturedReq.headers['X-Device-ID'], equals('dev-live-1'));
    expect(capturedReq.headers['X-Device-Signature'], isNotEmpty);
    final decoded = jsonDecode(capturedReq.body) as Map<String, dynamic>;
    expect(decoded['stream_id'], equals('str-99'));
  });
}
