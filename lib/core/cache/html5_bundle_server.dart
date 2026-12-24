import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'plugin_widget_context.dart';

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
  var nativeCapability = typeof __WHYSIGNAGE_BRIDGE_CAPABILITY__ === 'string'
    ? __WHYSIGNAGE_BRIDGE_CAPABILITY__ : null;
  var existing = window.WhySignage || {};
  if (existing.__initialized && !nativeCapability) {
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
      if (!nativeCapability) return false;
      payloadObj.capability = nativeCapability;
      window.WhySignageBridge.postMessage(JSON.stringify(payloadObj));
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
    getContext: function () { return Object.assign({ zoneId: 'main', locale: navigator.language || 'en', config: {} }, window.__WHYSIGNAGE_CONTEXT__ || {}); },
    getConfig: function () { return fallback.getContext().config || {}; },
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
      on: onEvent,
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
    if (Object.prototype.hasOwnProperty.call(fallback, k) && (nativeCapability || existing[k] === undefined)) {
      existing[k] = fallback[k];
    }
  }
  existing.__initialized = true;
  if (!existing.version) existing.version = '2.26.0';
  window.WhySignage = existing;
  // The loopback SDK can load before the trusted native page-finished
  // injection. Do not advertise a usable channel during that interval.
  var hasNativeChannel = !!(window.WhySignageBridge &&
    typeof window.WhySignageBridge.postMessage === 'function');
  existing.nativeBridgeReady = hasNativeChannel && !!nativeCapability;
  if (hasNativeChannel && !existing.nativeBridgeReady) return;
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
  if (totalEntries > 500) throw const FormatException('ZIP entry count exceeds limit');
  var totalDecoded = 0;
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
    final boundedSize = bd.getUint32(pos + 24, Endian.little);
    if (boundedSize > 16 * 1024 * 1024 || totalDecoded + boundedSize > 64 * 1024 * 1024) {
      throw const FormatException('ZIP decoded size exceeds limit');
    }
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
      decoded = await _readBounded(Stream<List<int>>.value(compressed).transform(ZLibDecoder(raw: true)), boundedSize);
    } else {
      throw FormatException('Unsupported ZIP compression method: $compressionMethod');
    }

    if (decoded.length != boundedSize) throw const FormatException('ZIP decoded size mismatch');
    totalDecoded += decoded.length;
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

const _maxProxyBodyBytes = 1024 * 1024;
const _proxyCapabilityKey = '__ws_view';

Future<Uint8List> _readBounded(Stream<List<int>> stream, int limit) async {
  final out = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (out.length + chunk.length > limit) throw const FormatException('Body exceeds configured limit');
    out.add(chunk);
  }
  return out.takeBytes();
}

/// Localhost loopback HTTP server that unpacks cached HTML5 .ZIP bundles on disk
/// and serves them offline with Content-Type headers and WhySignage JS SDK injection.
class LocalHtml5BundleServer {
  static final LocalHtml5BundleServer instance = LocalHtml5BundleServer();

  HttpServer? _server;
  HttpServer? _proxyServer;
  final Map<String, HttpServer> _contentOrigins = {};

  String? contentIsolationScope(Uri uri) {
    if (uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.userInfo.isNotEmpty) return null;
    for (final entry in _contentOrigins.entries) {
      if (entry.value.port == uri.port && uri.path.startsWith(entry.key)) return entry.key;
    }
    return null;
  }

  bool isIsolatedContent(Uri uri) => contentIsolationScope(uri) != null;

  Future<Uri> _contentOrigin(String prefix) async {
    final current = _contentOrigins[prefix];
    if (current != null) return Uri.parse('http://127.0.0.1:${current.port}');
    if (_contentOrigins.length >= 64) {
      final evict = _contentOrigins.keys.first;
      await _contentOrigins.remove(evict)?.close(force: true);
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _contentOrigins[prefix] = server;
    server.listen((req) async {
      final path = req.uri.path;
      final rawReqUri = req.requestedUri.toString();
      final rawPathPart = req.uri.toString().split('?').first;
      if (prefix.startsWith('/plugins/') &&
          req.headers.value('host') == '127.0.0.1:${server.port}' &&
          const {'GET', 'HEAD'}.contains(req.method) &&
          path.startsWith('/api/v1/public/') &&
          rawPathPart.startsWith('/api/v1/public/') &&
          !rawPathPart.contains('%') &&
          !rawReqUri.split('?').first.contains('%') &&
          !path.contains('\\') &&
          !path.contains('//') &&
          !req.uri.pathSegments.any((s) => s == '.' || s == '..')) {
        req.response.headers.set('Content-Security-Policy', "default-src 'none'; sandbox; frame-src 'none'; child-src 'none'; frame-ancestors 'none'; object-src 'none'");
        req.response.headers.set('X-Content-Type-Options', 'nosniff');
        final base = _proxyUpstreamBase;
        if (base == null || (base.scheme != 'http' && base.scheme != 'https')) {
          req.response.statusCode = HttpStatus.serviceUnavailable;
          await req.response.close();
          return;
        }
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 5)
          ..idleTimeout = const Duration(seconds: 5);
        try {
          final basePath = base.path.endsWith('/')
              ? base.path.substring(0, base.path.length - 1)
              : base.path;
          final targetUri = base.replace(
            path: '$basePath$path',
            query: req.uri.hasQuery ? req.uri.query : null,
          );
          final upstreamReq = await client
              .openUrl(req.method, targetUri)
              .timeout(const Duration(seconds: 10));
          upstreamReq.followRedirects = false;
          upstreamReq.persistentConnection = false;
          upstreamReq.cookies.clear();
          upstreamReq.headers.removeAll(HttpHeaders.cookieHeader);
          upstreamReq.headers.removeAll(HttpHeaders.authorizationHeader);
          final accept = req.headers.value(HttpHeaders.acceptHeader);
          if (accept != null) {
            upstreamReq.headers.set(HttpHeaders.acceptHeader, accept);
          }
          final upstreamRes = await upstreamReq
              .close()
              .timeout(const Duration(seconds: 10));
          if (upstreamRes.isRedirect ||
              (upstreamRes.statusCode >= 300 && upstreamRes.statusCode < 400)) {
            await upstreamRes.drain<void>().timeout(const Duration(seconds: 5));
            req.response.statusCode = HttpStatus.serviceUnavailable;
            await req.response.close();
            return;
          }
          final bodyBytes = req.method == 'HEAD'
              ? const <int>[]
              : await upstreamRes
                  .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk))
                  .timeout(const Duration(seconds: 15));
          req.response.statusCode = upstreamRes.statusCode;
          final contentType = upstreamRes.headers.contentType;
          if (contentType != null) {
            req.response.headers.contentType = contentType;
          }
          if (req.method != 'HEAD' && bodyBytes.isNotEmpty) {
            req.response.add(bodyBytes);
          }
          await req.response.close();
        } catch (_) {
          try {
            req.response.statusCode = HttpStatus.serviceUnavailable;
          } catch (_) {}
          try {
            await req.response.close();
          } catch (_) {}
        } finally {
          client.close(force: true);
        }
        return;
      }
      if (req.headers.value('host') != '127.0.0.1:${server.port}' ||
          !const {'GET', 'HEAD'}.contains(req.method) ||
          !(path.startsWith(prefix) || path == '/__whysignage_sdk.js')) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      req.response.headers.set('Content-Security-Policy', "frame-src 'none'; child-src 'none'; frame-ancestors 'none'; object-src 'none'");
      req.response.headers.set('X-Content-Type-Options', 'nosniff');
      _handleRequest(req);
    });
    return Uri.parse('http://127.0.0.1:${server.port}');
  }
  Future<Uri>? _proxyStarting;
  final Map<String, ({String secret, DateTime expires})> _proxyGrants = {};
  String? edgeSensorToken;

  static String _newCapability() {
    final random = math.Random.secure();
    return base64UrlEncode(List<int>.generate(32, (_) => random.nextInt(256)));
  }

  /// Allow read-only asset routes, plus interactive requests to the configured dashboard.
  static String? proxyGrantPath(Uri uri) {
    final route = uri.pathSegments;
    if (route.any((s) => s.isEmpty || s == '.' || s == '..' || s.contains('/') ||
        s.contains('\\') || s.contains('\x00'))) return null;
    if (route.length >= 3 && route[0] == 'auth-proxy') {
      return '/auth-proxy/${Uri.encodeComponent(route[1])}/';
    }
    if (route.length < 6 || route[0] != 'api' || route[1] != 'v1' || route[2] != 'device') return null;
    if (route[3] != 'html5' && route[3] != 'plugins') return null;
    return '/api/v1/device/${route[3]}/${Uri.encodeComponent(route[4])}/';
  }

  Future<Uri> _startProxy() async {
    if (_proxyServer != null) return Uri.parse('http://127.0.0.1:${_proxyServer!.port}');
    if (_proxyStarting != null) return _proxyStarting!;
    final future = () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _proxyServer = server;
      final base = Uri.parse('http://127.0.0.1:${server.port}');
      server.listen((req) => _handleAuthorizedProxy(req, base));
      return base;
    }();
    _proxyStarting = future;
    try {
      return await future;
    } finally {
      _proxyStarting = null;
    }
  }

  Future<void> _handleAuthorizedProxy(HttpRequest req, Uri base) async {
    final prefix = proxyGrantPath(req.uri);
    final entry = prefix == null ? null : _proxyGrants[prefix];
    final now = DateTime.now();
    final grant = entry != null && entry.expires.isAfter(now) ? entry.secret : null;
    final method = req.method.toUpperCase();
    final dashboard = prefix?.startsWith('/auth-proxy/') == true;
    final reqOrigin = req.headers.value('origin');
    final referer = Uri.tryParse(req.headers.value('referer') ?? '');
    final ownReferer = referer != null && referer.hasAuthority && referer.origin == base.origin;
    final supplied = req.uri.queryParameters[_proxyCapabilityKey];
    final cookieName = 'ws_view_${prefix?.hashCode.abs()}';
    final cookieOk = req.cookies.any((c) => c.name == cookieName && c.value == grant);
    final bootstrap = method == 'GET' && supplied != null && supplied == grant;
    if (grant == null || req.headers.value('host') != base.authority ||
        (reqOrigin != null && reqOrigin != base.origin) ||
        (!bootstrap && !(cookieOk && (ownReferer || reqOrigin == base.origin))) ||
        !(const {'GET', 'HEAD'}.contains(method) ||
          (dashboard && const {'POST', 'PUT', 'PATCH', 'DELETE'}.contains(method)))) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    _proxyGrants[prefix!] = (secret: grant, expires: now.add(const Duration(minutes: 30)));
    req.response.headers.set('Referrer-Policy', 'same-origin');
    req.response.headers.set('Cache-Control', 'no-store');
    if (bootstrap) {
      req.response.cookies.add(Cookie(cookieName, grant)..httpOnly = true..path = prefix);
    }
    try {
      await _handleSignedProxy(req, req.uri.path, capabilityCookieName: cookieName);
    } on FormatException {
      req.response.statusCode = HttpStatus.requestEntityTooLarge;
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
      } catch (_) {}
    }
  }
  Future<Uri>? _starting;
  final Map<String, Directory> _bundleDirs = {};
  final Map<String, Map<String, File>> _pluginFiles = {};
  final Map<String, Map<String, dynamic>> _pluginContexts = {};
  Uri? _proxyUpstreamBase;
  Future<Map<String, String>> Function(String method, String path, List<int> body)? _proxySigner;
  ProxyFallbackHandler? _proxyFallback;
  void Function(Map<String, dynamic> event)? onEdgeSensorEvent;

  /// Configures signed upstream device proxy credentials for `/auth-proxy/*` and `/device-proxy/*`.
  void clearDeviceProxy() {
    _proxyGrants.clear();
    _proxyUpstreamBase = null;
    _proxySigner = null;
    _proxyFallback = null;
  }

  void configureDeviceProxy({
    Uri? upstreamServerUri,
    Future<Map<String, String>> Function(String method, String path, List<int> body)? signHeaders,
    ProxyFallbackHandler? relayFallback,
  }) {
    _proxyUpstreamBase = upstreamServerUri;
    _proxySigner = signHeaders;
    _proxyFallback = relayFallback;
    _proxyGrants.clear();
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
    final routed = trimmed.startsWith('/api/v1/device/auth-proxy/')
        ? trimmed.replaceFirst('/api/v1/device/auth-proxy/', '/auth-proxy/')
        : trimmed;
    final parsed = Uri.tryParse(routed);
    final prefix = parsed == null ? null : proxyGrantPath(parsed);
    if (parsed == null || parsed.hasAuthority || prefix == null) return 'about:blank';
    final base = await _startProxy();
    if (!_proxyGrants.containsKey(prefix) && _proxyGrants.length >= 256) _proxyGrants.clear();
    final now = DateTime.now();
    _proxyGrants.removeWhere((_, entry) => !entry.expires.isAfter(now));
    final grant = _proxyGrants.putIfAbsent(prefix, () => (
      secret: _newCapability(), expires: now.add(const Duration(minutes: 30)),
    )).secret;
    return base.replace(path: parsed.path, queryParameters: {
      ...parsed.queryParameters, _proxyCapabilityKey: grant,
    }).toString();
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
    srv.listen((req) async {
      if (req.uri.path.startsWith('/plugins/') || req.uri.path.startsWith('/html5/')) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      _handleRequest(req);
    });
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
    final uri = await _contentOrigin('/html5/$normSha/');
    return '${uri.toString()}/html5/$normSha/index.html';
  }

  /// Registers verified plugin client_widget asset files by relative path and serves
  /// them over localhost loopback with WhySignage JS SDK injection.
  Future<String> preparePluginWidgetUrl(
    String pluginId,
    String entrypointPath,
    Map<String, File> verifiedFilesByRelPath, {
    Map<String, dynamic>? verifiedContext,
    Uri? originalUri,
    String? revision,
  }) async {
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
    if (verifiedContext != null && verifiedContext['pluginId'] == cleanPluginId) {
      _pluginContexts[cleanPluginId] = verifiedContext;
    } else {
      _pluginContexts.remove(cleanPluginId);
    }
    final uri = await _contentOrigin('/plugins/${Uri.encodeComponent(cleanPluginId)}/');
    final local = Uri.parse('${uri.toString()}/plugins/${Uri.encodeComponent(cleanPluginId)}/$cleanEntrypoint');
    return localPluginWidgetUri(local, originalUri, revision).toString();
  }

  void forgetPluginWidget(String pluginId) {
    _pluginFiles.remove(pluginId);
    _pluginContexts.remove(pluginId);
  }

  void _handleRequest(HttpRequest req) async {
    try {
      final pathStr = req.uri.path;
      if (pathStr == '/__whysignage_sdk.js' ||
          pathStr == '/api/v1/device/sdk/whysignage-sdk.js') {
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
        final token = edgeSensorToken;
        if (token == null || token.length < 32 || req.headers.value('authorization') != 'Bearer $token') {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
        final rawBytes = await _readBounded(req, _maxProxyBodyBytes);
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
          final context = _pluginContexts[pluginId];
          if (context != null) {
            html = injectVerifiedPluginWidgetContext(html, context);
          }
          req.response.headers.set('Cache-Control', 'no-store');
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

  Future<void> _handleSignedProxy(HttpRequest req, String pathStr, {
    required String capabilityCookieName,
  }) async {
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
        ? '/api/v1/device$pathStr'
        : pathStr;
    final query = Map<String, List<String>>.of(req.uri.queryParametersAll)..remove(_proxyCapabilityKey);
    final encodedQuery = Uri(queryParameters: query.isEmpty ? null : query).query;
    final bodyBytes = await _readBounded(req, _maxProxyBodyBytes);
    final fwdHeaders = <String, String>{};
    for (final h in const ['accept', 'content-type', 'x-requested-with']) {
      final vals = req.headers[h];
      if (vals != null && vals.isNotEmpty) fwdHeaders[h] = vals.join(', ');
    }
    final cookies = req.cookies.where((c) => c.name != capabilityCookieName && !c.name.startsWith('ws_view_'));
    if (cookies.isNotEmpty) fwdHeaders['cookie'] = cookies.map((c) => '${c.name}=${c.value}').join('; ');
    if (base != null && signer != null) {
      final signedHeaders = await signer(req.method, upstreamPath, bodyBytes);
      final upstreamUri = base.replace(
        path: upstreamPath,
        query: encodedQuery.isEmpty ? null : encodedQuery,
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
        for (final h in const ['content-type', 'etag']) {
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
      final pathWithQuery = encodedQuery.isNotEmpty ? '$upstreamPath?$encodedQuery' : upstreamPath;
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
        } else if (lower == 'content-type' || lower == 'etag') {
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
    _proxyGrants.clear();
    for (final server in _contentOrigins.values) {
      await server.close(force: true);
    }
    _contentOrigins.clear();
    await _proxyServer?.close(force: true);
    _proxyServer = null;
    _bundleDirs.clear();
    _pluginFiles.clear();
    _pluginContexts.clear();
    final srv = _server;
    _server = null;
    if (srv != null) {
      await srv.close(force: true);
    }
  }
}
