import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/server_connector.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';

void main() {
  test('PlaybackPriorityEngine enforces AssetSpec valid_from and expires_at windows', () {
    final now = DateTime.utc(2026, 6, 15, 12, 0, 0);

    const assetsById = {
      'future': AssetSpec(
        id: 'future',
        filename: 'future.jpg',
        mimeType: 'image/jpeg',
        sizeBytes: 100,
        durationMs: 5000,
        sha256Hash: 'h1',
        downloadPath: '/blob/h1',
        validFrom: '2026-06-20T00:00:00Z',
      ),
      'expired': AssetSpec(
        id: 'expired',
        filename: 'expired.jpg',
        mimeType: 'image/jpeg',
        sizeBytes: 100,
        durationMs: 5000,
        sha256Hash: 'h2',
        downloadPath: '/blob/h2',
        expiresAt: '2026-06-15T12:00:00Z',
      ),
      'active': AssetSpec(
        id: 'active',
        filename: 'active.jpg',
        mimeType: 'image/jpeg',
        sizeBytes: 100,
        durationMs: 5000,
        sha256Hash: 'h3',
        downloadPath: '/blob/h3',
        validFrom: '2026-06-01T00:00:00Z',
        expiresAt: '2026-06-30T00:00:00Z',
      ),
    };

    expect(PlaybackPriorityEngine.isAssetValidAt(now, assetsById['future']!), isFalse);
    expect(PlaybackPriorityEngine.isAssetValidAt(now, assetsById['expired']!), isFalse);
    expect(PlaybackPriorityEngine.isAssetValidAt(now, assetsById['active']!), isTrue);

    const playlist = PlaylistSpec(
      id: 'pl-1',
      name: 'Lifecycle Playlist',
      syncEnabled: false,
      epochAnchorMs: 1767225600000,
      items: [
        PlaylistItemSpec(id: 'it-future', mediaId: 'future', type: 'image', durationMs: 5000, order: 0),
        PlaylistItemSpec(id: 'it-expired', mediaId: 'expired', type: 'image', durationMs: 5000, order: 1),
        PlaylistItemSpec(id: 'it-active', mediaId: 'active', type: 'image', durationMs: 5000, order: 2),
      ],
    );

    const expiredOverride = ZoneOverrideSpec(
      id: 'ov-expired',
      zoneId: 'z1',
      mediaId: 'expired',
      type: 'image',
      startTimeUtc: '2026-06-01T00:00:00Z',
      endTimeUtc: '2026-06-30T00:00:00Z',
      priority: 3,
      enabled: true,
    );

    final dec = PlaybackPriorityEngine.resolveZonePlayback(
      nowUtc: now,
      zoneId: 'z1',
      overrides: const [expiredOverride],
      basePlaylist: playlist,
      assetsById: assetsById,
    );
    expect(dec.source, equals('playlist'));
    expect(dec.playlistItem?.id, equals('it-active'));
  });

  test('Manifest DisplayOutputSpec lookup and offline output template switch', () {
    final man = Manifest.fromJson({
      'version': 1,
      'manifest_id': 'man-1',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-06-15T12:00:00Z',
      'template': {
        'id': 'tpl-primary',
        'name': 'Primary HDMI-1',
        'width': 1920,
        'height': 1080,
        'zones': const [],
      },
      'extra_templates': [
        {
          'id': 'tpl-menu',
          'name': 'Menu HDMI-2',
          'width': 1080,
          'height': 1920,
          'zones': const [],
        },
      ],
      'playlists': const [],
      'assets': [
        {
          'id': 'a1',
          'filename': 'promo.jpg',
          'mime_type': 'image/jpeg',
          'size_bytes': 10,
          'duration_ms': 5000,
          'sha256_hash': 'abc',
          'download_path': '/api/v1/device/blobs/abc',
          'valid_from': '2026-06-01T00:00:00Z',
          'expires_at': '2026-06-30T00:00:00Z',
        },
      ],
      'display_outputs': [
        {
          'id': 'out-1',
          'output_port': 'HDMI-2',
          'name': 'Totem Destro',
          'template_id': 'tpl-menu',
          'resolution': '1080x1920',
          'orientation': 'portrait',
          'x_offset': 1920,
          'y_offset': 0,
          'enabled': true,
        },
      ],
    });

    expect(man.assets.first.validFrom, equals('2026-06-01T00:00:00Z'));
    expect(man.assets.first.expiresAt, equals('2026-06-30T00:00:00Z'));
    expect(man.findDisplayOutput('hdmi-2')?.templateId, equals('tpl-menu'));
    expect(man.templateById('tpl-menu')?.name, equals('Menu HDMI-2'));

    final switched = man.forDisplayOutput('HDMI-2');
    expect(switched.template.id, equals('tpl-menu'));
  });

  test('ServerConnector.fetchSignedManifest passes output query while signing base path', () async {
    final identity = (await SignageCrypto.generateIdentity()).copyWith(
      deviceId: 'dev-multi-1',
      serverUrl: 'http://127.0.0.1:8090',
    );

    Uri? capturedUri;
    Map<String, String>? capturedHeaders;

    final mockClient = MockClient((req) async {
      capturedUri = req.url;
      capturedHeaders = req.headers;
      return http.Response(
        jsonEncode({
          'manifest_bytes_b64': base64Encode(utf8.encode('{}')),
          'signature_b64': 'sig',
          'server_public_key_b64': 'pub',
        }),
        200,
      );
    });

    final conn = ServerConnector(identity: identity, httpClient: mockClient);
    await conn.fetchSignedManifest(displayOutput: 'HDMI-2');
    await conn.close();

    expect(capturedUri?.path, equals('/api/v1/device/manifest'));
    expect(capturedUri?.queryParameters['output'], equals('HDMI-2'));
    final ts = int.parse(capturedHeaders!['X-Device-Timestamp']!);
    final expectedSig = await SignageCrypto.signDeviceRequest(
      ed25519SeedB64: identity.ed25519SeedB64,
      method: 'GET',
      path: '/api/v1/device/manifest',
      timestampSec: ts,
      body: const [],
    );
    expect(capturedHeaders!['X-Device-Signature'], equals(expectedSig));
  });
}
