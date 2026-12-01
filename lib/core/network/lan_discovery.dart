import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

class LanDiscoveredServer {
  final String serverId;
  final String serverUrl;
  final String hostname;
  final int port;

  const LanDiscoveredServer({
    required this.serverId,
    required this.serverUrl,
    this.hostname = '',
    required this.port,
  });
}

/// Computes unique directed `/24` IPv4 subnet broadcast targets from local active interfaces.
List<InternetAddress> buildDirectedBroadcastAddresses(
  List<NetworkInterface> interfaces,
) {
  final seen = <String>{'127.0.0.1', '255.255.255.255'};
  final out = <InternetAddress>[];
  for (final iface in interfaces) {
    for (final addr in iface.addresses) {
      if (addr.type != InternetAddressType.IPv4 || addr.isLoopback) {
        continue;
      }
      final raw = addr.rawAddress;
      if (raw.length != 4) continue;
      // Skip link-local 169.254.x.x
      if (raw[0] == 169 && raw[1] == 254) continue;
      final bcast = '${raw[0]}.${raw[1]}.${raw[2]}.255';
      if (seen.add(bcast)) {
        final parsed = InternetAddress.tryParse(bcast);
        if (parsed != null) out.add(parsed);
      }
    }
  }
  return out;
}

/// Discovers a WhySignage server on the local network using only its [serverId].
class LanServerDiscovery {
  static const String protocolVersion = 'whysignage-lan-v1';
  static const int defaultDiscoveryPort = 47891;

  final int discoveryPort;
  final Duration timeout;
  final http.Client? _httpClient;
  final bool enableUdp;
  final List<int> fallbackLocalPorts;

  const LanServerDiscovery({
    this.discoveryPort = defaultDiscoveryPort,
    this.timeout = const Duration(milliseconds: 1800),
    http.Client? httpClient,
    this.enableUdp = true,
    this.fallbackLocalPorts = const [8080, 8090],
  }) : _httpClient = httpClient;

  static String _randomNonce() {
    final rng = Random.secure();
    final bytes = List<int>.generate(8, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<LanDiscoveredServer?> discoverByServerId(String serverId) async {
    final targetId = serverId.trim().toLowerCase();
    if (targetId.isEmpty) return null;

    final client = _httpClient ?? http.Client();
    final ownsClient = _httpClient == null;
    try {
      if (enableUdp) {
        final udpFound = await _discoverViaUdp(targetId, client);
        if (udpFound != null) {
          return udpFound;
        }
      }
      if (fallbackLocalPorts.isNotEmpty) {
        return await _probeLoopbackHttpFallback(targetId, client);
      }
      return null;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  Future<LanDiscoveredServer?> _discoverViaUdp(
    String targetId,
    http.Client client,
  ) async {
    RawDatagramSocket? socket;
    StreamSubscription<RawSocketEvent>? sub;
    Timer? retransmitTimer;
    Timer? deadlineTimer;
    final completer = Completer<LanDiscoveredServer?>();
    var verifying = 0;

    void finish(LanDiscoveredServer? result) {
      if (!completer.isCompleted) {
        completer.complete(result);
      }
    }

    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      final nonce = _randomNonce();
      final probeBytes = utf8.encode(jsonEncode({
        'type': 'discover',
        'protocol': protocolVersion,
        'server_id': targetId,
        'nonce': nonce,
      }));

      final targets = <InternetAddress>[
        InternetAddress.loopbackIPv4,
        InternetAddress('255.255.255.255'),
      ];
      try {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
          includeLoopback: false,
        );
        targets.addAll(buildDirectedBroadcastAddresses(interfaces));
      } catch (_) {}

      void sendProbes() {
        final sock = socket;
        if (sock == null || completer.isCompleted) return;
        for (final addr in targets) {
          try {
            sock.send(probeBytes, addr, discoveryPort);
          } catch (_) {}
        }
      }

      sub = socket.listen(
        (event) async {
          if (event != RawSocketEvent.read || completer.isCompleted) return;
          final datagram = socket?.receive();
          if (datagram == null) return;
          try {
            final parsed = jsonDecode(utf8.decode(datagram.data)) as Map<String, dynamic>;
            if (parsed['type'] != 'offer' ||
                parsed['protocol'] != protocolVersion ||
                parsed['nonce'] != nonce ||
                (parsed['server_id'] as String? ?? '').trim().toLowerCase() !=
                    targetId) {
              return;
            }
            final port = (parsed['port'] as num?)?.toInt() ?? 0;
            if (port <= 0 || port > 65535) return;
            final scheme =
                (parsed['scheme'] as String?)?.trim().toLowerCase() == 'https'
                    ? 'https'
                    : 'http';
            final hostname = parsed['hostname'] as String? ?? '';
            final rawIps = (parsed['ips'] as List<dynamic>? ?? const [])
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList();

            final candidates = <String>{
              '$scheme://${datagram.address.address}:$port',
              for (final ip in rawIps) '$scheme://$ip:$port',
            };

            verifying++;
            try {
              for (final baseUrl in candidates) {
                if (completer.isCompleted) return;
                if (await _verifyHttpDiscovery(client, baseUrl, targetId)) {
                  finish(LanDiscoveredServer(
                    serverId: targetId,
                    serverUrl: baseUrl,
                    hostname: hostname,
                    port: port,
                  ));
                  return;
                }
              }
            } finally {
              verifying--;
            }
          } catch (_) {
            // Ignore malformed UDP datagrams
          }
        },
        onError: (_) => finish(null),
      );

      sendProbes();
      retransmitTimer = Timer(const Duration(milliseconds: 350), sendProbes);
      deadlineTimer = Timer(timeout, () async {
        // Allow brief in-flight HTTP verification to settle if an offer just arrived.
        var waitTicks = 0;
        while (verifying > 0 && !completer.isCompleted && waitTicks < 10) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          waitTicks++;
        }
        finish(null);
      });

      return await completer.future;
    } catch (_) {
      return null;
    } finally {
      retransmitTimer?.cancel();
      deadlineTimer?.cancel();
      await sub?.cancel();
      socket?.close();
    }
  }

  Future<LanDiscoveredServer?> _probeLoopbackHttpFallback(
    String targetId,
    http.Client client,
  ) async {
    final checks = fallbackLocalPorts.map((port) async {
      final baseUrl = 'http://127.0.0.1:$port';
      final ok = await _verifyHttpDiscovery(
        client,
        baseUrl,
        targetId,
        requestTimeout: const Duration(milliseconds: 600),
      );
      if (!ok) return null;
      return LanDiscoveredServer(
        serverId: targetId,
        serverUrl: baseUrl,
        port: port,
      );
    });
    final results = await Future.wait(checks);
    for (final found in results) {
      if (found != null) return found;
    }
    return null;
  }

  Future<bool> _verifyHttpDiscovery(
    http.Client client,
    String baseUrl,
    String targetId, {
    Duration requestTimeout = const Duration(milliseconds: 1200),
  }) async {
    try {
      final uri = Uri.parse(baseUrl).replace(
        path: '/api/v1/public/discovery',
        queryParameters: {'server_id': targetId},
      );
      final resp = await client.get(uri).timeout(requestTimeout);
      if (resp.statusCode != 200) return false;
      final body = jsonDecode(resp.body) as Map<String, dynamic>;
      return body['matched'] == true &&
          (body['server_id'] as String? ?? '').trim().toLowerCase() == targetId;
    } catch (_) {
      return false;
    }
  }
}
