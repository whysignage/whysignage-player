import 'dart:convert';
import 'dart:io';

import '../cache/offline_cache.dart';
import '../crypto/signage_crypto.dart';

class SmartFeedTrack {
  final String trackId;
  final String title;
  final String artist;
  final String url;
  final String sha256;
  final int durationMs;
  final int cueInMs;
  final int cueOutMs;
  final double? loudnessLufs;

  const SmartFeedTrack({
    required this.trackId,
    this.title = '',
    this.artist = '',
    required this.url,
    this.sha256 = '',
    required this.durationMs,
    this.cueInMs = 0,
    this.cueOutMs = 0,
    this.loudnessLufs,
  });

  int get effectiveDurationMs {
    final cueOut = (cueOutMs > cueInMs && cueOutMs <= durationMs)
        ? cueOutMs
        : durationMs;
    final diff = cueOut - cueInMs;
    return diff > 0 ? diff : 1;
  }

  factory SmartFeedTrack.fromJson(Map<String, dynamic> json) => SmartFeedTrack(
        trackId: json['track_id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        artist: json['artist'] as String? ?? '',
        url: json['url'] as String? ?? '',
        sha256: json['sha256'] as String? ?? '',
        durationMs: (json['duration_ms'] as num?)?.toInt() ?? 0,
        cueInMs: (json['cue_in_ms'] as num?)?.toInt() ?? 0,
        cueOutMs: (json['cue_out_ms'] as num?)?.toInt() ?? 0,
        loudnessLufs: (json['loudness_lufs'] as num?)?.toDouble(),
      );
}

class SmartFeedPlaylist {
  final String channelId;
  final String generatedAtUtc;
  final String syncEpochUtc;
  final List<SmartFeedTrack> tracks;

  const SmartFeedPlaylist({
    required this.channelId,
    this.generatedAtUtc = '',
    required this.syncEpochUtc,
    required this.tracks,
  });

  factory SmartFeedPlaylist.fromJson(Map<String, dynamic> json) =>
      SmartFeedPlaylist(
        channelId: json['channel_id'] as String? ?? '',
        generatedAtUtc: json['generated_at_utc'] as String? ?? '',
        syncEpochUtc: json['sync_epoch_utc'] as String? ?? '',
        tracks: ((json['tracks'] as List<dynamic>?) ?? const [])
            .map((e) => SmartFeedTrack.fromJson(e as Map<String, dynamic>))
            .where((t) => t.trackId.isNotEmpty && t.url.isNotEmpty && t.durationMs > 0)
            .toList(),
      );
}

class SmartFeedPosition {
  final int trackIndex;
  final SmartFeedTrack track;
  final int offsetInTrackMs;
  final int remainingToCueOutMs;

  const SmartFeedPosition({
    required this.trackIndex,
    required this.track,
    required this.offsetInTrackMs,
    required this.remainingToCueOutMs,
  });
}

SmartFeedPlaylist parseSmartFeedJson(String rawJson) {
  final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
  return SmartFeedPlaylist.fromJson(decoded);
}

/// Deterministic multi-room playback position aligned on `sync_epoch_utc` & NTP clock.
SmartFeedPosition? computeDeterministicSmartFeedPosition(
  SmartFeedPlaylist feed, {
  required int nowUtcMs,
}) {
  if (feed.tracks.isEmpty) return null;
  final epochDt = DateTime.tryParse(feed.syncEpochUtc)?.toUtc();
  final epochMs = epochDt?.millisecondsSinceEpoch ?? 0;

  var totalEffectiveMs = 0;
  for (final tr in feed.tracks) {
    totalEffectiveMs += tr.effectiveDurationMs;
  }
  if (totalEffectiveMs <= 0) return null;

  var elapsedMs = (nowUtcMs - epochMs) % totalEffectiveMs;
  if (elapsedMs < 0) {
    elapsedMs += totalEffectiveMs;
  }

  for (var i = 0; i < feed.tracks.length; i++) {
    final tr = feed.tracks[i];
    final eff = tr.effectiveDurationMs;
    if (elapsedMs < eff) {
      return SmartFeedPosition(
        trackIndex: i,
        track: tr,
        offsetInTrackMs: tr.cueInMs + elapsedMs,
        remainingToCueOutMs: eff - elapsedMs,
      );
    }
    elapsedMs -= eff;
  }

  final last = feed.tracks.last;
  return SmartFeedPosition(
    trackIndex: feed.tracks.length - 1,
    track: last,
    offsetInTrackMs: last.cueInMs,
    remainingToCueOutMs: last.effectiveDurationMs,
  );
}

typedef SmartFeedDownloadFn = Future<List<int>> Function(Uri url);

/// Handles Smart Feed Track-by-Track JSON fetches + 2-hour SHA-256 verified local track prefetching.
class SmartFeedClient {
  final OfflineCache? cache;
  final TamperReporter? onTamperDetected;
  final SmartFeedDownloadFn? downloader;
  final HttpClient _http;

  SmartFeedClient({
    this.cache,
    this.onTamperDetected,
    this.downloader,
    HttpClient? httpClient,
  }) : _http = httpClient ?? HttpClient();

  Future<SmartFeedPlaylist> fetchPlaylist({
    required String smartFeedUrl,
    String channelId = '',
    String apiToken = '',
  }) async {
    var uri = Uri.parse(smartFeedUrl);
    if (channelId.trim().isNotEmpty &&
        !uri.queryParameters.containsKey('channel_id')) {
      uri = uri.replace(
        queryParameters: <String, String>{
          ...uri.queryParameters,
          'channel_id': channelId.trim(),
        },
      );
    }
    final req = await _http.getUrl(uri);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (apiToken.trim().isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${apiToken.trim()}');
    }
    final resp = await req.close();
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('SmartFeed HTTP ${resp.statusCode}', uri: uri);
    }
    return parseSmartFeedJson(body);
  }

  /// Pre-caches up to [maxTracks] tracks locally and validates each track against its SHA-256 hash.
  Future<Map<String, File>> prefetchVerifiedTracks(
    SmartFeedPlaylist playlist, {
    int maxTracks = 20,
  }) async {
    final c = cache;
    if (c == null) return const {};
    final verified = <String, File>{};
    final limit = playlist.tracks.length < maxTracks ? playlist.tracks.length : maxTracks;
    for (var i = 0; i < limit; i++) {
      final track = playlist.tracks[i];
      final expected = track.sha256.trim().toLowerCase();
      if (expected.length != 64) continue;
      final existing = c.blobFileFor(expected);
      if (await existing.exists()) {
        final actual = await SignageCrypto.sha256File(existing);
        if (actual == expected) {
          verified[track.trackId] = existing;
          continue;
        }
        final qPath = await c.quarantineBlob(expected, reason: 'smart_feed_tamper');
        if (onTamperDetected != null) {
          await onTamperDetected!(
            TamperEvent(
              assetId: track.trackId,
              expectedSha256: expected,
              actualSha256: actual,
              quarantinedPath: qPath,
              detectedAtUtc: DateTime.now().toUtc(),
            ),
          );
        }
      }
      try {
        final dl = downloader;
        final bytes = dl != null
            ? await dl(Uri.parse(track.url))
            : await _defaultDownload(Uri.parse(track.url));
        final gotHash = SignageCrypto.sha256Hex(bytes);
        if (gotHash != expected) {
          if (onTamperDetected != null) {
            await onTamperDetected!(
              TamperEvent(
                assetId: track.trackId,
                expectedSha256: expected,
                actualSha256: gotHash,
                quarantinedPath: '',
                detectedAtUtc: DateTime.now().toUtc(),
              ),
            );
          }
          continue;
        }
        final f = c.blobFileFor(expected);
        await f.parent.create(recursive: true);
        await f.writeAsBytes(bytes, flush: true);
        verified[track.trackId] = f;
      } catch (_) {
        // Keep previously cached tracks operational even if network drops mid-prefetch.
      }
    }
    return verified;
  }

  Future<List<int>> _defaultDownload(Uri uri) async {
    final req = await _http.getUrl(uri);
    final resp = await req.close();
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('Track HTTP ${resp.statusCode}', uri: uri);
    }
    final chunks = <int>[];
    await for (final c in resp) {
      chunks.addAll(c);
    }
    return chunks;
  }

  void close({bool force = false}) {
    _http.close(force: force);
  }
}
