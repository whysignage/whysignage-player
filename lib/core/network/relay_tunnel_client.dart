import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../crypto/signage_crypto.dart';
import '../models/device_identity.dart';

class TunnelHttpResponse {
  final int statusCode;
  final Map<String, String> headers;
  final Uint8List body;

  const TunnelHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
  });
}

class _ChunkAccumulator {
  final int totalChunks;
  int statusCode = 500;
  Map<String, String> headers = const {};
  final Map<int, Uint8List> parts = {};

  _ChunkAccumulator(this.totalChunks);

  bool get isComplete => parts.length >= totalChunks;

  Uint8List assembleBytes() {
    final builder = BytesBuilder(copy: false);
    for (var i = 0; i < totalChunks; i++) {
      final chunk = parts[i];
      if (chunk != null) builder.add(chunk);
    }
    return builder.takeBytes();
  }
}

/// E2E encrypted X25519 + ChaCha20-Poly1305 client connecting via Server ID through whysignage-relay.
class RelayTunnelClient {
  final String relayUrl;
  final String serverId;
  final DeviceIdentity identity;

  WebSocketChannel? _channel;
  SecretKey? _sessionKey;
  String? _sessionId;
  final Map<String, Completer<TunnelHttpResponse>> _pending = {};
  final Map<String, _ChunkAccumulator> _chunkedResponses = {};
  StreamSubscription<dynamic>? _sub;
  void Function(String raw)? _virtualWsOnMessage;
  void Function()? _virtualWsOnClosed;
  bool _virtualWsOpen = false;

  RelayTunnelClient({
    required this.relayUrl,
    required this.serverId,
    required this.identity,
  });

  bool get isConnected => _sessionKey != null && _sessionId != null;

  Future<void> connect() async {
    var base = relayUrl.trim();
    if (base.startsWith('http://')) {
      base = 'ws://${base.substring(7)}';
    } else if (base.startsWith('https://')) {
      base = 'wss://${base.substring(8)}';
    }
    final wsUri = Uri.parse(base).replace(
      path: '/ws/client',
      queryParameters: {'server_id': serverId.trim().toLowerCase()},
    );

    _channel = WebSocketChannel.connect(wsUri)..ready.ignore();
    final readyCompleter = Completer<Map<String, dynamic>>()..future.ignore();
    final ackCompleter = Completer<Map<String, dynamic>>()..future.ignore();

    _sub = _channel!.stream.listen(
      (raw) async {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        final type = msg['type'] as String? ?? '';
        switch (type) {
          case 'session_ready':
            if (!readyCompleter.isCompleted) readyCompleter.complete(msg);
            break;
          case 'session_unavailable':
            if (!readyCompleter.isCompleted) {
              readyCompleter.completeError(StateError('Server ID unavailable on relay'));
            }
            break;
          case 'server_handshake_ack':
            if (!ackCompleter.isCompleted) ackCompleter.complete(msg);
            break;
          case 'relay_data':
            await _handleRelayData(msg);
            break;
        }
      },
      onError: (Object err) {
        if (!readyCompleter.isCompleted) readyCompleter.completeError(err);
        if (!ackCompleter.isCompleted) ackCompleter.completeError(err);
        if (_virtualWsOpen) {
          _virtualWsOpen = false;
          _virtualWsOnClosed?.call();
        }
      },
      onDone: () {
        if (_virtualWsOpen) {
          _virtualWsOpen = false;
          _virtualWsOnClosed?.call();
        }
      },
    );

    final ready = await readyCompleter.future.timeout(const Duration(seconds: 8));
    _sessionId = ready['session_id'] as String?;

    _channel!.sink.add(jsonEncode({
      'type': 'client_handshake',
      'client_x25519_b64': identity.x25519PublicB64,
    }));

    final ack = await ackCompleter.future.timeout(const Duration(seconds: 8));
    final serverX25519 = ack['server_x25519_b64'] as String? ?? '';
    final pinnedPubB64 = (identity.pinnedServerPubEd25519B64 ?? '').trim();
    if (pinnedPubB64.isNotEmpty) {
      final sigB64 = (ack['signature_b64'] as String? ?? '').trim();
      if (sigB64.isEmpty) {
        throw StateError('Relay server handshake missing Ed25519 signature');
      }
      final signedMsg = utf8.encode(
        'whysignage-x25519:${serverId.trim().toLowerCase()}:$_sessionId:$serverX25519',
      );
      final okSig = await SignageCrypto.verifyEd25519Bytes(
        messageBytes: signedMsg,
        signatureBytes: base64Decode(sigB64),
        publicKeyBytes: base64Decode(pinnedPubB64),
      );
      if (!okSig) {
        throw StateError('Relay server X25519 signature invalid');
      }
    }
    _sessionKey = await SignageCrypto.deriveSessionKey(
      localX25519PrivateB64: identity.x25519PrivateB64,
      remoteX25519PublicB64: serverX25519,
      salt: utf8.encode(_sessionId!),
      info: 'whysignage-relay-e2e-v1',
    );
  }

  Future<TunnelHttpResponse> request({
    required String method,
    required String path,
    Map<String, String> headers = const {},
    List<int> body = const [],
    String? frameClass,
  }) =>
      requestWithTimeout(
        method: method,
        path: path,
        headers: headers,
        body: body,
        frameClass: frameClass,
      );

  Future<TunnelHttpResponse> requestWithTimeout({
    required String method,
    required String path,
    Map<String, String> headers = const {},
    List<int> body = const [],
    String? frameClass,
    Duration? timeout,
  }) async {
    if (!isConnected) {
      await connect();
    }
    final reqId = 'req-${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<TunnelHttpResponse>();
    _pending[reqId] = completer;

    final inner = jsonEncode({
      'request_id': reqId,
      'method': method,
      'path': path,
      'headers': headers,
      if (body.isNotEmpty) 'body_b64': base64Encode(body),
    });

    final sealed = await SignageCrypto.encryptEnvelope(
      key: _sessionKey!,
      plaintext: utf8.encode(inner),
      aad: utf8.encode(_sessionId!),
    );

    final effectiveClass =
        frameClass ?? (path.contains('/blobs/') ? 'media' : 'control');
    _channel!.sink.add(jsonEncode({
      'type': 'relay_data',
      'frame_class': effectiveClass,
      'ciphertext_b64': base64Encode(sealed),
    }));

    final effectiveTimeout = timeout ??
        (effectiveClass == 'media'
            ? const Duration(seconds: 120)
            : const Duration(seconds: 15));
    return completer.future.timeout(effectiveTimeout);
  }

  Future<bool> openVirtualWebSocket({
    required String path,
    required Map<String, String> headers,
    required void Function(String raw) onMessage,
    void Function()? onClosed,
  }) async {
    _virtualWsOnMessage = onMessage;
    _virtualWsOnClosed = onClosed;
    final resp = await request(
      method: 'WS_OPEN',
      path: path,
      headers: headers,
      frameClass: 'control',
    );
    _virtualWsOpen = resp.statusCode >= 200 && resp.statusCode < 300;
    return _virtualWsOpen;
  }

  Future<void> sendVirtualWebSocketMessage(String raw) async {
    if (!_virtualWsOpen || !isConnected) return;
    final inner = jsonEncode({
      'request_id': 'wsm-${DateTime.now().microsecondsSinceEpoch}',
      'method': 'WS_MSG',
      'path': '/api/v1/ws/device',
      'body_b64': base64Encode(utf8.encode(raw)),
    });
    final sealed = await SignageCrypto.encryptEnvelope(
      key: _sessionKey!,
      plaintext: utf8.encode(inner),
      aad: utf8.encode(_sessionId!),
    );
    _channel!.sink.add(jsonEncode({
      'type': 'relay_data',
      'frame_class': 'control',
      'ciphertext_b64': base64Encode(sealed),
    }));
  }

  Future<void> closeVirtualWebSocket() async {
    _virtualWsOpen = false;
    _virtualWsOnMessage = null;
    if (!isConnected) return;
    try {
      final inner = jsonEncode({
        'request_id': 'wsc-${DateTime.now().microsecondsSinceEpoch}',
        'method': 'WS_CLOSE',
        'path': '/api/v1/ws/device',
      });
      final sealed = await SignageCrypto.encryptEnvelope(
        key: _sessionKey!,
        plaintext: utf8.encode(inner),
        aad: utf8.encode(_sessionId!),
      );
      _channel!.sink.add(jsonEncode({
        'type': 'relay_data',
        'frame_class': 'control',
        'ciphertext_b64': base64Encode(sealed),
      }));
    } catch (_) {}
  }

  /// Processes a single E2E-encrypted `relay_data` frame (also exposed for unit tests).
  Future<void> handleRelayDataForTest(Map<String, dynamic> env) => _handleRelayData(env);

  Future<void> _handleRelayData(Map<String, dynamic> env) async {
    if (_sessionKey == null || _sessionId == null) return;
    final ct = base64Decode(env['ciphertext_b64'] as String? ?? '');
    final plain = await SignageCrypto.decryptEnvelope(
      key: _sessionKey!,
      sealed: ct,
      aad: utf8.encode(_sessionId!),
    );
    final resp = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
    final reqId = resp['request_id'] as String? ?? '';
    final bodyB64 = resp['body_b64'] as String? ?? '';
    final chunkBytes = bodyB64.isEmpty ? Uint8List(0) : base64Decode(bodyB64);

    if (reqId == 'ws_push') {
      final status = (resp['status_code'] as num?)?.toInt() ?? 200;
      if (status >= 400) {
        _virtualWsOpen = false;
        _virtualWsOnClosed?.call();
      } else if (chunkBytes.isNotEmpty) {
        _virtualWsOnMessage?.call(utf8.decode(chunkBytes));
      }
      return;
    }

    final chunkTotal = (resp['chunk_total'] as num?)?.toInt() ?? 0;
    final chunkIdx = (resp['chunk_index'] as num?)?.toInt() ?? 0;
    final respHeaders = <String, String>{};
    if (resp['headers'] is Map) {
      (resp['headers'] as Map).forEach((k, v) {
        respHeaders[k.toString()] = v.toString();
      });
    }

    if (chunkTotal > 1) {
      final acc = _chunkedResponses.putIfAbsent(reqId, () => _ChunkAccumulator(chunkTotal));
      if (chunkIdx == 0) {
        acc.statusCode = (resp['status_code'] as num?)?.toInt() ?? 200;
        if (respHeaders.isNotEmpty) acc.headers = respHeaders;
      }
      acc.parts[chunkIdx] = chunkBytes;
      if (!acc.isComplete) return;
      _chunkedResponses.remove(reqId);
      final completer = _pending.remove(reqId);
      if (completer != null && !completer.isCompleted) {
        completer.complete(TunnelHttpResponse(
          statusCode: acc.statusCode,
          headers: acc.headers,
          body: acc.assembleBytes(),
        ));
      }
      return;
    }

    final completer = _pending.remove(reqId);
    if (completer == null || completer.isCompleted) return;
    completer.complete(
      TunnelHttpResponse(
        statusCode: (resp['status_code'] as num?)?.toInt() ?? 500,
        headers: respHeaders,
        body: chunkBytes,
      ),
    );
  }

  /// Seeds an in-memory session key & ID (for unit tests without a live socket).
  void debugSeedSession(SecretKey key, String sessionId) {
    _sessionKey = key;
    _sessionId = sessionId;
  }

  Completer<TunnelHttpResponse> debugRegisterPending(String reqId) {
    final c = Completer<TunnelHttpResponse>();
    _pending[reqId] = c;
    return c;
  }

  Future<void> close() async {
    await closeVirtualWebSocket();
    await _sub?.cancel();
    await _channel?.sink.close();
  }
}
