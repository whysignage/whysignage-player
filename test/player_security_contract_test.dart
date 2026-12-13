import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whysignage_player/core/crypto/pqc_envelope.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/device_ws_client.dart';
import 'package:whysignage_player/core/network/pairing_service.dart';

import 'memory_identity_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Existing pairing migrates into the selected identity vault', () async {
    final vault = MemoryIdentityVault();
    final service = PairingService(vault: vault);
    final existing = await SignageCrypto.generateIdentity();
    SharedPreferences.setMockInitialValues({
      service.storageKey: jsonEncode(existing.toJson()),
    });
    final migrated = await service.loadOrCreateIdentity();
    final secondRead = await service.loadOrCreateIdentity();
    expect(migrated.ed25519PublicB64, existing.ed25519PublicB64);
    expect(secondRead.ed25519PublicB64, existing.ed25519PublicB64);
    expect((await SharedPreferences.getInstance()).containsKey(service.storageKey), false);
    expect(await vault.read(service.storageKey), isNotNull);
  });

  test('A correctly addressed signed playlist remains available to the paired player offline', () async {
    final now = DateTime.now().toUtc();
    final server = await Ed25519().newKeyPair();
    final public = await server.extractPublicKey();
    final identity = (await SignageCrypto.generateIdentity()).copyWith(
      deviceId: 'player-for-qa',
      serverId: 'qa-core',
      pairingState: PairingState.approved,
      minCryptoProfile: pqcProfileEd25519V1,
      pinnedServerPubEd25519B64: base64Encode(public.bytes),
    );
    final manifest = Manifest.fromJson({
      'manifest_id': 'playlist-for-qa',
      'device_id': 'player-for-qa',
      'workspace_id': 'qa-workspace',
      'issued_at_utc': now.toIso8601String(),
      'template': {'id': 'lobby', 'width': 1920, 'height': 1080},
      'playlists': <Object>[],
      'assets': <Object>[],
    });
    final envelope = await SignageCrypto.signManifestForTest(manifest, server);
    final sequenceStore = PqcSequenceStore();
    await SignageCrypto.verifyBoundDeviceManifest(
      envelope, identity, sequenceStore: sequenceStore, fromCache: false, nowUtc: now,
    );
    final restored = await SignageCrypto.verifyBoundDeviceManifest(
      envelope, identity, sequenceStore: sequenceStore, fromCache: true, nowUtc: now,
    );
    expect(restored.manifestId, 'playlist-for-qa');
  });

  test('Authenticated control supports approved operations and local shell opt-in', () {
    expect(DeviceWsClient.mayDispatchCommand('manifest_update', {},
      authenticatedCoreTransport: false, allowRemoteShell: false), true);
    expect(DeviceWsClient.mayDispatchCommand('power_control', {},
      authenticatedCoreTransport: true, allowRemoteShell: false), true);
    expect(DeviceWsClient.mayDispatchCommand('shell_exec', {},
      authenticatedCoreTransport: true, allowRemoteShell: true), true);
    expect(DeviceWsClient.mayDispatchCommand('shell_exec', {},
      authenticatedCoreTransport: true, allowRemoteShell: false), false);
  });
}
