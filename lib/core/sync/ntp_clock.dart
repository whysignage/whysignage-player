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

  int get offsetMs => _offsetMs;
  bool get isSynchronized => _synchronized;
  bool get hasDriftWarning => _offsetMs.abs() > driftWarningThresholdMs;
  DateTime? get lastMeasuredAt => _lastMeasuredAt;

  int nowUtcMs() => DateTime.now().toUtc().millisecondsSinceEpoch + _offsetMs;

  void applyExternalOffset(int offsetMs) {
    _offsetMs = offsetMs;
    _synchronized = true;
    _lastMeasuredAt = DateTime.now().toUtc();
  }

  Future<int> sync({String server = 'pool.ntp.org', int port = 123}) async {
    final addrs = await InternetAddress.lookup(server);
    if (addrs.isEmpty) {
      throw const SocketException('NTP lookup returned no addresses');
    }
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      final packet = Uint8List(48);
      packet[0] = 0x23; // LI=0, VN=4, Mode=3 (Client)

      final t1 = DateTime.now().toUtc();
      _encodeTimestamp(packet, 40, t1);
      socket.send(packet, addrs.first, port);

      final completer = Completer<int>();
      final sub = socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket.receive();
          if (dg != null && dg.data.length >= 48) {
            final t4 = DateTime.now().toUtc();
            final t2 = _decodeTimestamp(dg.data, 32);
            final t3 = _decodeTimestamp(dg.data, 40);
            final offset =
                ((t2.difference(t1).inMicroseconds + t3.difference(t4).inMicroseconds) / 2000)
                    .round();
            _offsetMs = offset;
            _synchronized = true;
            _lastMeasuredAt = t4;
            if (!completer.isCompleted) {
              completer.complete(offset);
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
