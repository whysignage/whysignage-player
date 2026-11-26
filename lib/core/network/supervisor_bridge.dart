import 'dart:convert';
import 'package:http/http.dart' as http;

class SupervisorSyncStatus {
  final int utcNowMs;
  final int ntpOffsetMs;
  final bool driftWarning;

  const SupervisorSyncStatus({
    required this.utcNowMs,
    required this.ntpOffsetMs,
    required this.driftWarning,
  });
}

/// Optional bridge to local desktop whysignage-helper daemon (127.0.0.1:47890).
/// Transparently degrades when running inside Store sandbox (iOS/macOS/Android/Flatpak).
class SupervisorBridge {
  final Uri baseUri;
  final http.Client _client;
  bool _available = false;

  SupervisorBridge({
    String endpoint = 'http://127.0.0.1:47890',
    http.Client? client,
  })  : baseUri = Uri.parse(endpoint),
        _client = client ?? http.Client();

  bool get isAvailable => _available;

  Future<bool> probe() async {
    try {
      final resp = await _client
          .get(baseUri.replace(path: '/healthz'))
          .timeout(const Duration(milliseconds: 500));
      _available = resp.statusCode == 200;
    } catch (_) {
      _available = false;
    }
    return _available;
  }

  Future<SupervisorSyncStatus?> fetchSyncStatus() async {
    if (!_available && !await probe()) return null;
    try {
      final resp = await _client
          .get(baseUri.replace(path: '/api/sync/status'))
          .timeout(const Duration(seconds: 2));
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return SupervisorSyncStatus(
        utcNowMs: (data['utc_now_ms'] as num?)?.toInt() ??
            DateTime.now().toUtc().millisecondsSinceEpoch,
        ntpOffsetMs: (data['ntp_offset_ms'] as num?)?.toInt() ?? 0,
        driftWarning: data['drift_warning'] as bool? ?? false,
      );
    } catch (_) {
      return null;
    }
  }
}
