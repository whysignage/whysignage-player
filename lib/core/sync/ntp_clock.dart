import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Pure-Dart SNTP v4 clock client with 50ms drift warning threshold (Req. 15).
class NtpClock {
  static const int driftWarningThresholdMs = 50;
  static const int _ntpEpochOffsetSec = 2208988800;

  int _offsetMs = 0;
  bool _synchronized = false;
  DateTime? _lastMeasuredAt;
  String _lastServerSpec = 'pool.ntp.org:123';

  int get offsetMs => _offsetMs;
  bool get isSynchronized => _synchronized;
  bool get hasDriftWarning => _offsetMs.abs() > driftWarningThresholdMs;
  DateTime? get lastMeasuredAt => _lastMeasuredAt;
  String get lastServerSpec => _lastServerSpec;

  int nowUtcMs() => DateTime.now().toUtc().millisecondsSinceEpoch + _offsetMs;

  void applyExternalOffset(int offsetMs) {
    _offsetMs = offsetMs;
    _synchronized = true;
    _lastMeasuredAt = DateTime.now().toUtc();
  }

  /// Parses `host`, `host:port`, `[ipv6]:port`, or `ntp://host:port` into `(host, port)`.
  static ({String host, int port}) parseHostPort(
    String rawSpec, {
    String defaultHost = 'pool.ntp.org',
    int defaultPort = 123,
  }) {
    var spec = rawSpec.trim();
    if (spec.isEmpty) {
      return (host: defaultHost, port: defaultPort);
    }
    if (spec.startsWith('ntp://')) {
      spec = spec.substring('ntp://'.length);
    } else if (spec.startsWith('sntp://')) {
      spec = spec.substring('sntp://'.length);
    }
    spec = spec.split('/').first.trim();
    if (spec.isEmpty) {
      return (host: defaultHost, port: defaultPort);
    }
    if (spec.startsWith('[')) {
      final closeIdx = spec.indexOf(']');
      if (closeIdx > 1) {
        final host = spec.substring(1, closeIdx);
        var port = defaultPort;
        if (closeIdx + 1 < spec.length && spec[closeIdx + 1] == ':') {
          final parsed = int.tryParse(spec.substring(closeIdx + 2));
          if (parsed != null && parsed > 0 && parsed <= 65535) {
            port = parsed;
          }
        }
        return (host: host, port: port);
      }
    }
    final colonIdx = spec.lastIndexOf(':');
    if (colonIdx > 0 && !spec.substring(0, colonIdx).contains(':')) {
      final parsed = int.tryParse(spec.substring(colonIdx + 1));
      if (parsed != null && parsed > 0 && parsed <= 65535) {
        return (host: spec.substring(0, colonIdx), port: parsed);
      }
    }
    return (host: spec, port: defaultPort);
  }

  Future<int> syncFromSpec(String rawSpec) {
    final parsed = parseHostPort(rawSpec);
    _lastServerSpec = '${parsed.host}:${parsed.port}';
    return sync(server: parsed.host, port: parsed.port);
  }

  Future<int> sync({String server = 'pool.ntp.org', int port = 123}) async {
    final addrs = await InternetAddress.lookup(server);
    if (addrs.isEmpty) {
      throw const SocketException('NTP lookup returned no addresses');
    }
    final targetAddr = addrs.first;
    final bindAddr = targetAddr.type == InternetAddressType.IPv6
        ? InternetAddress.anyIPv6
        : InternetAddress.anyIPv4;
    final socket = await RawDatagramSocket.bind(bindAddr, 0);
    try {
      final packet = Uint8List(48);
      packet[0] = 0x23; // LI=0, VN=4, Mode=3 (Client)

      final t1 = DateTime.now().toUtc();
      _encodeTimestamp(packet, 40, t1);
      socket.send(packet, targetAddr, port);

      final completer = Completer<int>();
      final sub = socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket.receive();
          if (dg != null && dg.data.length >= 48) {
            final stratum = dg.data[1];
            if (stratum == 0) {
              if (!completer.isCompleted) {
                completer.completeError(
                  const SocketException('SNTP Stratum 0 Kiss-o\'-Death packet rejected'),
                );
              }
              return;
            }
            final t4 = DateTime.now().toUtc();
            final t2 = _decodeTimestamp(dg.data, 32);
            final t3 = _decodeTimestamp(dg.data, 40);
            final measuredOffset =
                ((t2.difference(t1).inMicroseconds + t3.difference(t4).inMicroseconds) / 2000)
                    .round();
            if (_synchronized && (measuredOffset - _offsetMs).abs() <= 500) {
              // Slew small drift adjustments smoothly rather than stepping abruptly.
              final delta = measuredOffset - _offsetMs;
              final step = delta.abs() <= 20 ? delta : (delta * 0.25).round();
              _offsetMs += step;
            } else {
              _offsetMs = measuredOffset;
            }
            _synchronized = true;
            _lastMeasuredAt = t4;
            if (!completer.isCompleted) {
              completer.complete(_offsetMs);
            }
          }
        }
      });

      try {
        return await completer.future.timeout(const Duration(seconds: 3));
      } finally {
        await sub.cancel();
      }
    } finally {
      socket.close();
    }
  }

  static void _encodeTimestamp(Uint8List buf, int offset, DateTime dt) {
    final totalMs = dt.millisecondsSinceEpoch;
    final secs = (totalMs ~/ 1000) + _ntpEpochOffsetSec;
    final remMs = totalMs % 1000;
    final frac = ((remMs * 1000000) << 32) ~/ 1000000000;
    final bd = ByteData.sublistView(buf);
    bd.setUint32(offset, secs);
    bd.setUint32(offset + 4, frac);
  }

  static DateTime _decodeTimestamp(Uint8List buf, int offset) {
    final bd = ByteData.sublistView(buf);
    final secs = bd.getUint32(offset);
    final frac = bd.getUint32(offset + 4);
    final unixSec = secs - _ntpEpochOffsetSec;
    final us = (frac * 1000000) >> 32;
    return DateTime.fromMillisecondsSinceEpoch(unixSec * 1000 + (us ~/ 1000), isUtc: true);
  }
}
