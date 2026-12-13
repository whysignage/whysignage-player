import 'memory_identity_vault.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whysignage_player/app.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/network/server_connector.dart';
import 'package:whysignage_player/core/network/supervisor_bridge.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';

void main() {
  test('ServerConnector.fetchLatestOtaEnvelope passes query params and downloads binary', () async {
    Uri? seenUri;
    final mock = MockClient((req) async {
      seenUri = req.url;
      if (req.url.path == '/api/v1/device/ota/latest') {
        return http.Response(
          jsonEncode({
            'manifest_bytes_b64': base64Encode(utf8.encode('{"version":"1.6.0","download_path":"/api/v1/device/blobs/abc"}')),
            'signature_b64': 'c2ln',
            'server_public_key_b64': 'cHVi',
          }),
          200,
        );
      }
      if (req.url.path == '/api/v1/device/blobs/abc') {
        return http.Response.bytes(utf8.encode('bin-payload'), 200);
      }
      return http.Response('not found', 404);
    });

    final conn = ServerConnector(
      identity: const DeviceIdentity(
        ed25519SeedB64: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        ed25519PublicB64: 'pub',
        x25519PrivateB64: 'xpriv',
        x25519PublicB64: 'xpub',
        deviceId: 'dev-1',
        serverUrl: 'http://127.0.0.1:8080',
      ),
      httpClient: mock,
    );

    final env = await conn.fetchLatestOtaEnvelope(osType: 'linux', arch: 'amd64');
    expect(env, isNotNull);
    expect(seenUri?.queryParameters['os'], equals('linux'));
    expect(seenUri?.queryParameters['arch'], equals('amd64'));

    final bytes = await conn.downloadBlobBytes('/api/v1/device/blobs/abc');
    expect(utf8.decode(bytes), equals('bin-payload'));
    await conn.close();
  });

  test('SupervisorBridge.fetchOtaStatus and applyOtaUpdate hit local supervisor endpoints', () async {
    final calls = <String>[];
    final mock = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.url.path == '/healthz') return http.Response('ok', 200);
      if (req.url.path == '/local/v1/ota/status') {
        return http.Response(jsonEncode({'active_slot': 'slot_b', 'active_version': '1.6.0'}), 200);
      }
      if (req.url.path == '/local/v1/ota/apply') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['pinned_server_pub_b64'], equals('pub64'));
        return http.Response(jsonEncode({'active_slot': 'slot_b', 'active_version': '1.6.0'}), 200);
      }
      return http.Response('not found', 404);
    });

    final bridge = SupervisorBridge(client: mock);
    final st = await bridge.fetchOtaStatus();
    expect(st?['active_version'], equals('1.6.0'));

    final res = await bridge.applyOtaUpdate(
      envelope: const {'manifest_bytes_b64': 'e30='},
      pinnedServerPubB64: 'pub64',
      binaryBytes: const [1, 2, 3],
    );
    expect(res?['active_slot'], equals('slot_b'));
    expect(calls, contains('POST /local/v1/ota/apply'));
  });

  test('InteractiveController.reconfigure updates defaultLocale and inactivityTimeoutSec', () {
    final ctrl = InteractiveController(defaultLocale: 'it', inactivityTimeoutSec: 60);
    expect(ctrl.defaultLocale, equals('it'));
    expect(ctrl.inactivityTimeoutSec, equals(60));

    ctrl.reconfigure(defaultLocale: 'ar', inactivityTimeoutSec: 120);
    expect(ctrl.defaultLocale, equals('ar'));
    expect(ctrl.activeLocale, equals('ar'));
    expect(ctrl.inactivityTimeoutSec, equals(120));
    ctrl.dispose();
  });

  testWidgets('WhySignageApp mounts cleanly with HardwareTriggerWatcher gpioPaths', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final tmpDir = await tester.runAsync(() => Directory.systemTemp.createTemp('ws-hw-'));
    try {
      final pinFile = File('${tmpDir!.path}/gpio17');
      await tester.runAsync(() => pinFile.writeAsString('0\n'));
      await tester.pumpWidget(
        WhySignageApp(
        identityVault: MemoryIdentityVault(),          enableMediaKit: false,
          gpioPaths: {'pin17': pinFile.path},
        ),
      );
      await tester.pump();
      expect(find.byType(WhySignageApp), findsOneWidget);
      await tester.pumpWidget(WhySignageApp(enableMediaKit: false, identityVault: MemoryIdentityVault()));
    } finally {
      await tester.runAsync(() => tmpDir!.delete(recursive: true));
    }
  });
}
