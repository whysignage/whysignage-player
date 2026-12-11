import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/crypto/pqc_envelope.dart';
import 'package:whysignage_player/core/crypto/pqc_ffi.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';

void main() {
  test('PQC native FFI library MUST be available in CI and runtime tests', () {
    expect(
      PqcFfiBindings.isAvailable,
      isTrue,
      reason: 'libwhysignage_pqc_ffi must be compiled and loadable',
    );
  });

  test('Release build loader never walks CWD or trusts WHYSIGNAGE_PQC_FFI_PATH', () {
    final env = {'WHYSIGNAGE_PQC_FFI_PATH': '/tmp/evil/libwhysignage_pqc_ffi.so'};
    for (final tc in [
      ('android', '/data/app/com.whysignage.player/lib/arm64/app'),
      ('ios', '/private/var/containers/Bundle/Application/Runner.app/Runner'),
      ('macos', '/Applications/WhySignage.app/Contents/MacOS/whysignage_player'),
      ('linux', '/opt/whysignage/whysignage_player'),
      ('windows', r'C:\Program Files\WhySignage\whysignage_player.exe'),
    ]) {
      final paths = PqcFfiBindings.candidatePathsForMode(
        isRelease: true,
        os: tc.$1,
        resolvedExecutable: tc.$2,
        environment: env,
        currentDir: Directory.current,
      );
      expect(paths, isNotEmpty, reason: 'expected bundle load candidates for ${tc.$1}');
      for (final p in paths) {
        expect(
          p.contains('/tmp/evil'),
          isFalse,
          reason: 'SECURITY FAILURE: release loader accepted env override on ${tc.$1}: $p',
        );
        expect(
          p.contains('native${Platform.pathSeparator}whysignage_pqc_ffi') ||
              p.contains('native/whysignage_pqc_ffi') ||
              p.contains(r'native\whysignage_pqc_ffi'),
          isFalse,
          reason: 'SECURITY FAILURE: release loader walked CWD cargo target on ${tc.$1}: $p',
        );
      }
    }

    // Verify Linux release path loads from bundle/lib/, Windows from exeDir, macOS/iOS from __PROCESS__.
    final linuxPaths = PqcFfiBindings.candidatePathsForMode(
      isRelease: true,
      os: 'linux',
      resolvedExecutable: '/opt/whysignage/whysignage_player',
    );
    expect(linuxPaths, contains('/opt/whysignage/lib/libwhysignage_pqc_ffi.so'));

    final iosPaths = PqcFfiBindings.candidatePathsForMode(
      isRelease: true,
      os: 'ios',
      resolvedExecutable: '/Runner.app/Runner',
    );
    expect(iosPaths, contains('__PROCESS__'));
  });

  test('verifySignedOtaEnvelope enforces hybrid PQC v2 and rejects ML-DSA tamper and v1 downgrade', () async {
    expect(PqcFfiBindings.isAvailable, isTrue);
    final kp = PqcFfiBindings.instance.keygen();
    final edPub = kp.ed25519PublicKey;
    final mlPubB64u = encodeBase64UrlNoPad(kp.mldsa65PublicKey);
    const keyId = 'srv_ota_pqc_1';
    final now = DateTime.utc(2026, 12, 11, 16, 0, 0);

    final otaManifest = {
      'release_id': 'rel-pqc-2321',
      'channel': 'stable',
      'version': '2.32.1',
      'os_type': 'linux',
      'arch': 'amd64',
      'binary_sha256': 'a' * 64,
      'size_bytes': 1234,
      'download_path': '/api/v1/device/blobs/${'a' * 64}',
    };
    final rawPayload = utf8.encode(jsonEncode(otaManifest));
    final envV2 = signEnvelopeV2(
      hybridSecretKey64: kp.secretKey,
      keyId: keyId,
      domainCtx: pqcDomainOtaV2,
      sequenceNumber: 42,
      rawPayload: rawPayload,
      issuedAtUtc: now,
      expiresAtUtc: now.add(const Duration(days: 7)),
    );
    final signedOta = <String, dynamic>{
      'manifest_bytes_b64': base64Encode(rawPayload),
      'signature_b64': base64Encode(List<int>.filled(64, 0)),
      'server_public_key_b64': base64Encode(edPub),
      'envelope_v2': envV2.toJson(),
    };

    // 1. Valid hybrid PQC v2 OTA succeeds.
    final verified = await SignageCrypto.verifySignedOtaEnvelope(
      signedOta,
      edPub,
      pinnedServerPubMldsa65B64u: mlPubB64u,
      pinnedServerKeyId: keyId,
      minCryptoProfile: pqcProfileHybridV2,
      nowUtc: now,
    );
    expect(verified['version'], '2.32.1');

    // 2. Flip 1 bit of ML-DSA-65 signature -> MUST fail!
    final mlSigBytes = Uint8List.fromList(decodeBase64UrlStrict(envV2.signatures.mldsa65B64u));
    mlSigBytes[0] ^= 0x01;
    final tamperedEnvV2 = Map<String, dynamic>.from(envV2.toJson());
    tamperedEnvV2['signatures'] = {
      'ed25519_b64u': envV2.signatures.ed25519B64u,
      'mldsa65_b64u': encodeBase64UrlNoPad(mlSigBytes),
    };
    await expectLater(
      SignageCrypto.verifySignedOtaEnvelope(
        {...signedOta, 'envelope_v2': tamperedEnvV2},
        edPub,
        pinnedServerPubMldsa65B64u: mlPubB64u,
        pinnedServerKeyId: keyId,
        minCryptoProfile: pqcProfileHybridV2,
        nowUtc: now,
      ),
      throwsA(isA<ManifestVerificationException>()),
    );

    // 3. Stripping envelope_v2 (Ed25519-only downgrade) when ML-DSA-65 is pinned -> MUST fail!
    final downgradeOta = Map<String, dynamic>.from(signedOta)..remove('envelope_v2');
    await expectLater(
      SignageCrypto.verifySignedOtaEnvelope(
        downgradeOta,
        edPub,
        pinnedServerPubMldsa65B64u: mlPubB64u,
        pinnedServerKeyId: keyId,
        minCryptoProfile: pqcProfileHybridV2,
        nowUtc: now,
      ),
      throwsA(isA<ManifestVerificationException>()),
    );
  });
}
