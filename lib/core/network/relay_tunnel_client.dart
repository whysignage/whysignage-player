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

/// E2E encrypted X25519 + ChaCha20-Poly1305 client connecting via Server ID through whysignage-relay.
class RelayTunnelClient {
  final String relayUrl;
  final String serverId;
  final DeviceIdentity identity;

  WebSocketChannel? _channel;
  SecretKey? _sessionKey;
  String? _sessionId;
  final Map<String, Completer<TunnelHttpResponse>> _pending = {};
  StreamSubscription<dynamic>? _sub;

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

    _channel = WebSocketChannel.connect(wsUri);
    final readyCompleter = Completer<Map<String, dynamic>>();
    final ackCompleter = Completer<Map<String, dynamic>>();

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

    return completer.future.timeout(const Duration(seconds: 15));
  }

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
    final completer = _pending.remove(reqId);
    if (completer == null || completer.isCompleted) return;

    final bodyB64 = resp['body_b64'] as String? ?? '';
    final respHeaders = <String, String>{};
    if (resp['headers'] is Map) {
      (resp['headers'] as Map).forEach((k, v) {
        respHeaders[k.toString()] = v.toString();
      });
    }
    completer.complete(
      TunnelHttpResponse(
        statusCode: (resp['status_code'] as num?)?.toInt() ?? 500,
        headers: respHeaders,
        body: bodyB64.isEmpty ? Uint8List(0) : base64Decode(bodyB64),
      ),
    );
  }

  Future<void> close() async {
    await _sub?.cancel();
    await _channel?.sink.close();
  }
}
