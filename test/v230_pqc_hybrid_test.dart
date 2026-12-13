import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/pqc_envelope.dart';
import 'package:whysignage_player/core/crypto/pqc_ffi.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

void main() {
  late Map<String, dynamic> vectors;
  late PublicBundleV2 serverBundle;
  late DateTime fixedNowUtc;
  late Uint8List serverSecretKey64;

  setUpAll(() {
    expect(
      PqcFfiBindings.isAvailable,
      isTrue,
      reason: 'Native whysignage_pqc_ffi library must be compiled for FFI tests',
    );

    final raw = File('test/fixtures/crypto-test-vectors-v2.json').readAsStringSync();
    vectors = jsonDecode(raw) as Map<String, dynamic>;
    serverBundle = PublicBundleV2.fromJson(
      vectors['server_public_bundle'] as Map<String, dynamic>,
    );
    fixedNowUtc = DateTime.parse(vectors['fixed_now_utc'] as String).toUtc();

    final edSeed = decodeBase64UrlStrict(vectors['server_ed25519_seed_b64u'] as String);
    final mlSeed = decodeBase64UrlStrict(vectors['server_mldsa65_seed_b64u'] as String);
    serverSecretKey64 = Uint8List(wsHybridSkLen)
      ..setRange(0, wsEd25519SeedLen, edSeed)
      ..setRange(wsEd25519SeedLen, wsHybridSkLen, mlSeed);
  });

  test('PQC FFI deterministic seed keygen matches Go server_public_bundle', () {
    final derivedPk = PqcFfiBindings.instance.keygenFromSeeds(serverSecretKey64);
    expect(derivedPk.length, wsHybridPkLen);
    expect(
      encodeBase64UrlNoPad(derivedPk.sublist(0, wsEd25519PkLen)),
      serverBundle.ed25519PubB64u,
    );
    expect(
      encodeBase64UrlNoPad(derivedPk.sublist(wsEd25519PkLen, wsHybridPkLen)),
      serverBundle.mldsa65PubB64u,
    );
  });

  test('All 5 domain_ctx golden vectors verify cleanly via Rust dart:ffi', () {
    final valids = (vectors['valid_envelopes'] as List<dynamic>).cast<Map<String, dynamic>>();
    expect(valids.length, 5);

    for (final v in valids) {
      final domainCtx = v['domain_ctx'] as String;
      final expectedPayload = v['payload_utf8'] as String;
      final expectedSigningInput = v['signing_input_utf8'] as String;
      final envMap = v['envelope'] as Map<String, dynamic>;
      final env = SignedEnvelopeV2.fromJson(envMap);

      final actualSigningInput = buildSigningInputV2(
        cryptoProfile: env.cryptoProfile,
        domainCtx: env.domainCtx,
        keyId: env.keyId,
        sequenceNumber: env.sequenceNumber,
        issuedAtUtc: env.issuedAtUtc,
        expiresAtUtc: env.expiresAtUtc,
        rawPayload: utf8.encode(expectedPayload),
      );
      expect(actualSigningInput, expectedSigningInput);

      final verifiedBytes = parseAndVerifyEnvelopeV2Json(
        jsonEncode(envMap),
        serverBundle,
        PqcVerifyOptions(
          expectedDomainCtx: domainCtx,
          minCryptoProfile: pqcProfileHybridV2,
          nowUtc: fixedNowUtc,
          lastAcceptedSeq: env.sequenceNumber - 1,
        ),
      );
      expect(utf8.decode(verifiedBytes), expectedPayload);
    }
  });

  test('All 7 mandatory negative test vectors are strictly rejected', () {
    final negatives =
        (vectors['negative_cases'] as List<dynamic>).cast<Map<String, dynamic>>();
    expect(negatives.length, greaterThanOrEqualTo(7));

    for (final neg in negatives) {
      final name = neg['name'] as String;
      final expectedDomain = neg['expected_domain_ctx'] as String;
      final minProfile = neg['min_crypto_profile'] as String;
      final lastSeq = (neg['last_accepted_seq'] as num).toInt();
      final maxBytes = (neg['max_envelope_bytes'] as num?)?.toInt() ??
          pqcDefaultMaxEnvelopeBytes;
      final rawJson = neg['raw_envelope_json'] as String? ??
          jsonEncode(neg['envelope'] as Map<String, dynamic>);

      expect(
        () => parseAndVerifyEnvelopeV2Json(
          rawJson,
          serverBundle,
          PqcVerifyOptions(
            expectedDomainCtx: expectedDomain,
            minCryptoProfile: minProfile,
            maxEnvelopeBytes: maxBytes,
            nowUtc: fixedNowUtc,
            lastAcceptedSeq: lastSeq,
          ),
        ),
        throwsA(isA<PqcVerifyException>()),
        reason: 'Negative vector $name MUST fail verification',
      );
    }
  });

  test('Pairing v2 compact QR (<180 chars) and SAS v2 match golden vectors', () {
    final pv = vectors['player_pairing_vector'] as Map<String, dynamic>;
    final playerId = pv['player_id'] as String;
    final pEd = decodeBase64UrlStrict(pv['player_ed25519_pub_b64u'] as String);
    final pMl = decodeBase64UrlStrict(pv['player_mldsa65_pub_b64u'] as String);
    final nonce = decodeBase64UrlStrict(pv['nonce_b64u'] as String);
    final sEd = decodeBase64UrlStrict(serverBundle.ed25519PubB64u);
    final sMl = decodeBase64UrlStrict(serverBundle.mldsa65PubB64u);

    final qr = buildCompactPairingQrV2(
      playerId: playerId,
      playerEd25519Pub: pEd,
      playerMldsa65Pub: pMl,
      nonce: nonce,
    );
    expect(qr, pv['expected_compact_qr'] as String);
    expect(qr.length, lessThan(180));

    final sas = computeSasV2(
      serverEd25519Pub: sEd,
      serverMldsa65Pub: sMl,
      playerEd25519Pub: pEd,
      playerMldsa65Pub: pMl,
      nonce: nonce,
    );
    expect(sas, pv['expected_sas_v2'] as String);
    expect(sas, 'FXPS-CWDP');
  });

  test('Reboot replay protection persists monotonic sequence_number on disk', () {
    final tmpDir = Directory.systemTemp.createTempSync('ws_pqc_seq_');
    try {
      final seqFile = File('${tmpDir.path}/seq.json');
      final store1 = PqcSequenceStore(backingFile: seqFile);

      final env = signEnvelopeV2(
        hybridSecretKey64: serverSecretKey64,
        keyId: serverBundle.keyId,
        domainCtx: pqcDomainManifestV2,
        sequenceNumber: 1050,
        rawPayload: utf8.encode('{"manifest_id":"seq-1050"}'),
        issuedAtUtc: fixedNowUtc.subtract(const Duration(minutes: 1)),
        expiresAtUtc: fixedNowUtc.add(const Duration(days: 7)),
      );

      verifyEnvelopeV2(
        env,
        serverBundle,
        PqcVerifyOptions(
          expectedDomainCtx: pqcDomainManifestV2,
          minCryptoProfile: pqcProfileHybridV2,
          nowUtc: fixedNowUtc,
          sequenceStore: store1,
        ),
      );

      // Simulate reboot with a brand-new PqcSequenceStore reading the persisted file
      final store2 = PqcSequenceStore(backingFile: seqFile);
      expect(store2.lastAcceptedFor(serverBundle.keyId, pqcDomainManifestV2), 1050);

      expect(
        () => verifyEnvelopeV2(
          env,
          serverBundle,
          PqcVerifyOptions(
            expectedDomainCtx: pqcDomainManifestV2,
            minCryptoProfile: pqcProfileHybridV2,
            nowUtc: fixedNowUtc,
            sequenceStore: store2,
          ),
        ),
        throwsA(isA<PqcVerifyException>()
            .having((e) => e.code, 'code', 'replay_rejected')),
      );

      final envNext = signEnvelopeV2(
        hybridSecretKey64: serverSecretKey64,
        keyId: serverBundle.keyId,
        domainCtx: pqcDomainManifestV2,
        sequenceNumber: 1051,
        rawPayload: utf8.encode('{"manifest_id":"seq-1051"}'),
        issuedAtUtc: fixedNowUtc.subtract(const Duration(minutes: 1)),
        expiresAtUtc: fixedNowUtc.add(const Duration(days: 7)),
      );
      verifyEnvelopeV2(
        envNext,
        serverBundle,
        PqcVerifyOptions(
          expectedDomainCtx: pqcDomainManifestV2,
          minCryptoProfile: pqcProfileHybridV2,
          nowUtc: fixedNowUtc,
          sequenceStore: store2,
        ),
      );
      expect(store2.lastAcceptedFor(serverBundle.keyId, pqcDomainManifestV2), 1051);
    } finally {
      tmpDir.deleteSync(recursive: true);
    }
  });

  test('SignageCrypto hybrid manifest anti-downgrade and key rotation cert flow', () async {
    final sEdBytes = decodeBase64UrlStrict(serverBundle.ed25519PubB64u);

    // 1. Legacy v1 envelope rejected when minCryptoProfile = hybrid-ed25519-mldsa65-v2
    final v1Only = SignedManifestEnvelope(
      manifestBytesB64: base64Encode(utf8.encode('{"version":1}')),
      signatureB64: base64Encode(List<int>.filled(64, 0)),
      serverPublicKeyB64: base64Encode(sEdBytes),
    );
    await expectLater(
      () => SignageCrypto.verifySignedManifest(
        v1Only,
        sEdBytes,
        pinnedServerPubMldsa65B64u: serverBundle.mldsa65PubB64u,
        pinnedServerKeyId: serverBundle.keyId,
        minCryptoProfile: pqcProfileHybridV2,
      ),
      throwsA(isA<ManifestVerificationException>()),
    );

    // 2. Generate rotated server keypair and sign key_rotation_cert with old key
    final newKp = PqcFfiBindings.instance.keygen();
    const newKeyId = 'srv_key_2027_01';
    final newBundle = PublicBundleV2(
      keyId: newKeyId,
      ed25519PubB64u: encodeBase64UrlNoPad(newKp.ed25519PublicKey),
      mldsa65PubB64u: encodeBase64UrlNoPad(newKp.mldsa65PublicKey),
    );
    final rotCert = signEnvelopeV2(
      hybridSecretKey64: serverSecretKey64,
      keyId: serverBundle.keyId,
      domainCtx: pqcDomainKeyRotationV2,
      sequenceNumber: 1,
      rawPayload: utf8.encode(jsonEncode({
        'old_key_id': serverBundle.keyId,
        'new_key_id': newKeyId,
        'new_ed25519_pub_b64u': newBundle.ed25519PubB64u,
        'new_mldsa65_pub_b64u': newBundle.mldsa65PubB64u,
        'effective_at_utc': fixedNowUtc.toIso8601String(),
        'grace_period_end_utc': fixedNowUtc.add(const Duration(days: 7)).toIso8601String(),
      })),
      issuedAtUtc: fixedNowUtc.subtract(const Duration(minutes: 1)),
      expiresAtUtc: fixedNowUtc.add(const Duration(days: 7)),
    );

    final manifestObj = {
      'version': 1,
      'manifest_id': 'man-rotated-1',
      'workspace_id': 'ws_1',
      'device_id': 'dev_1',
      'issued_at_utc': fixedNowUtc.toIso8601String(),
      'template': {'id': 'tpl_1', 'name': 'Default', 'width': 1920, 'height': 1080, 'zones': []},
      'playlists': [],
      'assets': [],
    };
    final manifestBytes = utf8.encode(jsonEncode(manifestObj));
    final envV2 = signEnvelopeV2(
      hybridSecretKey64: newKp.secretKey,
      keyId: newKeyId,
      domainCtx: pqcDomainManifestV2,
      sequenceNumber: 1,
      rawPayload: manifestBytes,
      issuedAtUtc: fixedNowUtc.subtract(const Duration(minutes: 1)),
      expiresAtUtc: fixedNowUtc.add(const Duration(days: 7)),
    );

    final signedEnvelope = SignedManifestEnvelope(
      manifestBytesB64: base64Encode(manifestBytes),
      signatureB64: base64Encode(List<int>.filled(64, 0)),
      serverPublicKeyB64: base64Encode(newKp.ed25519PublicKey),
      envelopeV2: envV2.toJson(),
      keyRotationCert: rotCert.toJson(),
    );

    final verifiedManifest = await SignageCrypto.verifySignedManifest(
      signedEnvelope,
      sEdBytes,
      pinnedServerPubMldsa65B64u: serverBundle.mldsa65PubB64u,
      pinnedServerKeyId: serverBundle.keyId,
      minCryptoProfile: pqcProfileHybridV2,
      nowUtc: fixedNowUtc,
    );
    expect(verifiedManifest.manifestId, 'man-rotated-1');
  });

  test('PrePlaybackGate enforces SHA-384 integrity alongside hybrid manifest signature', () async {
    final now = DateTime.now().toUtc();
    final tmpDir = Directory.systemTemp.createTempSync('ws_pqc_gate_');
    try {
      final cache = OfflineCache(tmpDir);
      await cache.init();
      final content = utf8.encode('pqc-verified-media-blob-content');
      final sha256 = SignageCrypto.sha256Hex(content);
      final sha384 = SignageCrypto.sha384Hex(content);
      await cache.storeVerifiedBytes(sha256, content);

      final asset = AssetSpec(
        id: 'asset_pqc_1',
        filename: 'promo.bin',
        mimeType: 'application/octet-stream',
        sizeBytes: content.length,
        durationMs: 5000,
        sha256Hash: sha256,
        sha384Hash: sha384,
        hashAlg: 'sha384',
        downloadPath: '/api/v1/device/blobs/$sha256',
      );
      final manifestBytes = utf8.encode(jsonEncode({
        'version': 1,
        'manifest_id': 'man-gate-1',
        'workspace_id': 'ws_1',
        'device_id': 'dev_1',
        'issued_at_utc': now.toIso8601String(),
        'template': {'id': 'tpl_1', 'name': 'Default', 'width': 1920, 'height': 1080, 'zones': []},
        'playlists': [],
        'assets': [asset.toJson()],
      }));
      final envV2 = signEnvelopeV2(
        hybridSecretKey64: serverSecretKey64,
        keyId: serverBundle.keyId,
        domainCtx: pqcDomainManifestV2,
        sequenceNumber: 1,
        rawPayload: manifestBytes,
        issuedAtUtc: now.subtract(const Duration(minutes: 1)),
        expiresAtUtc: now.add(const Duration(days: 7)),
      );
      final sEdBytes = decodeBase64UrlStrict(serverBundle.ed25519PubB64u);
      final signedEnv = SignedManifestEnvelope(
        manifestBytesB64: base64Encode(manifestBytes),
        signatureB64: base64Encode(List<int>.filled(64, 0)),
        serverPublicKeyB64: base64Encode(sEdBytes),
        envelopeV2: envV2.toJson(),
      );

      final tampers = <TamperEvent>[];
      final gate = PrePlaybackGate(
        cache: cache,
        onTamperDetected: (ev) async => tampers.add(ev),
      );

      final verifiedFile = await gate.verifyAndPrepare(
        envelope: signedEnv,
        pinnedServerPubKey: sEdBytes,
        pinnedServerPubMldsa65B64u: serverBundle.mldsa65PubB64u,
        pinnedServerKeyId: serverBundle.keyId,
        minCryptoProfile: pqcProfileHybridV2,
        asset: asset,
      );
      expect(await verifiedFile.exists(), isTrue);
      expect(tampers, isEmpty);

      final item = PlaylistItemSpec(
        id: 'hybrid-prefetch',
        mediaId: asset.id,
        type: 'video',
        durationMs: 5000,
        order: 0,
      );
      final trust = PlaybackManifestTrust(
        ed25519PublicKey: sEdBytes,
        mldsa65PublicKey: serverBundle.mldsa65PubB64u,
        keyId: serverBundle.keyId,
        minCryptoProfile: pqcProfileHybridV2,
      );
      expect(await resolvePrebufferMediaTarget(
        nextItem: item,
        assetsById: {asset.id: asset},
        gate: gate,
        signedEnvelope: signedEnv,
        pinnedServerPubKey: sEdBytes,
        manifestTrust: trust,
      ), verifiedFile.path);
      expect(await resolvePrebufferMediaTarget(
        nextItem: item,
        assetsById: {asset.id: asset},
        gate: gate,
        signedEnvelope: signedEnv,
        pinnedServerPubKey: sEdBytes,
        manifestTrust: PlaybackManifestTrust(
          ed25519PublicKey: sEdBytes,
          minCryptoProfile: pqcProfileHybridV2,
        ),
      ), isNull);

      // Same valid SHA-256 on disk, mismatched SHA-384 expectation -> blocked & quarantined
      final wrongSha384Asset = AssetSpec(
        id: 'asset_pqc_1',
        filename: 'promo.bin',
        mimeType: 'application/octet-stream',
        sizeBytes: content.length,
        durationMs: 5000,
        sha256Hash: sha256,
        sha384Hash: '0' * 96,
        hashAlg: 'sha384',
        downloadPath: '/api/v1/device/blobs/$sha256',
      );
      await expectLater(
        () => gate.verifyAndPrepare(
          envelope: signedEnv,
          pinnedServerPubKey: sEdBytes,
          pinnedServerPubMldsa65B64u: serverBundle.mldsa65PubB64u,
          pinnedServerKeyId: serverBundle.keyId,
          minCryptoProfile: pqcProfileHybridV2,
          asset: wrongSha384Asset,
        ),
        throwsA(isA<TamperDetectedException>()),
      );
      expect(tampers.length, 1);
    } finally {
      tmpDir.deleteSync(recursive: true);
    }
  });
}
