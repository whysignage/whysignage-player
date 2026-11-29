import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../crypto/signage_crypto.dart';
import '../models/device_identity.dart';

typedef DeviceWsMessageHandler = void Function(
  String type,
  Map<String, dynamic> payload,
);

/// Persistent authenticated WebSocket client for /api/v1/ws/device with heartbeat & backoff reconnect.
class DeviceWsClient {
  final DeviceIdentity identity;
  final DeviceWsMessageHandler onMessage;
  final void Function()? onConnected;

  WebSocket? _ws;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  bool _disposed = false;
  int _backoffSec = 2;

  DeviceWsClient({
    required this.identity,
    required this.onMessage,
    this.onConnected,
  });

  bool get isConnected => _ws != null && _ws!.readyState == WebSocket.open;

  Uri? buildWsUri() {
    final rawBase = (identity.serverUrl != null && identity.serverUrl!.trim().isNotEmpty)
        ? identity.serverUrl!.trim()
        : identity.relayUrl?.trim();
    if (rawBase == null || rawBase.isEmpty) return null;
    final parsed = Uri.parse(rawBase);
    final scheme = parsed.scheme == 'https' || parsed.scheme == 'wss' ? 'wss' : 'ws';
    final useRelay = identity.serverUrl == null || identity.serverUrl!.trim().isEmpty;
    if (useRelay) {
      final sid = (identity.serverId ?? '').trim().toLowerCase();
      if (sid.isNotEmpty) {
        return parsed.replace(
          scheme: scheme,
          path: '/ws/client',
          queryParameters: {'server_id': sid},
        );
      }
      if (identity.deviceId != null) {
        return parsed.replace(
          scheme: scheme,
          path: '/api/v1/relay/device/${identity.deviceId}',
        );
      }
    }
    return parsed.replace(scheme: scheme, path: '/api/v1/ws/device');
  }

  Future<void> connect() async {
    if (_disposed) return;
    final uri = buildWsUri();
    if (uri == null || identity.deviceId == null) return;

    try {
      final ts = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final wsPath = uri.path.isNotEmpty ? uri.path : '/api/v1/ws/device';
      final sig = await SignageCrypto.signDeviceRequest(
        ed25519SeedB64: identity.ed25519SeedB64,
        method: 'GET',
        path: wsPath,
        timestampSec: ts,
      );
      final headers = <String, dynamic>{
        'X-Device-ID': identity.deviceId!,
        'X-Device-Timestamp': ts.toString(),
        'X-Device-Signature': sig,
      };
      final ws = await WebSocket.connect(uri.toString(), headers: headers);
      if (_disposed) {
        await ws.close();
        return;
      }
      _ws = ws;
      _backoffSec = 2;

      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        sendJson('heartbeat', {
          'ts_utc': DateTime.now().toUtc().toIso8601String(),
          'app_version': '2.25.0',
        });
      });

      ws.listen(
        (raw) {
          try {
            final decoded = jsonDecode(raw.toString()) as Map<String, dynamic>;
            final typ = decoded['type'] as String? ?? '';
            final payload = (decoded['payload'] as Map?)?.cast<String, dynamic>() ??
                const <String, dynamic>{};
            if (typ.isNotEmpty) {
              onMessage(typ, payload);
            }
          } catch (_) {
            // Ignore malformed incoming frame
          }
        },
        onDone: _scheduleReconnect,
        onError: (_) => _scheduleReconnect(),
        cancelOnError: true,
      );
      onConnected?.call();
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void sendJson(String type, Map<String, dynamic> payload) {
    final ws = _ws;
    if (ws == null || ws.readyState != WebSocket.open) return;
    ws.add(jsonEncode({
      'type': type,
      'timestamp_utc': DateTime.now().toUtc().toIso8601String(),
      'payload': payload,
    }));
  }

  void _scheduleReconnect() {
    _heartbeatTimer?.cancel();
    _ws = null;
    if (_disposed) return;
    final delay = _backoffSec;
    _backoffSec = math.min(30, _backoffSec * 2);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delay), () => connect());
  }

  Future<void> dispose() async {
    _disposed = true;
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    await _ws?.close();
    _ws = null;
  }
}
