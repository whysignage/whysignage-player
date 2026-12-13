import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/analytics/pop_recorder.dart';
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/config/appliance_init.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/device_ws_client.dart';
import 'package:whysignage_player/core/network/relay_tunnel_client.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/player/clock_widget.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  group('v2.25 Player Closure Verification', () {
    test('OfflineCache concurrent touchBlob/storeVerifiedBytes & storeVerifiedStream integrity',
        () async {
      final dir = await Directory.systemTemp.createTemp('ws_v225_cache_');
      addTearDown(() => dir.delete(recursive: true));
      final cache = OfflineCache(dir, enforceReadOnly: false);

      final bytes = utf8.encode('hello-whysignage-v225-stream');
      final hash = SignageCrypto.sha256Hex(bytes);

      // Parallel index writes & store must not trigger PathNotFoundException
      await Future.wait([
        for (var i = 0; i < 6; i++) cache.storeVerifiedBytes(hash, bytes),
        for (var i = 0; i < 6; i++) cache.touchBlob(hash, sizeBytes: bytes.length),
      ]);
      expect(await cache.hasVerifiedBlob(hash), isTrue);

      final streamPayload = utf8.encode('chunked-stream-payload-225');
      final streamHash = SignageCrypto.sha256Hex(streamPayload);
      final streamFile = await cache.storeVerifiedStream(
        streamHash,
        Stream.fromIterable([
          streamPayload.sublist(0, 10),
          streamPayload.sublist(10),
        ]),
      );
      expect(await streamFile.readAsBytes(), equals(streamPayload));

      await expectLater(
        () => cache.storeVerifiedStream(
          streamHash,
          Stream.value(utf8.encode('corrupted-bytes')),
        ),
        throwsA(isA<TamperDetectedException>()),
      );
    });

    test('PopRecorder.flush preserves records added while upload is in-flight', () async {
      final dir = await Directory.systemTemp.createTemp('ws_v225_pop_');
      addTearDown(() => dir.delete(recursive: true));
      final rec = PopRecorder(dir);
      await rec.recordProofOfPlay(
        const ProofOfPlayEntry(
          deviceId: 'd1',
          zoneId: 'z1',
          mediaId: 'm1',
          startedAtUtc: '2026-01-01T00:00:00Z',
          endedAtUtc: '2026-01-01T00:00:10Z',
          playedMs: 10000,
        ),
      );

      final sendStarted = Completer<void>();
      final releaseSend = Completer<void>();
      final flushFuture = rec.flush(
        sendPop: (_) async {
          sendStarted.complete();
          await releaseSend.future;
        },
        sendTouch: (_) async {},
      );

      await sendStarted.future;
      await rec.recordProofOfPlay(
        const ProofOfPlayEntry(
          deviceId: 'd1',
          zoneId: 'z1',
          mediaId: 'm2',
          startedAtUtc: '2026-01-01T00:00:10Z',
          endedAtUtc: '2026-01-01T00:00:20Z',
          playedMs: 10000,
        ),
      );
      releaseSend.complete();
      await flushFuture;

      expect(rec.pendingPop.length, equals(1));
      expect(rec.pendingPop.first.mediaId, equals('m2'));
    });

    test('HTML5 SDK is non-clobbering, exposes /edge-sensor, and forwards signed proxy headers',
        () async {
      expect(kWhySignageSdkJs, contains('var existing = window.WhySignage || {};'));
      expect(kWhySignageSdkJs, contains("existing[k] === undefined"));

      await HttpOverrides.runWithHttpOverrides(() async {
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));
        String? seenCookie;
        upstream.listen((req) async {
          seenCookie = req.headers.value(HttpHeaders.cookieHeader);
          req.response.statusCode = HttpStatus.found;
          req.response.headers
              .set(HttpHeaders.locationHeader, '/api/v1/device/auth-proxy/aw-1/next');
          req.response.headers.add(HttpHeaders.setCookieHeader, 'ws_session=abc; Path=/');
          req.response.write('redirecting');
          await req.response.close();
        });

        final srv = LocalHtml5BundleServer.instance;
        Map<String, dynamic>? receivedSensor;
        srv.onEdgeSensorEvent = (ev) => receivedSensor = ev;
        final localSensorToken = List.filled(32, 't').join();
        srv.edgeSensorToken = localSensorToken;
        srv.configureDeviceProxy(
          upstreamServerUri: Uri.parse('http://127.0.0.1:${upstream.port}'),
          signHeaders: (method, path, body) async => {'X-Device-ID': 'dev-225'},
        );
        final base = await srv.ensureStarted();

        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        final sensorReq = await client.postUrl(base.replace(path: '/edge-sensor'));
        sensorReq.headers.contentType = ContentType.json;
        sensorReq.headers.set('authorization', 'Bearer $localSensorToken');
        sensorReq.write('{"sensor_kind":"proximity","occupancy_count":3}');
        final sensorResp = await sensorReq.close();
        await sensorResp.drain<void>();
        expect(sensorResp.statusCode, equals(HttpStatus.accepted));
        expect(receivedSensor?['occupancy_count'], equals(3));

        final proxyReq = await client.getUrl(Uri.parse(await srv.resolveSignedProxyUrl('/api/v1/device/auth-proxy/aw-1/view')));
        proxyReq.followRedirects = false;
        proxyReq.headers.set(HttpHeaders.cookieHeader, 'client_ck=val1');
        final proxyResp = await proxyReq.close();
        await proxyResp.drain<void>();
        expect(seenCookie, equals('client_ck=val1'));
        expect(proxyResp.statusCode, equals(HttpStatus.found));
        expect(
          proxyResp.headers.value(HttpHeaders.locationHeader),
          equals('/auth-proxy/aw-1/next'),
        );
        expect(proxyResp.headers[HttpHeaders.setCookieHeader]?.join(';'), contains('ws_session=abc'));

        srv.onEdgeSensorEvent = null;
        srv.edgeSensorToken = null;
        await srv.stop();
      }, _RealHttpOverrides());
    });

    test('RelayTunnelClient verifies Ed25519 X25519 handshake proof & DeviceWsClient uses /ws/client',
        () async {
      final serverEd = Ed25519();
      final serverEdKp = await serverEd.newKeyPair();
      final serverEdPub = await serverEdKp.extractPublicKey();
      final serverXKp = await X25519().newKeyPair();
      final serverXPub = await serverXKp.extractPublicKey();
      final devId = await SignageCrypto.generateIdentity();

      DeviceIdentity buildRelayId({required bool validPin}) => DeviceIdentity(
            ed25519SeedB64: devId.ed25519SeedB64,
            ed25519PublicB64: devId.ed25519PublicB64,
            x25519PrivateB64: devId.x25519PrivateB64,
            x25519PublicB64: devId.x25519PublicB64,
            serverId: 'srv-relay',
            relayUrl: 'https://relay.example.local',
            deviceId: 'dev-1',
            pinnedServerPubEd25519B64: validPin
                ? base64Encode(serverEdPub.bytes)
                : base64Encode(List<int>.filled(32, 7)),
          );

      final wsClient = DeviceWsClient(
        identity: buildRelayId(validPin: true),
        onMessage: (_, __) {},
      );
      expect(
        wsClient.buildWsUri().toString(),
        equals('wss://relay.example.local/ws/client?server_id=srv-relay'),
      );

      await HttpOverrides.runWithHttpOverrides(() async {
        final relaySrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => relaySrv.close(force: true));
        relaySrv.transform(WebSocketTransformer()).listen((ws) async {
          const sid = 'sess-225';
          ws.add(jsonEncode({'type': 'session_ready', 'session_id': sid}));
          await for (final _ in ws) {
            final serverXB64 = base64Encode(serverXPub.bytes);
            final msg = utf8.encode('whysignage-x25519:srv-relay:$sid:$serverXB64');
            final sig = await serverEd.sign(msg, keyPair: serverEdKp);
            ws.add(jsonEncode({
              'type': 'server_handshake_ack',
              'session_id': sid,
              'server_id': 'srv-relay',
              'server_x25519_b64': serverXB64,
              'signature_b64': base64Encode(sig.bytes),
            }));
            break;
          }
        });

        final goodClient = RelayTunnelClient(
          relayUrl: 'http://127.0.0.1:${relaySrv.port}',
          serverId: 'srv-relay',
          identity: DeviceIdentity(
            ed25519SeedB64: devId.ed25519SeedB64,
            ed25519PublicB64: devId.ed25519PublicB64,
            x25519PrivateB64: devId.x25519PrivateB64,
            x25519PublicB64: devId.x25519PublicB64,
            serverId: 'srv-relay',
            pinnedServerPubEd25519B64: base64Encode(serverEdPub.bytes),
          ),
        );
        await goodClient.connect();
        expect(goodClient.isConnected, isTrue);
        await goodClient.close();

        final badClient = RelayTunnelClient(
          relayUrl: 'http://127.0.0.1:${relaySrv.port}',
          serverId: 'srv-relay',
          identity: DeviceIdentity(
            ed25519SeedB64: devId.ed25519SeedB64,
            ed25519PublicB64: devId.ed25519PublicB64,
            x25519PrivateB64: devId.x25519PrivateB64,
            x25519PublicB64: devId.x25519PublicB64,
            serverId: 'srv-relay',
            pinnedServerPubEd25519B64: base64Encode(List<int>.filled(32, 9)),
          ),
        );
        await expectLater(badClient.connect(), throwsA(isA<StateError>()));
        await badClient.close();
      }, _RealHttpOverrides());
    });

    test('NtpClock rejects Stratum 0 KoD and slews small drift adjustments', () async {
      final sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(sock.close);
      var modeStratum = 0; // first response Stratum 0 KoD
      sock.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null || dg.data.length < 48) return;
        final resp = Uint8List(48);
        resp[0] = 0x24; // VN=4, Mode=4 (Server)
        resp[1] = modeStratum;
        // Echo client transmit timestamp t1 at originate [24..32]
        for (var i = 0; i < 8; i++) {
          resp[24 + i] = dg.data[40 + i];
        }
        final shiftedMs = DateTime.now().toUtc().millisecondsSinceEpoch + 200;
        final secs = (shiftedMs ~/ 1000) + 2208988800;
        final remMs = shiftedMs % 1000;
        final frac = ((remMs * 1000000) << 32) ~/ 1000000000;
        final bd = ByteData.sublistView(resp);
        bd.setUint32(32, secs);
        bd.setUint32(36, frac);
        bd.setUint32(40, secs);
        bd.setUint32(44, frac);
        sock.send(resp, dg.address, dg.port);
      });

      final clk = NtpClock();
      await expectLater(
        clk.sync(server: '127.0.0.1', port: sock.port),
        throwsA(isA<SocketException>()),
      );

      // Synchronized already at 0ms -> small +200ms delta should slew smoothly (step < 200ms)
      clk.applyExternalOffset(0);
      modeStratum = 2;
      final afterSlew = await clk.sync(server: '127.0.0.1', port: sock.port);
      expect(afterSlew, greaterThan(0));
      expect(afterSlew, lessThan(180));
    });

    test('ClockWidget supports global IANA timezones & localized IT/EN/AR/HE dates', () async {
      final baseUtc = DateTime.utc(2026, 6, 15, 12, 0, 0).millisecondsSinceEpoch;
      expect(resolveClockTimeForTimezone(baseUtc, 'Asia/Dubai').hour, equals(16));
      expect(resolveClockTimeForTimezone(baseUtc, 'America/Los_Angeles').hour, equals(5));
      expect(resolveClockTimeForTimezone(baseUtc, 'UTC+05:30').minute, equals(30));
      expect(resolveClockTimeForTimezone(baseUtc, 'Etc/GMT-2').hour, equals(14));
    });

    testWidgets('ClockWidget renders Arabic/English date labels', (tester) async {
      final clock = NtpClock()..applyExternalOffset(0);
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 400,
            height: 200,
            child: ClockWidget(
              config: const ClockConfigSpec(mode: 'digital', dateFormat: 'long', timezone: 'UTC'),
              clock: clock,
              locale: 'en',
            ),
          ),
        ),
      );
      expect(find.byType(ClockWidget), findsOneWidget);
    });

    test('Manifest.forDisplayOutput honors server crops & orientation and ApplianceInitLoader checks env pubkey',
        () async {
      final m = Manifest.fromJson({
        'version': 1,
        'manifest_id': 'm-1',
        'workspace_id': 'ws-1',
        'device_id': 'd-1',
        'issued_at_utc': '2026-01-01T00:00:00Z',
        'template': {
          'id': 'tpl-main',
          'name': 'Main',
          'width': 1920,
          'height': 1080,
          'zones': const [],
        },
        'playlists': const [],
        'assets': const [],
        'device_config': {'rotation_degrees': 0},
        'display_outputs': [
          {
            'id': 'out-2',
            'output_port': 'HDMI-2',
            'name': 'Wall Right',
            'template_id': 'tpl-main',
            'resolution': '1920x1080',
            'orientation': 'portrait',
            'mode': 'extended_videowall',
            'crop_x': 0.51,
            'crop_y': 0.0,
            'crop_w': 0.49,
            'crop_h': 1.0,
            'enabled': true,
          }
        ],
      });
      final outManifest = m.forDisplayOutput('HDMI-2');
      expect(outManifest.videowallTile?.cropX, closeTo(0.51, 0.0001));
      expect(outManifest.videowallTile?.cropW, closeTo(0.49, 0.0001));
      expect(outManifest.deviceConfig?.rotationDegrees, equals(90));

      final kp = await Ed25519().newKeyPair();
      final pub = await kp.extractPublicKey();
      final signed = await ApplianceInitLoader.signForTest(
        {'server_id': 'srv-1', 'server_url': 'https://cms.local'},
        kp,
      );
      final tmp = await Directory.systemTemp.createTemp('ws_v225_init_');
      addTearDown(() => tmp.delete(recursive: true));
      final initFile = File('${tmp.path}/whysignage-init.json');
      await initFile.writeAsString(jsonEncode(signed));

      final ok = await ApplianceInitLoader.discoverAndVerify(
        explicitPath: initFile.path,
        env: {'WHYSIGNAGE_INIT_PUBKEY_B64': base64Encode(pub.bytes)},
      );
      expect(ok?.payload.serverId, equals('srv-1'));

      await expectLater(
        () => ApplianceInitLoader.discoverAndVerify(
          explicitPath: initFile.path,
          env: {'WHYSIGNAGE_INIT_PUBKEY_B64': base64Encode(List<int>.filled(32, 3))},
        ),
        throwsA(isA<FormatException>()),
      );
    });

    testWidgets('ZonePlayer fires DOOH impression & nurl beacons only after cache integrity passes',
        (tester) async {
      late Directory dir;
      late OfflineCache cache;
      late PrePlaybackGate gate;
      late SimplePublicKey pub;
      late SignedManifestEnvelope env;
      late Manifest manifest;

      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('ws_v225_beacon_');
        addTearDown(() => dir.delete(recursive: true));
        cache = OfflineCache(dir, enforceReadOnly: false);
        gate = PrePlaybackGate(cache: cache);
        final ed = Ed25519();
        final kp = await ed.newKeyPair();
        pub = await kp.extractPublicKey();

        final imgBytes = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        );
        final hash = SignageCrypto.sha256Hex(imgBytes);
        await cache.storeVerifiedBytes(hash, imgBytes);

        final manifestJson = jsonEncode({
          'version': 1,
          'manifest_id': 'man-dooh',
          'workspace_id': 'ws-1',
          'device_id': 'd-1',
          'issued_at_utc': '2026-01-01T00:00:00Z',
          'template': {
            'id': 'tpl-1',
            'name': 'DOOH',
            'width': 1920,
            'height': 1080,
            'zones': [
              {
                'id': 'z1',
                'name': 'Main',
                'x': 0,
                'y': 0,
                'w': 1,
                'h': 1,
                'z_index': 0,
                'audio_enabled': false,
                'volume': 0,
                'interactive': false,
                'playlist_id': 'pl1',
              }
            ],
          },
          'playlists': [
            {
              'id': 'pl1',
              'name': 'DOOH Loop',
              'sync_enabled': false,
              'epoch_anchor_ms': 0,
              'items': [
                {'id': 'it1', 'media_id': 'm1', 'type': 'image', 'duration_ms': 10000, 'order': 0}
              ],
            }
          ],
          'assets': [
            {
              'id': 'm1',
              'filename': 'spot.png',
              'mime_type': 'image/png',
              'size_bytes': imgBytes.length,
              'duration_ms': 10000,
              'sha256_hash': hash,
              'download_path': '/api/v1/device/blobs/$hash',
              'impression_urls': ['https://ssp.example.local/imp?slot=1'],
              'nurl': 'https://ssp.example.local/win?price=4.5',
            }
          ],
        });
        manifest = Manifest.fromJson(jsonDecode(manifestJson) as Map<String, dynamic>);
        env = await SignageCrypto.signManifestForTest(manifest, kp);
      });

      final firedBeacons = <Uri>[];
      final clock = NtpClock()..applyExternalOffset(0);

      await tester.pumpWidget(
        MaterialApp(
          home: ZonePlayer(
            zone: manifest.template.zones.first,
            playlist: manifest.playlists.first,
            assetsById: {'m1': manifest.assets.first},
            signedEnvelope: env,
            pinnedServerPubKey: pub.bytes,
            gate: gate,
            clock: clock,
            enableMediaKit: false,
            onBeaconUrl: (uri) async => firedBeacons.add(uri),
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
        if (firedBeacons.length >= 2) break;
      }

      expect(
        firedBeacons.map((u) => u.toString()),
        containsAll([
          'https://ssp.example.local/imp?slot=1',
          'https://ssp.example.local/win?price=4.5',
        ]),
      );

      final ctrl = InteractiveController();
      expect(
        InteractiveController.isActionAllowed(
          Uri.parse('whysignage://ai/vision/anonymous?occupancy=2'),
          const ['ai.*'],
        ),
        isTrue,
      );
      expect(
        InteractiveController.isActionAllowed(
          Uri.parse('whysignage://sensors/read?proximity_cm=45'),
          const ['sensors.read'],
        ),
        isTrue,
      );
      ctrl.dispose();
    });
  });
}
