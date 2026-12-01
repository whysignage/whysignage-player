import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';

void _writeNtpTimestamp(Uint8List buf, int offset, DateTime dt) {
  const ntpEpochOffsetSec = 2208988800;
  final totalMs = dt.millisecondsSinceEpoch;
  final secs = (totalMs ~/ 1000) + ntpEpochOffsetSec;
  final remMs = totalMs % 1000;
  final frac = ((remMs * 1000000) << 32) ~/ 1000000000;
  final bd = ByteData.sublistView(buf);
  bd.setUint32(offset, secs);
  bd.setUint32(offset + 4, frac);
}

void main() {
  group('v2.10 NtpClock custom host:port parsing & syncFromSpec', () {
    test('parseHostPort handles empty, host only, host:port, scheme and IPv6', () {
      expect(NtpClock.parseHostPort(''), equals((host: 'pool.ntp.org', port: 123)));
      expect(NtpClock.parseHostPort('time.cloudflare.com'), equals((host: 'time.cloudflare.com', port: 123)));
      expect(NtpClock.parseHostPort('127.0.0.1:1123'), equals((host: '127.0.0.1', port: 1123)));
      expect(NtpClock.parseHostPort('ntp://192.168.1.10:1123'), equals((host: '192.168.1.10', port: 1123)));
      expect(NtpClock.parseHostPort('[::1]:1123'), equals((host: '::1', port: 1123)));
    });

    test('syncFromSpec synchronizes against custom UDP port', () async {
      final mockSntp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(mockSntp.close);

      final sub = mockSntp.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = mockSntp.receive();
          if (dg != null && dg.data.length >= 48) {
            final reply = Uint8List(48);
            reply[0] = 0x24; // LI=0, VN=4, Mode=4 (Server)
            reply[1] = 1;
            final now = DateTime.now().toUtc();
            _writeNtpTimestamp(reply, 32, now);
            _writeNtpTimestamp(reply, 40, now);
            mockSntp.send(reply, dg.address, dg.port);
          }
        }
      });
      addTearDown(sub.cancel);

      final clock = NtpClock();
      final spec = '127.0.0.1:${mockSntp.port}';
      final offset = await clock.syncFromSpec(spec);
      expect(clock.isSynchronized, isTrue);
      expect(clock.lastServerSpec, equals(spec));
      expect(offset.abs(), lessThan(2000));
    });
  });
}
