import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as stdcrypto;
import 'package:cryptography/cryptography.dart';

import '../models/device_identity.dart';
import '../models/manifest.dart';
import 'pqc_envelope.dart';
import 'pqc_ffi.dart';

class ManifestVerificationException implements Exception {
  final String message;
  const ManifestVerificationException(this.message);

  @override
  String toString() => 'ManifestVerificationException: $message';
}

class SignageCrypto {
  static const String crockfordAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  static final Ed25519 _ed25519 = Ed25519();
  static final X25519 _x25519 = X25519();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final Chacha20 _chacha = Chacha20.poly1305Aead();
  static final Random _rng = Random.secure();

  static Future<DeviceIdentity> generateIdentity() async {
    final edKeyPair = await _ed25519.newKeyPair();
    final edSeed = await edKeyPair.extractPrivateKeyBytes();
    final edPub = await edKeyPair.extractPublicKey();

    final xKeyPair = await _x25519.newKeyPair();
    final xPriv = await xKeyPair.extractPrivateKeyBytes();
    final xPub = await xKeyPair.extractPublicKey();

    String? mldsaSeedB64u;
    String? mldsaPubB64u;
    var cryptoProfile = pqcProfileEd25519V1;
    final ffi = PqcFfiBindings.tryLoad();
    if (ffi != null) {
      final hybridKp = ffi.keygen();
      final combinedSeed = Uint8List(wsHybridSkLen)
        ..setRange(0, wsEd25519SeedLen, edSeed)
        ..setRange(wsEd25519SeedLen, wsHybridSkLen, hybridKp.mldsa65Seed);
      final derivedPk = ffi.keygenFromSeeds(combinedSeed);
      mldsaSeedB64u = encodeBase64UrlNoPad(hybridKp.mldsa65Seed);
      mldsaPubB64u = encodeBase64UrlNoPad(
        derivedPk.sublist(wsEd25519PkLen, wsHybridPkLen),
      );
      cryptoProfile = pqcProfileHybridV2;
    }

    return DeviceIdentity(
      ed25519SeedB64: base64Encode(edSeed),
      ed25519PublicB64: base64Encode(edPub.bytes),
      mldsa65SeedB64: mldsaSeedB64u,
      mldsa65PublicB64: mldsaPubB64u,
      x25519PrivateB64: base64Encode(xPriv),
      x25519PublicB64: base64Encode(xPub.bytes),
      cryptoProfile: cryptoProfile,
    );
  }

  static String generateVerificationCode() {
    final chars = List<String>.generate(
      8,
      (_) => crockfordAlphabet[_rng.nextInt(32)],
    );
    return '${chars.sublist(0, 4).join()}-${chars.sublist(4, 8).join()}';
  }

  static String normalizeVerificationCode(String code) {
    final upper = code.trim().toUpperCase();
    final sb = StringBuffer();
    for (final rune in upper.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '-' || ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
        continue;
      }
      if (ch == 'O') {
        sb.write('0');
      } else if (ch == 'I' || ch == 'L') {
        sb.write('1');
      } else {
        sb.write(ch);
      }
    }
    return sb.toString();
  }

  /// Byte-for-byte identical to Go pkg/crypto/keys.go ComputeCodeCommitment.
  static String computeCodeCommitment(String code, String devicePubEd25519B64) {
    final norm = normalizeVerificationCode(code);
    final input = utf8.encode('whysignage-pair-v1:$norm:${devicePubEd25519B64.trim()}');
    return stdcrypto.sha256.convert(input).toString();
  }

  /// Byte-for-byte identical to Go pkg/crypto/keys.go ComputeSAS.
  static String computeSasFingerprint(
    String serverPubEd25519B64,
    String devicePubEd25519B64,
  ) {
    final input = utf8.encode(
      'whysignage-sas-v1:${serverPubEd25519B64.trim()}:${devicePubEd25519B64.trim()}',
    );
    final digest = stdcrypto.sha256.convert(input).bytes;
    final out = List<String>.generate(
      8,
      (i) => crockfordAlphabet[digest[i] & 0x1F],
    );
    return '${out.sublist(0, 4).join()}-${out.sublist(4, 8).join()}';
  }

  static String sha256Hex(List<int> bytes) {
    return stdcrypto.sha256.convert(bytes).toString();
  }

  static Future<String> sha256File(File file) async {
    final digest = await stdcrypto.sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  static String sha384Hex(List<int> bytes) {
    return stdcrypto.sha384.convert(bytes).toString().toLowerCase();
  }

  static Future<String> sha384File(File file) async {
    final digest = await stdcrypto.sha384.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  static Future<String> signDeviceRequest({
    required String ed25519SeedB64,
    required String method,
    required String path,
    required int timestampSec,
    List<int> body = const [],
  }) async {
    final seed = base64Decode(ed25519SeedB64.trim());
    final kp = await _ed25519.newKeyPairFromSeed(seed);
    final canonical = '${method.trim().toUpperCase()}\n$path\n$timestampSec\n${sha256Hex(body)}';
    final sig = await _ed25519.sign(utf8.encode(canonical), keyPair: kp);
    return base64Encode(sig.bytes);
  }

  /// Verifies the Ed25519 (and when present/required, PQC v2 hybrid Ed25519 + ML-DSA-65)
  /// signature over the manifest envelope BEFORE decoding JSON.
  static Future<Manifest> verifySignedManifest(
    SignedManifestEnvelope envelope,
    List<int> pinnedServerPubKey, {
    String? pinnedServerPubMldsa65B64u,
    String? pinnedServerKeyId,
    String minCryptoProfile = pqcProfileEd25519V1,
    PqcSequenceStore? sequenceStore,
    bool skipReplayCheck = false,
    DateTime? nowUtc,
  }) async {
    if (pinnedServerPubKey.length != 32) {
      throw const ManifestVerificationException('Invalid pinned server public key length');
    }

    var effectiveBundle = PublicBundleV2(
      keyId: pinnedServerKeyId ?? '',
      ed25519PubB64u: encodeBase64UrlNoPad(pinnedServerPubKey),
      mldsa65PubB64u: pinnedServerPubMldsa65B64u ?? '',
    );

    if (envelope.keyRotationCert != null &&
        envelope.envelopeV2?['key_id'] != pinnedServerKeyId &&
        pinnedServerPubMldsa65B64u != null &&
        pinnedServerPubMldsa65B64u.isNotEmpty) {
      try {
        final cert = SignedEnvelopeV2.fromJson(envelope.keyRotationCert!);
        final rotPayload = verifyKeyRotationCert(
          cert,
          effectiveBundle,
          nowUtc: nowUtc,
        );
        effectiveBundle = rotPayload.toNewPublicBundle();
      } on PqcVerifyException catch (e) {
        throw ManifestVerificationException('Key rotation cert invalid: ${e.message}');
      }
    }

    if (envelope.envelopeV2 != null) {
      if (effectiveBundle.mldsa65PubB64u.isEmpty) {
        throw const ManifestVerificationException(
          'Missing pinned server ML-DSA-65 public key for PQC v2 verification',
        );
      }
      try {
        final envV2 = SignedEnvelopeV2.fromJson(envelope.envelopeV2!);
        final rawPayload = verifyEnvelopeV2(
          envV2,
          effectiveBundle,
          PqcVerifyOptions(
            expectedDomainCtx: pqcDomainManifestV2,
            minCryptoProfile: minCryptoProfile,
            nowUtc: nowUtc,
            skipReplayCheck: skipReplayCheck,
            sequenceStore: sequenceStore,
          ),
        );
        final decoded = jsonDecode(utf8.decode(rawPayload)) as Map<String, dynamic>;
        return Manifest.fromJson(decoded);
      } on PqcVerifyException catch (e) {
        throw ManifestVerificationException('PQC v2 manifest verification failed (${e.code}): ${e.message}');
      }
    }

    if (cryptoProfileRank(minCryptoProfile) >= cryptoProfileRank(pqcProfileHybridV2)) {
      throw const ManifestVerificationException(
        'Anti-downgrade policy rejects legacy ed25519-v1 manifest envelope',
      );
    }

    late Uint8List rawManifestBytes;
    late Uint8List sigBytes;
    try {
      rawManifestBytes = base64Decode(envelope.manifestBytesB64.trim());
      sigBytes = base64Decode(envelope.signatureB64.trim());
    } on FormatException catch (e) {
      throw ManifestVerificationException('Malformed base64 envelope: ${e.message}');
    }

    final pubKey = SimplePublicKey(pinnedServerPubKey, type: KeyPairType.ed25519);
    final ok = await _ed25519.verify(
      rawManifestBytes,
      signature: Signature(sigBytes, publicKey: pubKey),
    );
    if (!ok) {
      throw const ManifestVerificationException('Manifest Ed25519 signature verification failed');
    }

    final decoded = jsonDecode(utf8.decode(rawManifestBytes)) as Map<String, dynamic>;
    return Manifest.fromJson(decoded);
  }

  /// An authenticated signature binds a workspace key, not the receiver.
  /// This gate verifies the receiver before committing any sequence state.
  static Future<Manifest> verifyBoundDeviceManifest(
    SignedManifestEnvelope envelope,
    DeviceIdentity identity, {
    required PqcSequenceStore sequenceStore,
    required bool fromCache,
    DateTime? nowUtc,
  }) async {
    final pinned = identity.pinnedServerPubEd25519B64;
    final receiver = identity.deviceId;
    if (identity.pairingState != PairingState.approved ||
        receiver == null || receiver.isEmpty || pinned == null) {
      throw const ManifestVerificationException('Approved device identity required');
    }
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final manifest = await verifySignedManifest(
      envelope,
      base64Decode(pinned),
      pinnedServerPubMldsa65B64u: identity.pinnedServerPubMldsa65B64u,
      pinnedServerKeyId: identity.pinnedServerKeyId,
      minCryptoProfile: identity.minCryptoProfile,
      skipReplayCheck: true,
      nowUtc: now,
    );
    if (manifest.deviceId != receiver || manifest.workspaceId.trim().isEmpty) {
      throw const ManifestVerificationException('Manifest is addressed to another device');
    }
    final hybrid = envelope.envelopeV2;
    final envelopeV2 = hybrid == null ? null : SignedEnvelopeV2.fromJson(hybrid);
    final issued = DateTime.tryParse(envelopeV2?.issuedAtUtc ?? manifest.issuedAtUtc)?.toUtc();
    if (issued == null || issued.isAfter(now.add(const Duration(minutes: 5))) ||
        (envelopeV2 == null && now.difference(issued) > const Duration(hours: 24))) {
      throw const ManifestVerificationException('Manifest issue time outside validity window');
    }
    final scope = '${identity.serverId ?? identity.serverUrl ?? ""}:$receiver';
    final lastIssue = sequenceStore.lastAcceptedFor(scope, 'manifest-accepted-time');
    final issueEpoch = issued.microsecondsSinceEpoch;
    final keyScope = '$scope:${envelopeV2?.keyId ?? "legacy-ed25519"}';
    final sequence = envelopeV2?.sequenceNumber ?? issueEpoch;
    final lastSequence = sequenceStore.lastAcceptedFor(keyScope, pqcDomainManifestV2);
    final wrongSequence = fromCache ? sequence != lastSequence : sequence < lastSequence ||
        (envelopeV2 != null && sequence == lastSequence);
    if (sequence <= 0 || wrongSequence || issueEpoch < lastIssue ||
        (fromCache && issueEpoch != lastIssue)) {
      throw const ManifestVerificationException('Manifest is not the latest valid sequence');
    }
    if (!fromCache) {
      sequenceStore.commit(keyScope, pqcDomainManifestV2, sequence);
      sequenceStore.commit(scope, 'manifest-accepted-time', issueEpoch);
    }
    return manifest;
  }

  /// Signs a manifest for testing or local simulation.
  static Future<SignedManifestEnvelope> signManifestForTest(
    Manifest manifest,
    SimpleKeyPair serverEd25519KeyPair,
  ) async {
    final raw = utf8.encode(jsonEncode(manifest.toJson()));
    final sig = await _ed25519.sign(raw, keyPair: serverEd25519KeyPair);
    final pub = await serverEd25519KeyPair.extractPublicKey();
    return SignedManifestEnvelope(
      manifestBytesB64: base64Encode(raw),
      signatureB64: base64Encode(sig.bytes),
      serverPublicKeyB64: base64Encode(pub.bytes),
    );
  }

  /// Verifies the PQC v2 hybrid (Ed25519 AND ML-DSA-65 over `whysignage-ota-v2`) or legacy
  /// Ed25519 signature over the OTA envelope BEFORE decoding JSON.
  static Future<Map<String, dynamic>> verifySignedOtaEnvelope(
    Map<String, dynamic> envelope,
    List<int> pinnedServerPubKey, {
    String? pinnedServerPubMldsa65B64u,
    String? pinnedServerKeyId,
    String minCryptoProfile = pqcProfileEd25519V1,
    PqcSequenceStore? sequenceStore,
    bool skipReplayCheck = false,
    DateTime? nowUtc,
  }) async {
    if (pinnedServerPubKey.length != 32) {
      throw const ManifestVerificationException('Invalid pinned server public key length');
    }

    final pinnedMldsa = (pinnedServerPubMldsa65B64u ?? '').trim();
    var effectiveBundle = PublicBundleV2(
      keyId: (pinnedServerKeyId ?? '').trim(),
      ed25519PubB64u: encodeBase64UrlNoPad(pinnedServerPubKey),
      mldsa65PubB64u: pinnedMldsa,
    );

    final rawRotCert = envelope['key_rotation_cert'];
    if (rawRotCert is Map<String, dynamic> && pinnedMldsa.isNotEmpty) {
      try {
        final cert = SignedEnvelopeV2.fromJson(rawRotCert);
        final rotPayload = verifyKeyRotationCert(
          cert,
          effectiveBundle,
          nowUtc: nowUtc,
        );
        effectiveBundle = rotPayload.toNewPublicBundle();
      } on PqcVerifyException catch (e) {
        throw ManifestVerificationException('OTA key rotation cert invalid: ${e.message}');
      }
    }

    final effectiveMinProfile = pinnedMldsa.isNotEmpty
        ? pqcProfileHybridV2
        : (minCryptoProfile.isEmpty ? pqcProfileEd25519V1 : minCryptoProfile);

    final rawEnvV2 = envelope['envelope_v2'];
    if (rawEnvV2 is Map<String, dynamic>) {
      if (effectiveBundle.mldsa65PubB64u.isEmpty) {
        throw const ManifestVerificationException(
          'Missing pinned server ML-DSA-65 public key for PQC v2 OTA verification',
        );
      }
      try {
        final envV2 = SignedEnvelopeV2.fromJson(rawEnvV2);
        final rawPayload = verifyEnvelopeV2(
          envV2,
          effectiveBundle,
          PqcVerifyOptions(
            expectedDomainCtx: pqcDomainOtaV2,
            minCryptoProfile: effectiveMinProfile,
            nowUtc: nowUtc,
            skipReplayCheck: skipReplayCheck,
            sequenceStore: sequenceStore,
          ),
        );
        final decoded = jsonDecode(utf8.decode(rawPayload));
        if (decoded is! Map<String, dynamic>) {
          throw const ManifestVerificationException('Invalid OTA manifest payload type');
        }
        return decoded;
      } on PqcVerifyException catch (e) {
        throw ManifestVerificationException('PQC v2 OTA verification failed (${e.code}): ${e.message}');
      }
    }

    if (cryptoProfileRank(effectiveMinProfile) >= cryptoProfileRank(pqcProfileHybridV2)) {
      throw const ManifestVerificationException(
        'Anti-downgrade policy rejects legacy ed25519-v1 OTA envelope',
      );
    }

    final rawB64 = (envelope['manifest_bytes_b64'] as String? ?? '').trim();
    final sigB64 = (envelope['signature_b64'] as String? ?? '').trim();
    if (rawB64.isEmpty || sigB64.isEmpty) {
      throw const ManifestVerificationException('Missing OTA manifest or signature bytes');
    }
    late Uint8List rawManifestBytes;
    late Uint8List sigBytes;
    try {
      rawManifestBytes = base64Decode(rawB64);
      sigBytes = base64Decode(sigB64);
    } on FormatException catch (e) {
      throw ManifestVerificationException('Malformed OTA envelope: ${e.message}');
    }

    final pubKey = SimplePublicKey(pinnedServerPubKey, type: KeyPairType.ed25519);
    final ok = await _ed25519.verify(
      rawManifestBytes,
      signature: Signature(sigBytes, publicKey: pubKey),
    );
    if (!ok) {
      throw const ManifestVerificationException('OTA manifest Ed25519 signature verification failed');
    }

    final decoded = jsonDecode(utf8.decode(rawManifestBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const ManifestVerificationException('Invalid OTA manifest payload type');
    }
    return decoded;
  }

  /// Signs an OTA release manifest map for testing.
  static Future<Map<String, dynamic>> signOtaManifestForTest(
    Map<String, dynamic> manifest,
    SimpleKeyPair serverEd25519KeyPair,
  ) async {
    final raw = utf8.encode(jsonEncode(manifest));
    final sig = await _ed25519.sign(raw, keyPair: serverEd25519KeyPair);
    final pub = await serverEd25519KeyPair.extractPublicKey();
    return {
      'manifest_bytes_b64': base64Encode(raw),
      'signature_b64': base64Encode(sig.bytes),
      'server_public_key_b64': base64Encode(pub.bytes),
    };
  }

  static Future<SecretKey> deriveSessionKey({
    required String localX25519PrivateB64,
    required String remoteX25519PublicB64,
    required List<int> salt,
    required String info,
  }) async {
    final localBytes = base64Decode(localX25519PrivateB64.trim());
    final remoteBytes = base64Decode(remoteX25519PublicB64.trim());
    final localKp = await _x25519.newKeyPairFromSeed(localBytes);
    final remotePub = SimplePublicKey(remoteBytes, type: KeyPairType.x25519);
    final shared = await _x25519.sharedSecretKey(
      keyPair: localKp,
      remotePublicKey: remotePub,
    );
    return _hkdf.deriveKey(
      secretKey: shared,
      nonce: salt,
      info: utf8.encode(info),
    );
  }

  static Future<Uint8List> encryptEnvelope({
    required SecretKey key,
    required List<int> plaintext,
    List<int> aad = const [],
  }) async {
    final nonce = List<int>.generate(12, (_) => _rng.nextInt(256));
    final box = await _chacha.encrypt(
      plaintext,
      secretKey: key,
      nonce: nonce,
      aad: aad,
    );
    return Uint8List.fromList([...box.nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  static Future<Uint8List> decryptEnvelope({
    required SecretKey key,
    required List<int> sealed,
    List<int> aad = const [],
  }) async {
    if (sealed.length < 12 + 16) {
      throw const FormatException('Ciphertext too short');
    }
    final nonce = sealed.sublist(0, 12);
    final macStart = sealed.length - 16;
    final cipherText = sealed.sublist(12, macStart);
    final mac = Mac(sealed.sublist(macStart));
    final plain = await _chacha.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: mac),
      secretKey: key,
      aad: aad,
    );
    return Uint8List.fromList(plain);
  }

  /// Verifies raw bytes against an Ed25519 signature and raw 32-byte public key.
  static Future<bool> verifyEd25519Bytes({
    required List<int> messageBytes,
    required List<int> signatureBytes,
    required List<int> publicKeyBytes,
  }) async {
    if (signatureBytes.length != 64 || publicKeyBytes.length != 32) {
      return false;
    }
    try {
      final pub = SimplePublicKey(publicKeyBytes, type: KeyPairType.ed25519);
      return await _ed25519.verify(
        messageBytes,
        signature: Signature(signatureBytes, publicKey: pub),
      );
    } catch (_) {
      return false;
    }
  }
}
