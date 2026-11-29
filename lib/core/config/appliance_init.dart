import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import '../crypto/signage_crypto.dart';

class ApplianceInitPayload {
  final int version;
  final String serverId;
  final String serverUrl;
  final String relayUrl;
  final String enrollmentToken;
  final String wifiSsid;
  final String wifiPsk;
  final String wifiCountry;
  final String timezone;
  final String ntpServer;
  final String hostnamePrefix;
  final int displayRotation;
  final bool readOnlyRootfs;
  final String issuedAtUtc;

  const ApplianceInitPayload({
    this.version = 1,
    this.serverId = '',
    this.serverUrl = '',
    this.relayUrl = '',
    this.enrollmentToken = '',
    this.wifiSsid = '',
    this.wifiPsk = '',
    this.wifiCountry = '',
    this.timezone = '',
    this.ntpServer = '',
    this.hostnamePrefix = '',
    this.displayRotation = 0,
    this.readOnlyRootfs = false,
    this.issuedAtUtc = '',
  });

  factory ApplianceInitPayload.fromJson(Map<String, dynamic> json) {
    return ApplianceInitPayload(
      version: (json['version'] as num?)?.toInt() ?? 1,
      serverId: (json['server_id'] as String? ?? '').trim(),
      serverUrl: (json['server_url'] as String? ?? '').trim(),
      relayUrl: (json['relay_url'] as String? ?? '').trim(),
      enrollmentToken: (json['enrollment_token'] as String? ?? '').trim(),
      wifiSsid: (json['wifi_ssid'] as String? ?? '').trim(),
      wifiPsk: json['wifi_psk'] as String? ?? '',
      wifiCountry: (json['wifi_country'] as String? ?? '').trim(),
      timezone: (json['timezone'] as String? ?? '').trim(),
      ntpServer: (json['ntp_server'] as String? ?? '').trim(),
      hostnamePrefix: (json['hostname_prefix'] as String? ?? '').trim(),
      displayRotation: (json['display_rotation'] as num?)?.toInt() ?? 0,
      readOnlyRootfs: json['read_only_rootfs'] as bool? ?? false,
      issuedAtUtc: (json['issued_at_utc'] as String? ?? '').trim(),
    );
  }
}

class VerifiedApplianceInit {
  final String sourcePath;
  final String serverPublicKeyB64;
  final ApplianceInitPayload payload;

  const VerifiedApplianceInit({
    required this.sourcePath,
    required this.serverPublicKeyB64,
    required this.payload,
  });
}

/// Loads and verifies Ed25519-signed zero-touch appliance init envelopes (`whysignage-init.json`).
class ApplianceInitLoader {
  static const List<String> defaultSearchPaths = [
    '/var/lib/whysignage/provisioning.json',
    '/var/lib/whysignage/whysignage-init.json',
    '/boot/firmware/whysignage-init.json',
    '/boot/whysignage-init.json',
  ];

  static Future<VerifiedApplianceInit> verifyRawJson(
    Map<String, dynamic> rawJson, {
    String sourcePath = '',
    List<int>? expectedServerPubKey,
  }) async {
    final Map<String, dynamic> env = rawJson.containsKey('envelope') &&
            rawJson['envelope'] is Map
        ? Map<String, dynamic>.from(rawJson['envelope'] as Map)
        : rawJson;

    final sigB64 = (env['signature_b64'] as String? ?? '').trim();
    final pubB64 = ((env['server_public_key_b64'] ?? env['server_pub_ed25519_b64']) as String? ?? '').trim();
    if (sigB64.isEmpty || pubB64.isEmpty) {
      throw const FormatException('Missing Ed25519 signature or server public key in init bundle');
    }

    final List<int> msgBytes;
    if (env['payload_bytes_b64'] is String && (env['payload_bytes_b64'] as String).trim().isNotEmpty) {
      msgBytes = base64Decode((env['payload_bytes_b64'] as String).trim());
    } else if (env['payload_json'] is String && (env['payload_json'] as String).trim().isNotEmpty) {
      msgBytes = utf8.encode(env['payload_json'] as String);
    } else {
      throw const FormatException('Missing payload_bytes_b64 or payload_json in init bundle');
    }

    final pubBytes = base64Decode(pubB64);
    if (expectedServerPubKey != null && expectedServerPubKey.isNotEmpty) {
      if (pubBytes.length != expectedServerPubKey.length) {
        throw const FormatException('Server public key mismatch in init bundle');
      }
      for (var i = 0; i < pubBytes.length; i++) {
        if (pubBytes[i] != expectedServerPubKey[i]) {
          throw const FormatException('Server public key does not match expected pinned key');
        }
      }
    }

    final sigBytes = base64Decode(sigB64);
    final ok = await SignageCrypto.verifyEd25519Bytes(
      messageBytes: msgBytes,
      signatureBytes: sigBytes,
      publicKeyBytes: pubBytes,
    );
    if (!ok) {
      throw const FormatException('Invalid Ed25519 signature on appliance init bundle');
    }

    final decodedPayload = jsonDecode(utf8.decode(msgBytes));
    if (decodedPayload is! Map) {
      throw const FormatException('Invalid JSON payload inside appliance init bundle');
    }
    return VerifiedApplianceInit(
      sourcePath: sourcePath,
      serverPublicKeyB64: pubB64,
      payload: ApplianceInitPayload.fromJson(
        Map<String, dynamic>.from(decodedPayload),
      ),
    );
  }

  static List<String> _discoverRemovableInitPaths() {
    final found = <String>[];
    for (final base in const ['/Volumes', '/mnt']) {
      try {
        final d = Directory(base);
        if (!d.existsSync()) continue;
        for (final entry in d.listSync(followLinks: false)) {
          if (entry is Directory) {
            found.add('${entry.path}/whysignage-init.json');
          }
        }
      } catch (_) {}
    }
    try {
      final mediaDir = Directory('/media');
      if (mediaDir.existsSync()) {
        for (final userDir in mediaDir.listSync(followLinks: false)) {
          if (userDir is Directory) {
            found.add('${userDir.path}/whysignage-init.json');
            for (final volDir in userDir.listSync(followLinks: false)) {
              if (volDir is Directory) {
                found.add('${volDir.path}/whysignage-init.json');
              }
            }
          }
        }
      }
    } catch (_) {}
    return found;
  }

  static Future<VerifiedApplianceInit?> discoverAndVerify({
    String? explicitPath,
    Map<String, String>? env,
    List<int>? expectedServerPubKey,
  }) async {
    final resolvedEnv = env ?? Platform.environment;
    var pinnedPub = expectedServerPubKey;
    if (pinnedPub == null || pinnedPub.isEmpty) {
      final rawPubB64 = (resolvedEnv['WHYSIGNAGE_INIT_PUBKEY_B64'] ?? '').trim();
      if (rawPubB64.isNotEmpty) {
        pinnedPub = base64Decode(rawPubB64);
      }
    }
    final candidates = <String>[
      if (explicitPath != null && explicitPath.trim().isNotEmpty) explicitPath.trim(),
      if ((resolvedEnv['WHYSIGNAGE_INIT_FILE'] ?? '').trim().isNotEmpty)
        (resolvedEnv['WHYSIGNAGE_INIT_FILE'] ?? '').trim(),
      ...defaultSearchPaths,
      ..._discoverRemovableInitPaths(),
    ];
    for (final path in candidates) {
      final f = File(path);
      if (!await f.exists()) continue;
      final parsed = jsonDecode(await f.readAsString());
      if (parsed is Map) {
        return verifyRawJson(
          Map<String, dynamic>.from(parsed),
          sourcePath: path,
          expectedServerPubKey: pinnedPub,
        );
      }
    }
    return null;
  }

  /// Signs an appliance init payload with an Ed25519 keypair (primarily for tests & tooling).
  static Future<Map<String, dynamic>> signForTest(
    Map<String, dynamic> payload,
    SimpleKeyPair keyPair,
  ) async {
    final raw = utf8.encode(jsonEncode(payload));
    final ed = Ed25519();
    final sig = await ed.sign(raw, keyPair: keyPair);
    final pub = await keyPair.extractPublicKey();
    return {
      'payload_bytes_b64': base64Encode(raw),
      'signature_b64': base64Encode(sig.bytes),
      'server_public_key_b64': base64Encode(pub.bytes),
    };
  }
}
