import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/triggers/local_trigger_listener.dart';

void main() {
  test('triggers callback only on rapid HID scanner burst and ignores slow human typing',
      () {
    final scans = <String>[];
    final listener = LocalTriggerListener(
      maxInterKeyMs: 60,
      minLength: 4,
      onScan: scans.add,
    );

    // Slow typing (250ms apart) should reset buffer before final Enter
    var t = DateTime.utc(2026, 11, 26, 14, 0, 0);
    for (final ch in ['B', 'C', 'D']) {
      listener.handleKey(character: ch, timestamp: t);
      t = t.add(const Duration(milliseconds: 250));
    }
    listener.handleKey(character: '1', timestamp: t);
    t = t.add(const Duration(milliseconds: 250));
    listener.handleKey(isEnter: true, timestamp: t);
    expect(scans, isEmpty);

    // Fast HID scanner burst (15ms per key)
    var fast = DateTime.utc(2026, 11, 26, 14, 1, 0);
    for (final ch in 'SKU-889123'.split('')) {
      listener.handleKey(character: ch, timestamp: fast);
      fast = fast.add(const Duration(milliseconds: 15));
    }
    listener.handleKey(isEnter: true, timestamp: fast);

    expect(scans, ['SKU-889123']);
  });
}
