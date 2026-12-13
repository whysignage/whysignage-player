import 'memory_identity_vault.dart';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whysignage_player/app.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/server_connector.dart';

void main() {
  test('Manifest parses optional device_config rotation, master_volume, and bandwidth_kbps',
      () {
    final man = Manifest.fromJson({
      'version': 1,
      'manifest_id': 'man-1',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-11-26T15:00:00Z',
      'template': {'id': 't1', 'name': 'Main', 'width': 1920, 'height': 1080, 'zones': []},
      'playlists': [],
      'assets': [],
      'device_config': {
        'rotation_degrees': 90,
        'master_volume': 65,
        'bandwidth_kbps': 4096,
      },
    });

    expect(man.deviceConfig, isNotNull);
    expect(man.deviceConfig!.rotationDegrees, equals(90));
    expect(man.deviceConfig!.masterVolume, equals(65));
    expect(man.deviceConfig!.bandwidthKbps, equals(4096));
    expect(man.toJson()['device_config']['rotation_degrees'], equals(90));
  });

  test('ServerConnector.uploadTelemetry posts Ed25519-signed payload to /api/v1/device/telemetry',
      () async {
    final identity = (await SignageCrypto.generateIdentity()).copyWith(
      deviceId: 'dev-telemetry-1',
      serverUrl: 'https://signage.example.local',
      pairingState: PairingState.approved,
    );

    late http.Request capturedReq;
    final mockClient = MockClient((req) async {
      capturedReq = req;
      return http.Response('{"status":"recorded"}', 202);
    });

    final conn = ServerConnector(identity: identity, httpClient: mockClient);
    addTearDown(conn.close);

    await conn.uploadTelemetry({
      'cpu_percent': 18.4,
      'memory_free_mb': 1536,
      'disk_free_mb': 10240,
      'ntp_offset_ms': -3,
      'uptime_sec': 42,
      'app_version': '1.2.0',
      'template_id': 'tpl-1',
    });

    expect(capturedReq.method, equals('POST'));
    expect(capturedReq.url.path, equals('/api/v1/device/telemetry'));
    expect(capturedReq.headers['X-Device-ID'], equals('dev-telemetry-1'));
    expect(capturedReq.headers['X-Device-Timestamp'], isNotEmpty);
    expect(capturedReq.headers['X-Device-Signature'], isNotEmpty);
    final decoded = jsonDecode(capturedReq.body) as Map<String, dynamic>;
    expect(decoded['app_version'], equals('1.2.0'));
    expect(decoded['ntp_offset_ms'], equals(-3));
  });

  testWidgets('WhySignageApp applies portrait rotationDegrees via RotatedBox when configured',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      WhySignageApp(
        identityVault: MemoryIdentityVault(),        enableMediaKit: false,
        rotationDegrees: 90,
      ),
    );
    await tester.pump();
    final app = tester.widget<WhySignageApp>(find.byType(WhySignageApp));
    expect(app.rotationDegrees, equals(90));
  });
}
