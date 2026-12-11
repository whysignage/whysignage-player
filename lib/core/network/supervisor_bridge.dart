import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

import '../models/manifest.dart';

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

class SupervisorTelemetry {
  final double cpuPercent;
  final int memoryFreeMb;
  final int diskFreeMb;
  final double socTempC;
  final int ntpOffsetMs;
  final int uptimeSec;
  final String ntpServer;

  const SupervisorTelemetry({
    this.cpuPercent = 0.0,
    required this.memoryFreeMb,
    required this.diskFreeMb,
    required this.socTempC,
    required this.ntpOffsetMs,
    required this.uptimeSec,
    required this.ntpServer,
  });
}

/// Optional bridge to local desktop whysignage-helper daemon (127.0.0.1:47890).
/// Transparently degrades when running inside Store sandbox (iOS/macOS/Android/Flatpak).
class SupervisorBridge {
  final Uri baseUri;
  final http.Client _client;
  final String? helperToken;
  bool _available = false;

  SupervisorBridge({
    String endpoint = 'http://127.0.0.1:47890',
    http.Client? client,
    this.helperToken,
  })  : baseUri = Uri.parse(endpoint),
        _client = client ?? http.Client();

  bool get isAvailable => _available;

  Map<String, String> _authHeaders({bool json = false}) {
    final headers = <String, String>{};
    if (json) {
      headers['Content-Type'] = 'application/json';
    }
    var token = (helperToken ?? '').trim();
    if (token.isEmpty) {
      token = (Platform.environment['WHYSIGNAGE_HELPER_TOKEN'] ?? '').trim();
    }
    if (token.isEmpty) {
      final tokenFile = (Platform.environment['WHYSIGNAGE_HELPER_TOKEN_FILE'] ?? '').trim();
      if (tokenFile.isNotEmpty) {
        try {
          final f = File(tokenFile);
          if (f.existsSync()) {
            token = f.readAsStringSync().trim();
          }
        } catch (_) {}
      }
    }
    if (token.isEmpty) {
      token = const String.fromEnvironment('WHYSIGNAGE_HELPER_TOKEN').trim();
    }
    if (token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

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

  Future<SupervisorTelemetry?> fetchTelemetry() async {
    if (!_available && !await probe()) return null;
    try {
      final resp = await _client
          .get(baseUri.replace(path: '/local/v1/telemetry'))
          .timeout(const Duration(seconds: 2));
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return SupervisorTelemetry(
        cpuPercent: (data['cpu_percent'] as num?)?.toDouble() ?? 0.0,
        memoryFreeMb: (data['memory_free_mb'] as num?)?.toInt() ?? 0,
        diskFreeMb: (data['disk_free_mb'] as num?)?.toInt() ?? 0,
        socTempC: (data['soc_temp_c'] as num?)?.toDouble() ?? 0.0,
        ntpOffsetMs: (data['ntp_offset_ms'] as num?)?.toInt() ?? 0,
        uptimeSec: (data['uptime_sec'] as num?)?.toInt() ?? 0,
        ntpServer: data['ntp_server'] as String? ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> setNtpServer(String ntpServer) async {
    if (ntpServer.trim().isEmpty) return false;
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .put(
            baseUri.replace(path: '/local/v1/ntp-server'),
            headers: _authHeaders(json: true),
            body: jsonEncode({'ntp_server': ntpServer.trim()}),
          )
          .timeout(const Duration(seconds: 2));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setDisplayPower(bool displayOn, {String? input}) async {
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/api/power/state'),
            headers: _authHeaders(json: true),
            body: jsonEncode({
              'display_on': displayOn,
              if (input != null && input.isNotEmpty) 'input': input,
            }),
          )
          .timeout(const Duration(seconds: 2));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updatePowerSchedule(PowerScheduleSpec schedule) async {
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .put(
            baseUri.replace(path: '/api/power/schedule'),
            headers: _authHeaders(json: true),
            body: jsonEncode(schedule.toJson()),
          )
          .timeout(const Duration(seconds: 2));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateDownloadPolicy(BandwidthPolicySpec policy) async {
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .put(
            baseUri.replace(path: '/api/cache/policy'),
            headers: _authHeaders(json: true),
            body: jsonEncode(policy.toJson()),
          )
          .timeout(const Duration(seconds: 2));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> fetchOtaStatus() async {
    if (!_available && !await probe()) return null;
    try {
      final resp = await _client
          .get(
            baseUri.replace(path: '/local/v1/ota/status'),
            headers: _authHeaders(),
          )
          .timeout(const Duration(seconds: 2));
      if (resp.statusCode != 200) return null;
      return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> applyOtaUpdate({
    required Map<String, dynamic> envelope,
    required String pinnedServerPubB64,
    required List<int> binaryBytes,
    String? pinnedServerPubMldsa65B64u,
    String? pinnedServerKeyId,
    String? minCryptoProfile,
  }) async {
    if (!_available && !await probe()) return null;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/local/v1/ota/apply'),
            headers: _authHeaders(json: true),
            body: jsonEncode({
              'envelope': envelope,
              'pinned_server_pub_b64': pinnedServerPubB64,
              if (pinnedServerPubMldsa65B64u != null &&
                  pinnedServerPubMldsa65B64u.isNotEmpty)
                'pinned_server_pub_mldsa65_b64u': pinnedServerPubMldsa65B64u,
              if (pinnedServerKeyId != null && pinnedServerKeyId.isNotEmpty)
                'pinned_server_key_id': pinnedServerKeyId,
              if (minCryptoProfile != null && minCryptoProfile.isNotEmpty)
                'min_crypto_profile': minCryptoProfile,
              'binary_b64': base64Encode(binaryBytes),
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) return null;
      return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<bool> requestReboot({String mode = 'os'}) async {
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/local/v1/system/reboot'),
            headers: _authHeaders(json: true),
            body: jsonEncode({'mode': mode}),
          )
          .timeout(const Duration(seconds: 3));
      return resp.statusCode == 200 || resp.statusCode == 202;
    } catch (_) {
      return false;
    }
  }

  Future<bool> sendWatchdogHeartbeat({
    String? deviceId,
    String? templateId,
  }) async {
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/local/v1/watchdog/heartbeat'),
            headers: _authHeaders(json: true),
            body: jsonEncode({
              if (deviceId != null && deviceId.isNotEmpty) 'device_id': deviceId,
              if (templateId != null && templateId.isNotEmpty)
                'template_id': templateId,
            }),
          )
          .timeout(const Duration(seconds: 2));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> execShellCommand(
    String command, {
    int timeoutSec = 10,
    String? sessionId,
  }) async {
    if (command.trim().isEmpty) return null;
    if (!_available && !await probe()) return null;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/local/v1/shell/exec'),
            headers: _authHeaders(json: true),
            body: jsonEncode({
              'command': command,
              'timeout_sec': timeoutSec,
              if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
            }),
          )
          .timeout(Duration(seconds: timeoutSec + 5));
      if (resp.statusCode != 200) return null;
      return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<bool> interruptShell({String? sessionId}) async {
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/local/v1/shell/interrupt'),
            headers: _authHeaders(json: true),
            body: jsonEncode({
              if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
            }),
          )
          .timeout(const Duration(seconds: 3));
      return resp.statusCode == 200 || resp.statusCode == 202;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> openPty({
    String? sessionId,
    int cols = 80,
    int rows = 24,
  }) async {
    if (!_available && !await probe()) return null;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/local/v1/shell/pty/open'),
            headers: _authHeaders(json: true),
            body: jsonEncode({
              if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
              'cols': cols,
              'rows': rows,
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200 && resp.statusCode != 201) return null;
      return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<bool> writePty(String sessionId, String data) async {
    if (sessionId.isEmpty) return false;
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/local/v1/shell/pty/input'),
            headers: _authHeaders(json: true),
            body: jsonEncode({'session_id': sessionId, 'data': data}),
          )
          .timeout(const Duration(seconds: 3));
      return resp.statusCode == 200 || resp.statusCode == 202;
    } catch (_) {
      return false;
    }
  }

  Future<bool> resizePty(String sessionId, {int cols = 80, int rows = 24}) async {
    if (sessionId.isEmpty) return false;
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/local/v1/shell/pty/resize'),
            headers: _authHeaders(json: true),
            body: jsonEncode({'session_id': sessionId, 'cols': cols, 'rows': rows}),
          )
          .timeout(const Duration(seconds: 3));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> pollPty(String sessionId) async {
    if (sessionId.isEmpty) return null;
    if (!_available && !await probe()) return null;
    try {
      final resp = await _client
          .get(
            baseUri.replace(
              path: '/local/v1/shell/pty/poll',
              queryParameters: {'session_id': sessionId},
            ),
            headers: _authHeaders(),
          )
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return null;
      return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<bool> closePty(String sessionId) async {
    if (sessionId.isEmpty) return false;
    if (!_available && !await probe()) return false;
    try {
      final resp = await _client
          .post(
            baseUri.replace(path: '/local/v1/shell/pty/close'),
            headers: _authHeaders(json: true),
            body: jsonEncode({'session_id': sessionId}),
          )
          .timeout(const Duration(seconds: 3));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<String, dynamic>>?> fetchLogs({int tail = 200}) async {
    if (!_available && !await probe()) return null;
    try {
      final resp = await _client
          .get(
            baseUri.replace(path: '/local/v1/logs', queryParameters: {'tail': '$tail'}),
            headers: _authHeaders(),
          )
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body) as List<dynamic>;
      return decoded.cast<Map<String, dynamic>>();
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> fetchSupportBundleBytes() async {
    if (!_available && !await probe()) return null;
    try {
      final resp = await _client
          .get(
            baseUri.replace(path: '/local/v1/support-bundle.zip'),
            headers: _authHeaders(),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      return resp.bodyBytes;
    } catch (_) {
      return null;
    }
  }
}
