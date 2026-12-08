import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Canonical JS Bridge SDK automatically injected into SignageWebView pages
/// and locally served HTML5 .ZIP bundles.
const String kWhySignageSdkJs = r'''
(function () {
  var callbacks = window.__wsBridgeCallbacks || {};
  var eventListeners = window.__wsBridgeEventListeners || {};
  window.__wsBridgeCallbacks = callbacks;
  window.__wsBridgeEventListeners = eventListeners;
  window.__wsBridgeEmit = function (event, payload) {
    var list = eventListeners[event] || [];
    for (var i = 0; i < list.length; i++) {
      try { list[i](payload); } catch (_) {}
    }
    if (window.WhySignage && window.WhySignage.events && typeof window.WhySignage.events.on === 'function') {
      try {
        window.postMessage({ type: 'whysignage:' + event, payload: payload }, '*');
      } catch (_) {}
    }
    try {
      window.dispatchEvent(new CustomEvent('whysignage:' + event, { detail: payload }));
    } catch (_) {}
  };
  var existing = window.WhySignage || {};
  if (existing.__initialized) {
    return;
  }
  var seq = 0;
  function onEvent(event, handler) {
    if (typeof handler !== 'function') return function () {};
    eventListeners[event] = eventListeners[event] || [];
    eventListeners[event].push(handler);
    return function () {
      eventListeners[event] = (eventListeners[event] || []).filter(function (fn) { return fn !== handler; });
    };
  }
  window.__wsBridgeResolve = function (id, err, result) {
    var entry = callbacks[id];
    if (!entry) return;
    delete callbacks[id];
    if (err) {
      entry.reject(new Error(typeof err === 'string' ? err : JSON.stringify(err)));
    } else {
      entry.resolve(result);
    }
  };
  function postBridge(action, params, requestId) {
    var payloadObj = { action: action, params: params || {} };
    if (requestId) payloadObj.requestId = requestId;
    var payload = JSON.stringify(payloadObj);
    if (window.WhySignageBridge && typeof window.WhySignageBridge.postMessage === 'function') {
      window.WhySignageBridge.postMessage(payload);
      return true;
    }
    if (window.parent && window.parent !== window && typeof window.parent.postMessage === 'function') {
      window.parent.postMessage({ type: 'whysignage:deeplink', action: action, params: params || {}, requestId: requestId || null }, '*');
      return true;
    }
    return false;
  }
  function requestBridge(action, params) {
    return new Promise(function (resolve, reject) {
      var id = 'ws_' + (++seq) + '_' + Date.now();
      callbacks[id] = { resolve: resolve, reject: reject };
      if (!postBridge(action, params, id)) {
        delete callbacks[id];
        reject(new Error('WhySignage bridge unavailable'));
      }
    });
  }
  var fallback = {
    __initialized: true,
    version: '2.28.0',
    init: function (opts) { return Promise.resolve({ initialized: true, version: '2.28.0', opts: opts || {} }); },
    post: postBridge,
    request: requestBridge,
    switchPlaylist: function (id, zone) {
      var params = { id: id };
      if (zone) params.zone = zone;
      return postBridge('playlist.switch', params);
    },
    loadTemplate: function (id, timeoutSec) {
      var params = { id: id };
      if (timeoutSec !== undefined && timeoutSec !== null) params.timeout = String(timeoutSec);
      return postBridge('template.load', params);
    },
    setMute: function (muted, zone) {
      var params = { muted: muted ? 'true' : 'false' };
      if (zone) params.zone = zone;
      return postBridge('zone.mute', params);
    },
    setVolume: function (volume, zone) {
      var params = { volume: String(volume) };
      if (zone) params.zone = zone;
      return postBridge('zone.volume', params);
    },
    setLocale: function (lang) {
      return postBridge('locale.set', { lang: lang });
    },
    openWayfinder: function (buildingIdOrDest, destOrOpts) {
      var bldg = (destOrOpts && typeof destOrOpts === 'object' && destOrOpts.buildingId)
        ? destOrOpts.buildingId
        : (buildingIdOrDest || 'default');
      var dest = (destOrOpts && typeof destOrOpts === 'object') ? buildingIdOrDest : destOrOpts;
      var params = { id: bldg, building: bldg };
      if (dest) params.dest = dest;
      return postBridge('wayfinder.open', params);
    },
    emitEvent: function (name, data) {
      var params = { name: name };
      if (data !== undefined) {
        params.data = typeof data === 'string' ? data : JSON.stringify(data);
      }
      return postBridge('event.emit', params);
    },
    playlist: {
      switch: function (id, zone) { return fallback.switchPlaylist(id, zone); }
    },
    template: {
      load: function (id, timeoutSec) { return fallback.loadTemplate(id, timeoutSec); }
    },
    zone: {
      mute: function (muted, zone) { return fallback.setMute(muted, zone); },
      volume: function (volume, zone) { return fallback.setVolume(volume, zone); },
      switchPlaylist: function (id, zone) { return fallback.switchPlaylist(id, zone); }
    },
    locale: {
      set: function (lang) { return fallback.setLocale(lang); }
    },
    wayfinder: {
      open: function (buildingId, dest) { return fallback.openWayfinder(buildingId, dest); }
    },
    events: {
      emit: function (name, data) { return fallback.emitEvent(name, data); }
    },
    storage: {
      get: function (key) { return requestBridge('storage.get', { key: String(key || '') }); },
      set: function (key, value) { return requestBridge('storage.set', { key: String(key || ''), value: value === undefined ? null : value }); },
      remove: function (key) { return requestBridge('storage.delete', { key: String(key || '') }); },
      delete: function (key) { return requestBridge('storage.delete', { key: String(key || '') }); },
      list: function () { return requestBridge('storage.list', {}); },
      clear: function () { return requestBridge('storage.clear', {}); }
    },
    kv: {
      get: function (key) { return requestBridge('kv.get', { key: String(key || '') }); },
      set: function (key, value) { return requestBridge('kv.set', { key: String(key || ''), value: value === undefined ? null : value }); },
      remove: function (key) { return requestBridge('kv.remove', { key: String(key || '') }); },
      delete: function (key) { return requestBridge('kv.delete', { key: String(key || '') }); },
      list: function () { return requestBridge('kv.list', {}); },
      clear: function () { return requestBridge('kv.clear', {}); }
    },
    http: {
      fetch: function (url, opts) {
        opts = opts || {};
        return requestBridge('http.fetch', {
          url: String(url || ''),
          method: String(opts.method || 'GET').toUpperCase(),
          headers: opts.headers || {},
          body: opts.body === undefined ? null : opts.body
        });
      }
    },
    network: {
      http: function (opts) {
        opts = opts || {};
        return requestBridge('network.http', {
          url: String(opts.url || ''),
          method: String(opts.method || 'GET').toUpperCase(),
          headers: opts.headers || {},
          body: opts.body === undefined ? null : opts.body
        });
      }
    },
    ai: {
      getTelemetry: function () { return requestBridge('ai.getTelemetry', {}); },
      reportPresence: function (occupancyCount, dwellMsAvg, extra) {
        var payload = Object.assign({
          sensor_kind: 'vision_anonymous',
          occupancy_count: Number(occupancyCount || 0),
          dwell_ms_avg: Number(dwellMsAvg || 0)
        }, extra || {});
        return postBridge('ai.vision.anonymous', payload);
      },
      reportAnonymousAudience: function (p) {
        var payload = Object.assign({ sensor_kind: 'vision_anonymous' }, p || {});
        return postBridge('ai.vision.anonymous', payload);
      },
      emitVoiceIntent: function (p) {
        var payload = Object.assign({ sensor_kind: 'voice_local' }, p || {});
        return postBridge('ai.voice.local', payload);
      },
      voiceRecordStart: function () { return requestBridge('ai.voice.recordStart', {}); },
      voiceRecordStop: function (opts) { return requestBridge('ai.voice.recordStop', opts || {}); },
      voiceAsk: function (opts) { return requestBridge('ai.voice.ask', opts || {}); }
    },
    sensors: {
      getState: function () { return requestBridge('sensors.getState', {}); },
      emit: function (sensorType, payload) {
        return postBridge('sensors.emit', {
          type: String(sensorType || ''),
          payload: typeof payload === 'string' ? payload : JSON.stringify(payload || {})
        });
      }
    },
    videowall: {
      syncStatus: function () { return requestBridge('videowall.syncStatus', {}); }
    },
    audio: {
      onTrackChanged: function (handler) { return onEvent('audio.track_changed', handler); },
      getNowPlaying: function () { return requestBridge('audio.getNowPlaying', {}); }
    },
    onEvent: onEvent
  };
  for (var k in fallback) {
    if (Object.prototype.hasOwnProperty.call(fallback, k) && existing[k] === undefined) {
      existing[k] = fallback[k];
    }
  }
  existing.__initialized = true;
  if (!existing.version) existing.version = '2.26.0';
  window.WhySignage = existing;
  try {
    window.dispatchEvent(new CustomEvent('whysignage:ready', { detail: { version: existing.version } }));
  } catch (_) {}
})();
''';

/// Minimal self-contained WebRTC WHEP player served over local loopback for low-latency streams.
const String kWhySignageWhepHtml = r'''<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<style>
  html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
  video { width: 100%; height: 100%; object-fit: contain; display: block; background: #000; }
</style>
</head>
<body>
<video id="whep-video" autoplay playsinline muted></video>
<script>
(function () {
  var videoEl = document.getElementById('whep-video');
  var params = new URLSearchParams(window.location.search);
  var endpoint = params.get('url') || '';
  var retryDelay = 1500;
  var pc = null;
  async function connect() {
    if (!endpoint) return;
    if (pc) { try { pc.close(); } catch (_) {} pc = null; }
    try {
      pc = new RTCPeerConnection({ iceServers: [] });
      pc.addTransceiver('video', { direction: 'recvonly' });
      pc.addTransceiver('audio', { direction: 'recvonly' });
      pc.ontrack = function (ev) {
        if (ev.streams && ev.streams[0]) videoEl.srcObject = ev.streams[0];
      };
      pc.onconnectionstatechange = function () {
        if (pc && (pc.connectionState === 'failed' || pc.connectionState === 'disconnected')) {
          setTimeout(connect, retryDelay);
        }
      };
      var offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      var resp = await fetch(endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/sdp' },
        body: offer.sdp || ''
      });
      if (!resp.ok) throw new Error('WHEP HTTP ' + resp.status);
      var answerSdp = await resp.text();
      await pc.setRemoteDescription({ type: 'answer', sdp: answerSdp });
      retryDelay = 1500;
    } catch (_) {
      setTimeout(connect, retryDelay);
      retryDelay = Math.min(retryDelay * 2, 15000);
    }
  }
  connect();
})();
</script>
</body>
</html>
''';

/// Extracts a standard ZIP archive (Store method 0 and Deflate method 8) into [destDir]
/// while enforcing strict path-traversal guards.
Future<Directory> extractZipArchive(Uint8List zipBytes, Directory destDir) async {
  if (zipBytes.length < 22) {
    throw const FormatException('Invalid ZIP archive: too short');
  }
  final bd = ByteData.sublistView(zipBytes);
  final minSearch = math.max(0, zipBytes.length - 65557);
  var eocdOffset = -1;
  for (var i = zipBytes.length - 22; i >= minSearch; i--) {
    if (bd.getUint32(i, Endian.little) == 0x06054b50) {
      eocdOffset = i;
      break;
    }
  }
  if (eocdOffset < 0) {
    throw const FormatException('Invalid ZIP archive: EOCD not found');
  }

  final totalEntries = bd.getUint16(eocdOffset + 10, Endian.little);
  final cdOffset = bd.getUint32(eocdOffset + 16, Endian.little);
  if (cdOffset < 0 || cdOffset >= zipBytes.length) {
    throw const FormatException('Invalid ZIP archive: central directory out of bounds');
  }

  await destDir.create(recursive: true);
  final destAbs = p.normalize(destDir.absolute.path);

  var pos = cdOffset;
  for (var idx = 0; idx < totalEntries; idx++) {
    if (pos + 46 > zipBytes.length) {
      throw const FormatException('Invalid ZIP archive: truncated central directory header');
    }
    final sig = bd.getUint32(pos, Endian.little);
    if (sig != 0x02014b50) {
      throw const FormatException('Invalid ZIP archive: bad central directory signature');
    }

    final compressionMethod = bd.getUint16(pos + 10, Endian.little);
    final compressedSize = bd.getUint32(pos + 20, Endian.little);
    final fileNameLen = bd.getUint16(pos + 28, Endian.little);
    final extraLen = bd.getUint16(pos + 30, Endian.little);
    final commentLen = bd.getUint16(pos + 32, Endian.little);
    final localHeaderOffset = bd.getUint32(pos + 42, Endian.little);

    final nameStart = pos + 46;
    final nameEnd = nameStart + fileNameLen;
    if (nameEnd + extraLen + commentLen > zipBytes.length) {
      throw const FormatException('Invalid ZIP archive: truncated entry metadata');
    }
    final rawName = utf8.decode(zipBytes.sublist(nameStart, nameEnd), allowMalformed: true);
    pos = nameEnd + extraLen + commentLen;

    final normalizedRel = rawName.replaceAll('\\', '/');
    if (normalizedRel.isEmpty || normalizedRel.endsWith('/')) {
      continue;
    }
    if (normalizedRel.startsWith('/') || normalizedRel.contains('\x00')) {
      throw FormatException('Path traversal rejected in zip archive: $rawName');
    }
    final segments = normalizedRel.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty || segments.any((s) => s == '..')) {
      throw FormatException('Path traversal rejected in zip archive: $rawName');
    }

    final outPath = p.normalize(p.joinAll([destAbs, ...segments]));
    if (!p.isWithin(destAbs, outPath)) {
      throw FormatException('Path escapes extraction directory: $rawName');
    }

    if (localHeaderOffset + 30 > zipBytes.length) {
      throw const FormatException('Invalid ZIP archive: truncated local file header');
    }
    if (bd.getUint32(localHeaderOffset, Endian.little) != 0x04034b50) {
      throw const FormatException('Invalid ZIP archive: bad local file header signature');
    }
    final lfhNameLen = bd.getUint16(localHeaderOffset + 26, Endian.little);
    final lfhExtraLen = bd.getUint16(localHeaderOffset + 28, Endian.little);
    final dataStart = localHeaderOffset + 30 + lfhNameLen + lfhExtraLen;
    final dataEnd = dataStart + compressedSize;
    if (dataStart < 0 || dataEnd > zipBytes.length) {
      throw const FormatException('Invalid ZIP archive: entry payload out of bounds');
    }

    final compressed = zipBytes.sublist(dataStart, dataEnd);
    final List<int> decoded;
    if (compressionMethod == 0) {
      decoded = compressed;
    } else if (compressionMethod == 8) {
      decoded = ZLibDecoder(raw: true).convert(compressed);
    } else {
      throw FormatException('Unsupported ZIP compression method: $compressionMethod');
    }

    final outFile = File(outPath);
    await outFile.parent.create(recursive: true);
    await outFile.writeAsBytes(decoded, flush: true);
  }

  return destDir;
}

typedef ProxyFallbackHandler = Future<({int statusCode, Map<String, List<String>> headers, List<int> bodyBytes})> Function(
  String method,
  String pathWithQuery,
  Map<String, String> headers,
  List<int>? bodyBytes,
);

/// Localhost loopback HTTP server that unpacks cached HTML5 .ZIP bundles on disk
/// and serves them offline with Content-Type headers and WhySignage JS SDK injection.
class LocalHtml5BundleServer {
  static final LocalHtml5BundleServer instance = LocalHtml5BundleServer();

  HttpServer? _server;
  Future<Uri>? _starting;
  final Map<String, Directory> _bundleDirs = {};
  final Map<String, Map<String, File>> _pluginFiles = {};
  Uri? _proxyUpstreamBase;
  Future<Map<String, String>> Function(String method, String path, List<int> body)? _proxySigner;
  ProxyFallbackHandler? _proxyFallback;
  void Function(Map<String, dynamic> event)? onEdgeSensorEvent;

  /// Configures signed upstream device proxy credentials for `/auth-proxy/*` and `/device-proxy/*`.
  void configureDeviceProxy({
    Uri? upstreamServerUri,
    Future<Map<String, String>> Function(String method, String path, List<int> body)? signHeaders,
    ProxyFallbackHandler? relayFallback,
  }) {
    _proxyUpstreamBase = upstreamServerUri;
    _proxySigner = signHeaders;
    _proxyFallback = relayFallback;
  }

  /// Detects WebRTC WHEP endpoints (`whep://`, `webrtc://`, or HTTPS URL ending in `/whep`).
  static bool isWhepStreamUrl(String? rawUrl) {
    final trimmed = (rawUrl ?? '').trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('whep://') || lower.startsWith('webrtc://')) {
      return true;
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) return false;
    final cleanPath = parsed.path.toLowerCase().replaceAll(RegExp(r'/+$'), '');
    return cleanPath == '/whep' || cleanPath.endsWith('/whep');
  }

  /// Builds a local loopback `/__whysignage_whep.html?url=...` player URL for low-latency WebRTC WHEP streams.
  Future<String> buildWhepPlayerUrl(String rawStreamUrl) async {
    var target = rawStreamUrl.trim();
    final lower = target.toLowerCase();
    if (lower.startsWith('whep://')) {
      target = 'https://${target.substring('whep://'.length)}';
    } else if (lower.startsWith('webrtc://')) {
      target = 'https://${target.substring('webrtc://'.length)}';
    }
    final uri = await ensureStarted();
    return '${uri.toString()}/__whysignage_whep.html?url=${Uri.encodeQueryComponent(target)}';
  }

  /// Rewrites relative device endpoints (`/api/v1/device/auth-proxy/...`) to localhost signed loopback URLs.
  Future<String> resolveSignedProxyUrl(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if ((_proxyUpstreamBase == null || _proxySigner == null) && _proxyFallback == null) {
      return trimmed;
    }
    final uri = await ensureStarted();
    if (trimmed.startsWith('/api/v1/device/auth-proxy/')) {
      final rest = trimmed.substring('/api/v1/device/auth-proxy/'.length);
      return '${uri.toString()}/auth-proxy/$rest';
    }
    if (trimmed.startsWith('/api/v1/device/')) {
      return '${uri.toString()}$trimmed';
    }
    return trimmed;
  }

  Uri? get baseUri =>
      _server == null ? null : Uri.parse('http://127.0.0.1:${_server!.port}');

  Future<Uri> ensureStarted() async {
    if (_server != null) {
      return Uri.parse('http://127.0.0.1:${_server!.port}');
    }
    if (_starting != null) {
      return _starting!;
    }
    final fut = _startInternal();
    _starting = fut;
    try {
      return await fut;
    } finally {
      _starting = null;
    }
  }

  Future<Uri> _startInternal() async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = srv;
    srv.listen(_handleRequest);
    return Uri.parse('http://127.0.0.1:${srv.port}');
  }

  Future<String> prepareBundleUrl(
    File zipFile,
    String sha256Hex, {
    Directory? extractRoot,
  }) async {
    final normSha = sha256Hex.trim().toLowerCase();
    if (normSha.isEmpty) {
      throw const FormatException('Empty SHA-256 hash for HTML5 zip bundle');
    }
    final cacheBase = extractRoot ?? zipFile.parent.parent.parent;
    final targetDir = Directory(p.join(cacheBase.path, 'html5', normSha));
    final sentinel = File(p.join(targetDir.path, '.extracted'));
    final indexFile = File(p.join(targetDir.path, 'index.html'));

    if (!await sentinel.exists() || !await indexFile.exists()) {
      final bytes = await zipFile.readAsBytes();
      await extractZipArchive(bytes, targetDir);
      if (!await indexFile.exists()) {
        throw const FormatException('index.html missing from HTML5 zip bundle');
      }
      await sentinel.writeAsString(normSha, flush: true);
    }

    _bundleDirs[normSha] = targetDir;
    final uri = await ensureStarted();
    return '${uri.toString()}/html5/$normSha/index.html';
  }

  /// Registers verified plugin client_widget asset files by relative path and serves
  /// them over localhost loopback with WhySignage JS SDK injection.
  Future<String> preparePluginWidgetUrl(
    String pluginId,
    String entrypointPath,
    Map<String, File> verifiedFilesByRelPath,
  ) async {
    final cleanPluginId = pluginId.trim();
    if (cleanPluginId.isEmpty ||
        cleanPluginId.contains('/') ||
        cleanPluginId.contains('\\') ||
        cleanPluginId == '..' ||
        cleanPluginId.contains('..')) {
      throw FormatException('Invalid plugin ID for offline widget server: $pluginId');
    }

    final normalizedMap = <String, File>{};
    for (final entry in verifiedFilesByRelPath.entries) {
      final rel = entry.key.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
      if (rel.isEmpty || rel.contains('\x00')) continue;
      final segs = rel.split('/').where((s) => s.isNotEmpty).toList();
      if (segs.isEmpty || segs.any((s) => s == '..')) {
        throw FormatException('Path traversal rejected in plugin asset: ${entry.key}');
      }
      normalizedMap[segs.join('/')] = entry.value;
    }

    var cleanEntrypoint = entrypointPath.trim().replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    if (cleanEntrypoint.isEmpty) {
      cleanEntrypoint = 'index.html';
    }
    if (!normalizedMap.containsKey(cleanEntrypoint)) {
      throw FormatException('Plugin widget entrypoint not found in verified assets: $cleanEntrypoint');
    }

    _pluginFiles[cleanPluginId] = normalizedMap;
    final uri = await ensureStarted();
    return '${uri.toString()}/plugins/${Uri.encodeComponent(cleanPluginId)}/$cleanEntrypoint';
  }

  void _handleRequest(HttpRequest req) async {
    try {
      final pathStr = req.uri.path;
      if (pathStr == '/__whysignage_sdk.js') {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('Content-Type', 'application/javascript; charset=utf-8');
        req.response.write(kWhySignageSdkJs);
        await req.response.close();
        return;
      }
      if (pathStr == '/__whysignage_whep.html') {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('Content-Type', 'text/html; charset=utf-8');
        req.response.write(kWhySignageWhepHtml);
        await req.response.close();
        return;
      }

      if (pathStr == '/edge-sensor' && req.method.toUpperCase() == 'POST') {
        final rawBytes = await req.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
        try {
          final parsed = jsonDecode(utf8.decode(rawBytes));
          if (parsed is Map) {
            onEdgeSensorEvent?.call(Map<String, dynamic>.from(parsed));
            req.response.statusCode = HttpStatus.accepted;
            req.response.headers.set('Content-Type', 'application/json; charset=utf-8');
            req.response.write('{"status":"accepted"}');
            await req.response.close();
            return;
          }
        } catch (_) {}
        req.response.statusCode = HttpStatus.badRequest;
        req.response.write('Invalid JSON sensor payload');
        await req.response.close();
        return;
      }

      if (pathStr.startsWith('/auth-proxy/') ||
          pathStr.startsWith('/device-proxy/') ||
          pathStr.startsWith('/api/v1/device/')) {
        var isTraversal = pathStr.contains('..') || pathStr.contains('\x00');
        if (!isTraversal) {
          try {
            final decoded1 = Uri.decodeFull(pathStr);
            final decoded2 = Uri.decodeFull(decoded1);
            isTraversal = decoded1.contains('..') ||
                decoded1.contains('\x00') ||
                decoded2.contains('..') ||
                decoded2.contains('\x00');
          } catch (_) {
            isTraversal = true;
          }
        }
        if (isTraversal) {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
        await _handleSignedProxy(req, pathStr);
        return;
      }

      if (pathStr.startsWith('/plugins/')) {
        final rest = pathStr.substring('/plugins/'.length);
        final slashIdx = rest.indexOf('/');
        final rawPluginId = slashIdx < 0 ? rest : rest.substring(0, slashIdx);
        final pluginId = Uri.decodeComponent(rawPluginId);
        final relPathRaw = slashIdx < 0 ? 'index.html' : rest.substring(slashIdx + 1);
        final relClean = relPathRaw.isEmpty ? 'index.html' : relPathRaw;
        final segments = relClean.split('/').where((s) => s.isNotEmpty).toList();
        if (segments.isEmpty || segments.any((s) => s == '..') || relClean.contains('\x00')) {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
        final pluginMap = _pluginFiles[pluginId];
        final f = pluginMap?[segments.join('/')];
        if (f == null || !await f.exists()) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        final ext = p.extension(segments.last).toLowerCase();
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('Content-Type', _mimeForExtension(ext));
        if (ext == '.html' || ext == '.htm') {
          var html = await f.readAsString();
          if (!html.contains('/__whysignage_sdk.js')) {
            const tag = '<script src="/__whysignage_sdk.js"></script>';
            final headIdx = html.toLowerCase().indexOf('<head>');
            if (headIdx >= 0) {
              html = html.replaceRange(headIdx + 6, headIdx + 6, '\n  $tag');
            } else {
              html = '$tag\n$html';
            }
          }
          req.response.write(html);
        } else {
          await req.response.addStream(f.openRead());
        }
        await req.response.close();
        return;
      }

      if (!pathStr.startsWith('/html5/')) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      final rest = pathStr.substring('/html5/'.length);
      final slashIdx = rest.indexOf('/');
      final bundleKey = slashIdx < 0 ? rest : rest.substring(0, slashIdx);
      final relPathRaw = slashIdx < 0 ? 'index.html' : rest.substring(slashIdx + 1);
      final bundleDir = _bundleDirs[bundleKey];
      if (bundleDir == null) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }

      final relClean = relPathRaw.isEmpty ? 'index.html' : relPathRaw;
      final segments = relClean.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.isEmpty || segments.any((s) => s == '..') || relClean.contains('\x00')) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }

      final rootAbs = p.normalize(bundleDir.absolute.path);
      final filePath = p.normalize(p.joinAll([rootAbs, ...segments]));
      if (!p.isWithin(rootAbs, filePath)) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }

      final f = File(filePath);
      if (!await f.exists()) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }

      final ext = p.extension(filePath).toLowerCase();
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.set('Content-Type', _mimeForExtension(ext));
      if (ext == '.html' || ext == '.htm') {
        var html = await f.readAsString();
        if (!html.contains('/__whysignage_sdk.js')) {
          const tag = '<script src="/__whysignage_sdk.js"></script>';
          final headIdx = html.toLowerCase().indexOf('<head>');
          if (headIdx >= 0) {
            html = html.replaceRange(headIdx + 6, headIdx + 6, '\n  $tag');
          } else {
            html = '$tag\n$html';
          }
        }
        req.response.write(html);
      } else {
        await req.response.addStream(f.openRead());
      }
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }

  static String rewriteProxySetCookie(String rawCookie, String pathStr) {
    final parts = rawCookie
        .split(';')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return rawCookie;
    final filtered = <String>[parts.first];
    for (var i = 1; i < parts.length; i++) {
      final attr = parts[i];
      final lower = attr.toLowerCase();
      if (lower.startsWith('domain=') || lower == 'secure') continue;
      if (lower.startsWith('path=')) continue;
      filtered.add(attr);
    }
    final targetPath = pathStr.startsWith('/auth-proxy/') ? '/auth-proxy/' : '/';
    filtered.add('Path=$targetPath');
    return filtered.join('; ');
  }

  Future<void> _handleSignedProxy(HttpRequest req, String pathStr) async {
    final base = _proxyUpstreamBase;
    final signer = _proxySigner;
    final fallback = _proxyFallback;
    if ((base == null || signer == null) && fallback == null) {
      req.response.statusCode = HttpStatus.serviceUnavailable;
      req.response.write('Device proxy not configured');
      await req.response.close();
      return;
    }
    final upstreamPath = pathStr.startsWith('/auth-proxy/')
        ? '/api/v1/device/auth-proxy/${pathStr.substring('/auth-proxy/'.length)}'
        : pathStr.startsWith('/api/v1/device/')
            ? pathStr
            : () {
                final raw = pathStr.substring('/device-proxy'.length);
                return raw.startsWith('/api/') ? raw : '/api/v1/device$raw';
              }();
    final bodyBytes = await req.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
    final fwdHeaders = <String, String>{};
    for (final h in const ['cookie', 'accept', 'content-type', 'x-requested-with']) {
      final vals = req.headers[h];
      if (vals != null && vals.isNotEmpty) {
        fwdHeaders[h] = vals.join(', ');
      }
    }
    if (base != null && signer != null) {
      final signedHeaders = await signer(req.method, upstreamPath, bodyBytes);
      final upstreamUri = base.replace(
        path: upstreamPath,
        query: req.uri.hasQuery ? req.uri.query : null,
      );
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      try {
        final upReq = await client.openUrl(req.method, upstreamUri);
        upReq.followRedirects = false;
        fwdHeaders.forEach((k, v) => upReq.headers.set(k, v));
        signedHeaders.forEach((k, v) => upReq.headers.set(k, v));
        if (bodyBytes.isNotEmpty) {
          upReq.add(bodyBytes);
        }
        final upResp = await upReq.close();
        req.response.statusCode = upResp.statusCode;
        for (final h in const ['content-type', 'cache-control', 'etag']) {
          final v = upResp.headers.value(h);
          if (v != null && v.isNotEmpty) {
            req.response.headers.set(h, v);
          }
        }
        final setCookies = upResp.headers[HttpHeaders.setCookieHeader];
        if (setCookies != null) {
          for (final sc in setCookies) {
            req.response.headers.add(
              HttpHeaders.setCookieHeader,
              rewriteProxySetCookie(sc, pathStr),
            );
          }
        }
        final loc = upResp.headers.value(HttpHeaders.locationHeader);
        if (loc != null && loc.isNotEmpty) {
          final rewrittenLoc = loc.replaceFirst(
            '/api/v1/device/auth-proxy/',
            '/auth-proxy/',
          );
          req.response.headers.set(HttpHeaders.locationHeader, rewrittenLoc);
        }
        await req.response.addStream(upResp);
        await req.response.close();
        return;
      } catch (_) {
        if (fallback == null) {
          req.response.statusCode = HttpStatus.badGateway;
          req.response.write('Device proxy upstream unreachable');
          await req.response.close();
          return;
        }
      } finally {
        client.close(force: true);
      }
    }
    if (fallback != null) {
      final pathWithQuery = req.uri.hasQuery ? '$upstreamPath?${req.uri.query}' : upstreamPath;
      final fbResp = await fallback(
        req.method,
        pathWithQuery,
        fwdHeaders,
        bodyBytes.isEmpty ? null : bodyBytes,
      );
      req.response.statusCode = fbResp.statusCode;
      fbResp.headers.forEach((k, vals) {
        final lower = k.toLowerCase();
        if (lower == 'set-cookie') {
          for (final sc in vals) {
            req.response.headers.add(
              HttpHeaders.setCookieHeader,
              rewriteProxySetCookie(sc, pathStr),
            );
          }
        } else if (lower == 'location' && vals.isNotEmpty) {
          req.response.headers.set(
            HttpHeaders.locationHeader,
            vals.first.replaceFirst('/api/v1/device/auth-proxy/', '/auth-proxy/'),
          );
        } else if (lower == 'content-type' || lower == 'cache-control' || lower == 'etag') {
          if (vals.isNotEmpty) req.response.headers.set(k, vals.join(', '));
        }
      });
      if (fbResp.bodyBytes.isNotEmpty) {
        req.response.add(fbResp.bodyBytes);
      }
      await req.response.close();
    }
  }

  static String _mimeForExtension(String ext) {
    switch (ext) {
      case '.html':
      case '.htm':
        return 'text/html; charset=utf-8';
      case '.js':
      case '.mjs':
        return 'application/javascript; charset=utf-8';
      case '.css':
        return 'text/css; charset=utf-8';
      case '.json':
        return 'application/json; charset=utf-8';
      case '.svg':
        return 'image/svg+xml';
      case '.png':
        return 'image/png';
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.webp':
        return 'image/webp';
      case '.gif':
        return 'image/gif';
      case '.woff2':
        return 'font/woff2';
      case '.woff':
        return 'font/woff';
      case '.mp3':
        return 'audio/mpeg';
      case '.mp4':
        return 'video/mp4';
      default:
        return 'application/octet-stream';
    }
  }

  Future<void> stop() async {
    _bundleDirs.clear();
    _pluginFiles.clear();
    final srv = _server;
    _server = null;
    if (srv != null) {
      await srv.close(force: true);
    }
  }
}
