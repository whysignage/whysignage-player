enum PairingState {
  unpaired,
  pendingApproval,
  approved,
  revoked,
}

class DeviceIdentity {
  final String ed25519SeedB64;
  final String ed25519PublicB64;
  final String? mldsa65SeedB64;
  final String? mldsa65PublicB64;
  final String x25519PrivateB64;
  final String x25519PublicB64;
  final String? serverId;
  final String? serverUrl;
  final String? relayUrl;
  final String? edgeCacheUrl;
  final String? deviceId;
  final String? pinnedServerPubEd25519B64;
  final String? pinnedServerKeyId;
  final String? pinnedServerPubMldsa65B64u;
  final String cryptoProfile;
  final String minCryptoProfile;
  final String? pairingNonce;
  final String? sas;
  final PairingState pairingState;

  const DeviceIdentity({
    required this.ed25519SeedB64,
    required this.ed25519PublicB64,
    this.mldsa65SeedB64,
    this.mldsa65PublicB64,
    required this.x25519PrivateB64,
    required this.x25519PublicB64,
    this.serverId,
    this.serverUrl,
    this.relayUrl,
    this.edgeCacheUrl,
    this.deviceId,
    this.pinnedServerPubEd25519B64,
    this.pinnedServerKeyId,
    this.pinnedServerPubMldsa65B64u,
    this.cryptoProfile = 'ed25519-v1',
    this.minCryptoProfile = 'ed25519-v1',
    this.pairingNonce,
    this.sas,
    this.pairingState = PairingState.unpaired,
  });

  bool get isHybridPqc =>
      cryptoProfile == 'hybrid-ed25519-mldsa65-v2' ||
      (pinnedServerPubMldsa65B64u != null && pinnedServerPubMldsa65B64u!.isNotEmpty);

  DeviceIdentity copyWith({
    String? mldsa65SeedB64,
    String? mldsa65PublicB64,
    String? serverId,
    String? serverUrl,
    String? relayUrl,
    String? edgeCacheUrl,
    String? deviceId,
    String? pinnedServerPubEd25519B64,
    String? pinnedServerKeyId,
    String? pinnedServerPubMldsa65B64u,
    String? cryptoProfile,
    String? minCryptoProfile,
    String? pairingNonce,
    String? sas,
    PairingState? pairingState,
  }) {
    return DeviceIdentity(
      ed25519SeedB64: ed25519SeedB64,
      ed25519PublicB64: ed25519PublicB64,
      mldsa65SeedB64: mldsa65SeedB64 ?? this.mldsa65SeedB64,
      mldsa65PublicB64: mldsa65PublicB64 ?? this.mldsa65PublicB64,
      x25519PrivateB64: x25519PrivateB64,
      x25519PublicB64: x25519PublicB64,
      serverId: serverId ?? this.serverId,
      serverUrl: serverUrl ?? this.serverUrl,
      relayUrl: relayUrl ?? this.relayUrl,
      edgeCacheUrl: edgeCacheUrl ?? this.edgeCacheUrl,
      deviceId: deviceId ?? this.deviceId,
      pinnedServerPubEd25519B64:
          pinnedServerPubEd25519B64 ?? this.pinnedServerPubEd25519B64,
      pinnedServerKeyId: pinnedServerKeyId ?? this.pinnedServerKeyId,
      pinnedServerPubMldsa65B64u:
          pinnedServerPubMldsa65B64u ?? this.pinnedServerPubMldsa65B64u,
      cryptoProfile: cryptoProfile ?? this.cryptoProfile,
      minCryptoProfile: minCryptoProfile ?? this.minCryptoProfile,
      pairingNonce: pairingNonce ?? this.pairingNonce,
      sas: sas ?? this.sas,
      pairingState: pairingState ?? this.pairingState,
    );
  }

  factory DeviceIdentity.fromJson(Map<String, dynamic> json) {
    final stateStr = json['pairing_state'] as String? ?? 'unpaired';
    final state = PairingState.values.firstWhere(
      (e) => e.name == stateStr,
      orElse: () => PairingState.unpaired,
    );
    return DeviceIdentity(
      ed25519SeedB64: json['ed25519_seed_b64'] as String? ?? '',
      ed25519PublicB64: json['ed25519_public_b64'] as String? ?? '',
      mldsa65SeedB64: json['mldsa65_seed_b64'] as String?,
      mldsa65PublicB64: json['mldsa65_public_b64'] as String?,
      x25519PrivateB64: json['x25519_private_b64'] as String? ?? '',
      x25519PublicB64: json['x25519_public_b64'] as String? ?? '',
      serverId: json['server_id'] as String?,
      serverUrl: json['server_url'] as String?,
      relayUrl: json['relay_url'] as String?,
      edgeCacheUrl: json['edge_cache_url'] as String?,
      deviceId: json['device_id'] as String?,
      pinnedServerPubEd25519B64: json['pinned_server_pub_ed25519_b64'] as String?,
      pinnedServerKeyId: json['pinned_server_key_id'] as String?,
      pinnedServerPubMldsa65B64u: json['pinned_server_pub_mldsa65_b64u'] as String?,
      cryptoProfile: (json['crypto_profile'] as String?)?.isNotEmpty == true
          ? (json['crypto_profile'] as String)
          : 'ed25519-v1',
      minCryptoProfile: (json['min_crypto_profile'] as String?)?.isNotEmpty == true
          ? (json['min_crypto_profile'] as String)
          : 'ed25519-v1',
      pairingNonce: json['pairing_nonce'] as String?,
      sas: json['sas'] as String?,
      pairingState: state,
    );
  }

  Map<String, dynamic> toJson() => {
        'ed25519_seed_b64': ed25519SeedB64,
        'ed25519_public_b64': ed25519PublicB64,
        if (mldsa65SeedB64 != null) 'mldsa65_seed_b64': mldsa65SeedB64,
        if (mldsa65PublicB64 != null) 'mldsa65_public_b64': mldsa65PublicB64,
        'x25519_private_b64': x25519PrivateB64,
        'x25519_public_b64': x25519PublicB64,
        if (serverId != null) 'server_id': serverId,
        if (serverUrl != null) 'server_url': serverUrl,
        if (relayUrl != null) 'relay_url': relayUrl,
        if (edgeCacheUrl != null) 'edge_cache_url': edgeCacheUrl,
        if (deviceId != null) 'device_id': deviceId,
        if (pinnedServerPubEd25519B64 != null)
          'pinned_server_pub_ed25519_b64': pinnedServerPubEd25519B64,
        if (pinnedServerKeyId != null)
          'pinned_server_key_id': pinnedServerKeyId,
        if (pinnedServerPubMldsa65B64u != null)
          'pinned_server_pub_mldsa65_b64u': pinnedServerPubMldsa65B64u,
        if (cryptoProfile != 'ed25519-v1') 'crypto_profile': cryptoProfile,
        if (minCryptoProfile != 'ed25519-v1')
          'min_crypto_profile': minCryptoProfile,
        if (pairingNonce != null) 'pairing_nonce': pairingNonce,
        if (sas != null) 'sas': sas,
        'pairing_state': pairingState.name,
      };
}
