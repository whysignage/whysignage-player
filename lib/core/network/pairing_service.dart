import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../config/player_version.dart';
import '../crypto/pqc_envelope.dart';
import '../crypto/pqc_ffi.dart';
import '../crypto/signage_crypto.dart';
import '../models/device_identity.dart';
import '../system/device_capabilities.dart';
import 'identity_vault.dart';
import 'lan_discovery.dart';
import 'server_connector.dart';

class PairingStartResult {
  final DeviceIdentity identity;
  final String confirmationCode;

  const PairingStartResult({
    required this.identity,
    required this.confirmationCode,
  });
}

/// Implements the 4-phase Zero-Trust Pairing protocol with persisted identity and pinned server public key.
class PairingService {
  static const String _identityStorageKey = 'whysignage_device_identity_v1';

  final String profileName;
  final LanServerDiscovery _lanDiscovery;
  final IdentityVault _vault;

  PairingService({
    this.profileName = '',
    LanServerDiscovery? lanDiscovery,
    IdentityVault vault = const PlatformIdentityVault(),
  }) : _lanDiscovery = lanDiscovery ?? const LanServerDiscovery(),
       _vault = vault;

  String get storageKey => profileName.trim().isEmpty
      ? _identityStorageKey
      : '${_identityStorageKey}_${profileName.trim()}';

  Future<DeviceIdentity> loadOrCreateIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    final protected = await _vault.read(storageKey);
    if (protected != null && protected.isNotEmpty) {
      if (prefs.containsKey(storageKey)) await prefs.remove(storageKey);
      return DeviceIdentity.fromJson(
        jsonDecode(protected) as Map<String, dynamic>,
      );
    }
    final legacy = prefs.getString(storageKey);
    if (legacy != null && legacy.isNotEmpty) {
      final identity = DeviceIdentity.fromJson(
        jsonDecode(legacy) as Map<String, dynamic>,
      );
      await saveIdentity(identity);
      return identity;
    }
    final created = await SignageCrypto.generateIdentity();
    await saveIdentity(created);
    return created;
  }

  Future<void> saveIdentity(DeviceIdentity identity) async {
    final serialized = jsonEncode(identity.toJson());
    await _vault.write(storageKey, serialized);
    if (await _vault.read(storageKey) != serialized) {
      throw StateError('Unable to verify protected identity storage');
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(storageKey) && !await prefs.remove(storageKey)) {
      throw StateError('Unable to remove legacy identity from preferences');
    }
  }

  Future<PairingStartResult> requestPairing({
    required DeviceIdentity identity,
    required String serverId,
    String? serverUrl,
    String? relayUrl,
    String? enrollmentToken,
    String resolution = '1920x1080',
    String deviceMode = 'signage',
  }) async {
    var resolvedServerUrl = serverUrl?.trim() ?? '';
    final cleanRelayUrl = relayUrl?.trim() ?? '';
    if (resolvedServerUrl.isEmpty) {
      final found = await _lanDiscovery.discoverByServerId(serverId);
      if (found != null && found.serverUrl.isNotEmpty) {
        resolvedServerUrl = found.serverUrl;
      }
    }
    if (resolvedServerUrl.isEmpty && cleanRelayUrl.isEmpty) {
      throw StateError(
        'Nessun server con ID "${serverId.trim()}" trovato sulla rete locale. '
        'Verifica che il server sia attivo sulla stessa rete o inserisci l\'URL diretto.',
      );
    }

    final code = SignageCrypto.generateVerificationCode();
    final commitment = SignageCrypto.computeCodeCommitment(
      code,
      identity.ed25519PublicB64,
    );

    String? pairingNonce;
    Map<String, dynamic>? popEnvelopeV2;
    if (identity.mldsa65PublicB64 != null &&
        identity.mldsa65PublicB64!.isNotEmpty &&
        identity.mldsa65SeedB64 != null &&
        identity.mldsa65SeedB64!.isNotEmpty &&
        PqcFfiBindings.isAvailable) {
      final rng = Random.secure();
      final nonceBytes = Uint8List.fromList(
        List<int>.generate(16, (_) => rng.nextInt(256)),
      );
      pairingNonce = encodeBase64UrlNoPad(nonceBytes);
      final edSeed = base64Decode(identity.ed25519SeedB64.trim());
      final mlSeed = decodeBase64UrlStrict(identity.mldsa65SeedB64!.trim());
      final sk64 = Uint8List(wsHybridSkLen)
        ..setRange(0, wsEd25519SeedLen, edSeed)
        ..setRange(wsEd25519SeedLen, wsHybridSkLen, mlSeed);
      final popPayload = utf8.encode(
        jsonEncode({
          'server_id': serverId.trim().toLowerCase(),
          'pairing_nonce': pairingNonce,
          'crypto_profile': pqcProfileHybridV2,
        }),
      );
      popEnvelopeV2 = signEnvelopeV2(
        hybridSecretKey64: sk64,
        keyId: 'player-pop',
        domainCtx: pqcDomainPairingV2,
        sequenceNumber: 1,
        rawPayload: popPayload,
      ).toJson();
    }

    final updated = identity.copyWith(
      serverId: serverId.trim().toLowerCase(),
      serverUrl: resolvedServerUrl.isNotEmpty ? resolvedServerUrl : null,
      relayUrl: cleanRelayUrl.isNotEmpty ? cleanRelayUrl : null,
      pairingNonce: pairingNonce,
      pairingState: PairingState.pendingApproval,
    );
    final caps = await DeviceCapabilitiesEnvelope.detect(
      pqcHybridV2: updated.mldsa65PublicB64 != null,
    );
    final connector = ServerConnector(identity: updated);
    try {
      final resp = await connector.send(
        method: 'POST',
        path: '/api/v1/pair/request',
        headers: {'Content-Type': 'application/json'},
        body: utf8.encode(
          jsonEncode({
            'server_id': updated.serverId,
            'device_pub_ed25519': updated.ed25519PublicB64,
            'device_pub_x25519': updated.x25519PublicB64,
            if (updated.mldsa65PublicB64 != null &&
                updated.mldsa65PublicB64!.isNotEmpty)
              'device_pub_mldsa65': updated.mldsa65PublicB64,
            'pairing_nonce': ?pairingNonce,
            'crypto_profile': updated.mldsa65PublicB64 != null
                ? pqcProfileHybridV2
                : pqcProfileEd25519V1,
            'capabilities': {
              'pqc_hybrid_v2': updated.mldsa65PublicB64 != null,
              'pqc_ffi_available': PqcFfiBindings.isAvailable,
            },
            'device_capabilities': caps.toJson(),
            'pop_envelope_v2': ?popEnvelopeV2,
            'code_commitment': commitment,
            'hostname': profileName.trim().isEmpty
                ? Platform.localHostname
                : '${Platform.localHostname} (${profileName.trim()})',
            'os_type': Platform.operatingSystem,
            'resolution': resolution,
            'app_version': kPlayerAppVersion,
            if (deviceMode.trim().isNotEmpty) 'device_mode': deviceMode.trim(),
            if (enrollmentToken != null && enrollmentToken.trim().isNotEmpty)
              'enrollment_token': enrollmentToken.trim(),
          }),
        ),
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw StateError(
          'Pairing request failed (${resp.statusCode}): ${resp.body}',
        );
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final persisted = updated.copyWith(
        deviceId: data['device_id'] as String?,
        pairingState: PairingState.pendingApproval,
      );
      await saveIdentity(persisted);
      return PairingStartResult(identity: persisted, confirmationCode: code);
    } finally {
      await connector.close();
    }
  }

  Future<DeviceIdentity> pollPairingStatus(DeviceIdentity identity) async {
    if (identity.deviceId == null) return identity;
    final connector = ServerConnector(identity: identity);
    try {
      final resp = await connector.send(
        method: 'GET',
        path: '/api/v1/pair/status/${identity.deviceId}',
        signAsDevice: true,
      );
      if (resp.statusCode != 200) return identity;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final status = data['status'] as String? ?? 'pending';
      if (status == 'approved') {
        final serverPub = data['server_public_key_b64'] as String? ?? '';
        final serverMldsa = data['server_pub_mldsa65_b64u'] as String?;
        final serverKeyId = data['server_key_id'] as String?;
        final respNonce =
            data['pairing_nonce'] as String? ?? identity.pairingNonce;
        final certRaw = data['pairing_cert_v2'];
        var sas = SignageCrypto.computeSasFingerprint(
          serverPub,
          identity.ed25519PublicB64,
        );
        var minProfile = identity.minCryptoProfile;
        if (serverMldsa != null &&
            serverMldsa.isNotEmpty &&
            certRaw is Map<String, dynamic> &&
            PqcFfiBindings.isAvailable) {
          final serverEdBytes = base64Decode(serverPub.trim());
          final bundle = PublicBundleV2(
            keyId: serverKeyId ?? '',
            ed25519PubB64u: encodeBase64UrlNoPad(serverEdBytes),
            mldsa65PubB64u: serverMldsa,
          );
          verifyEnvelopeV2(
            SignedEnvelopeV2.fromJson(certRaw),
            bundle,
            const PqcVerifyOptions(
              expectedDomainCtx: pqcDomainPairingV2,
              minCryptoProfile: pqcProfileHybridV2,
              skipReplayCheck: true,
            ),
          );
          if (identity.mldsa65PublicB64 != null &&
              identity.mldsa65PublicB64!.isNotEmpty &&
              respNonce != null &&
              respNonce.isNotEmpty) {
            final serverMlBytes = decodeBase64UrlStrict(serverMldsa);
            final devEdBytes = base64Decode(identity.ed25519PublicB64.trim());
            final devMlBytes = decodeBase64UrlStrict(
              identity.mldsa65PublicB64!,
            );
            final nonceBytes = decodeBase64UrlStrict(respNonce);
            sas = computeSasV2(
              serverEd25519Pub: serverEdBytes,
              serverMldsa65Pub: serverMlBytes,
              playerEd25519Pub: devEdBytes,
              playerMldsa65Pub: devMlBytes,
              nonce: nonceBytes,
            );
          }
          minProfile = pqcProfileHybridV2;
        }
        final approved = identity.copyWith(
          pairingState: PairingState.approved,
          pinnedServerPubEd25519B64: serverPub,
          pinnedServerKeyId: serverKeyId,
          pinnedServerPubMldsa65B64u: serverMldsa,
          minCryptoProfile: minProfile,
          sas: sas,
        );
        await saveIdentity(approved);
        return approved;
      }
      if (status == 'revoked') {
        final revoked = identity.copyWith(pairingState: PairingState.revoked);
        await saveIdentity(revoked);
        return revoked;
      }
      final pendingSas = (data['sas'] as String? ?? '').trim();
      if (pendingSas.isNotEmpty && pendingSas != identity.sas) {
        final updatedPending = identity.copyWith(sas: pendingSas);
        await saveIdentity(updatedPending);
        return updatedPending;
      }
      return identity;
    } finally {
      await connector.close();
    }
  }
}
