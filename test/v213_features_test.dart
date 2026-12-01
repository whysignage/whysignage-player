import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/triggers/hardware_trigger_watcher.dart';

void main() {
  test('OfflineCache.startTamperWatch detects external file modification and quarantines blob', () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws-tamper-watch-');
    final cache = OfflineCache(tmpDir);
    addTearDown(() async {
      await cache.stopTamperWatch();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });
    try {
      final origBytes = utf8.encode('verified-signage-asset-v213');
      final expectedHash = SignageCrypto.sha256Hex(origBytes);
      final blobFile = await cache.storeVerifiedBytes(expectedHash, origBytes);

      final completer = Completer<Map<String, String>>();
      await cache.startTamperWatch(
        onBlobTampered: (sha, actual, qPath) async {
          if (!completer.isCompleted) {
            completer.complete({
              'expected': sha,
              'actual': actual,
              'quarantine': qPath,
            });
          }
        },
      );
      expect(cache.isTamperWatchActive, isTrue);

      // Wait briefly for OS directory watch subscription to become active, then tamper externally.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await blobFile.writeAsBytes(utf8.encode('tampered-payload'), flush: true);

      final res = await completer.future.timeout(const Duration(seconds: 5));
      expect(res['expected'], expectedHash);
      expect(res['actual'], isNot(expectedHash));
      expect(await blobFile.exists(), isFalse);
      expect(await File(res['quarantine']!).exists(), isTrue);
    } finally {
      await cache.stopTamperWatch();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    }
  });

  test('parseHardwareTriggerConfig parses CLI and env GPIO/Serial flags with CLI precedence', () {
    final cfg = parseHardwareTriggerConfig(
      args: [
        '--gpio=btn1:/sys/class/gpio/gpio17/value',
        '--serial=/dev/ttyUSB0',
      ],
      env: {
        'WHYSIGNAGE_GPIO': 'btn1:/old/path,door:/sys/class/gpio/gpio27/value',
        'WHYSIGNAGE_SERIAL': '/dev/ttyACM0,/dev/ttyUSB0',
      },
    );

    expect(cfg.gpioPaths['btn1'], '/sys/class/gpio/gpio17/value');
    expect(cfg.gpioPaths['door'], '/sys/class/gpio/gpio27/value');
    expect(cfg.serialPaths, ['/dev/ttyACM0', '/dev/ttyUSB0']);
  });

  test('HardwareTriggerWatcher.watchSerialDevice emits parsed triggers from serial device file', () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws-hw-serial-');
    final serialFile = File('${tmpDir.path}/tty.log');
    await serialFile.writeAsString('GPIO:btn2=1\nTRIGGER:PROMO_99\n');

    final events = <HardwareTriggerEvent>[];
    final done = Completer<void>();
    final watcher = HardwareTriggerWatcher(
      onTrigger: (ev) {
        events.add(ev);
        if (events.length >= 2 && !done.isCompleted) {
          done.complete();
        }
      },
    );
    try {
      final attached = await watcher.watchSerialDevice(serialFile.path);
      expect(attached, isTrue);
      expect(await watcher.watchSerialDevice('${tmpDir.path}/missing'), isFalse);

      await done.future.timeout(const Duration(seconds: 3));
      expect(events[0].channel, 'btn2');
      expect(events[0].value, '1');
      expect(events[1].value, 'PROMO_99');
    } finally {
      await watcher.dispose();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    }
  });
}
