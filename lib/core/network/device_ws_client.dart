import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/player_version.dart';

import 'dart:math' as math;

import '../crypto/signage_crypto.dart';
import '../models/device_identity.dart';
import 'relay_tunnel_client.dart';

typedef DeviceWsMessageHandler = void Function(
  String type,
  Map<String, dynamic> payload,
);

/// Persistent authenticated WebSocket client for /api/v1/ws/device with heartbeat & backoff reconnect.
class DeviceWsClient {
  final DeviceIdentity identity;
  final DeviceWsMessageHandler onMessage;
  final void Function()? onConnected;
  final bool allowRemoteShell;

  static bool mayDispatchCommand(
    String type,
    Map<String, dynamic> payload, {
    required bool authenticatedCoreTransport,
    required bool allowRemoteShell,
  }) {
    if (type.startsWith('shell_')) {
      return authenticatedCoreTransport && allowRemoteShell;
    }
    if (authenticatedCoreTransport) return true;
    // These are notifications only: the playback path independently verifies
    // the signed manifest before it can change what is shown.
    return type == 'manifest_update' ||
        (type == 'command' &&
            const {
              'refresh_manifest',
              'sync',
            }.contains(payload['command'] ?? payload['action']));
  }

  final Map<String, dynamic>? Function()? audioTelemetryProvider;
  RelayTunnelClient? _relayTunnel;

  WebSocket? _ws;
  bool _relayVirtualConnected = false;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  bool _disposed = false;
  int _backoffSec = 2;

  DeviceWsClient({
    required this.identity,
    required this.onMessage,
    this.onConnected,
    this.allowRemoteShell = false,
    this.audioTelemetryProvider,
    RelayTunnelClient? relayTunnel,
  }) : _relayTunnel = relayTunnel;

  bool get isConnected =>
      (_ws != null && _ws!.readyState == WebSocket.open) ||
      (_relayVirtualConnected && (_relayTunnel?.isConnected ?? false));

  Uri? buildWsUri() {
    final rawBase =
        (identity.serverUrl != null && identity.serverUrl!.trim().isNotEmpty)
        ? identity.serverUrl!.trim()
        : identity.relayUrl?.trim();
    if (rawBase == null || rawBase.isEmpty) return null;
    final parsed = Uri.parse(rawBase);
    final scheme = parsed.scheme == 'https' || parsed.scheme == 'wss'
        ? 'wss'
        : 'ws';
    final useRelay =
        identity.serverUrl == null || identity.serverUrl!.trim().isEmpty;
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

  bool get _hasDirectServer =>
      identity.serverUrl != null && identity.serverUrl!.trim().isNotEmpty;

  bool get _hasRelay =>
      (identity.relayUrl ?? '').trim().isNotEmpty &&
      (identity.serverId ?? '').trim().isNotEmpty;

  Future<void> connect() async {
    if (_disposed || identity.deviceId == null) return;

    final ts = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    const directPath = '/api/v1/ws/device';

    if (_hasDirectServer) {
      final uri = buildWsUri();
      if (uri != null && !uri.path.contains('/ws/client')) {
        try {
          final sig = await SignageCrypto.signDeviceRequest(
            ed25519SeedB64: identity.ed25519SeedB64,
            method: 'GET',
            path: uri.path.isNotEmpty ? uri.path : directPath,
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
          _relayVirtualConnected = false;
          _backoffSec = 2;
          _startHeartbeat();

          ws.listen(
            (raw) => _handleRawFrame(
              raw,
              authenticatedCoreTransport: uri.scheme == 'wss',
            ),
            onDone: _scheduleReconnect,
            onError: (_) => _scheduleReconnect(),
            cancelOnError: true,
          );
          onConnected?.call();
          return;
        } catch (_) {
          if (!_hasRelay) {
            _scheduleReconnect();
            return;
          }
        }
      }
    }

    if (_hasRelay) {
      try {
        _relayTunnel ??= RelayTunnelClient(
          relayUrl: identity.relayUrl!.trim(),
          serverId: identity.serverId!.trim(),
          identity: identity,
        );
        final sig = await SignageCrypto.signDeviceRequest(
          ed25519SeedB64: identity.ed25519SeedB64,
          method: 'GET',
          path: directPath,
          timestampSec: ts,
        );
        final opened = await _relayTunnel!.openVirtualWebSocket(
          path: directPath,
          headers: {
            'X-Device-ID': identity.deviceId!,
            'X-Device-Timestamp': ts.toString(),
            'X-Device-Signature': sig,
          },
          onMessage: (raw) =>
              _handleRawFrame(raw, authenticatedCoreTransport: false),
          onClosed: _scheduleReconnect,
        );
        if (opened) {
          _relayVirtualConnected = true;
          _backoffSec = 2;
          _startHeartbeat();
          onConnected?.call();
          return;
        }
      } catch (_) {}
    }
    _scheduleReconnect();
  }

  void _handleRawFrame(
    dynamic raw, {
    required bool authenticatedCoreTransport,
  }) {
    try {
      final decoded = jsonDecode(raw.toString()) as Map<String, dynamic>;
      final typ = decoded['type'] as String? ?? '';
      final payload =
          (decoded['payload'] as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      if (typ.isNotEmpty &&
          mayDispatchCommand(
            typ,
            payload,
            authenticatedCoreTransport: authenticatedCoreTransport,
            allowRemoteShell: allowRemoteShell,
          )) {
        onMessage(typ, payload);
      }
    } catch (_) {
      // Ignore malformed incoming frame
    }
  }

  void sendHeartbeatNow() {
    final audioTel = audioTelemetryProvider?.call();
    sendJson('heartbeat', {
      'ts_utc': DateTime.now().toUtc().toIso8601String(),
      'app_version': kPlayerAppVersion,
      'audio_telemetry': ?audioTel,
    });
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      sendHeartbeatNow();
    });
  }

  void sendJson(String type, Map<String, dynamic> payload) {
    final encoded = jsonEncode({
      'type': type,
      'timestamp_utc': DateTime.now().toUtc().toIso8601String(),
      'payload': payload,
    });
    final ws = _ws;
    if (ws != null && ws.readyState == WebSocket.open) {
      ws.add(encoded);
      return;
    }
    if (_relayVirtualConnected && _relayTunnel != null) {
      unawaited(_relayTunnel!.sendVirtualWebSocketMessage(encoded));
    }
  }

  void _scheduleReconnect() {
    _heartbeatTimer?.cancel();
    _ws = null;
    _relayVirtualConnected = false;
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
    _relayVirtualConnected = false;
    await _relayTunnel?.close();
  }
}
