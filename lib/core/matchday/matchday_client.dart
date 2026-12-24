import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../crypto/signage_crypto.dart';
import '../models/device_identity.dart';
import '../models/manifest.dart';
import '../network/relay_tunnel_client.dart';

const String kMatchdayPluginId = 'com.whysignage.matchday';
const String kMatchdayPlaylistUrlPrefix =
    '/api/v1/device/plugins/com.whysignage.matchday/assets/widget/index.html#';

final RegExp kMatchdayIdPattern = RegExp(r'^match-[a-z2-7]{26}$');
final RegExp kMatchdayLogoPattern = RegExp(r'^\d{1,15}-[0-9a-f]{32}\.png$');

const int kMatchdayMaxWidgetBytes = 96 << 10;
const int kMatchdayMaxFrameBytes = 64 << 10;
const int kMatchdayMaxLogoBytes = 250000;

bool isValidMatchdayId(String? value) {
  if (value == null || value.length != 32) {
    return false;
  }
  if (value.contains('\n') || value.contains('\r')) {
    return false;
  }
  return kMatchdayIdPattern.hasMatch(value);
}

bool isValidMatchdayLogoId(String? value) {
  if (value == null || value.isEmpty || value.length > 52) {
    return false;
  }
  if (value.contains('\n') || value.contains('\r')) {
    return false;
  }
  return kMatchdayLogoPattern.hasMatch(value);
}

/// Recognizes only the exact official relative Matchday playlist URL.
String? matchdayIdFromPlaylistUrl(String? value) {
  if (value == null || !value.startsWith(kMatchdayPlaylistUrlPrefix)) {
    return null;
  }
  final id = value.substring(kMatchdayPlaylistUrlPrefix.length);
  return isValidMatchdayId(id) ? id : null;
}

/// Extracts a Matchday game ID only for eligible playlist items (`web` or `plugin`
/// without a `media_id`) matching the exact official relative URL.
String? matchdayIdFromVerifiedPlaylistItem({
  required String? type,
  required String? mediaId,
  required String? url,
}) {
  if (mediaId != null && mediaId.isNotEmpty) {
    return null;
  }
  final rawType = (type ?? '').trim().toLowerCase();
  if (rawType != 'web' && rawType != 'plugin') {
    return null;
  }
  return matchdayIdFromPlaylistUrl(url);
}

/// Detects any URL referencing Matchday plugin or device/operator routes so
/// malformed or unauthorized entries never fall back to general WebView rendering.
bool isMatchdayEndpointReference(String? rawUrl) {
  if (rawUrl == null || rawUrl.isEmpty) {
    return false;
  }
  var decoded = rawUrl;
  try {
    decoded = Uri.decodeFull(rawUrl);
  } catch (_) {}
  final combined = '${rawUrl.toLowerCase()} ${decoded.toLowerCase()}';
  return combined.contains(kMatchdayPluginId) ||
      combined.contains('/plugins/matchday');
}

/// Confirms that [manifest] explicitly authorizes [matchdayId] via the exact
/// official Matchday playlist entrypoint.
bool isMatchdayIdAuthorizedInManifest(Manifest manifest, String matchdayId) {
  if (!isValidMatchdayId(matchdayId)) {
    return false;
  }
  final expectedUrl = '$kMatchdayPlaylistUrlPrefix$matchdayId';
  for (final pl in manifest.playlists) {
    for (final item in pl.items) {
      if (item.url == expectedUrl &&
          matchdayIdFromVerifiedPlaylistItem(
                type: item.type,
                mediaId: item.mediaId,
                url: item.url,
              ) ==
              matchdayId) {
        return true;
      }
    }
  }
  for (final tpl in [manifest.template, ...manifest.extraTemplates]) {
    for (final zone in tpl.zones) {
      final fixed = zone.fixedItem;
      if (fixed != null &&
          fixed.url == expectedUrl &&
          matchdayIdFromVerifiedPlaylistItem(
                type: fixed.type,
                mediaId: fixed.mediaId,
                url: fixed.url,
              ) ==
              matchdayId) {
        return true;
      }
    }
  }
  return false;
}

class MatchdayHttpException implements Exception {
  final int status;

  const MatchdayHttpException(this.status);

  bool get isAccessRevoked => status == 401 || status == 403 || status == 404;

  @override
  String toString() => 'Matchday HTTP $status';
}

class MatchdayCancelledException implements Exception {
  const MatchdayCancelledException();

  @override
  String toString() => 'Matchday request cancelled';
}

class MatchdayCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = <void Function()>[];

  bool get isCancelled => _cancelled;

  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void cancel() {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    final copy = List<void Function()>.from(_listeners);
    _listeners.clear();
    for (final listener in copy) {
      try {
        listener();
      } catch (_) {}
    }
  }
}

class MatchdayFrame {
  final String id;
  final int revision;
  final Map<String, dynamic> state;

  const MatchdayFrame({
    required this.id,
    required this.revision,
    required this.state,
  });

  Map<String, dynamic> get theme => state['theme'] as Map<String, dynamic>;

  factory MatchdayFrame.fromJson(
    Map<String, dynamic> json, {
    String? expectedId,
  }) {
    final rawId = json['id'];
    final rawRevision = json['revision'];
    final rawState = json['state'];
    if (rawId is! String || !isValidMatchdayId(rawId)) {
      throw const FormatException('Invalid Matchday frame');
    }
    if (expectedId != null && rawId != expectedId) {
      throw const FormatException('Invalid Matchday frame');
    }
    if (rawRevision is! num || !rawRevision.isFinite) {
      throw const FormatException('Invalid Matchday frame');
    }
    if (rawState is! Map) {
      throw const FormatException('Invalid Matchday frame');
    }
    final stateMap = Map<String, dynamic>.from(rawState);
    final rawRev = stateMap['rev'];
    final rawTheme = stateMap['theme'];
    if (rawRev is! num || !rawRev.isFinite || rawTheme is! Map) {
      throw const FormatException('Invalid Matchday frame');
    }
    stateMap['theme'] = Map<String, dynamic>.from(rawTheme);
    return MatchdayFrame(
      id: rawId,
      revision: rawRevision.toInt(),
      state: stateMap,
    );
  }
}

String? _headerValue(Map<String, String> headers, String lowerName) {
  final direct = headers[lowerName];
  if (direct != null) {
    return direct;
  }
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == lowerName) {
      return entry.value;
    }
  }
  return null;
}

/// Reads an HTTP response body up to [maxBytes], rejecting non-2xx responses
/// with [MatchdayHttpException] and rejecting oversize declared or streamed bodies.
Future<Uint8List> boundedMatchdayBody({
  required int statusCode,
  required Map<String, String> headers,
  required Stream<List<int>> stream,
  required int maxBytes,
  MatchdayCancelToken? cancelToken,
}) async {
  if (cancelToken != null && cancelToken.isCancelled) {
    unawaited(stream.listen((_) {}).cancel().catchError((_) {}));
    throw const MatchdayCancelledException();
  }
  if (statusCode < 200 || statusCode >= 300) {
    unawaited(stream.listen((_) {}).cancel().catchError((_) {}));
    throw MatchdayHttpException(statusCode);
  }
  if (maxBytes < 0) {
    unawaited(stream.listen((_) {}).cancel().catchError((_) {}));
    throw StateError('Invalid Matchday response');
  }

  final rawContentLength = _headerValue(headers, 'content-length');
  if (rawContentLength != null && rawContentLength.trim().isNotEmpty) {
    final declared = int.tryParse(rawContentLength.trim());
    if (declared == null || declared < 0 || declared > maxBytes) {
      unawaited(stream.listen((_) {}).cancel().catchError((_) {}));
      throw StateError('Invalid Matchday response');
    }
  }

  final completer = Completer<Uint8List>();
  final buffer = Uint8List(maxBytes);
  var length = 0;
  StreamSubscription<List<int>>? sub;
  void Function()? cancelListener;

  void detachCancelListener() {
    if (cancelListener != null && cancelToken != null) {
      cancelToken.removeListener(cancelListener!);
      cancelListener = null;
    }
  }

  void fail(Object error, [StackTrace? st]) {
    if (completer.isCompleted) {
      return;
    }
    detachCancelListener();
    final activeSub = sub;
    sub = null;
    if (activeSub != null) {
      unawaited(activeSub.cancel().catchError((_) {}));
    }
    if (st != null) {
      completer.completeError(error, st);
    } else {
      completer.completeError(error);
    }
  }

  if (cancelToken != null) {
    cancelListener = () {
      fail(const MatchdayCancelledException());
    };
    cancelToken.addListener(cancelListener!);
    if (cancelToken.isCancelled) {
      fail(const MatchdayCancelledException());
      return completer.future;
    }
  }

  sub = stream.listen(
    (chunk) {
      if (completer.isCompleted || chunk.isEmpty) {
        return;
      }
      if (length + chunk.length > maxBytes) {
        fail(StateError('Matchday response too large'));
        return;
      }
      buffer.setRange(length, length + chunk.length, chunk);
      length += chunk.length;
    },
    onError: (Object err, StackTrace st) {
      fail(err, st);
    },
    onDone: () {
      if (completer.isCompleted) {
        return;
      }
      detachCancelListener();
      sub = null;
      completer.complete(Uint8List.sublistView(buffer, 0, length));
    },
    cancelOnError: true,
  );

  return completer.future;
}

abstract class MatchdayReadClient {
  Future<String> matchdayWidget(String id, {MatchdayCancelToken? cancelToken});

  Future<MatchdayFrame> matchdayFrame(
    String id, {
    MatchdayCancelToken? cancelToken,
  });

  Future<Uint8List> matchdayLogo(
    String id,
    String logo, {
    MatchdayCancelToken? cancelToken,
  });
}

/// Signed device-authenticated Matchday reader using Ed25519 device request headers.
/// Never follows redirects, omits cookies, and enforces bounded response bodies.
class DeviceMatchdayClient implements MatchdayReadClient {
  final DeviceIdentity identity;
  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final int Function() _nowEpochSec;
  RelayTunnelClient? _tunnel;
  final bool _ownsTunnel;

  DeviceMatchdayClient({
    required this.identity,
    http.Client? httpClient,
    RelayTunnelClient? tunnel,
    int Function()? nowEpochSec,
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null,
        _nowEpochSec = nowEpochSec ??
            (() => DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000),
        _ownsTunnel = tunnel == null {
    if (tunnel != null) {
      _tunnel = tunnel;
    } else if ((identity.relayUrl ?? '').trim().isNotEmpty &&
        (identity.serverId ?? '').trim().isNotEmpty) {
      _tunnel = RelayTunnelClient(
        relayUrl: identity.relayUrl!,
        serverId: identity.serverId!,
        identity: identity,
      );
    }
  }

  bool get usesDirectHttp =>
      identity.serverUrl != null && identity.serverUrl!.trim().isNotEmpty;

  Future<Map<String, String>> _buildSignedGetHeaders(String path) async {
    final deviceId = identity.deviceId?.trim() ?? '';
    if (identity.pairingState != PairingState.approved || deviceId.isEmpty) {
      throw StateError('Device is not paired for Matchday reads');
    }
    final ts = _nowEpochSec();
    final sig = await SignageCrypto.signDeviceRequest(
      ed25519SeedB64: identity.ed25519SeedB64,
      method: 'GET',
      path: path,
      timestampSec: ts,
    );
    return <String, String>{
      'X-Device-ID': deviceId,
      'X-Device-Timestamp': ts.toString(),
      'X-Device-Signature': sig,
      'Cache-Control': 'no-store',
    };
  }

  Future<http.StreamedResponse> _sendDirectWithCancellation(
    http.Request req,
    MatchdayCancelToken? cancelToken,
  ) async {
    if (cancelToken == null) {
      return _httpClient.send(req);
    }
    if (cancelToken.isCancelled) {
      throw const MatchdayCancelledException();
    }
    final completer = Completer<http.StreamedResponse>();
    void onCancel() {
      if (!completer.isCompleted) {
        completer.completeError(const MatchdayCancelledException());
      }
    }

    cancelToken.addListener(onCancel);
    _httpClient.send(req).then((resp) {
      if (completer.isCompleted) {
        unawaited(resp.stream.listen((_) {}).cancel().catchError((_) {}));
        return;
      }
      completer.complete(resp);
    }, onError: (Object err, StackTrace st) {
      if (!completer.isCompleted) {
        completer.completeError(err, st);
      }
    });

    try {
      return await completer.future;
    } finally {
      cancelToken.removeListener(onCancel);
    }
  }

  Future<({Uint8List bytes, Map<String, String> headers})> _getMatchday(
    String id,
    String suffix, {
    required int maxBytes,
    MatchdayCancelToken? cancelToken,
  }) async {
    if (!isValidMatchdayId(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid match identifier');
    }
    if (cancelToken != null && cancelToken.isCancelled) {
      throw const MatchdayCancelledException();
    }

    final path = '/api/v1/device/plugins/matchday/games/$id$suffix';
    final reqHeaders = await _buildSignedGetHeaders(path);
    if (cancelToken != null && cancelToken.isCancelled) {
      throw const MatchdayCancelledException();
    }

    if (usesDirectHttp) {
      try {
        final base = Uri.parse(identity.serverUrl!.trim());
        if (base.scheme != 'http' && base.scheme != 'https') {
          throw StateError('Unsupported Matchday server URL scheme');
        }
        final uri = Uri(
          scheme: base.scheme,
          host: base.host,
          port: base.hasPort ? base.port : null,
          path: path,
        );
        final req = http.Request('GET', uri)
          ..followRedirects = false
          ..headers.addAll(reqHeaders);
        final streamed = await _sendDirectWithCancellation(req, cancelToken);
        final bytes = await boundedMatchdayBody(
          statusCode: streamed.statusCode,
          headers: streamed.headers,
          stream: streamed.stream,
          maxBytes: maxBytes,
          cancelToken: cancelToken,
        );
        return (bytes: bytes, headers: streamed.headers);
      } on MatchdayHttpException {
        rethrow;
      } on MatchdayCancelledException {
        rethrow;
      } on StateError {
        rethrow;
      } on FormatException {
        rethrow;
      } on ArgumentError {
        rethrow;
      } catch (_) {
        if (_tunnel == null) {
          rethrow;
        }
      }
    }

    final activeTunnel = _tunnel;
    if (activeTunnel == null) {
      throw StateError('Neither serverUrl nor relayUrl is configured');
    }
    final tResp = await activeTunnel.request(
      method: 'GET',
      path: path,
      headers: reqHeaders,
      body: const <int>[],
      frameClass: 'control',
    );
    final bytes = await boundedMatchdayBody(
      statusCode: tResp.statusCode,
      headers: tResp.headers,
      stream: Stream<List<int>>.value(tResp.body),
      maxBytes: maxBytes,
      cancelToken: cancelToken,
    );
    return (bytes: bytes, headers: tResp.headers);
  }

  @override
  Future<String> matchdayWidget(
    String id, {
    MatchdayCancelToken? cancelToken,
  }) async {
    final res = await _getMatchday(
      id,
      '/widget',
      maxBytes: kMatchdayMaxWidgetBytes,
      cancelToken: cancelToken,
    );
    final ct = (_headerValue(res.headers, 'content-type') ?? '')
        .trim()
        .toLowerCase();
    if (!ct.startsWith('text/html')) {
      throw const FormatException('Invalid Matchday widget type');
    }
    return utf8.decode(res.bytes);
  }

  @override
  Future<MatchdayFrame> matchdayFrame(
    String id, {
    MatchdayCancelToken? cancelToken,
  }) async {
    final res = await _getMatchday(
      id,
      '',
      maxBytes: kMatchdayMaxFrameBytes,
      cancelToken: cancelToken,
    );
    final ct = (_headerValue(res.headers, 'content-type') ?? '')
        .trim()
        .toLowerCase();
    if (!ct.startsWith('application/json')) {
      throw const FormatException('Invalid Matchday frame type');
    }
    final decoded = jsonDecode(utf8.decode(res.bytes));
    if (decoded is! Map) {
      throw const FormatException('Invalid Matchday frame');
    }
    return MatchdayFrame.fromJson(
      Map<String, dynamic>.from(decoded),
      expectedId: id,
    );
  }

  @override
  Future<Uint8List> matchdayLogo(
    String id,
    String logo, {
    MatchdayCancelToken? cancelToken,
  }) async {
    if (!isValidMatchdayLogoId(logo)) {
      throw ArgumentError.value(logo, 'logo', 'Invalid Matchday image');
    }
    final res = await _getMatchday(
      id,
      '/logos/$logo',
      maxBytes: kMatchdayMaxLogoBytes,
      cancelToken: cancelToken,
    );
    final ct = (_headerValue(res.headers, 'content-type') ?? '').trim();
    if (ct.toLowerCase() != 'image/png') {
      throw const FormatException('Invalid Matchday image type');
    }
    return res.bytes;
  }

  Future<void> close() async {
    if (_ownsTunnel && _tunnel != null) {
      await _tunnel!.close();
    }
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }
}
