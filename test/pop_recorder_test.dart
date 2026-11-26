import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/analytics/pop_recorder.dart';

void main() {
  test('PopRecorder persists queues offline and clears on flush', () async {
    final tmp = await Directory.systemTemp.createTemp('ws_pop_');
    addTearDown(() => tmp.delete(recursive: true));

    final rec1 = PopRecorder(tmp);
    await rec1.recordProofOfPlay(
      const ProofOfPlayEntry(
        deviceId: 'dev-1',
        zoneId: 'z1',
        mediaId: 'med-1',
        filename: 'spot.mp4',
        startedAtUtc: '2026-11-26T12:00:00Z',
        endedAtUtc: '2026-11-26T12:00:15Z',
        playedMs: 15000,
      ),
    );
    await rec1.recordInteraction(
      const TouchInteractionEntry(
        deviceId: 'dev-1',
        zoneId: 'z2',
        eventType: 'tap',
        occurredAtUtc: '2026-11-26T12:00:05Z',
      ),
    );

    // Simulate process restart loading from disk
    final rec2 = PopRecorder(tmp);
    await rec2.load();
    expect(rec2.pendingPop.length, 1);
    expect(rec2.pendingInteractions.length, 1);

    final sentPop = <ProofOfPlayEntry>[];
    final sentTouch = <TouchInteractionEntry>[];
    await rec2.flush(
      sendPop: (items) async => sentPop.addAll(items),
      sendTouch: (items) async => sentTouch.addAll(items),
    );
    expect(sentPop.length, 1);
    expect(sentTouch.length, 1);
    expect(rec2.pendingPop, isEmpty);
    expect(rec2.pendingInteractions, isEmpty);
  });
}
