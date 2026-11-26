import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';

void main() {
  group('SignageCrypto cross-language parity with Go pkg/crypto', () {
    test('matches Go golden vectors for code commitment and SAS fingerprint', () {
      const devicePub = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
      const serverPub = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=';

      final commitment = SignageCrypto.computeCodeCommitment('K7X9 M2P4', devicePub);
      expect(
        commitment,
        '1dab9c24e9f8b9d0ef0b7c1383c10e1b0d834e69425da7a88bafb5b28a4abe22',
      );

      final sas = SignageCrypto.computeSasFingerprint(serverPub, devicePub);
      expect(sas, 'XDJC-4N0K');
    });

    test('verifies Ed25519 signed manifest and rejects tampering or wrong server key', () async {
      final serverKp = await Ed25519().newKeyPair();
      final otherKp = await Ed25519().newKeyPair();
      final serverPub = await serverKp.extractPublicKey();
      final otherPub = await otherKp.extractPublicKey();

      const manifest = Manifest(
        version: 1,
        manifestId: 'man-1',
        workspaceId: 'ws-1',
        deviceId: 'dev-1',
        issuedAtUtc: '2026-11-26T12:00:00Z',
        template: TemplateSpec(
          id: 'tpl-1',
          name: 'Main',
          width: 1920,
          height: 1080,
          zones: [
            ZoneSpec(
              id: 'z1',
              name: 'Video',
              x: 0,
              y: 0,
              w: 1,
              h: 1,
              zIndex: 1,
              audioEnabled: true,
              volume: 85,
              interactive: false,
              playlistId: 'pl-1',
            ),
          ],
        ),
        playlists: [],
        assets: [],
      );

      final env = await SignageCrypto.signManifestForTest(manifest, serverKp);
      final verified = await SignageCrypto.verifySignedManifest(env, serverPub.bytes);
      expect(verified.manifestId, 'man-1');
      expect(verified.template.zones.first.volume, 85);

      await expectLater(
        () => SignageCrypto.verifySignedManifest(env, otherPub.bytes),
        throwsA(isA<ManifestVerificationException>()),
      );

      final tamperedBytes = utf8.encode(
        jsonEncode({...manifest.toJson(), 'manifest_id': 'forged'}),
      );
      final tamperedEnv = SignedManifestEnvelope(
        manifestBytesB64: base64Encode(tamperedBytes),
        signatureB64: env.signatureB64,
        serverPublicKeyB64: env.serverPublicKeyB64,
      );
      await expectLater(
        () => SignageCrypto.verifySignedManifest(tamperedEnv, serverPub.bytes),
        throwsA(isA<ManifestVerificationException>()),
      );
    });

    test('performs X25519 + HKDF + ChaCha20-Poly1305 E2E round-trip', () async {
      final idA = await SignageCrypto.generateIdentity();
      final idB = await SignageCrypto.generateIdentity();

      final keyA = await SignageCrypto.deriveSessionKey(
        localX25519PrivateB64: idA.x25519PrivateB64,
        remoteX25519PublicB64: idB.x25519PublicB64,
        salt: utf8.encode('ses-1'),
        info: 'whysignage-relay-e2e-v1',
      );
      final keyB = await SignageCrypto.deriveSessionKey(
        localX25519PrivateB64: idB.x25519PrivateB64,
        remoteX25519PublicB64: idA.x25519PublicB64,
        salt: utf8.encode('ses-1'),
        info: 'whysignage-relay-e2e-v1',
      );

      final sealed = await SignageCrypto.encryptEnvelope(
        key: keyA,
        plaintext: utf8.encode('hello-e2e'),
        aad: utf8.encode('ses-1'),
      );
      final plain = await SignageCrypto.decryptEnvelope(
        key: keyB,
        sealed: sealed,
        aad: utf8.encode('ses-1'),
      );
      expect(utf8.decode(plain), 'hello-e2e');
    });
  });
}
