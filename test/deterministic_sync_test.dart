import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/sync/deterministic_sync.dart';

void main() {
  group('DeterministicSyncEngine parity with Go pkg/protocol/sync_test.go', () {
    const items = [
      SyncItem(id: 'clip-a', durationMs: 10000),
      SyncItem(id: 'clip-b', durationMs: 15000),
      SyncItem(id: 'clip-c', durationMs: 5000),
    ];
    const anchor = 1767225600000;

    test('resolves exact item index, seek offset, wrap-around, and prebuffer window', () {
      final st1 = DeterministicSyncEngine.computePlaybackState(
        nowUtcMs: anchor + 12500,
        epochAnchorMs: anchor,
        items: items,
        prebufferWindowMs: 2000,
      );
      expect(st1.cycleDurationMs, 30000);
      expect(st1.itemIndex, 1);
      expect(st1.seekOffsetMs, 2500);
      expect(st1.remainingMs, 12500);
      expect(st1.shouldPrebuffer, false);

      final st2 = DeterministicSyncEngine.computePlaybackState(
        nowUtcMs: anchor + 30000 * 42 + 28500,
        epochAnchorMs: anchor,
        items: items,
        prebufferWindowMs: 2000,
      );
      expect(st2.itemIndex, 2);
      expect(st2.seekOffsetMs, 3500);
      expect(st2.remainingMs, 1500);
      expect(st2.nextItemIndex, 0);
      expect(st2.shouldPrebuffer, true);

      final st3 = DeterministicSyncEngine.computePlaybackState(
        nowUtcMs: anchor - 2000,
        epochAnchorMs: anchor,
        items: items,
        prebufferWindowMs: 2000,
      );
      expect(st3.cyclePositionMs, 28000);
      expect(st3.itemIndex, 2);
      expect(st3.seekOffsetMs, 3000);
    });

    test('clamps playback rate micro-corrections to [0.995, 1.005]', () {
      expect(
        DeterministicSyncEngine.computePlaybackRate(actualOffsetMs: 1000, expectedOffsetMs: 1030),
        1.0,
      );
      expect(
        DeterministicSyncEngine.computePlaybackRate(actualOffsetMs: 1000, expectedOffsetMs: 1100),
        1.005,
      );
      expect(
        DeterministicSyncEngine.computePlaybackRate(actualOffsetMs: 1100, expectedOffsetMs: 1000),
        0.995,
      );
    });
  });
}
