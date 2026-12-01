import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';

void main() {
  test('PrePlaybackGate permits clean asset and quarantines tampered asset', () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws_gate_test_');
    addTearDown(() => tmpDir.delete(recursive: true));

    final cache = OfflineCache(tmpDir);
    await cache.init();

    final payload = utf8.encode('verified-digital-signage-asset');
    final sha = SignageCrypto.sha256Hex(payload);
    final storedFile = await cache.storeVerifiedBytes(sha, payload);

    final serverKp = await Ed25519().newKeyPair();
    final serverPub = await serverKp.extractPublicKey();
    final asset = AssetSpec(
      id: 'med-1',
      filename: 'promo.png',
      mimeType: 'image/png',
      sizeBytes: payload.length,
      durationMs: 10000,
      sha256Hash: sha,
      downloadPath: '/api/v1/device/blobs/$sha',
    );
    final manifest = Manifest(
      version: 1,
      manifestId: 'man-1',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-11-26T12:00:00Z',
      template: const TemplateSpec(
        id: 'tpl-1',
        name: 'T1',
        width: 1920,
        height: 1080,
        zones: [],
      ),
      playlists: const [],
      assets: [asset],
    );
    final env = await SignageCrypto.signManifestForTest(manifest, serverKp);

    final reportedEvents = <TamperEvent>[];
    final gate = PrePlaybackGate(
      cache: cache,
      onTamperDetected: (ev) async => reportedEvents.add(ev),
    );

    // 1. Clean asset passes Pre-Playback Gate
    final verifiedFile = await gate.verifyAndPrepare(
      envelope: env,
      pinnedServerPubKey: serverPub.bytes,
      asset: asset,
    );
    expect(verifiedFile.path, storedFile.path);

    // 2. Tamper with file on disk -> Gate must throw TamperDetectedException, quarantine file & report
    await storedFile.writeAsString('evil-replacement-file');
    await expectLater(
      () => gate.verifyAndPrepare(
        envelope: env,
        pinnedServerPubKey: serverPub.bytes,
        asset: asset,
      ),
      throwsA(isA<TamperDetectedException>()),
    );
    expect(reportedEvents.length, 1);
    expect(reportedEvents.first.assetId, 'med-1');
    expect(await storedFile.exists(), false);
    expect(await File(reportedEvents.first.quarantinedPath).exists(), true);
  });
}
