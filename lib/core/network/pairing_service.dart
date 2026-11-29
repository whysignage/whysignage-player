import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../crypto/signage_crypto.dart';
import '../models/device_identity.dart';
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

  PairingService({
    this.profileName = '',
    LanServerDiscovery? lanDiscovery,
  }) : _lanDiscovery = lanDiscovery ?? const LanServerDiscovery();

  String get storageKey =>
      profileName.trim().isEmpty ? _identityStorageKey : '${_identityStorageKey}_${profileName.trim()}';

  Future<DeviceIdentity> loadOrCreateIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw != null && raw.isNotEmpty) {
      return DeviceIdentity.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    }
    final created = await SignageCrypto.generateIdentity();
    await saveIdentity(created);
    return created;
  }

  Future<void> saveIdentity(DeviceIdentity identity) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, jsonEncode(identity.toJson()));
  }

  Future<PairingStartResult> requestPairing({
    required DeviceIdentity identity,
    required String serverId,
    String? serverUrl,
    String? relayUrl,
    String? enrollmentToken,
    String resolution = '1920x1080',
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

    final updated = identity.copyWith(
      serverId: serverId.trim().toLowerCase(),
      serverUrl: resolvedServerUrl.isNotEmpty ? resolvedServerUrl : null,
      relayUrl: cleanRelayUrl.isNotEmpty ? cleanRelayUrl : null,
      pairingState: PairingState.pendingApproval,
    );
    final connector = ServerConnector(identity: updated);
    try {
      final resp = await connector.send(
        method: 'POST',
        path: '/api/v1/pair/request',
        headers: {'Content-Type': 'application/json'},
        body: utf8.encode(jsonEncode({
          'server_id': updated.serverId,
          'device_pub_ed25519': updated.ed25519PublicB64,
          'device_pub_x25519': updated.x25519PublicB64,
          'code_commitment': commitment,
          'hostname': profileName.trim().isEmpty
              ? Platform.localHostname
              : '${Platform.localHostname} (${profileName.trim()})',
          'os_type': Platform.operatingSystem,
          'resolution': resolution,
          'app_version': '2.24.0',
          if (enrollmentToken != null && enrollmentToken.trim().isNotEmpty)
            'enrollment_token': enrollmentToken.trim(),
        })),
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw StateError('Pairing request failed (${resp.statusCode}): ${resp.body}');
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
        final sas = SignageCrypto.computeSasFingerprint(
          serverPub,
          identity.ed25519PublicB64,
        );
        final approved = identity.copyWith(
          pairingState: PairingState.approved,
          pinnedServerPubEd25519B64: serverPub,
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
