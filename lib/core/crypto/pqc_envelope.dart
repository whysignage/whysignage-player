import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as stdcrypto;

import 'pqc_ffi.dart';

const int pqcEnvelopeVersionV2 = 2;
const int pqcDefaultMaxEnvelopeBytes = 512 * 1024;
const Duration pqcMaxClockSkew = Duration(minutes: 5);

const String pqcProfileEd25519V1 = 'ed25519-v1';
const String pqcProfileHybridV2 = 'hybrid-ed25519-mldsa65-v2';

const String pqcDomainManifestV2 = 'whysignage-manifest-v2';
const String pqcDomainPairingV2 = 'whysignage-pairing-v2';
const String pqcDomainPluginV2 = 'whysignage-plugin-v2';
const String pqcDomainOtaV2 = 'whysignage-ota-v2';
const String pqcDomainKeyRotationV2 = 'whysignage-key-rotation-v2';

const Set<String> pqcAllowedDomainCtx = {
  pqcDomainManifestV2,
  pqcDomainPairingV2,
  pqcDomainPluginV2,
  pqcDomainOtaV2,
  pqcDomainKeyRotationV2,
};

const String _crockfordAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
final RegExp _strictBase64UrlRe = RegExp(r'^[A-Za-z0-9_-]+$');
final RegExp _headerDisallowedRe = RegExp(r'[|\s]');

int cryptoProfileRank(String profile) {
  switch (profile) {
    case pqcProfileEd25519V1:
      return 1;
    case pqcProfileHybridV2:
      return 2;
    default:
      return 0;
  }
}

class PqcVerifyException implements Exception {
  final String code;
  final String message;

  const PqcVerifyException(this.code, this.message);

  @override
  String toString() => 'PqcVerifyException($code): $message';
}

String encodeBase64UrlNoPad(List<int> bytes) {
  return base64Url.encode(bytes).replaceAll('=', '');
}

Uint8List decodeBase64UrlStrict(String input) {
  if (input.isEmpty) {
    throw const PqcVerifyException('malformed_b64u', 'Empty base64url string');
  }
  if (!_strictBase64UrlRe.hasMatch(input)) {
    throw const PqcVerifyException(
      'malformed_b64u',
      'Non-canonical base64url characters or whitespace present',
    );
  }
  final mod = input.length % 4;
  if (mod == 1) {
    throw const PqcVerifyException('malformed_b64u', 'Invalid base64url length');
  }
  final padded = mod == 0 ? input : input + ('=' * (4 - mod));
  late final Uint8List decoded;
  try {
    decoded = Uint8List.fromList(base64Url.decode(padded));
  } on FormatException catch (e) {
    throw PqcVerifyException('malformed_b64u', 'Malformed base64url: ${e.message}');
  }
  if (encodeBase64UrlNoPad(decoded) != input) {
    throw const PqcVerifyException(
      'malformed_b64u',
      'Non-canonical unpadded base64url encoding',
    );
  }
  return decoded;
}

String sha384HexLower(List<int> bytes) {
  return stdcrypto.sha384.convert(bytes).toString().toLowerCase();
}

class PublicBundleV2 {
  final String keyId;
  final String ed25519PubB64u;
  final String mldsa65PubB64u;

  const PublicBundleV2({
    required this.keyId,
    required this.ed25519PubB64u,
    required this.mldsa65PubB64u,
  });

  factory PublicBundleV2.fromJson(Map<String, dynamic> json) {
    return PublicBundleV2(
      keyId: json['key_id'] as String? ?? '',
      ed25519PubB64u: json['ed25519_pub_b64u'] as String? ?? '',
      mldsa65PubB64u: json['mldsa65_pub_b64u'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'key_id': keyId,
        'ed25519_pub_b64u': ed25519PubB64u,
        'mldsa65_pub_b64u': mldsa65PubB64u,
      };

  Uint8List decodeCombinedPublicKey() {
    final edPk = decodeBase64UrlStrict(ed25519PubB64u);
    if (edPk.length != wsEd25519PkLen) {
      throw PqcVerifyException(
        'invalid_pk',
        'Invalid Ed25519 public key length: ${edPk.length}',
      );
    }
    final mlPk = decodeBase64UrlStrict(mldsa65PubB64u);
    if (mlPk.length != wsMldsa65PkLen) {
      throw PqcVerifyException(
        'invalid_pk',
        'Invalid ML-DSA-65 public key length: ${mlPk.length}',
      );
    }
    final combined = Uint8List(wsHybridPkLen);
    combined.setRange(0, wsEd25519PkLen, edPk);
    combined.setRange(wsEd25519PkLen, wsHybridPkLen, mlPk);
    return combined;
  }
}

class SignaturesV2 {
  final String ed25519B64u;
  final String mldsa65B64u;

  const SignaturesV2({
    required this.ed25519B64u,
    required this.mldsa65B64u,
  });

  factory SignaturesV2.fromJson(Map<String, dynamic> json) {
    return SignaturesV2(
      ed25519B64u: json['ed25519_b64u'] as String? ?? '',
      mldsa65B64u: json['mldsa65_b64u'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'ed25519_b64u': ed25519B64u,
        'mldsa65_b64u': mldsa65B64u,
      };
}

class SignedEnvelopeV2 {
  final int version;
  final String cryptoProfile;
  final String domainCtx;
  final String keyId;
  final int sequenceNumber;
  final String issuedAtUtc;
  final String expiresAtUtc;
  final String payloadB64u;
  final SignaturesV2 signatures;

  const SignedEnvelopeV2({
    required this.version,
    required this.cryptoProfile,
    required this.domainCtx,
    required this.keyId,
    required this.sequenceNumber,
    required this.issuedAtUtc,
    required this.expiresAtUtc,
    required this.payloadB64u,
    required this.signatures,
  });

  factory SignedEnvelopeV2.fromJson(Map<String, dynamic> json) {
    final sigRaw = json['signatures'];
    return SignedEnvelopeV2(
      version: (json['version'] as num?)?.toInt() ?? 0,
      cryptoProfile: json['crypto_profile'] as String? ?? '',
      domainCtx: json['domain_ctx'] as String? ?? '',
      keyId: json['key_id'] as String? ?? '',
      sequenceNumber: (json['sequence_number'] as num?)?.toInt() ?? 0,
      issuedAtUtc: json['issued_at_utc'] as String? ?? '',
      expiresAtUtc: json['expires_at_utc'] as String? ?? '',
      payloadB64u: json['payload_b64u'] as String? ?? '',
      signatures: sigRaw is Map<String, dynamic>
          ? SignaturesV2.fromJson(sigRaw)
          : const SignaturesV2(ed25519B64u: '', mldsa65B64u: ''),
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'crypto_profile': cryptoProfile,
        'domain_ctx': domainCtx,
        'key_id': keyId,
        'sequence_number': sequenceNumber,
        'issued_at_utc': issuedAtUtc,
        'expires_at_utc': expiresAtUtc,
        'payload_b64u': payloadB64u,
        'signatures': signatures.toJson(),
      };
}

/// Atomic persistent monotonic `sequence_number` tracker keyed by `$keyId:$domainCtx`.
class PqcSequenceStore {
  final File? backingFile;
  final Map<String, int> _lastAccepted = {};

  PqcSequenceStore({this.backingFile}) {
    _loadFromDisk();
  }

  void _loadFromDisk() {
    final f = backingFile;
    if (f == null || !f.existsSync()) return;
    try {
      final raw = f.readAsStringSync();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        for (final entry in decoded.entries) {
          final v = entry.value;
          if (v is num) {
            _lastAccepted[entry.key] = v.toInt();
          }
        }
      }
    } catch (_) {
      // Preserve in-memory empty state if file cannot be parsed
    }
  }

  String _scopeKey(String keyId, String domainCtx) => '$keyId:$domainCtx';

  int lastAcceptedFor(String keyId, String domainCtx) =>
      _lastAccepted[_scopeKey(keyId, domainCtx)] ?? 0;

  void seedForTest(String keyId, String domainCtx, int seq) {
    _lastAccepted[_scopeKey(keyId, domainCtx)] = seq;
  }

  void commit(String keyId, String domainCtx, int seq) {
    final scope = _scopeKey(keyId, domainCtx);
    final prev = _lastAccepted[scope] ?? 0;
    if (seq <= prev) return;
    _lastAccepted[scope] = seq;
    final f = backingFile;
    if (f == null) return;
    f.parent.createSync(recursive: true);
    final tmp = File('${f.path}.tmp.$pid');
    tmp.writeAsStringSync(jsonEncode(_lastAccepted), flush: true);
    tmp.renameSync(f.path);
  }
}

class PqcVerifyOptions {
  final String expectedDomainCtx;
  final String minCryptoProfile;
  final int maxEnvelopeBytes;
  final DateTime? nowUtc;
  final int? lastAcceptedSeq;
  final bool skipReplayCheck;
  final PqcSequenceStore? sequenceStore;

  const PqcVerifyOptions({
    required this.expectedDomainCtx,
    this.minCryptoProfile = pqcProfileHybridV2,
    this.maxEnvelopeBytes = pqcDefaultMaxEnvelopeBytes,
    this.nowUtc,
    this.lastAcceptedSeq,
    this.skipReplayCheck = false,
    this.sequenceStore,
  });
}

class KeyRotationPayload {
  final String oldKeyId;
  final String newKeyId;
  final String newEd25519PubB64u;
  final String newMldsa65PubB64u;
  final String effectiveAtUtc;
  final String gracePeriodEndUtc;

  const KeyRotationPayload({
    required this.oldKeyId,
    required this.newKeyId,
    required this.newEd25519PubB64u,
    required this.newMldsa65PubB64u,
    required this.effectiveAtUtc,
    required this.gracePeriodEndUtc,
  });

  factory KeyRotationPayload.fromJson(Map<String, dynamic> json) {
    return KeyRotationPayload(
      oldKeyId: json['old_key_id'] as String? ?? '',
      newKeyId: json['new_key_id'] as String? ?? '',
      newEd25519PubB64u: json['new_ed25519_pub_b64u'] as String? ?? '',
      newMldsa65PubB64u: json['new_mldsa65_pub_b64u'] as String? ?? '',
      effectiveAtUtc: json['effective_at_utc'] as String? ?? '',
      gracePeriodEndUtc: json['grace_period_end_utc'] as String? ?? '',
    );
  }

  PublicBundleV2 toNewPublicBundle() => PublicBundleV2(
        keyId: newKeyId,
        ed25519PubB64u: newEd25519PubB64u,
        mldsa65PubB64u: newMldsa65PubB64u,
      );
}

String buildSigningInputV2({
  required String cryptoProfile,
  required String domainCtx,
  required String keyId,
  required int sequenceNumber,
  required String issuedAtUtc,
  required String expiresAtUtc,
  required List<int> rawPayload,
}) {
  final hashHex = sha384HexLower(rawPayload);
  return 'v2|$cryptoProfile|$domainCtx|$keyId|$sequenceNumber|$issuedAtUtc|$expiresAtUtc|$hashHex';
}

Uint8List parseAndVerifyEnvelopeV2Json(
  String rawEnvelopeJson,
  PublicBundleV2 pinnedBundle,
  PqcVerifyOptions opts,
) {
  final byteLen = utf8.encode(rawEnvelopeJson).length;
  final limit =
      opts.maxEnvelopeBytes > 0 ? opts.maxEnvelopeBytes : pqcDefaultMaxEnvelopeBytes;
  if (byteLen > limit) {
    throw PqcVerifyException(
      'envelope_too_large',
      'Envelope size $byteLen exceeds maximum $limit bytes',
    );
  }
  final decoded = jsonDecode(rawEnvelopeJson);
  if (decoded is! Map<String, dynamic>) {
    throw const PqcVerifyException('invalid_json', 'Envelope must be a JSON object');
  }
  return verifyEnvelopeV2(SignedEnvelopeV2.fromJson(decoded), pinnedBundle, opts);
}

/// Strictly verifies a SignedEnvelopeV2 in canonical 6-step order using BOTH
/// Ed25519 AND ML-DSA-65 via `PqcFfiBindings`.
Uint8List verifyEnvelopeV2(
  SignedEnvelopeV2 env,
  PublicBundleV2 pinnedBundle,
  PqcVerifyOptions opts, {
  PqcFfiBindings? ffi,
}) {
  // Step 1-2: Structural & policy checks before cryptographic work
  if (env.version != pqcEnvelopeVersionV2) {
    throw PqcVerifyException('bad_version', 'Unsupported version ${env.version}');
  }
  for (final field in [
    env.cryptoProfile,
    env.domainCtx,
    env.keyId,
    env.issuedAtUtc,
    env.expiresAtUtc,
  ]) {
    if (field.isEmpty || _headerDisallowedRe.hasMatch(field)) {
      throw const PqcVerifyException(
        'malformed_header',
        'Envelope header field empty or contains delimiter/whitespace',
      );
    }
  }
  if (!pqcAllowedDomainCtx.contains(env.domainCtx)) {
    throw PqcVerifyException('unknown_domain', 'Unsupported domain_ctx: ${env.domainCtx}');
  }
  if (opts.expectedDomainCtx.isNotEmpty && env.domainCtx != opts.expectedDomainCtx) {
    throw PqcVerifyException(
      'domain_mismatch',
      'Expected domain_ctx=${opts.expectedDomainCtx}, got ${env.domainCtx}',
    );
  }

  final minProfile = opts.minCryptoProfile.isEmpty ? pqcProfileHybridV2 : opts.minCryptoProfile;
  if (cryptoProfileRank(env.cryptoProfile) == 0) {
    throw PqcVerifyException('unknown_profile', 'Unknown crypto_profile: ${env.cryptoProfile}');
  }
  if (cryptoProfileRank(env.cryptoProfile) < cryptoProfileRank(minProfile)) {
    throw PqcVerifyException(
      'downgrade_rejected',
      'Crypto profile ${env.cryptoProfile} rejected below minimum $minProfile',
    );
  }
  if (env.cryptoProfile != pqcProfileHybridV2) {
    throw PqcVerifyException(
      'unsupported_v2_profile',
      'SignedEnvelopeV2 requires $pqcProfileHybridV2',
    );
  }
  if (pinnedBundle.keyId.isNotEmpty && env.keyId != pinnedBundle.keyId) {
    throw PqcVerifyException(
      'key_id_mismatch',
      'Envelope key_id=${env.keyId} does not match pinned=${pinnedBundle.keyId}',
    );
  }

  // Time window check
  late final DateTime issuedAt;
  late final DateTime expiresAt;
  try {
    issuedAt = DateTime.parse(env.issuedAtUtc).toUtc();
    expiresAt = DateTime.parse(env.expiresAtUtc).toUtc();
  } on FormatException catch (e) {
    throw PqcVerifyException('bad_timestamp', 'Invalid timestamp: ${e.message}');
  }
  final now = (opts.nowUtc ?? DateTime.now()).toUtc();
  if (issuedAt.isAfter(now.add(pqcMaxClockSkew))) {
    throw const PqcVerifyException('not_yet_valid', 'Envelope issued_at_utc is in the future');
  }
  if (now.isAfter(expiresAt)) {
    throw const PqcVerifyException('expired', 'Envelope has expired');
  }

  // Anti-replay check (pre-crypto gate)
  if (!opts.skipReplayCheck) {
    if (env.sequenceNumber <= 0) {
      throw const PqcVerifyException('replay_rejected', 'sequence_number must be > 0');
    }
    final storeLast = opts.sequenceStore?.lastAcceptedFor(env.keyId, env.domainCtx) ?? 0;
    final optLast = opts.lastAcceptedSeq ?? 0;
    final highWater = storeLast > optLast ? storeLast : optLast;
    if (env.sequenceNumber <= highWater) {
      throw PqcVerifyException(
        'replay_rejected',
        'sequence_number ${env.sequenceNumber} <= last accepted $highWater',
      );
    }
  }

  // Strict base64url decode & exact byte-length assertions
  final rawPayload = decodeBase64UrlStrict(env.payloadB64u);
  final edSig = decodeBase64UrlStrict(env.signatures.ed25519B64u);
  if (edSig.length != wsEd25519SigLen) {
    throw PqcVerifyException(
      'bad_sig_len',
      'Ed25519 signature must be $wsEd25519SigLen bytes, got ${edSig.length}',
    );
  }
  final mlSig = decodeBase64UrlStrict(env.signatures.mldsa65B64u);
  if (mlSig.length != wsMldsa65SigLen) {
    throw PqcVerifyException(
      'bad_sig_len',
      'ML-DSA-65 signature must be $wsMldsa65SigLen bytes, got ${mlSig.length}',
    );
  }
  final combinedPk = pinnedBundle.decodeCombinedPublicKey();
  final combinedSig = Uint8List(wsHybridSigLen);
  combinedSig.setRange(0, wsEd25519SigLen, edSig);
  combinedSig.setRange(wsEd25519SigLen, wsHybridSigLen, mlSig);

  // Step 3: Canonical SHA-384 signing_input
  final signingInput = buildSigningInputV2(
    cryptoProfile: env.cryptoProfile,
    domainCtx: env.domainCtx,
    keyId: env.keyId,
    sequenceNumber: env.sequenceNumber,
    issuedAtUtc: env.issuedAtUtc,
    expiresAtUtc: env.expiresAtUtc,
    rawPayload: rawPayload,
  );

  // Step 4: Hybrid verification (Ed25519 AND ML-DSA-65)
  final bindings = ffi ?? PqcFfiBindings.instance;
  final ok = bindings.verifyHybrid(
    publicKey1984: combinedPk,
    domainCtx: utf8.encode(env.domainCtx),
    message: utf8.encode(signingInput),
    signature3373: combinedSig,
  );
  if (!ok) {
    throw const PqcVerifyException(
      'signature_invalid',
      'Hybrid Ed25519 + ML-DSA-65 signature verification failed',
    );
  }

  // Step 5: Commit monotonic sequence number after successful verification
  if (!opts.skipReplayCheck) {
    opts.sequenceStore?.commit(env.keyId, env.domainCtx, env.sequenceNumber);
  }

  // Step 6: Return verified raw payload bytes
  return rawPayload;
}

SignedEnvelopeV2 signEnvelopeV2({
  required List<int> hybridSecretKey64,
  required String keyId,
  required String domainCtx,
  required int sequenceNumber,
  required List<int> rawPayload,
  DateTime? issuedAtUtc,
  DateTime? expiresAtUtc,
  PqcFfiBindings? ffi,
}) {
  if (!pqcAllowedDomainCtx.contains(domainCtx)) {
    throw PqcVerifyException('unknown_domain', 'Unsupported domain_ctx: $domainCtx');
  }
  final issued = (issuedAtUtc ?? DateTime.now()).toUtc();
  final expires = (expiresAtUtc ?? issued.add(const Duration(days: 7))).toUtc();
  final issuedStr = _formatRfc3339SecondsUtc(issued);
  final expiresStr = _formatRfc3339SecondsUtc(expires);

  final signingInput = buildSigningInputV2(
    cryptoProfile: pqcProfileHybridV2,
    domainCtx: domainCtx,
    keyId: keyId,
    sequenceNumber: sequenceNumber,
    issuedAtUtc: issuedStr,
    expiresAtUtc: expiresStr,
    rawPayload: rawPayload,
  );

  final bindings = ffi ?? PqcFfiBindings.instance;
  final combinedSig = bindings.signHybrid(
    secretKey64: hybridSecretKey64,
    domainCtx: utf8.encode(domainCtx),
    message: utf8.encode(signingInput),
  );
  return SignedEnvelopeV2(
    version: pqcEnvelopeVersionV2,
    cryptoProfile: pqcProfileHybridV2,
    domainCtx: domainCtx,
    keyId: keyId,
    sequenceNumber: sequenceNumber,
    issuedAtUtc: issuedStr,
    expiresAtUtc: expiresStr,
    payloadB64u: encodeBase64UrlNoPad(rawPayload),
    signatures: SignaturesV2(
      ed25519B64u: encodeBase64UrlNoPad(combinedSig.sublist(0, wsEd25519SigLen)),
      mldsa65B64u:
          encodeBase64UrlNoPad(combinedSig.sublist(wsEd25519SigLen, wsHybridSigLen)),
    ),
  );
}

String _formatRfc3339SecondsUtc(DateTime dt) {
  final u = dt.toUtc();
  String pad2(int n) => n.toString().padLeft(2, '0');
  final year = u.year.toString().padLeft(4, '0');
  return '$year-${pad2(u.month)}-${pad2(u.day)}T${pad2(u.hour)}:${pad2(u.minute)}:${pad2(u.second)}Z';
}

/// Compact Pairing QR v2 URI (<180 chars) using SHA-256 fingerprint over
/// `ed25519_pub(32) || mldsa65_pub(1952)`.
String buildCompactPairingQrV2({
  required String playerId,
  required List<int> playerEd25519Pub,
  required List<int> playerMldsa65Pub,
  required List<int> nonce,
}) {
  if (playerEd25519Pub.length != wsEd25519PkLen) {
    throw ArgumentError('playerEd25519Pub must be $wsEd25519PkLen bytes');
  }
  if (playerMldsa65Pub.length != wsMldsa65PkLen) {
    throw ArgumentError('playerMldsa65Pub must be $wsMldsa65PkLen bytes');
  }
  final combined = <int>[...playerEd25519Pub, ...playerMldsa65Pub];
  final fp = encodeBase64UrlNoPad(stdcrypto.sha256.convert(combined).bytes);
  final n = encodeBase64UrlNoPad(nonce);
  return 'whysignage://pair/v2?pid=$playerId&fp=$fp&n=$n&pqc=1';
}

/// 40-bit Crockford Base32 SAS v2 fingerprint formatted as `XXXX-XXXX`.
String computeSasV2({
  required List<int> serverEd25519Pub,
  required List<int> serverMldsa65Pub,
  required List<int> playerEd25519Pub,
  required List<int> playerMldsa65Pub,
  required List<int> nonce,
}) {
  final builder = BytesBuilder(copy: false)
    ..add(utf8.encode('whysignage-sas-v2|'))
    ..add(serverEd25519Pub)
    ..add(serverMldsa65Pub)
    ..add(playerEd25519Pub)
    ..add(playerMldsa65Pub)
    ..add(nonce);
  final digest = stdcrypto.sha256.convert(builder.toBytes()).bytes;
  // First 40 bits big-endian -> 8 Crockford Base32 characters
  var val = 0;
  for (var i = 0; i < 5; i++) {
    val = (val << 8) | (digest[i] & 0xFF);
  }
  final chars = List<String>.filled(8, '0');
  for (var i = 7; i >= 0; i--) {
    chars[i] = _crockfordAlphabet[val & 0x1F];
    val >>= 5;
  }
  return '${chars.sublist(0, 4).join()}-${chars.sublist(4, 8).join()}';
}

/// Verifies a key-rotation certificate (`whysignage-key-rotation-v2`) signed by
/// `currentPinned` and returns the new pinned `PublicBundleV2`.
KeyRotationPayload verifyKeyRotationCert(
  SignedEnvelopeV2 cert,
  PublicBundleV2 currentPinned, {
  DateTime? nowUtc,
  PqcFfiBindings? ffi,
}) {
  final raw = verifyEnvelopeV2(
    cert,
    currentPinned,
    PqcVerifyOptions(
      expectedDomainCtx: pqcDomainKeyRotationV2,
      minCryptoProfile: pqcProfileHybridV2,
      nowUtc: nowUtc,
      skipReplayCheck: true,
    ),
    ffi: ffi,
  );
  final decoded = jsonDecode(utf8.decode(raw));
  if (decoded is! Map<String, dynamic>) {
    throw const PqcVerifyException('invalid_rotation_cert', 'Payload must be JSON object');
  }
  final payload = KeyRotationPayload.fromJson(decoded);
  if (payload.oldKeyId != currentPinned.keyId) {
    throw PqcVerifyException(
      'rotation_old_key_mismatch',
      'Cert old_key_id=${payload.oldKeyId} != pinned=${currentPinned.keyId}',
    );
  }
  if (payload.newKeyId.isEmpty) {
    throw const PqcVerifyException('invalid_rotation_cert', 'Missing new_key_id');
  }
  // Ensure new public keys decode cleanly with exact FIPS 204 lengths
  payload.toNewPublicBundle().decodeCombinedPublicKey();
  return payload;
}
