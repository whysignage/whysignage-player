import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/network/server_connector.dart';

void main() {
  group('v2.14 OTA cryptographic envelope verification & edge-cache download', () {
    test('verifySignedOtaEnvelope validates Ed25519 signature and rejects tampering', () async {
      final ed25519 = Ed25519();
      final serverKp = await ed25519.newKeyPair();
      final serverPub = await serverKp.extractPublicKey();
      final wrongKp = await ed25519.newKeyPair();
      final wrongPub = await wrongKp.extractPublicKey();

      final manifest = {
        'release_id': 'rel-214',
        'channel': 'stable',
        'version': '2.14.0',
        'os_type': 'macos',
        'arch': 'arm64',
        'binary_sha256': SignageCrypto.sha256Hex(utf8.encode('good-binary')),
        'size_bytes': 11,
        'download_path': '/api/v1/device/blobs/rel-214',
      };
      final envelope = await SignageCrypto.signOtaManifestForTest(manifest, serverKp);

      final verified = await SignageCrypto.verifySignedOtaEnvelope(envelope, serverPub.bytes);
      expect(verified['release_id'], 'rel-214');
      expect(verified['download_path'], '/api/v1/device/blobs/rel-214');

      // Wrong pinned public key throws ManifestVerificationException
      await expectLater(
        SignageCrypto.verifySignedOtaEnvelope(envelope, wrongPub.bytes),
        throwsA(isA<ManifestVerificationException>()),
      );

      // Tampered manifest bytes throw ManifestVerificationException
      final tampered = Map<String, dynamic>.from(envelope);
      final evilManifestBytes = utf8.encode(jsonEncode({
        ...manifest,
        'download_path': '/api/v1/device/blobs/evil',
      }));
      tampered['manifest_bytes_b64'] = base64Encode(evilManifestBytes);
      await expectLater(
        SignageCrypto.verifySignedOtaEnvelope(tampered, serverPub.bytes),
        throwsA(isA<ManifestVerificationException>()),
      );
    });

    test('downloadBlobBytes prefers edgeCacheUrl with device headers and falls back to serverUrl', () async {
      final base = await SignageCrypto.generateIdentity();
      final identity = DeviceIdentity(
        deviceId: 'dev-ota-edge-1',
        serverId: 'srv-ota-1',
        serverUrl: 'https://primary.whysignage.local:8443',
        edgeCacheUrl: 'http://192.168.10.2:47890',
        ed25519SeedB64: base.ed25519SeedB64,
        ed25519PublicB64: base.ed25519PublicB64,
        x25519PrivateB64: base.x25519PrivateB64,
        x25519PublicB64: base.x25519PublicB64,
        pairingState: PairingState.approved,
      );

      final seenHosts = <String>[];
      final healthyMock = MockClient((req) async {
        seenHosts.add('${req.url.host}:${req.url.port}');
        expect(req.headers['X-Device-ID'], 'dev-ota-edge-1');
        expect(req.headers['X-Device-Signature'], isNotEmpty);
        return http.Response.bytes(Uint8List.fromList(utf8.encode('edge-ota-bytes')), 200);
      });

      final conn1 = ServerConnector(identity: identity, httpClient: healthyMock);
      final bytes1 = await conn1.downloadBlobBytes('/api/v1/device/blobs/sha-ota');
      expect(utf8.decode(bytes1), 'edge-ota-bytes');
      expect(seenHosts, ['192.168.10.2:47890']);

      // When edge cache returns 503, transparently fall back to primary serverUrl
      final fallbackHosts = <String>[];
      final fallbackMock = MockClient((req) async {
        fallbackHosts.add(req.url.host);
        if (req.url.host == '192.168.10.2') {
          return http.Response('edge unavailable', 503);
        }
        return http.Response.bytes(Uint8List.fromList(utf8.encode('primary-ota-bytes')), 200);
      });

      final conn2 = ServerConnector(identity: identity, httpClient: fallbackMock);
      final bytes2 = await conn2.downloadBlobBytes('/api/v1/device/blobs/sha-ota');
      expect(utf8.decode(bytes2), 'primary-ota-bytes');
      expect(fallbackHosts, ['192.168.10.2', 'primary.whysignage.local']);
    });
  });
}
