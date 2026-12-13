import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/edge_ai/edge_plugin_sdk.dart';
import 'package:whysignage_player/core/i18n/app_localizations.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/server_connector.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context);
  }
}

void main() {
  test('SignageWebView zero-trust bridge allowlist denies empty permissions and checks scopes', () {
    expect(
      SignageWebView.isBridgeActionAllowed(Uri.parse('whysignage://ai/getTelemetry'), const []),
      isFalse,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(Uri.parse('whysignage://storage/get'), const []),
      isFalse,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(Uri.parse('whysignage://network/http'), const []),
      isFalse,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(
        Uri.parse('whysignage://videowall/syncStatus'),
        const [],
      ),
      isFalse,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(
        Uri.parse('whysignage://storage/set'),
        const ['kv.*'],
      ),
      isTrue,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(
        Uri.parse('whysignage://network/http'),
        const ['network.http'],
      ),
      isTrue,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(
        Uri.parse('whysignage://videowall/syncStatus'),
        const ['videowall.*'],
      ),
      isTrue,
    );
  });

  test('SignageWebView SSRF guard blocks loopback, RFC1918, metadata, ULA, and .local', () {
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('http://127.0.0.1:8080/x')), isFalse);
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('http://10.0.0.5/api')), isFalse);
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('http://172.16.0.1/x')), isFalse);
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('http://192.168.1.50/x')), isFalse);
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('http://169.254.169.254/latest')), isFalse);
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('http://[::1]/x')), isFalse);
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('http://[::ffff:127.0.0.1]/x')), isFalse);
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('http://printer.local/api')), isFalse);
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('file:///etc/passwd')), isFalse);
    expect(SignageWebView.isSafeBridgeHttpUri(Uri.parse('https://api.example.com/v1')), isTrue);
  });

  test('SignageWebView persistent KV/storage isolates by zoneId', () async {
    final tmp = await Directory.systemTemp.createTemp('ws_kv_test_');
    SignageWebView.kvStorageDirOverride = tmp;
    try {
      await SignageWebView.handleDefaultBridgeRequest(
        'storage.set',
        {'key': 'score', 'value': 42},
        zoneId: 'zone-a',
      );
      await SignageWebView.handleDefaultBridgeRequest(
        'kv.set',
        {'key': 'score', 'value': 99},
        zoneId: 'zone-b',
      );
      expect(
        await SignageWebView.handleDefaultBridgeRequest('kv.get', {'key': 'score'}, zoneId: 'zone-a'),
        equals(42),
      );
      expect(
        await SignageWebView.handleDefaultBridgeRequest('storage.get', {'key': 'score'}, zoneId: 'zone-b'),
        equals(99),
      );
      expect(
        await SignageWebView.handleDefaultBridgeRequest('storage.list', {}, zoneId: 'zone-a'),
        equals(['score']),
      );
      await SignageWebView.handleDefaultBridgeRequest('storage.delete', {'key': 'score'}, zoneId: 'zone-a');
      expect(
        await SignageWebView.handleDefaultBridgeRequest('storage.list', {}, zoneId: 'zone-a'),
        isEmpty,
      );
    } finally {
      SignageWebView.kvStorageDirOverride = null;
      await tmp.delete(recursive: true);
    }
  });

  test('LocalHtml5BundleServer serves WHEP player and direct /api/v1/device/ signed proxy', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final srv = LocalHtml5BundleServer();
      srv.configureDeviceProxy(
        relayFallback: (method, pathWithQuery, headers, bodyBytes) async {
          return (
            statusCode: 200,
            headers: {
              'content-type': ['text/html; charset=utf-8'],
            },
            bodyBytes: utf8.encode('signed-proxy:$method:$pathWithQuery'),
          );
        },
      );
      try {
        expect(LocalHtml5BundleServer.isWhepStreamUrl('whep://stream.example.com/live/whep'), isTrue);
        expect(LocalHtml5BundleServer.isWhepStreamUrl('https://stream.example.com/cam1/whep'), isTrue);
        expect(LocalHtml5BundleServer.isWhepStreamUrl('rtsp://cam.local/live'), isFalse);

        final whepUrl = await srv.buildWhepPlayerUrl('whep://stream.example.com/cam1/whep');
        expect(whepUrl, contains('/__whysignage_whep.html?url='));
        final whepResp = await http.get(Uri.parse(whepUrl));
        expect(whepResp.statusCode, 200);
        expect(whepResp.body, contains('RTCPeerConnection'));

        final signedUrl = await srv.resolveSignedProxyUrl('/api/v1/device/html5/m-1/index.html');
        expect(Uri.parse(signedUrl).path, '/api/v1/device/html5/m-1/index.html');
        expect(Uri.parse(signedUrl).origin, isNot(Uri.parse(whepUrl).origin));
        final proxyResp = await http.get(Uri.parse(signedUrl));
        expect(proxyResp.statusCode, 200);
        expect(proxyResp.body, equals('signed-proxy:GET:/api/v1/device/html5/m-1/index.html'));

        final base = Uri.parse(signedUrl);
        final sock = await Socket.connect(base.host, base.port);
        sock.write(
          'GET /api/v1/device/%2e%2e/secret HTTP/1.1\r\nHost: ${base.host}:${base.port}\r\nConnection: close\r\n\r\n',
        );
        await sock.flush();
        final rawResp = await utf8.decoder.bind(sock).join();
        await sock.close();
        expect(rawResp, anyOf(startsWith('HTTP/1.1 403'), startsWith('HTTP/1.1 404')));
        expect(rawResp, isNot(contains('signed-proxy:')));

        final doubleEncodedResp = await http.get(
          Uri.parse('http://${base.host}:${base.port}/api/v1/device/%252e%252e/secret'),
        );
        expect(doubleEncodedResp.statusCode, 403);

        final dotDotSegmentResp = await http.get(
          Uri.parse('http://${base.host}:${base.port}/api/v1/device/html5/..secret'),
        );
        expect(dotDotSegmentResp.statusCode, 403);
      } finally {
        await srv.stop();
      }
    }, _RealHttpOverrides());
  });

  test('EdgePluginRegistry preserves declared sensor_kind wire name', () {
    final reg = EdgePluginRegistry();
    final ev = reg.ingestRaw(EdgeSensorKind.proximity, {
      'device_id': 'dev-1',
      'zone_id': 'z-1',
      'sensor_kind': 'ambient',
      'ambient_lux': 185.5,
    });
    expect(ev.sensorKind, EdgeSensorKind.ambient);
    expect(ev.toJson()['sensor_kind'], 'ambient');
  });

  test('Manifest.forDisplayOutput applies output rotation even when deviceConfig is null', () {
    final m = Manifest.fromJson({
      'manifest_id': 'man-1',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-11-30T00:00:00Z',
      'template': {
        'id': 'tpl-1',
        'name': 'Main',
        'width': 1920,
        'height': 1080,
        'zones': [],
      },
      'display_outputs': [
        {
          'id': 'out-2',
          'output_port': 'HDMI-2',
          'name': 'Portrait Screen',
          'template_id': 'tpl-1',
          'orientation': 'portrait',
          'resolution': '1080x1920',
          'mode': 'independent',
        },
      ],
    });
    final scoped = m.forDisplayOutput('HDMI-2');
    expect(scoped.deviceConfig, isNotNull);
    expect(scoped.deviceConfig!.rotationDegrees, 90);
    expect(scoped.deviceConfig!.resolution, '1080x1920');
  });

  test('OfflineCache safely overwrites existing manifest and branding files', () async {
    final tmp = await Directory.systemTemp.createTemp('ws_cache_overwrite_');
    try {
      final cache = OfflineCache(tmp);
      await cache.init();
      await cache.saveManifestJson('{"v":1}');
      await cache.saveManifestJson('{"v":2}');
      expect(await cache.loadCachedManifestJson(), equals('{"v":2}'));

      await cache.saveCachedBranding(const FallbackSpec(mode: 'built_in_brand', label: 'Brand One'));
      await cache.saveCachedBranding(const FallbackSpec(mode: 'built_in_brand', label: 'Brand Two'));
      final loaded = await cache.loadCachedBranding();
      expect(loaded?.label, equals('Brand Two'));
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('ServerConnector enforces maxBytesPerSec throttling on fallback downloads', () async {
    final tmp = await Directory.systemTemp.createTemp('ws_throttle_test_');
    try {
      final kp = await Ed25519().newKeyPair();
      final seed = await kp.extractPrivateKeyBytes();
      final pub = (await kp.extractPublicKey()).bytes;
      final payload = Uint8List.fromList(List<int>.generate(128 * 1024, (i) => i % 251));
      final sha = crypto.sha256.convert(payload).toString();

      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((req) async {
          req.response.statusCode = 200;
          req.response.add(payload);
          await req.response.close();
        });
        try {
          final id = DeviceIdentity(
            deviceId: 'dev-t',
            serverId: 'srv-t',
            ed25519SeedB64: base64Encode(seed),
            ed25519PublicB64: base64Encode(pub),
            x25519PrivateB64: base64Encode(seed),
            x25519PublicB64: base64Encode(pub),
            serverUrl: 'http://127.0.0.1:${server.port}',
            pairingState: PairingState.approved,
          );
          final conn = ServerConnector(identity: id);
          final cache = OfflineCache(tmp);
          await cache.init();
          final sw = Stopwatch()..start();
          await conn.downloadAssetToCache(
            AssetSpec(
              id: 'a-1',
              sha256Hash: sha,
              filename: 'big.bin',
              mimeType: 'application/octet-stream',
              sizeBytes: payload.length,
              durationMs: 0,
              downloadPath: '/api/v1/device/media/a-1',
            ),
            cache,
            maxBytesPerSec: 128 * 1024,
          );
          sw.stop();
          expect(await cache.hasVerifiedBlob(sha), isTrue);
          expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(900));
        } finally {
          await server.close(force: true);
        }
      }, _RealHttpOverrides());
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('14-locale parity in AppLocalizations and l10n ARB files', () async {
    expect(AppLocalizations.supportedLocales.length, 14);
    for (final loc in AppLocalizations.supportedLocales) {
      final l10n = AppLocalizations(loc);
      for (final key in const [
        'qr_scan_button',
        'standby_banner',
        'pdf_waiting_download',
        'wayfinder_title',
        'wayfinder_waiting_sync',
      ]) {
        expect(l10n.tr(key), isNot(equals(key)), reason: 'Missing $key for $loc');
      }
      final arbFile = File(p.join('l10n', 'app_${loc.replaceAll('-', '_')}.arb'));
      expect(await arbFile.exists(), isTrue, reason: 'Missing ARB for $loc');
      final decoded = jsonDecode(await arbFile.readAsString()) as Map<String, dynamic>;
      expect(decoded['qrScanButton'], isNotEmpty);
      expect(decoded['standbyBanner'], isNotEmpty);
    }
  });
}
