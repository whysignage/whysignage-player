enum PairingState {
  unpaired,
  pendingApproval,
  approved,
  revoked,
}

class DeviceIdentity {
  final String ed25519SeedB64;
  final String ed25519PublicB64;
  final String x25519PrivateB64;
  final String x25519PublicB64;
  final String? serverId;
  final String? serverUrl;
  final String? relayUrl;
  final String? edgeCacheUrl;
  final String? deviceId;
  final String? pinnedServerPubEd25519B64;
  final String? sas;
  final PairingState pairingState;

  const DeviceIdentity({
    required this.ed25519SeedB64,
    required this.ed25519PublicB64,
    required this.x25519PrivateB64,
    required this.x25519PublicB64,
    this.serverId,
    this.serverUrl,
    this.relayUrl,
    this.edgeCacheUrl,
    this.deviceId,
    this.pinnedServerPubEd25519B64,
    this.sas,
    this.pairingState = PairingState.unpaired,
  });

  DeviceIdentity copyWith({
    String? serverId,
    String? serverUrl,
    String? relayUrl,
    String? edgeCacheUrl,
    String? deviceId,
    String? pinnedServerPubEd25519B64,
    String? sas,
    PairingState? pairingState,
  }) {
    return DeviceIdentity(
      ed25519SeedB64: ed25519SeedB64,
      ed25519PublicB64: ed25519PublicB64,
      x25519PrivateB64: x25519PrivateB64,
      x25519PublicB64: x25519PublicB64,
      serverId: serverId ?? this.serverId,
      serverUrl: serverUrl ?? this.serverUrl,
      relayUrl: relayUrl ?? this.relayUrl,
      edgeCacheUrl: edgeCacheUrl ?? this.edgeCacheUrl,
      deviceId: deviceId ?? this.deviceId,
      pinnedServerPubEd25519B64:
          pinnedServerPubEd25519B64 ?? this.pinnedServerPubEd25519B64,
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
      x25519PrivateB64: json['x25519_private_b64'] as String? ?? '',
      x25519PublicB64: json['x25519_public_b64'] as String? ?? '',
      serverId: json['server_id'] as String?,
      serverUrl: json['server_url'] as String?,
      relayUrl: json['relay_url'] as String?,
      edgeCacheUrl: json['edge_cache_url'] as String?,
      deviceId: json['device_id'] as String?,
      pinnedServerPubEd25519B64: json['pinned_server_pub_ed25519_b64'] as String?,
      sas: json['sas'] as String?,
      pairingState: state,
    );
  }

  Map<String, dynamic> toJson() => {
        'ed25519_seed_b64': ed25519SeedB64,
        'ed25519_public_b64': ed25519PublicB64,
        'x25519_private_b64': x25519PrivateB64,
        'x25519_public_b64': x25519PublicB64,
        if (serverId != null) 'server_id': serverId,
        if (serverUrl != null) 'server_url': serverUrl,
        if (relayUrl != null) 'relay_url': relayUrl,
        if (edgeCacheUrl != null) 'edge_cache_url': edgeCacheUrl,
        if (deviceId != null) 'device_id': deviceId,
        if (pinnedServerPubEd25519B64 != null)
          'pinned_server_pub_ed25519_b64': pinnedServerPubEd25519B64,
        if (sas != null) 'sas': sas,
        'pairing_state': pairingState.name,
      };
}
