import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/app.dart';
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/relay_tunnel_client.dart';
import 'package:whysignage_player/core/network/server_connector.dart';
import 'package:whysignage_player/core/network/supervisor_bridge.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

void main() {
  test('kWhySignageSdkJs exposes v2.28.0 namespaced API and promise resolver', () {
    expect(kWhySignageSdkJs, contains("version: '2.28.0'"));
    expect(kWhySignageSdkJs, contains('window.__wsBridgeResolve'));
    expect(kWhySignageSdkJs, contains('storage:'));
    expect(kWhySignageSdkJs, contains('kv:'));
    expect(kWhySignageSdkJs, contains('http:'));
    expect(kWhySignageSdkJs, contains('ai:'));
    expect(kWhySignageSdkJs, contains('sensors:'));
    expect(kWhySignageSdkJs, contains('zone:'));
    expect(kWhySignageSdkJs, contains('wayfinder:'));
  });

  test('LocalHtml5BundleServer.rewriteProxySetCookie strips Domain/Secure and normalizes Path', () {
    final out = LocalHtml5BundleServer.rewriteProxySetCookie(
      'ws_authproxy_1=abc123; Domain=corp.example.com; Path=/secret; HttpOnly; Secure; SameSite=Lax',
      '/auth-proxy/dash-1/',
    );
    expect(out, contains('ws_authproxy_1=abc123'));
    expect(out, contains('HttpOnly'));
    expect(out, contains('SameSite=Lax'));
    expect(out, contains('Path=/auth-proxy/'));
    expect(out.toLowerCase(), isNot(contains('domain=')));
    expect(out.toLowerCase(), isNot(contains('; secure')));
  });

  test('SignageWebView.isBridgeActionAllowed handles namespaced kv/storage/http/ai/sensors with deny-by-default', () {
    expect(
      SignageWebView.isBridgeActionAllowed(Uri.parse('whysignage://kv/get'), const []),
      isFalse,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(Uri.parse('whysignage://storage/get'), const ['storage.*']),
      isTrue,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(Uri.parse('whysignage://kv/get'), const ['kv.*']),
      isTrue,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(
        Uri.parse('whysignage://http/fetch'),
        const ['http.*'],
      ),
      isTrue,
    );
    expect(
      SignageWebView.isBridgeActionAllowed(
        Uri.parse('whysignage://http/fetch'),
        const ['locale.*'],
      ),
      isFalse,
    );
  });

  test('DeviceConfigSpec persists edge_cache_token across Manifest.forDisplayOutput', () {
    final cfg = DeviceConfigSpec.fromJson({
      'rotation_degrees': 90,
      'edge_cache_url': 'http://10.0.0.10:8095',
      'edge_cache_token': 'edge-tok-226',
    });
    expect(cfg.edgeCacheToken, 'edge-tok-226');
    expect(cfg.toJson()['edge_cache_token'], 'edge-tok-226');

    final manifest = Manifest(
      version: 1,
      manifestId: 'man-1',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-11-29T00:00:00Z',
      locale: 'it',
      template: TemplateSpec(id: 't1', name: 'Main', width: 1920, height: 1080, zones: const []),
      playlists: const [],
      assets: const [],
      deviceConfig: cfg,
    );
    final derived = manifest.forDisplayOutput('HDMI-2');
    expect(derived.deviceConfig?.edgeCacheToken, 'edge-tok-226');
    expect(derived.deviceConfig?.edgeCacheUrl, 'http://10.0.0.10:8095');
  });

  test('OfflineCache.gcExtractedHtml5Bundles deletes orphan extracted bundles', () async {
    final tmp = await Directory.systemTemp.createTemp('ws_gc_html5_');
    addTearDown(() => tmp.delete(recursive: true));
    final cache = OfflineCache(tmp);
    await cache.init();

    final keepSha = 'a' * 64;
    final staleSha = 'b' * 64;
    await Directory('${tmp.path}/html5/$keepSha').create(recursive: true);
    await File('${tmp.path}/html5/$keepSha/index.html').writeAsString('keep');
    await Directory('${tmp.path}/html5/$staleSha').create(recursive: true);
    await File('${tmp.path}/html5/$staleSha/index.html').writeAsString('stale');

    final removed = await cache.gcExtractedHtml5Bundles({keepSha});
    expect(removed, 1);
    expect(await Directory('${tmp.path}/html5/$keepSha').exists(), isTrue);
    expect(await Directory('${tmp.path}/html5/$staleSha').exists(), isFalse);
  });

  test('ServerConnector streams EdgeCache download with X-EdgeCache-Token', () async {
    final tmp = await Directory.systemTemp.createTemp('ws_edge_dl_');
    addTearDown(() => tmp.delete(recursive: true));
    final cache = OfflineCache(tmp);
    await cache.init();

    final payload = utf8.encode('hello-v226-asset-bytes');
    final sha = SignageCrypto.sha256Hex(payload);
    String? seenToken;

    final mockClient = MockClient((req) async {
      seenToken = req.headers['X-EdgeCache-Token'];
      return http.Response.bytes(payload, 200);
    });

    final identity = DeviceIdentity(
      ed25519SeedB64: base64Encode(List<int>.filled(32, 7)),
      ed25519PublicB64: base64Encode(List<int>.filled(32, 8)),
      x25519PrivateB64: base64Encode(List<int>.filled(32, 9)),
      x25519PublicB64: base64Encode(List<int>.filled(32, 10)),
      deviceId: 'dev-1',
      serverUrl: 'http://127.0.0.1:8090',
      edgeCacheUrl: 'http://127.0.0.1:8095',
      pairingState: PairingState.approved,
    );
    final connector = ServerConnector(identity: identity, httpClient: mockClient);

    await connector.downloadAssetToCache(
      AssetSpec(
        id: 'asset-1',
        filename: 'hello.txt',
        mimeType: 'text/plain',
        sizeBytes: payload.length,
        durationMs: 5000,
        sha256Hash: sha,
        downloadPath: '/api/v1/blobs/$sha',
      ),
      cache,
      edgeCacheToken: 'secret-edge-token',
    );

    expect(seenToken, 'secret-edge-token');
    expect(await cache.hasVerifiedBlob(sha), isTrue);
  });

  test('SupervisorBridge attaches Bearer helperToken and calls PTY endpoints', () async {
    final calls = <String>[];
    String? authHeader;
    final mockClient = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.url.path != '/healthz') {
        authHeader = req.headers['Authorization'];
      }
      if (req.url.path == '/healthz') return http.Response('{"status":"ok"}', 200);
      if (req.url.path == '/local/v1/shell/pty/open') {
        return http.Response('{"session_id":"s1","ok":true}', 200);
      }
      if (req.url.path == '/local/v1/shell/pty/poll') {
        return http.Response('{"session_id":"s1","data":"prompt> ","closed":false}', 200);
      }
      return http.Response('{}', 200);
    });

    final bridge = SupervisorBridge(
      client: mockClient,
      helperToken: 'helper-secret-123',
    );
    final opened = await bridge.openPty(sessionId: 's1', cols: 100, rows: 30);
    expect(opened?['session_id'], 's1');
    expect(authHeader, 'Bearer helper-secret-123');
    expect(await bridge.writePty('s1', 'ls\n'), isTrue);
    expect(await bridge.resizePty('s1', cols: 120, rows: 40), isTrue);
    final polled = await bridge.pollPty('s1');
    expect(polled?['data'], 'prompt> ');
    expect(await bridge.closePty('s1'), isTrue);
    expect(
      calls,
      containsAll([
        'POST /local/v1/shell/pty/open',
        'POST /local/v1/shell/pty/input',
        'POST /local/v1/shell/pty/resize',
        'GET /local/v1/shell/pty/poll',
        'POST /local/v1/shell/pty/close',
      ]),
    );
  });

  test('WhySignageApp.compareSemver compares versions accurately', () {
    expect(WhySignageApp.compareSemver('2.26.0', '2.26.0'), 0);
    expect(WhySignageApp.compareSemver('v2.26.0+26', '2.25.0'), greaterThan(0));
    expect(WhySignageApp.compareSemver('2.25.9', '2.26.0'), lessThan(0));
    expect(WhySignageApp.compareSemver('2.27.0', '2.26.0'), greaterThan(0));
  });

  test('RelayTunnelClient reassembles chunked HTTP responses', () async {
    final relayIdentity = DeviceIdentity(
      ed25519SeedB64: base64Encode(List<int>.filled(32, 7)),
      ed25519PublicB64: base64Encode(List<int>.filled(32, 8)),
      x25519PrivateB64: base64Encode(List<int>.filled(32, 9)),
      x25519PublicB64: base64Encode(List<int>.filled(32, 10)),
      deviceId: 'dev-1',
      serverId: 'srv-1',
      relayUrl: 'http://127.0.0.1:8082',
      pairingState: PairingState.approved,
    );
    final relay = RelayTunnelClient(
      relayUrl: 'http://127.0.0.1:8082',
      serverId: 'srv-1',
      identity: relayIdentity,
    );
    final key = SecretKey(List<int>.filled(32, 4));
    const sessionId = 'sess-1';
    relay.debugSeedSession(key, sessionId);
    final completer = relay.debugRegisterPending('req-chunk-1');

    final part1 = utf8.encode('hello-');
    final part2 = utf8.encode('chunked-body');
    final sealed1 = await SignageCrypto.encryptEnvelope(
      key: key,
      plaintext: utf8.encode(jsonEncode({
        'request_id': 'req-chunk-1',
        'status_code': 200,
        'headers': {'content-type': 'text/plain'},
        'body_b64': base64Encode(part1),
        'chunk_index': 0,
        'chunk_total': 2,
      })),
      aad: utf8.encode(sessionId),
    );
    final sealed2 = await SignageCrypto.encryptEnvelope(
      key: key,
      plaintext: utf8.encode(jsonEncode({
        'request_id': 'req-chunk-1',
        'status_code': 200,
        'headers': {'content-type': 'text/plain'},
        'body_b64': base64Encode(part2),
        'chunk_index': 1,
        'chunk_total': 2,
      })),
      aad: utf8.encode(sessionId),
    );
    await relay.handleRelayDataForTest({
      'type': 'relay_data',
      'ciphertext_b64': base64Encode(sealed1),
    });
    await relay.handleRelayDataForTest({
      'type': 'relay_data',
      'ciphertext_b64': base64Encode(sealed2),
    });

    final resp = await completer.future;
    expect(resp.statusCode, 200);
    expect(utf8.decode(resp.body), 'hello-chunked-body');
    await relay.close();
  });

  testWidgets('WayfinderView searches category/i18n and wraps map in InteractiveViewer', (tester) async {
    const bldg = WayfinderBuilding(
      id: 'b1',
      name: 'HQ',
      defaultLocale: 'it',
      floors: [WayfinderFloor(id: 'f1', level: 0, label: 'PT', widthM: 40, heightM: 30)],
      nodes: [
        WayfinderNode(id: 'kiosk', floorId: 'f1', x: 5, y: 15, kind: 'kiosk', accessible: true, label: 'Kiosk'),
        WayfinderNode(id: 'n1', floorId: 'f1', x: 20, y: 15, kind: 'poi', accessible: true, label: 'Cafeteria'),
      ],
      edges: [
        WayfinderEdge(id: 'e1', fromNodeId: 'kiosk', toNodeId: 'n1', distanceM: 15, accessible: true, bidirectional: true, kind: 'walk'),
      ],
      pois: [
        WayfinderPoi(
          id: 'p1',
          nodeId: 'n1',
          floorId: 'f1',
          name: 'Bar Centrale',
          category: 'ristorazione',
          description: 'Espresso and lunch',
          i18nNames: {'en': 'Coffee Lounge'},
        ),
      ],
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 1000,
          height: 700,
          child: WayfinderView(building: bldg, kioskNodeId: 'kiosk', locale: 'it'),
        ),
      ),
    );
    expect(find.byType(InteractiveViewer), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'coffee');
    await tester.pump();
    expect(find.text('Bar Centrale'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ristora');
    await tester.pump();
    expect(find.text('Bar Centrale'), findsOneWidget);
  });
}
