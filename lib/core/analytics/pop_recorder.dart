import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

class ProofOfPlayEntry {
  final String deviceId;
  final String zoneId;
  final String mediaId;
  final String filename;
  final String startedAtUtc;
  final String endedAtUtc;
  final int playedMs;
  final String jingleId;
  final String strategyUsed;

  const ProofOfPlayEntry({
    required this.deviceId,
    required this.zoneId,
    required this.mediaId,
    this.filename = '',
    required this.startedAtUtc,
    required this.endedAtUtc,
    required this.playedMs,
    this.jingleId = '',
    this.strategyUsed = '',
  });

  factory ProofOfPlayEntry.fromJson(Map<String, dynamic> json) => ProofOfPlayEntry(
        deviceId: json['device_id'] as String? ?? '',
        zoneId: json['zone_id'] as String? ?? '',
        mediaId: json['media_id'] as String? ?? '',
        filename: json['filename'] as String? ?? '',
        startedAtUtc: json['started_at_utc'] as String? ?? '',
        endedAtUtc: json['ended_at_utc'] as String? ?? '',
        playedMs: (json['played_ms'] as num?)?.toInt() ?? 0,
        jingleId: json['jingle_id'] as String? ?? '',
        strategyUsed: json['strategy_used'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'device_id': deviceId,
        'zone_id': zoneId,
        'media_id': mediaId,
        'filename': filename,
        'started_at_utc': startedAtUtc,
        'ended_at_utc': endedAtUtc,
        'played_ms': playedMs,
        if (jingleId.isNotEmpty) 'jingle_id': jingleId,
        if (strategyUsed.isNotEmpty) 'strategy_used': strategyUsed,
      };
}

class TouchInteractionEntry {
  final String deviceId;
  final String zoneId;
  final String contentId;
  final String eventType;
  final String deeplinkUri;
  final int sessionDurationMs;
  final double? xNorm;
  final double? yNorm;
  final String occurredAtUtc;

  const TouchInteractionEntry({
    required this.deviceId,
    required this.zoneId,
    this.contentId = '',
    required this.eventType,
    this.deeplinkUri = '',
    this.sessionDurationMs = 0,
    this.xNorm,
    this.yNorm,
    required this.occurredAtUtc,
  });

  factory TouchInteractionEntry.fromJson(Map<String, dynamic> json) =>
      TouchInteractionEntry(
        deviceId: json['device_id'] as String? ?? '',
        zoneId: json['zone_id'] as String? ?? '',
        contentId: json['content_id'] as String? ?? '',
        eventType: json['event_type'] as String? ?? 'tap',
        deeplinkUri: json['deeplink_uri'] as String? ?? '',
        sessionDurationMs: (json['session_duration_ms'] as num?)?.toInt() ?? 0,
        xNorm: (json['x_norm'] as num?)?.toDouble(),
        yNorm: (json['y_norm'] as num?)?.toDouble(),
        occurredAtUtc: json['occurred_at_utc'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'device_id': deviceId,
        'zone_id': zoneId,
        'content_id': contentId,
        'event_type': eventType,
        'deeplink_uri': deeplinkUri,
        'session_duration_ms': sessionDurationMs,
        if (xNorm != null) 'x_norm': xNorm,
        if (yNorm != null) 'y_norm': yNorm,
        'occurred_at_utc': occurredAtUtc,
      };
}

/// Offline-first Proof-of-Play & Touch Interaction queue persisted to disk and flushed on connectivity.
class PopRecorder {
  final Directory storageDir;
  final List<ProofOfPlayEntry> _popQueue = [];
  final List<TouchInteractionEntry> _touchQueue = [];

  PopRecorder(this.storageDir);

  File get _popFile => File(p.join(storageDir.path, 'pop_queue.json'));
  File get _touchFile => File(p.join(storageDir.path, 'touch_queue.json'));

  List<ProofOfPlayEntry> get pendingPop => List.unmodifiable(_popQueue);
  List<TouchInteractionEntry> get pendingInteractions =>
      List.unmodifiable(_touchQueue);

  Future<void> load() async {
    if (await _popFile.exists()) {
      final list = jsonDecode(await _popFile.readAsString()) as List<dynamic>;
      _popQueue
        ..clear()
        ..addAll(list.map((e) => ProofOfPlayEntry.fromJson(e as Map<String, dynamic>)));
    }
    if (await _touchFile.exists()) {
      final list = jsonDecode(await _touchFile.readAsString()) as List<dynamic>;
      _touchQueue
        ..clear()
        ..addAll(list.map((e) => TouchInteractionEntry.fromJson(e as Map<String, dynamic>)));
    }
  }

  Future<void> recordProofOfPlay(ProofOfPlayEntry entry) async {
    _popQueue.add(entry);
    await _persist(_popFile, _popQueue.map((e) => e.toJson()).toList());
  }

  Future<void> recordAudioJingle({
    required String deviceId,
    required String jingleId,
    required String assetId,
    String filename = '',
    required DateTime startedAtUtc,
    required DateTime endedAtUtc,
    required int playedMs,
    required String strategyUsed,
  }) async {
    await recordProofOfPlay(
      ProofOfPlayEntry(
        deviceId: deviceId,
        zoneId: 'audio_jingle:$jingleId',
        mediaId: assetId,
        filename: filename,
        startedAtUtc: startedAtUtc.toUtc().toIso8601String(),
        endedAtUtc: endedAtUtc.toUtc().toIso8601String(),
        playedMs: playedMs,
        jingleId: jingleId,
        strategyUsed: strategyUsed,
      ),
    );
  }

  Future<void> recordInteraction(TouchInteractionEntry entry) async {
    _touchQueue.add(entry);
    await _persist(_touchFile, _touchQueue.map((e) => e.toJson()).toList());
  }

  Future<void> flush({
    required Future<void> Function(List<ProofOfPlayEntry> pop) sendPop,
    required Future<void> Function(List<TouchInteractionEntry> touch) sendTouch,
  }) async {
    if (_popQueue.isNotEmpty) {
      final batch = List<ProofOfPlayEntry>.from(_popQueue);
      await sendPop(batch);
      final removeCount = batch.length <= _popQueue.length ? batch.length : _popQueue.length;
      _popQueue.removeRange(0, removeCount);
      await _persist(_popFile, _popQueue.map((e) => e.toJson()).toList());
    }
    if (_touchQueue.isNotEmpty) {
      final batch = List<TouchInteractionEntry>.from(_touchQueue);
      await sendTouch(batch);
      final removeCount =
          batch.length <= _touchQueue.length ? batch.length : _touchQueue.length;
      _touchQueue.removeRange(0, removeCount);
      await _persist(_touchFile, _touchQueue.map((e) => e.toJson()).toList());
    }
  }

  Future<void> _persist(File file, List<Map<String, dynamic>> data) async {
    await storageDir.create(recursive: true);
    await file.writeAsString(jsonEncode(data), flush: true);
  }
}
