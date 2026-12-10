import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../analytics/pop_recorder.dart';
import '../cache/offline_cache.dart';
import '../config/player_version.dart';
import '../crypto/signage_crypto.dart';
import '../location/device_geolocation.dart';
import '../models/device_identity.dart';
import '../models/manifest.dart';
import '../wayfinder/wayfinder_models.dart';
import 'relay_tunnel_client.dart';

class ConnectorResponse {
  final int statusCode;
  final Uint8List bodyBytes;
  final Map<String, String> headers;

  const ConnectorResponse({
    required this.statusCode,
    required this.bodyBytes,
    required this.headers,
  });

  String get body => utf8.decode(bodyBytes);
}

/// Abstracts direct HTTP/HTTPS communication and Relay E2E tunnel transport.
class ServerConnector {
  final DeviceIdentity identity;
  final http.Client _httpClient;
  RelayTunnelClient? _tunnel;

  ServerConnector({
    required this.identity,
    http.Client? httpClient,
    RelayTunnelClient? tunnel,
  }) : _httpClient = httpClient ?? http.Client() {
    if (tunnel != null) {
      _tunnel = tunnel;
    } else if ((identity.relayUrl ?? '').trim().isNotEmpty &&
        (identity.serverId ?? '').trim().isNotEmpty) {
      _tunnel = RelayTunnelClient(
        relayUrl: identity.relayUrl!,
        serverId: identity.serverId!,
        identity: identity,
      );
    }
  }

  bool get usesDirectHttp => identity.serverUrl != null && identity.serverUrl!.isNotEmpty;
  bool get hasRelayFallback => _tunnel != null;

  Future<ConnectorResponse> send({
    required String method,
    required String path,
    Map<String, String>? queryParameters,
    Map<String, String> headers = const {},
    List<int> body = const [],
    bool signAsDevice = false,
  }) async {
    final reqHeaders = Map<String, String>.from(headers);
    if (signAsDevice && identity.deviceId != null) {
      final ts = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final sig = await SignageCrypto.signDeviceRequest(
        ed25519SeedB64: identity.ed25519SeedB64,
        method: method,
        path: path,
        timestampSec: ts,
        body: body,
      );
      reqHeaders['X-Device-ID'] = identity.deviceId!;
      reqHeaders['X-Device-Timestamp'] = ts.toString();
      reqHeaders['X-Device-Signature'] = sig;
    }

    if (usesDirectHttp) {
      try {
        final base = Uri.parse(identity.serverUrl!);
        final uri = base.replace(
          path: path,
          queryParameters:
              (queryParameters != null && queryParameters.isNotEmpty)
                  ? queryParameters
                  : null,
        );
        late http.Response resp;
        switch (method.toUpperCase()) {
          case 'GET':
            resp = await _httpClient.get(uri, headers: reqHeaders);
            break;
          case 'POST':
            resp = await _httpClient.post(uri, headers: reqHeaders, body: body);
            break;
          default:
            throw UnsupportedError('Unsupported HTTP method $method');
        }
        return ConnectorResponse(
          statusCode: resp.statusCode,
          bodyBytes: resp.bodyBytes,
          headers: resp.headers,
        );
      } catch (_) {
        if (_tunnel == null) rethrow;
      }
    }

    if (_tunnel == null) {
      throw StateError('Neither serverUrl nor relayUrl is configured');
    }
    var tunnelPath = path;
    if (queryParameters != null && queryParameters.isNotEmpty) {
      final qs = Uri(queryParameters: queryParameters).query;
      tunnelPath = '$path?$qs';
    }
    final tResp = await _tunnel!.request(
      method: method,
      path: tunnelPath,
      headers: reqHeaders,
      body: body,
      frameClass: path.contains('/blobs/') ? 'media' : 'control',
    );
    return ConnectorResponse(
      statusCode: tResp.statusCode,
      bodyBytes: tResp.body,
      headers: tResp.headers,
    );
  }

  Future<SignedManifestEnvelope> fetchSignedManifest({String? displayOutput}) async {
    final trimmedOutput = displayOutput?.trim() ?? '';
    final resp = await send(
      method: 'GET',
      path: '/api/v1/device/manifest',
      queryParameters: trimmedOutput.isNotEmpty ? {'output': trimmedOutput} : null,
      signAsDevice: true,
    );
    if (resp.statusCode != 200) {
      throw StateError('Manifest fetch failed (${resp.statusCode}): ${resp.body}');
    }
    return SignedManifestEnvelope.fromJson(
      jsonDecode(resp.body) as Map<String, dynamic>,
    );
  }

  Future<void> downloadAssetToCache(
    AssetSpec asset,
    OfflineCache cache, {
    int maxBytesPerSec = 0,
    String? edgeCacheUrl,
    String? edgeCacheToken,
  }) async {
    if (await cache.hasVerifiedBlob(asset.sha256Hash)) return;

    final effectiveEdgeUrl = (edgeCacheUrl != null && edgeCacheUrl.trim().isNotEmpty)
        ? edgeCacheUrl.trim()
        : identity.edgeCacheUrl;
    if (effectiveEdgeUrl != null && effectiveEdgeUrl.isNotEmpty) {
      try {
        final edgeUri = Uri.parse(effectiveEdgeUrl).replace(path: asset.downloadPath);
        final headers = await _signedDeviceHeaders('GET', asset.downloadPath);
        if (edgeCacheToken != null && edgeCacheToken.trim().isNotEmpty) {
          headers['X-EdgeCache-Token'] = edgeCacheToken.trim();
        }
        final edgeReq = http.Request('GET', edgeUri)..headers.addAll(headers);
        final edgeStreamed = await _httpClient.send(edgeReq);
        if (edgeStreamed.statusCode == 200) {
          await cache.storeVerifiedStream(
            asset.sha256Hash,
            edgeStreamed.stream,
            maxBytesPerSec: maxBytesPerSec,
          );
          return;
        }
      } catch (_) {
        // Transparent fallback to primary Server/Relay transport
      }
    }

    if (usesDirectHttp) {
      try {
        final base = Uri.parse(identity.serverUrl!);
        final uri = base.replace(path: asset.downloadPath);
        final reqHeaders = await _signedDeviceHeaders('GET', asset.downloadPath);
        final req = http.Request('GET', uri)..headers.addAll(reqHeaders);
        final streamed = await _httpClient.send(req);
        if (streamed.statusCode != 200) {
          throw StateError('Blob download failed (${streamed.statusCode})');
        }
        await cache.storeVerifiedStream(
          asset.sha256Hash,
          streamed.stream,
          maxBytesPerSec: maxBytesPerSec,
        );
        return;
      } catch (_) {
        if (_tunnel == null) rethrow;
      }
    }

    final resp = await send(
      method: 'GET',
      path: asset.downloadPath,
      signAsDevice: true,
    );
    if (resp.statusCode != 200) {
      throw StateError('Blob download failed (${resp.statusCode})');
    }
    const chunkSize = 64 * 1024;
    Stream<List<int>> chunkedStream() async* {
      final bytes = resp.bodyBytes;
      for (var off = 0; off < bytes.length; off += chunkSize) {
        final end = (off + chunkSize < bytes.length) ? off + chunkSize : bytes.length;
        yield bytes.sublist(off, end);
      }
    }
    await cache.storeVerifiedStream(
      asset.sha256Hash,
      chunkedStream(),
      maxBytesPerSec: maxBytesPerSec,
    );
  }

  Future<Map<String, String>> _signedDeviceHeaders(
    String method,
    String path,
  ) async {
    final headers = <String, String>{};
    if (identity.deviceId != null) {
      final ts = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final sig = await SignageCrypto.signDeviceRequest(
        ed25519SeedB64: identity.ed25519SeedB64,
        method: method,
        path: path,
        timestampSec: ts,
      );
      headers['X-Device-ID'] = identity.deviceId!;
      headers['X-Device-Timestamp'] = ts.toString();
      headers['X-Device-Signature'] = sig;
    }
    return headers;
  }

  Future<void> reportHidTrigger(String code, {String kind = 'hid'}) async {
    if (identity.deviceId == null || code.trim().isEmpty) return;
    await send(
      method: 'POST',
      path: '/api/v1/triggers/hid',
      headers: {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode({'code': code.trim(), 'kind': kind})),
      signAsDevice: true,
    );
  }

  Future<void> uploadEdgeAiEvents(List<Map<String, dynamic>> events) async {
    if (events.isEmpty || identity.deviceId == null) return;
    await send(
      method: 'POST',
      path: '/api/v1/device/edge-ai/events',
      headers: {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode(events)),
      signAsDevice: true,
    );
  }

  Future<void> uploadTelemetry(Map<String, dynamic> payload) async {
    if (identity.deviceId == null) return;
    await send(
      method: 'POST',
      path: '/api/v1/device/telemetry',
      headers: {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode(payload)),
      signAsDevice: true,
    );
  }

  Future<WayfinderBuilding?> fetchWayfinderBuilding(String buildingId) async {
    final resp = await send(
      method: 'GET',
      path: '/api/v1/wayfinder/buildings/$buildingId',
      signAsDevice: true,
    );
    if (resp.statusCode != 200) return null;
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final graph = decoded['graph'] as Map<String, dynamic>? ?? decoded;
    return WayfinderBuilding.fromJson(graph);
  }

  Future<void> reportTamperAlert(TamperEvent event) async {
    if (identity.deviceId == null) return;
    final payload = utf8.encode(jsonEncode({
      'device_id': identity.deviceId,
      'asset_id': event.assetId,
      'expected_sha256': event.expectedSha256,
      'actual_sha256': event.actualSha256,
      'quarantined_at': event.quarantinedPath,
    }));
    await send(
      method: 'POST',
      path: '/api/v1/device/tamper-alert',
      headers: {'Content-Type': 'application/json'},
      body: payload,
      signAsDevice: true,
    );
  }

  Future<void> uploadProofOfPlay(List<ProofOfPlayEntry> records) async {
    if (records.isEmpty || identity.deviceId == null) return;
    await send(
      method: 'POST',
      path: '/api/v1/device/proof-of-play',
      headers: {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode(records.map((e) => e.toJson()).toList())),
      signAsDevice: true,
    );
  }

  Future<void> uploadInteractions(List<TouchInteractionEntry> records) async {
    if (records.isEmpty || identity.deviceId == null) return;
    await send(
      method: 'POST',
      path: '/api/v1/device/interactions',
      headers: {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode(records.map((e) => e.toJson()).toList())),
      signAsDevice: true,
    );
  }

  Future<void> uploadScreenshot(String imageB64) async {
    if (identity.deviceId == null || imageB64.isEmpty) return;
    await send(
      method: 'POST',
      path: '/api/v1/device/screenshot',
      headers: {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode({'image_b64': imageB64})),
      signAsDevice: true,
    );
  }

  Future<void> uploadLiveFrame(Map<String, dynamic> framePayload) async {
    if (identity.deviceId == null || framePayload.isEmpty) return;
    await send(
      method: 'POST',
      path: '/api/v1/device/live-frame',
      headers: {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode(framePayload)),
      signAsDevice: true,
    );
  }

  Future<Map<String, dynamic>?> reportDeviceLocation(
    DeviceLocationFix fix, {
    required bool force,
  }) async {
    if (identity.deviceId == null) return null;
    final resp = await send(
      method: 'POST',
      path: '/api/v1/device/location',
      headers: {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode(fix.toReportPayload(force: force))),
      signAsDevice: true,
    );
    if (resp.statusCode != 200 || resp.body.isEmpty) return null;
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>?> fetchLatestOtaEnvelope({
    String? osType,
    String? arch,
    bool supportsStaging = true,
    String? currentVersion,
  }) async {
    final qp = <String, String>{};
    if (osType != null && osType.isNotEmpty) qp['os'] = osType;
    if (arch != null && arch.isNotEmpty) qp['arch'] = arch;
    if (supportsStaging) qp['supports_staging'] = '1';
    final ver = (currentVersion ?? kPlayerAppVersion).trim();
    if (ver.isNotEmpty) qp['current_version'] = ver;
    final resp = await send(
      method: 'GET',
      path: '/api/v1/device/ota/latest',
      queryParameters: qp.isEmpty ? null : qp,
      signAsDevice: true,
    );
    if (resp.statusCode == 204 || resp.statusCode == 404 || resp.statusCode != 200) {
      return null;
    }
    if (resp.body.trim().isEmpty) return null;
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final hdrCoreVer = (resp.headers['x-whysignage-core-version'] ?? '').trim();
    if ((decoded['server_core_version'] as String? ?? '').trim().isEmpty && hdrCoreVer.isNotEmpty) {
      decoded['server_core_version'] = hdrCoreVer;
    }
    return decoded;
  }

  Future<bool> reportOtaStatus({
    required String releaseId,
    required String state,
    String? rolloutId,
    String? reportedVersion,
    String? errorMessage,
  }) async {
    if (identity.deviceId == null || releaseId.trim().isEmpty) return false;
    final payload = <String, dynamic>{
      'release_id': releaseId.trim(),
      'state': state.trim(),
      if (rolloutId != null && rolloutId.trim().isNotEmpty)
        'rollout_id': rolloutId.trim(),
      if (reportedVersion != null && reportedVersion.trim().isNotEmpty)
        'reported_version': reportedVersion.trim(),
      if (errorMessage != null && errorMessage.trim().isNotEmpty)
        'error_message': errorMessage.trim(),
    };
    final resp = await send(
      method: 'POST',
      path: '/api/v1/device/ota/report',
      headers: {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode(payload)),
      signAsDevice: true,
    );
    return resp.statusCode >= 200 && resp.statusCode < 300;
  }

  Future<Map<String, dynamic>?> fetchLatestOta({
    required String osType,
    required String arch,
  }) =>
      fetchLatestOtaEnvelope(osType: osType, arch: arch);

  Future<Uint8List> downloadBlobBytes(
    String downloadPath, {
    String? edgeCacheUrl,
    String? edgeCacheToken,
  }) async {
    final effectiveEdgeUrl = (edgeCacheUrl != null && edgeCacheUrl.trim().isNotEmpty)
        ? edgeCacheUrl.trim()
        : identity.edgeCacheUrl;
    if (effectiveEdgeUrl != null && effectiveEdgeUrl.isNotEmpty) {
      try {
        final edgeUri = Uri.parse(effectiveEdgeUrl).replace(path: downloadPath);
        final headers = await _signedDeviceHeaders('GET', downloadPath);
        if (edgeCacheToken != null && edgeCacheToken.trim().isNotEmpty) {
          headers['X-EdgeCache-Token'] = edgeCacheToken.trim();
        }
        final edgeResp = await _httpClient.get(edgeUri, headers: headers);
        if (edgeResp.statusCode == 200) {
          return edgeResp.bodyBytes;
        }
      } catch (_) {
        // Transparent fallback to primary Server/Relay transport
      }
    }

    final resp = await send(
      method: 'GET',
      path: downloadPath,
      signAsDevice: true,
    );
    if (resp.statusCode != 200) {
      throw StateError('Blob download failed (${resp.statusCode})');
    }
    return resp.bodyBytes;
  }

  Future<void> close() async {
    await _tunnel?.close();
    _httpClient.close();
  }
}
