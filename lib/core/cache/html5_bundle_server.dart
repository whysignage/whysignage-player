import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Canonical JS Bridge SDK automatically injected into SignageWebView pages
/// and locally served HTML5 .ZIP bundles.
const String kWhySignageSdkJs = r'''
(function () {
  var existing = window.WhySignage || {};
  if (existing.__initialized) {
    return;
  }
  function postBridge(action, params) {
    var payload = JSON.stringify({ action: action, params: params || {} });
    if (window.WhySignageBridge && typeof window.WhySignageBridge.postMessage === 'function') {
      window.WhySignageBridge.postMessage(payload);
      return true;
    }
    if (window.parent && window.parent !== window && typeof window.parent.postMessage === 'function') {
      window.parent.postMessage({ type: 'whysignage:deeplink', action: action, params: params || {} }, '*');
      return true;
    }
    return false;
  }
  var fallback = {
    __initialized: true,
    version: '2.25.0',
    post: postBridge,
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
    openWayfinder: function (buildingId, dest) {
      var params = { id: buildingId || 'default' };
      if (dest) params.dest = dest;
      return postBridge('wayfinder.open', params);
    },
    emitEvent: function (name, data) {
      var params = { name: name };
      if (data !== undefined) {
        params.data = typeof data === 'string' ? data : JSON.stringify(data);
      }
      return postBridge('event.emit', params);
    }
  };
  for (var k in fallback) {
    if (Object.prototype.hasOwnProperty.call(fallback, k) && existing[k] === undefined) {
      existing[k] = fallback[k];
    }
  }
  existing.__initialized = true;
  if (!existing.version) existing.version = '2.25.0';
  window.WhySignage = existing;
  try {
    window.dispatchEvent(new CustomEvent('whysignage:ready', { detail: { version: existing.version } }));
  } catch (_) {}
})();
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
  void Function(Map<String, dynamic> event)? onEdgeSensorEvent;

  /// Configures signed upstream device proxy credentials for `/auth-proxy/*` and `/device-proxy/*`.
  void configureDeviceProxy({
    required Uri upstreamServerUri,
    required Future<Map<String, String>> Function(String method, String path, List<int> body) signHeaders,
  }) {
    _proxyUpstreamBase = upstreamServerUri;
    _proxySigner = signHeaders;
  }

  /// Rewrites relative device endpoints (`/api/v1/device/auth-proxy/...`) to localhost signed loopback URLs.
  Future<String> resolveSignedProxyUrl(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (_proxyUpstreamBase == null || _proxySigner == null) return trimmed;
    final uri = await ensureStarted();
    if (trimmed.startsWith('/api/v1/device/auth-proxy/')) {
      final rest = trimmed.substring('/api/v1/device/auth-proxy/'.length);
      return '${uri.toString()}/auth-proxy/$rest';
    }
    if (trimmed.startsWith('/api/v1/device/')) {
      return '${uri.toString()}/device-proxy$trimmed';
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

      if (pathStr.startsWith('/auth-proxy/') || pathStr.startsWith('/device-proxy/')) {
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

  Future<void> _handleSignedProxy(HttpRequest req, String pathStr) async {
    final base = _proxyUpstreamBase;
    final signer = _proxySigner;
    if (base == null || signer == null) {
      req.response.statusCode = HttpStatus.serviceUnavailable;
      req.response.write('Device proxy not configured');
      await req.response.close();
      return;
    }
    final upstreamPath = pathStr.startsWith('/auth-proxy/')
        ? '/api/v1/device/auth-proxy/${pathStr.substring('/auth-proxy/'.length)}'
        : () {
            final raw = pathStr.substring('/device-proxy'.length);
            return raw.startsWith('/api/') ? raw : '/api/v1/device$raw';
          }();
    final bodyBytes = await req.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
    final signedHeaders = await signer(req.method, upstreamPath, bodyBytes);
    final upstreamUri = base.replace(
      path: upstreamPath,
      query: req.uri.hasQuery ? req.uri.query : null,
    );
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final upReq = await client.openUrl(req.method, upstreamUri);
      upReq.followRedirects = false;
      for (final h in const ['cookie', 'accept', 'content-type', 'x-requested-with']) {
        final vals = req.headers[h];
        if (vals != null && vals.isNotEmpty) {
          upReq.headers.set(h, vals.join(', '));
        }
      }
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
          req.response.headers.add(HttpHeaders.setCookieHeader, sc);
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
    } finally {
      client.close(force: true);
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
