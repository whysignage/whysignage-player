import 'memory_identity_vault.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/network/pairing_service.dart';
import 'package:whysignage_player/core/network/supervisor_bridge.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';

class _DirectHttpOverrides extends HttpOverrides {}

void main() {
  test('SupervisorBridge.sendWatchdogHeartbeat posts device_id and template_id', () async {
    String? capturedPath;
    Map<String, dynamic>? capturedBody;

    final mockClient = MockClient((req) async {
      if (req.url.path == '/healthz') {
        return http.Response('{"status":"ok"}', 200);
      }
      if (req.url.path == '/local/v1/watchdog/heartbeat') {
        capturedPath = req.url.path;
        capturedBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('{"status":"ok"}', 200);
      }
      return http.Response('not found', 404);
    });

    final bridge = SupervisorBridge(client: mockClient);
    final ok = await bridge.sendWatchdogHeartbeat(
      deviceId: 'dev-kiosk-1',
      templateId: 'tpl-lobby',
    );
    expect(ok, isTrue);
    expect(capturedPath, equals('/local/v1/watchdog/heartbeat'));
    expect(capturedBody?['device_id'], equals('dev-kiosk-1'));
    expect(capturedBody?['template_id'], equals('tpl-lobby'));
  });

  test('PairingService.pollPairingStatus persists pending SAS fingerprint', () async {
    SharedPreferences.setMockInitialValues({});
    final identity = await SignageCrypto.generateIdentity();
    final pendingIdentity = identity.copyWith(
      deviceId: 'dev-sas-pending',
      serverId: 'srv-abcd-efgh-jkmn',
      pairingState: PairingState.pendingApproval,
    );

    await HttpOverrides.runWithHttpOverrides(() async {
      final srv = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() async => srv.close(force: true));
      srv.listen((req) async {
        if (req.uri.path == '/api/v1/pair/status/dev-sas-pending') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'status': 'pending',
            'device_id': 'dev-sas-pending',
            'sas': '9X4P-2K8M',
          }));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final svc = PairingService(vault: MemoryIdentityVault());
      final baseUrl = 'http://127.0.0.1:${srv.port}';
      final updated = await svc.pollPairingStatus(
        pendingIdentity.copyWith(serverUrl: baseUrl),
      );
      expect(updated.pairingState, equals(PairingState.pendingApproval));
      expect(updated.sas, equals('9X4P-2K8M'));
    }, _DirectHttpOverrides());
  });

  testWidgets('OnboardingScreen renders pairing-sas-badge for pending devices', (tester) async {
    const id = DeviceIdentity(
      ed25519SeedB64: 'seed',
      ed25519PublicB64: 'pub',
      x25519PublicB64: 'xpub',
      x25519PrivateB64: 'xpriv',
      deviceId: 'dev-1',
      serverId: 'srv-k7x9-m2p4-9a8b',
      pairingState: PairingState.pendingApproval,
      sas: '7C2M-9P4Q',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          identity: id,
          confirmationCode: 'K7X9-M2P4',
          onPairSubmit: ({
            required String serverId,
            required String serverUrl,
            required String relayUrl,
            required String enrollmentToken,
          }) async {},
          onPollNow: () {},
          onOpenLinuxPoc: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pairing-sas-badge')), findsOneWidget);
    expect(find.textContaining('7C2M-9P4Q'), findsOneWidget);
  });
}
