import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/config/appliance_init.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/diagnostics/support_bundle.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/device_ws_client.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';
import 'package:whysignage_player/features/player/zone_player.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  test('OfflineCache persists manifest_cache.json and marks verified CAS blobs read-only on POSIX', () async {
    final dir = await Directory.systemTemp.createTemp('ws_v224_cache_');
    addTearDown(() => dir.delete(recursive: true));

    final cache = OfflineCache(dir, enforceReadOnly: true);
    await cache.init();
    const manJson = '{"manifest_bytes_b64":"e30=","signature_b64":"AA=="}';
    await cache.saveManifestJson(manJson);
    expect(await cache.loadCachedManifestJson(), equals(manJson));

    final payload = utf8.encode('verified-media-blob');
    final hash = SignageCrypto.sha256Hex(payload);
    final file = await cache.storeVerifiedBytes(hash, payload);
    expect(await file.exists(), isTrue);
    if (Platform.isMacOS || Platform.isLinux) {
      final st = await file.stat();
      expect(st.mode & 0x92, equals(0)); // no write bits (0444)
    }
    expect(await cache.deleteBlob(hash), isTrue);
    expect(await file.exists(), isFalse);
  });

  test('DeviceWsClient falls back to relayUrl when serverUrl is absent', () {
    const id = DeviceIdentity(
      ed25519SeedB64: 'seed',
      ed25519PublicB64: 'pub',
      x25519PrivateB64: 'xp',
      x25519PublicB64: 'xpub',
      relayUrl: 'https://relay.whysignage.com',
      deviceId: 'dev-relay-1',
    );
    final client = DeviceWsClient(identity: id, onMessage: (_, __) {});
    expect(
      client.buildWsUri().toString(),
      equals('wss://relay.whysignage.com/api/v1/relay/device/dev-relay-1'),
    );
  });

  test('Manifest.forDisplayOutput synthesizes playlistId zone and preserves extended_videowall tile', () {
    final man = Manifest.fromJson({
      'version': 2,
      'manifest_id': 'm-out',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-11-29T12:00:00Z',
      'locale': 'it',
      'template': {'id': 'tpl-1', 'name': 'Default', 'width': 1920, 'height': 1080, 'zones': []},
      'playlists': [
        {
          'id': 'pl-hdmi2',
          'name': 'HDMI2 Loop',
          'sync_enabled': true,
          'epoch_anchor_ms': 1767225600000,
          'items': [],
        }
      ],
      'assets': [
        {
          'id': 'a1',
          'filename': 'ad.jpg',
          'mime_type': 'image/jpeg',
          'size_bytes': 120,
          'duration_ms': 8000,
          'sha256_hash': 'a' * 64,
          'download_path': '/dl',
          'impression_urls': ['https://ssp.example/imp'],
          'nurl': 'https://ssp.example/win',
        }
      ],
      'display_outputs': [
        {
          'id': 'out-2',
          'output_port': 'HDMI-2',
          'name': 'Right Wall',
          'playlist_id': 'pl-hdmi2',
          'resolution': '1920x1080',
          'x_offset': 1920,
          'y_offset': 0,
          'mode': 'extended_videowall',
          'bezel_config': {'total_canvas_width_px': 3840, 'total_canvas_height_px': 1080},
          'enabled': true,
        }
      ],
    });

    final outMan = man.forDisplayOutput('HDMI-2');
    expect(outMan.template.zones.length, equals(1));
    expect(outMan.template.zones.first.playlistId, equals('pl-hdmi2'));
    expect(outMan.videowallTile, isNotNull);
    expect(outMan.videowallTile!.cropX, closeTo(0.5, 0.001));
    expect(outMan.videowallTile!.cropW, closeTo(0.5, 0.001));
    expect(outMan.assets.first.impressionUrls, equals(['https://ssp.example/imp']));
    expect(outMan.assets.first.nurl, equals('https://ssp.example/win'));
  });

  test('ApplianceInitLoader verifies valid signed bundle and rejects tampered signature', () async {
    final kp = await Ed25519().newKeyPair();
    final env = await ApplianceInitLoader.signForTest({
      'server_id': 'srv-1',
      'server_url': 'https://signage.local',
      'enrollment_token': 'tok-1',
      'wifi_ssid': 'CorpWiFi',
      'read_only_rootfs': true,
    }, kp);

    final ok = await ApplianceInitLoader.verifyRawJson(env);
    expect(ok.payload.serverUrl, equals('https://signage.local'));
    expect(ok.payload.wifiSsid, equals('CorpWiFi'));

    final bad = Map<String, dynamic>.from(env)..['signature_b64'] = base64Encode(List<int>.filled(64, 0));
    expect(
      () => ApplianceInitLoader.verifyRawJson(bad),
      throwsA(isA<FormatException>()),
    );
  });

  test('PureDartZipBuilder produces valid ZIP archive readable by extractZipArchive', () async {
    final zipBytes = PureDartZipBuilder.buildZip({
      'logs/player.txt': Uint8List.fromList(utf8.encode('player ok')),
      'meta/info.json': Uint8List.fromList(utf8.encode('{"v":"2.24.0"}')),
    });
    expect(zipBytes.sublist(0, 4), equals([0x50, 0x4B, 0x03, 0x04]));

    final outDir = await Directory.systemTemp.createTemp('ws_zip_out_');
    addTearDown(() => outDir.delete(recursive: true));
    await extractZipArchive(zipBytes, outDir);
    expect(
      await File('${outDir.path}/logs/player.txt').readAsString(),
      equals('player ok'),
    );
  });

  test('LocalHtml5BundleServer signed /auth-proxy/ attaches device headers upstream', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      String? seenMethod;
      String? seenPath;
      String? seenDevId;
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((req) async {
        seenMethod = req.method;
        seenPath = req.uri.path;
        seenDevId = req.headers.value('x-device-id');
        req.response.statusCode = 200;
        req.response.write('dashboard-proxied');
        await req.response.close();
      });

      final srv = LocalHtml5BundleServer();
      srv.configureDeviceProxy(
        upstreamServerUri: Uri.parse('http://127.0.0.1:${upstream.port}'),
        signHeaders: (method, path, body) async => {'X-Device-ID': 'dev-proxy-test'},
      );
      final signedUrl = await srv.resolveSignedProxyUrl('/api/v1/device/auth-proxy/aw-1/kpi');
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final resp = await (await client.getUrl(Uri.parse(signedUrl))).close();
      final body = await utf8.decodeStream(resp);

      expect(resp.statusCode, equals(200));
      expect(body, equals('dashboard-proxied'));
      expect(seenMethod, equals('GET'));
      expect(seenPath, equals('/api/v1/device/auth-proxy/aw-1/kpi'));
      expect(seenDevId, equals('dev-proxy-test'));
    }, _RealHttpOverrides());

    final aiUri = SignageWebView.parseBridgeMessage('{"action":"ai.presence","params":{"count":"2"}}');
    expect(aiUri, isNotNull);
    expect(SignageWebView.isBridgeActionAllowed(aiUri!, const []), isFalse);
    expect(SignageWebView.isBridgeActionAllowed(aiUri, const ['ai']), isTrue);
    expect(SignageWebView.isBridgeActionAllowed(aiUri, const ['locale.set']), isFalse);
    final sdkAiUri = SignageWebView.parseBridgeMessage(
      '{"action":"ai.vision.anonymous","payload":{"occupancy_count":3},"deeplinkUri":"whysignage://ai/vision/anonymous?occupancy_count=3"}',
    );
    expect(sdkAiUri, isNotNull);
    expect(sdkAiUri!.host, equals('ai'));
    expect(SignageWebView.isBridgeActionAllowed(sdkAiUri, const ['ai.*']), isTrue);
  });

  testWidgets('ZonePlayer enters fallback state when all items expired and Wayfinder triggers interaction on floor switch', (tester) async {
    final clock = NtpClock();
    final past = DateTime.now().toUtc().subtract(const Duration(hours: 2)).toIso8601String();
    final expiredPlaylist = PlaylistSpec(
      id: 'pl-exp',
      name: 'Expired',
      syncEnabled: true,
      epochAnchorMs: 1767225600000,
      items: const [
        PlaylistItemSpec(
          id: 'i-exp',
          mediaId: 'm-exp',
          type: 'image',
          durationMs: 5000,
          order: 0,
        ),
      ],
    );
    final expiredAssets = {
      'm-exp': AssetSpec(
        id: 'm-exp',
        filename: 'expired.jpg',
        mimeType: 'image/jpeg',
        sizeBytes: 120,
        durationMs: 5000,
        sha256Hash: 'b' * 64,
        downloadPath: '/dl',
        expiresAt: past,
      ),
    };
    expect(
      PlaybackPriorityEngine.isPlaylistItemActive(
        DateTime.now().toUtc(),
        expiredPlaylist.items.first,
        assetsById: expiredAssets,
      ),
      isFalse,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: ZonePlayer(
            zone: const ZoneSpec(
              id: 'z-1',
              name: 'Zone Fallback',
              x: 0,
              y: 0,
              w: 1,
              h: 1,
              zIndex: 0,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-exp',
            ),
            playlist: expiredPlaylist,
            zoneOverrides: const [],
            assetsById: expiredAssets,
            signedEnvelope: null,
            pinnedServerPubKey: null,
            gate: null,
            clock: clock,
            enableMediaKit: false,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('scaduto'), findsOneWidget);

    var interactions = 0;
    const bldg = WayfinderBuilding(
      id: 'b1',
      name: 'Mall',
      floors: [
        WayfinderFloor(id: 'f0', level: 0, label: 'Ground', widthM: 50, heightM: 30),
        WayfinderFloor(id: 'f1', level: 1, label: 'Upper', widthM: 50, heightM: 30),
      ],
      nodes: [
        WayfinderNode(id: 'kiosk', floorId: 'f0', x: 5, y: 5, kind: 'kiosk', accessible: true, label: 'Kiosk'),
        WayfinderNode(id: 'shop', floorId: 'f1', x: 25, y: 15, kind: 'poi', accessible: true, label: 'Shop'),
      ],
      edges: [
        WayfinderEdge(id: 'e1', fromNodeId: 'kiosk', toNodeId: 'shop', distanceM: 10, accessible: true, bidirectional: true),
      ],
      pois: [
        WayfinderPoi(id: 'p1', nodeId: 'shop', floorId: 'f1', name: 'Shop', category: 'retail'),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 900,
          height: 600,
          child: WayfinderView(
            building: bldg,
            kioskNodeId: 'kiosk',
            onInteraction: () => interactions++,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Upper'));
    await tester.pump();
    expect(interactions, greaterThanOrEqualTo(1));
  });
}
