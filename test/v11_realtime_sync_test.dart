import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/network/device_ws_client.dart';
import 'package:whysignage_player/core/sync/deterministic_sync.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';

void main() {
  test('DeviceWsClient connects with Ed25519 headers and receives manifest_update',
      () async {
    final identity = (await SignageCrypto.generateIdentity()).copyWith(
      deviceId: 'dev-ws-test',
      pairingState: PairingState.approved,
    );

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async => server.close(force: true));

    final capturedHeaders = <String, String>{};
    final wsConnected = Completer<WebSocket>();

    server.listen((HttpRequest req) async {
      if (req.uri.path == '/api/v1/ws/device' &&
          WebSocketTransformer.isUpgradeRequest(req)) {
        req.headers.forEach((name, values) {
          if (values.isNotEmpty) {
            capturedHeaders[name.toLowerCase()] = values.first;
          }
        });
        final socket = await WebSocketTransformer.upgrade(req);
        if (!wsConnected.isCompleted) {
          wsConnected.complete(socket);
        }
      } else {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    });

    final authedIdentity = identity.copyWith(
      serverUrl: 'http://127.0.0.1:${server.port}',
    );
    final received = Completer<Map<String, dynamic>>();

    final client = DeviceWsClient(
      identity: authedIdentity,
      onMessage: (type, payload) {
        if (type == 'manifest_update' && !received.isCompleted) {
          received.complete({'type': type, 'payload': payload});
        }
      },
    );

    await client.connect();
    final serverSocket =
        await wsConnected.future.timeout(const Duration(seconds: 3));

    expect(capturedHeaders['x-device-id'], equals('dev-ws-test'));
    expect(capturedHeaders['x-device-timestamp'], isNotEmpty);
    expect(capturedHeaders['x-device-signature'], isNotEmpty);

    serverSocket.add(jsonEncode({
      'type': 'manifest_update',
      'timestamp_utc': DateTime.now().toUtc().toIso8601String(),
      'payload': {'version': 42},
    }));

    final msg = await received.future.timeout(const Duration(seconds: 3));
    expect(msg['type'], equals('manifest_update'));
    expect((msg['payload'] as Map)['version'], equals(42));

    await client.dispose();
    await serverSocket.close();
  });

  test('InteractiveController increments sessionResetVersion on resetSession',
      () async {
    final ctrl = InteractiveController(defaultLocale: 'it');
    addTearDown(ctrl.dispose);

    expect(ctrl.sessionResetVersion, equals(0));
    await ctrl.resetSession();
    expect(ctrl.sessionResetVersion, equals(1));
    await ctrl.resetSession();
    expect(ctrl.sessionResetVersion, equals(2));
  });

  test('DeterministicSyncEngine.computePlaybackRate corrects drift within ±40ms deadband',
      () {
    // Player lags behind epoch (expected 1200ms vs actual 1000ms => drift +200ms => speed up)
    expect(
      DeterministicSyncEngine.computePlaybackRate(
        actualOffsetMs: 1000,
        expectedOffsetMs: 1200,
      ),
      greaterThan(1.0),
    );
    // Player runs ahead of epoch (expected 1000ms vs actual 1200ms => drift -200ms => slow down)
    expect(
      DeterministicSyncEngine.computePlaybackRate(
        actualOffsetMs: 1200,
        expectedOffsetMs: 1000,
      ),
      lessThan(1.0),
    );
    // Within ±40ms deadband => nominal 1.0x
    expect(
      DeterministicSyncEngine.computePlaybackRate(
        actualOffsetMs: 1000,
        expectedOffsetMs: 1025,
      ),
      equals(1.0),
    );
    expect(
      DeterministicSyncEngine.computePlaybackRate(
        actualOffsetMs: 1000,
        expectedOffsetMs: 970,
      ),
      equals(1.0),
    );
  });
}
