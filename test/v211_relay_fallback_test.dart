import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/network/relay_tunnel_client.dart';
import 'package:whysignage_player/core/network/server_connector.dart';

class _FakeRelayTunnelClient extends RelayTunnelClient {
  int calls = 0;
  String? lastPath;
  Map<String, String>? lastHeaders;

  _FakeRelayTunnelClient({
    required super.relayUrl,
    required super.serverId,
    required super.identity,
  });

  @override
  bool get isConnected => true;

  @override
  Future<TunnelHttpResponse> request({
    required String method,
    required String path,
    Map<String, String> headers = const {},
    List<int> body = const [],
    String? frameClass,
  }) async {
    calls++;
    lastPath = path;
    lastHeaders = headers;
    return TunnelHttpResponse(
      statusCode: 200,
      headers: const {'content-type': 'application/json'},
      body: Uint8List.fromList(utf8.encode('{"via":"relay"}')),
    );
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('v2.11 ServerConnector Direct-First + Automatic Relay E2E Fallback', () {
    Future<DeviceIdentity> buildIdentity({String? relayUrl}) async {
      final base = await SignageCrypto.generateIdentity();
      return DeviceIdentity(
        deviceId: 'dev-relay-1',
        serverId: 'srv-test-1',
        serverUrl: 'http://192.168.1.50:8080',
        relayUrl: relayUrl,
        ed25519SeedB64: base.ed25519SeedB64,
        ed25519PublicB64: base.ed25519PublicB64,
        x25519PrivateB64: base.x25519PrivateB64,
        x25519PublicB64: base.x25519PublicB64,
        pairingState: PairingState.approved,
      );
    }

    test('prefers direct HTTP when reachable even if relay fallback is present', () async {
      final identity = await buildIdentity(relayUrl: 'https://relay.whysignage.com');
      final fakeTunnel = _FakeRelayTunnelClient(
        relayUrl: 'https://relay.whysignage.com',
        serverId: 'srv-test-1',
        identity: identity,
      );
      final client = MockClient((req) async {
        return http.Response('{"via":"direct"}', 200);
      });

      final connector = ServerConnector(
        identity: identity,
        httpClient: client,
        tunnel: fakeTunnel,
      );
      expect(connector.hasRelayFallback, isTrue);

      final resp = await connector.send(
        method: 'GET',
        path: '/api/v1/device/manifest',
        signAsDevice: true,
      );
      expect(resp.statusCode, equals(200));
      expect(resp.body, contains('"via":"direct"'));
      expect(fakeTunnel.calls, equals(0));
    });

    test('falls back transparently to Relay E2E tunnel when direct HTTP fails', () async {
      final identity = await buildIdentity(relayUrl: 'https://relay.whysignage.com');
      final fakeTunnel = _FakeRelayTunnelClient(
        relayUrl: 'https://relay.whysignage.com',
        serverId: 'srv-test-1',
        identity: identity,
      );
      final client = MockClient((req) async {
        throw const SocketException('LAN unreachable');
      });

      final connector = ServerConnector(
        identity: identity,
        httpClient: client,
        tunnel: fakeTunnel,
      );

      final resp = await connector.send(
        method: 'GET',
        path: '/api/v1/device/manifest',
        signAsDevice: true,
      );
      expect(resp.statusCode, equals(200));
      expect(resp.body, contains('"via":"relay"'));
      expect(fakeTunnel.calls, equals(1));
      expect(fakeTunnel.lastPath, equals('/api/v1/device/manifest'));
      expect(fakeTunnel.lastHeaders?['X-Device-ID'], equals('dev-relay-1'));
      expect(fakeTunnel.lastHeaders?['X-Device-Signature'], isNotEmpty);
    });

    test('rethrows direct HTTP error when no relay is configured', () async {
      final identity = await buildIdentity(relayUrl: null);
      final client = MockClient((req) async {
        throw const SocketException('LAN unreachable');
      });
      final connector = ServerConnector(identity: identity, httpClient: client);
      expect(connector.hasRelayFallback, isFalse);

      await expectLater(
        connector.send(method: 'GET', path: '/api/v1/device/manifest', signAsDevice: true),
        throwsA(isA<SocketException>()),
      );
    });
  });
}
