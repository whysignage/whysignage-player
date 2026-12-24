import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/matchday/matchday_client.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/player/matchday_display.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';

const String _validGameId = 'match-abcde23456abcde23456abcd25';
const String _secondGameId = 'match-23456abcde23456abcde234567';
const String _validLogoHome = '1735000000-0123456789abcdef0123456789abcdef.png';
const String _validLogoAway = '1735000001-fedcba9876543210fedcba9876543210.png';

class _CapturedHttpCall {
  final String method;
  final Uri url;
  final bool followRedirects;
  final Map<String, String> headers;

  const _CapturedHttpCall({
    required this.method,
    required this.url,
    required this.followRedirects,
    required this.headers,
  });
}

class _StubMatchdayHttpClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;
  final List<_CapturedHttpCall> calls = <_CapturedHttpCall>[];

  _StubMatchdayHttpClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    calls.add(
      _CapturedHttpCall(
        method: request.method,
        url: request.url,
        followRedirects: request.followRedirects,
        headers: Map<String, String>.from(request.headers),
      ),
    );
    return handler(request);
  }
}

class _RecordingWebViewDriver implements MatchdayWebViewDriver {
  NavigationDecision Function(NavigationRequest request)? onNavigationRequest;
  void Function(String url)? onPageFinished;
  Future<void> Function(WebViewPermissionRequest request)? onPermissionRequest;
  String? loadedHtml;
  String? loadedBaseUrl;
  final List<String> executedScripts = <String>[];
  bool autoFinishHostLoad;

  _RecordingWebViewDriver({this.autoFinishHostLoad = true});

  @override
  Future<void> initialize({
    required NavigationDecision Function(NavigationRequest request)
        onNavigationRequest,
    required void Function(String url) onPageFinished,
    required Future<void> Function(WebViewPermissionRequest request)
        onPermissionRequest,
    void Function(String message)? onWebError,
  }) async {
    this.onNavigationRequest = onNavigationRequest;
    this.onPageFinished = onPageFinished;
    this.onPermissionRequest = onPermissionRequest;
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    loadedHtml = html;
    loadedBaseUrl = baseUrl;
    if (autoFinishHostLoad) {
      onPageFinished?.call(baseUrl ?? kMatchdayHostBaseUrl);
    }
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    executedScripts.add(javaScript);
  }

  @override
  Widget buildView(BuildContext context) {
    return const SizedBox.expand(key: ValueKey('fake-matchday-webview'));
  }
}

class _FakeMatchdayReadClient implements MatchdayReadClient {
  int widgetCalls = 0;
  int frameCalls = 0;
  final List<String> logoCalls = <String>[];

  Future<String> Function(String id, MatchdayCancelToken? cancelToken)
      onWidget;
  Future<MatchdayFrame> Function(String id, MatchdayCancelToken? cancelToken)
      onFrame;
  Future<Uint8List> Function(
    String id,
    String logo,
    MatchdayCancelToken? cancelToken,
  ) onLogo;

  _FakeMatchdayReadClient({
    Future<String> Function(String id, MatchdayCancelToken? cancelToken)?
        onWidget,
    Future<MatchdayFrame> Function(String id, MatchdayCancelToken? cancelToken)?
        onFrame,
    Future<Uint8List> Function(
      String id,
      String logo,
      MatchdayCancelToken? cancelToken,
    )? onLogo,
  })  : onWidget = onWidget ??
            ((id, _) async =>
                '<!doctype html><html><body><main class="board"></main></body></html>'),
        onFrame = onFrame ??
            ((id, _) async => MatchdayFrame(
                  id: id,
                  revision: 1,
                  state: <String, dynamic>{
                    'rev': 1,
                    'home': <String, dynamic>{'score': 2},
                    'away': <String, dynamic>{'score': 0},
                    'theme': <String, dynamic>{
                      'homeName': 'Blue',
                      'awayName': 'Gold',
                    },
                  },
                )),
        onLogo = onLogo ??
            ((_, _, _) async => Uint8List.fromList(<int>[137, 80, 78, 71]));

  @override
  Future<String> matchdayWidget(String id, {MatchdayCancelToken? cancelToken}) {
    widgetCalls++;
    return onWidget(id, cancelToken);
  }

  @override
  Future<MatchdayFrame> matchdayFrame(
    String id, {
    MatchdayCancelToken? cancelToken,
  }) {
    frameCalls++;
    return onFrame(id, cancelToken);
  }

  @override
  Future<Uint8List> matchdayLogo(
    String id,
    String logo, {
    MatchdayCancelToken? cancelToken,
  }) {
    logoCalls.add(logo);
    return onLogo(id, logo, cancelToken);
  }
}

Future<DeviceIdentity> _createApprovedIdentity({
  String serverUrl = 'https://core.secret-venue.internal:8443',
  String deviceId = 'dev-secret-99',
}) async {
  final edKp = await Ed25519().newKeyPair();
  final edSeed = await edKp.extractPrivateKeyBytes();
  final edPub = await edKp.extractPublicKey();
  final xKp = await X25519().newKeyPair();
  final xPriv = await xKp.extractPrivateKeyBytes();
  final xPub = await xKp.extractPublicKey();
  return DeviceIdentity(
    ed25519SeedB64: base64Encode(edSeed),
    ed25519PublicB64: base64Encode(edPub.bytes),
    x25519PrivateB64: base64Encode(xPriv),
    x25519PublicB64: base64Encode(xPub.bytes),
    serverUrl: serverUrl,
    deviceId: deviceId,
    pairingState: PairingState.approved,
  );
}

Manifest _buildMatchdayManifest({
  required String itemUrl,
  String itemType = 'web',
  String? mediaId,
  List<ZoneOverrideSpec> overrides = const <ZoneOverrideSpec>[],
}) {
  return Manifest(
    version: 1,
    manifestId: 'man-matchday-1',
    workspaceId: 'ws-1',
    deviceId: 'dev-1',
    issuedAtUtc: '2026-12-24T00:00:00Z',
    template: const TemplateSpec(
      id: 'tpl-1',
      name: 'Scoreboard Layout',
      width: 1920,
      height: 1080,
      zones: <ZoneSpec>[
        ZoneSpec(
          id: 'main',
          name: 'Main Scoreboard',
          x: 0,
          y: 0,
          w: 1,
          h: 1,
          zIndex: 1,
          audioEnabled: false,
          volume: 0,
          interactive: false,
          playlistId: 'pl-1',
        ),
      ],
    ),
    playlists: <PlaylistSpec>[
      PlaylistSpec(
        id: 'pl-1',
        name: 'Matchday Playlist',
        syncEnabled: false,
        epochAnchorMs: 0,
        items: <PlaylistItemSpec>[
          PlaylistItemSpec(
            id: 'scoreboard-item',
            mediaId: mediaId,
            type: itemType,
            url: itemUrl,
            durationMs: 10000,
            infinite: true,
            order: 0,
          ),
        ],
      ),
    ],
    assets: const <AssetSpec>[],
    zoneOverrides: overrides,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Matchday URL & bounded body security invariants', () {
    test('recognizes only the exact official relative Matchday playlist entry', () {
      const exact = '$kMatchdayPlaylistUrlPrefix$_validGameId';
      expect(matchdayIdFromPlaylistUrl(exact), _validGameId);
      expect(
        matchdayIdFromVerifiedPlaylistItem(
          type: 'web',
          mediaId: null,
          url: exact,
        ),
        _validGameId,
      );
      expect(
        matchdayIdFromVerifiedPlaylistItem(
          type: 'plugin',
          mediaId: '',
          url: exact,
        ),
        _validGameId,
      );

      final rejectedUrls = <String>[
        'https://signage.example$exact',
        ' $exact',
        '$exact ',
        '$exact\n',
        '$kMatchdayPlaylistUrlPrefix${_validGameId.toUpperCase()}',
        '$exact?x=1',
        '$exact/extra',
        '${kMatchdayPlaylistUrlPrefix}match-short',
        '${kMatchdayPlaylistUrlPrefix}match-0189abcde23456abcde23456ab',
        '${kMatchdayPlaylistUrlPrefix.replaceFirst('index.html', 'other.html')}$_validGameId',
      ];
      for (final invalid in rejectedUrls) {
        expect(matchdayIdFromPlaylistUrl(invalid), isNull, reason: invalid);
      }

      // Non-empty mediaId or unsupported item type must be rejected even with exact URL
      expect(
        matchdayIdFromVerifiedPlaylistItem(
          type: 'web',
          mediaId: 'asset-123',
          url: exact,
        ),
        isNull,
      );
      expect(
        matchdayIdFromVerifiedPlaylistItem(
          type: 'image',
          mediaId: null,
          url: exact,
        ),
        isNull,
      );
    });

    test('boundedMatchdayBody enforces limits, revocations, and stream cancellation',
        () async {
      final ok = await boundedMatchdayBody(
        statusCode: 200,
        headers: const <String, String>{'content-length': '5'},
        stream: Stream<List<int>>.value(utf8.encode('board')),
        maxBytes: 5,
      );
      expect(utf8.decode(ok), 'board');

      for (final status in const <int>[401, 403, 404, 500]) {
        Object? caught;
        try {
          await boundedMatchdayBody(
            statusCode: status,
            headers: const <String, String>{},
            stream: const Stream<List<int>>.empty(),
            maxBytes: 64,
          );
        } catch (e) {
          caught = e;
        }
        expect(caught, isA<MatchdayHttpException>());
        final httpErr = caught! as MatchdayHttpException;
        expect(httpErr.status, status);
        expect(httpErr.isAccessRevoked, status != 500);
      }

      // Oversize declared Content-Length
      await expectLater(
        boundedMatchdayBody(
          statusCode: 200,
          headers: const <String, String>{'Content-Length': '9'},
          stream: Stream<List<int>>.value(utf8.encode('ok')),
          maxBytes: 3,
        ),
        throwsStateError,
      );

      // Oversize streamed chunks cancels subscription immediately
      var streamCancelled = false;
      final controller = StreamController<List<int>>(
        onCancel: () {
          streamCancelled = true;
        },
      );
      final fut = boundedMatchdayBody(
        statusCode: 200,
        headers: const <String, String>{},
        stream: controller.stream,
        maxBytes: 3,
      );
      controller.add(const <int>[1, 2]);
      controller.add(const <int>[3, 4]);
      await expectLater(
        fut,
        throwsA(predicate<Object?>((e) => e.toString().contains('too large'))),
      );
      expect(streamCancelled, isTrue);
      await controller.close();
    });
  });

  group('DeviceMatchdayClient signed device GET requests', () {
    test('signs GET widget, snapshot, and PNG logo requests and enforces types',
        () async {
      final identity = await _createApprovedIdentity();
      final pubKey = SimplePublicKey(
        base64Decode(identity.ed25519PublicB64),
        type: KeyPairType.ed25519,
      );
      const fixedTs = 1798071696;
      final pngBytes = Uint8List.fromList(<int>[137, 80, 78, 71, 13, 10, 26, 10]);

      final stubHttp = _StubMatchdayHttpClient((req) async {
        final p = req.url.path;
        if (p == '/api/v1/device/plugins/matchday/games/$_validGameId/widget') {
          return http.StreamedResponse(
            Stream<List<int>>.value(
              utf8.encode('<html><body>whysignage:matchday:connect</body></html>'),
            ),
            200,
            headers: const <String, String>{
              'content-type': 'text/html; charset=utf-8',
            },
          );
        }
        if (p == '/api/v1/device/plugins/matchday/games/$_validGameId') {
          final body = jsonEncode(<String, dynamic>{
            'id': _validGameId,
            'revision': 4,
            'state': <String, dynamic>{
              'rev': 4,
              'home': <String, dynamic>{'score': 2},
              'theme': <String, dynamic>{
                'homeName': 'Blue',
                'homeLogo': _validLogoHome,
              },
            },
          });
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode(body)),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }
        if (p ==
            '/api/v1/device/plugins/matchday/games/$_validGameId/logos/$_validLogoHome') {
          return http.StreamedResponse(
            Stream<List<int>>.value(pngBytes),
            200,
            headers: const <String, String>{'content-type': 'image/png'},
          );
        }
        return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
      });

      final client = DeviceMatchdayClient(
        identity: identity,
        httpClient: stubHttp,
        nowEpochSec: () => fixedTs,
      );
      addTearDown(client.close);

      final html = await client.matchdayWidget(_validGameId);
      expect(html, contains('whysignage:matchday:connect'));

      final frame = await client.matchdayFrame(_validGameId);
      expect(frame.id, _validGameId);
      expect(frame.revision, 4);
      expect((frame.state['home'] as Map)['score'], 2);

      final logo = await client.matchdayLogo(_validGameId, _validLogoHome);
      expect(logo, pngBytes);

      expect(stubHttp.calls.length, 3);
      final emptyBodySha = SignageCrypto.sha256Hex(const <int>[]);
      for (final call in stubHttp.calls) {
        expect(call.method, 'GET');
        expect(call.followRedirects, isFalse);
        expect(call.headers['X-Device-ID'], identity.deviceId);
        expect(call.headers['X-Device-Timestamp'], fixedTs.toString());
        expect(call.headers['Cache-Control'], 'no-store');
        expect(call.headers.containsKey('Cookie'), isFalse);

        final sigBytes = base64Decode(call.headers['X-Device-Signature']!);
        final canonical = utf8.encode(
          'GET\n${call.url.path}\n$fixedTs\n$emptyBodySha',
        );
        final verified = await Ed25519().verify(
          canonical,
          signature: Signature(sigBytes, publicKey: pubKey),
        );
        expect(verified, isTrue, reason: 'Invalid signature for ${call.url.path}');
      }

      // Rejects path traversal or invalid game/logo identifiers without making HTTP calls
      final beforeCalls = stubHttp.calls.length;
      await expectLater(
        client.matchdayWidget('match-INVALID'),
        throwsArgumentError,
      );
      await expectLater(
        client.matchdayLogo(_validGameId, '../secret.png'),
        throwsArgumentError,
      );
      expect(stubHttp.calls.length, beforeCalls);
    });
  });

  group('MatchdayDisplay sandbox, private channel, no secrets, and disposal', () {
    testWidgets(
        'sandboxes widget over whysignage:matchday:connect, leaks no secrets, '
        'deduplicates logos, clears on revocation/stale, and disposes polling',
        (tester) async {
      late _RecordingWebViewDriver recordedDriver;
      MatchdayDisplay.webViewDriverFactoryOverride = () {
        recordedDriver = _RecordingWebViewDriver();
        return recordedDriver;
      };
      addTearDown(() {
        MatchdayDisplay.webViewDriverFactoryOverride = null;
      });

      var currentNow = DateTime.utc(2026, 12, 24, 12, 0, 0);
      var currentRev = 1;
      var homeScore = 3;
      Object? nextFrameError;
      var widgetShouldFailFirst = true;

      final fakeClient = _FakeMatchdayReadClient(
        onWidget: (id, _) async {
          if (widgetShouldFailFirst) {
            widgetShouldFailFirst = false;
            throw const MatchdayHttpException(404);
          }
          return '<!doctype html><html><body><div id="board">Score</div></body></html>';
        },
        onFrame: (id, _) async {
          final err = nextFrameError;
          if (err != null) {
            throw err;
          }
          return MatchdayFrame(
            id: id,
            revision: currentRev,
            state: <String, dynamic>{
              'rev': currentRev,
              'home': <String, dynamic>{'score': homeScore},
              'away': <String, dynamic>{'score': 1},
              'theme': <String, dynamic>{
                'homeName': 'Milano',
                'awayName': 'Roma',
                'homeLogo': _validLogoHome,
                'awayLogo': _validLogoAway,
              },
            },
          );
        },
        onLogo: (id, logo, _) async {
          if (logo == _validLogoAway) {
            throw const MatchdayHttpException(503);
          }
          return Uint8List.fromList(<int>[137, 80, 78, 71, 1, 2, 3]);
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MatchdayDisplay(
              gameId: _validGameId,
              client: fakeClient,
              now: () => currentNow,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      // 1. Host shell security invariants
      expect(recordedDriver.loadedBaseUrl, kMatchdayHostBaseUrl);
      final hostHtml = recordedDriver.loadedHtml!;
      expect(hostHtml, contains("sandbox', 'allow-scripts'"));
      expect(hostHtml, isNot(contains('allow-same-origin')));
      expect(hostHtml, contains(kMatchdayConnectMessageType));
      expect(hostHtml, contains('new MessageChannel()'));
      expect(hostHtml, contains("connect-src 'none'"));
      expect(hostHtml, isNot(contains('WhySignageBridge')));
      expect(hostHtml, isNot(contains('WhySignageNative')));
      expect(hostHtml, isNot(contains('window.WhySignage')));

      // Navigation guard blocks all external / loopback / bridge schemes
      final nav = recordedDriver.onNavigationRequest!;
      expect(
        nav(const NavigationRequest(url: 'about:srcdoc', isMainFrame: false)),
        NavigationDecision.navigate,
      );
      expect(
        nav(const NavigationRequest(url: kMatchdayHostBaseUrl, isMainFrame: true)),
        NavigationDecision.navigate,
      );
      for (final blockedUrl in const <String>[
        'https://core.secret-venue.internal:8443/api/v1/device/manifest',
        'http://127.0.0.1:18080/api/v1/device/manifest',
        'whysignage://playlist/switch?id=evil',
        'file:///etc/passwd',
        'javascript:alert(1)',
      ]) {
        expect(
          nav(NavigationRequest(url: blockedUrl, isMainFrame: false)),
          NavigationDecision.prevent,
          reason: 'Must block $blockedUrl',
        );
      }

      // 2. Initial 404 shows unavailable status and schedules 3000ms retry
      expect(fakeClient.widgetCalls, 1);
      expect(fakeClient.frameCalls, 0);
      expect(
        recordedDriver.executedScripts.any(
          (s) => s.contains('setStatus') && s.contains(kMatchdayUnavailableStatus),
        ),
        isTrue,
      );

      // Advance 3000ms -> retries open(), mounts widget, and immediately runs first draw()
      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pump();
      await tester.pump();

      expect(fakeClient.widgetCalls, 2);
      expect(fakeClient.frameCalls, 1);
      expect(
        recordedDriver.executedScripts.any((s) => s.contains('mountWidget')),
        isTrue,
      );
      expect(
        recordedDriver.executedScripts.any(
          (s) =>
              s.contains('postState') &&
              s.contains('"score":3') &&
              s.contains(_validLogoHome),
        ),
        isTrue,
      );
      // Home logo succeeded, away logo failed (503) without blocking state delivery
      expect(fakeClient.logoCalls, containsAll(<String>[_validLogoHome, _validLogoAway]));

      // Next 750ms poll: already-delivered homeLogo is NOT re-fetched, failed awayLogo IS retried
      fakeClient.logoCalls.clear();
      currentRev = 2;
      homeScore = 5;
      currentNow = currentNow.add(const Duration(milliseconds: 750));
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pump();

      expect(fakeClient.frameCalls, 2);
      expect(fakeClient.logoCalls, isNot(contains(_validLogoHome)));
      expect(fakeClient.logoCalls, contains(_validLogoAway));
      expect(
        recordedDriver.executedScripts.any((s) => s.contains('"score":5')),
        isTrue,
      );

      // 3. Transient 500 under 5000ms does NOT clear board; >= 5000ms clears board
      recordedDriver.executedScripts.clear();
      nextFrameError = const MatchdayHttpException(500);
      currentNow = currentNow.add(const Duration(milliseconds: 2000));
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pump();
      expect(
        recordedDriver.executedScripts.any((s) => s.contains('postClear')),
        isFalse,
      );

      currentNow = currentNow.add(const Duration(milliseconds: 3500));
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pump();
      expect(
        recordedDriver.executedScripts.any((s) => s.contains('postClear')),
        isTrue,
      );

      // Recover frame, then test immediate clear on 404 assignment revocation
      nextFrameError = null;
      currentNow = currentNow.add(const Duration(milliseconds: 750));
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pump();

      recordedDriver.executedScripts.clear();
      nextFrameError = const MatchdayHttpException(404);
      currentNow = currentNow.add(const Duration(milliseconds: 750));
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pump();
      expect(
        recordedDriver.executedScripts.any((s) => s.contains('postClear')),
        isTrue,
      );

      // 4. Verify zero secrets/headers/URLs ever entered any HTML or JS evaluation
      final allWebContent = <String>[
        hostHtml,
        ...recordedDriver.executedScripts,
      ].join('\n');
      for (final forbidden in const <String>[
        'X-Device-Signature',
        'X-Device-ID',
        'X-Device-Timestamp',
        'ed25519',
        'core.secret-venue.internal',
        'dev-secret-99',
        '/api/v1/device/plugins/matchday',
      ]) {
        expect(allWebContent, isNot(contains(forbidden)), reason: forbidden);
      }

      // 5. Unmount widget -> disposes polling & surface; zero further requests after 30s
      final framesBeforeDispose = fakeClient.frameCalls;
      final widgetsBeforeDispose = fakeClient.widgetCalls;
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();

      expect(
        recordedDriver.executedScripts.any((s) => s.contains('.dispose()')),
        isTrue,
      );
      await tester.pump(const Duration(seconds: 30));
      expect(fakeClient.frameCalls, framesBeforeDispose);
      expect(fakeClient.widgetCalls, widgetsBeforeDispose);
    });
  });

  group('MultizoneStage and ZonePlayer verified Matchday playlist gating', () {
    testWidgets(
        'mounts MatchdayDisplay only for cryptographically verified exact playlist URL '
        'and blocks unsigned, tampered, malformed, or override Matchday entries',
        (tester) async {
      MatchdayDisplay.webViewDriverFactoryOverride = _RecordingWebViewDriver.new;
      addTearDown(() {
        MatchdayDisplay.webViewDriverFactoryOverride = null;
      });

      final cryptoFixtures = await tester.runAsync(() async {
        final serverKp = await Ed25519().newKeyPair();
        final serverPub = await serverKp.extractPublicKey();
        const validUrl = '$kMatchdayPlaylistUrlPrefix$_validGameId';
        final validManifest = _buildMatchdayManifest(itemUrl: validUrl);
        final validEnvelope =
            await SignageCrypto.signManifestForTest(validManifest, serverKp);
        final malformedManifest = _buildMatchdayManifest(
          itemUrl: '${kMatchdayPlaylistUrlPrefix}match-bad',
        );
        final malformedEnvelope = await SignageCrypto.signManifestForTest(
          malformedManifest,
          serverKp,
        );
        final overrideManifest = _buildMatchdayManifest(
          itemUrl: validUrl,
          overrides: const <ZoneOverrideSpec>[
            ZoneOverrideSpec(
              id: 'ov-1',
              zoneId: 'main',
              type: 'web',
              url: validUrl,
              priority: 2,
              enabled: true,
            ),
          ],
        );
        final overrideEnvelope =
            await SignageCrypto.signManifestForTest(overrideManifest, serverKp);
        return (
          serverPubBytes: serverPub.bytes,
          validUrl: validUrl,
          validManifest: validManifest,
          validEnvelope: validEnvelope,
          malformedManifest: malformedManifest,
          malformedEnvelope: malformedEnvelope,
          overrideManifest: overrideManifest,
          overrideEnvelope: overrideEnvelope,
        );
      });
      final fx = cryptoFixtures!;
      final clock = NtpClock();
      final fakeClient = _FakeMatchdayReadClient();

      Future<void> pumpAsyncVerification() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
      }

      // 1. Valid signed manifest + exact Matchday playlist URL -> mounts MatchdayDisplay, never SignageWebView
      await tester.pumpWidget(
        MaterialApp(
          home: MultizoneStage(
            manifest: fx.validManifest,
            signedEnvelope: fx.validEnvelope,
            pinnedServerPubKey: fx.serverPubBytes,
            matchdayClient: fakeClient,
            clock: clock,
            enableMediaKit: false,
          ),
        ),
      );
      await pumpAsyncVerification();

      expect(find.byType(MatchdayDisplay), findsOneWidget);
      expect(find.byType(SignageWebView), findsNothing);
      expect(fakeClient.widgetCalls, 1);

      // 2. Unmounting / switching to unsigned envelope blocks Matchday and stops polling
      await tester.pumpWidget(
        MaterialApp(
          home: MultizoneStage(
            manifest: fx.validManifest,
            signedEnvelope: null,
            pinnedServerPubKey: fx.serverPubBytes,
            matchdayClient: fakeClient,
            clock: clock,
            enableMediaKit: false,
          ),
        ),
      );
      await pumpAsyncVerification();

      expect(find.byType(MatchdayDisplay), findsNothing);
      expect(find.byType(SignageWebView), findsNothing);
      final callsAfterUnsigned = fakeClient.frameCalls;
      await tester.pump(const Duration(seconds: 10));
      expect(fakeClient.frameCalls, callsAfterUnsigned);

      // 3. Signed manifest authorizing game A cannot be used with in-memory playlist pointing to game B
      final unapprovedInMemory = _buildMatchdayManifest(
        itemUrl: '$kMatchdayPlaylistUrlPrefix$_secondGameId',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MultizoneStage(
            manifest: unapprovedInMemory,
            signedEnvelope: fx.validEnvelope,
            pinnedServerPubKey: fx.serverPubBytes,
            matchdayClient: fakeClient,
            clock: clock,
            enableMediaKit: false,
          ),
        ),
      );
      await pumpAsyncVerification();

      expect(find.byType(MatchdayDisplay), findsNothing);
      expect(find.byType(SignageWebView), findsNothing);

      // 4. Malformed Matchday URL in signed manifest is blocked and never falls back to SignageWebView
      await tester.pumpWidget(
        MaterialApp(
          home: MultizoneStage(
            manifest: fx.malformedManifest,
            signedEnvelope: fx.malformedEnvelope,
            pinnedServerPubKey: fx.serverPubBytes,
            matchdayClient: fakeClient,
            clock: clock,
            enableMediaKit: false,
          ),
        ),
      );
      await pumpAsyncVerification();

      expect(find.byType(MatchdayDisplay), findsNothing);
      expect(find.byType(SignageWebView), findsNothing);

      // 5. Zone override targeting Matchday URL is blocked and never falls back to SignageWebView
      await tester.pumpWidget(
        MaterialApp(
          home: MultizoneStage(
            manifest: fx.overrideManifest,
            signedEnvelope: fx.overrideEnvelope,
            pinnedServerPubKey: fx.serverPubBytes,
            matchdayClient: fakeClient,
            clock: clock,
            enableMediaKit: false,
          ),
        ),
      );
      await pumpAsyncVerification();

      expect(find.byType(MatchdayDisplay), findsNothing);
      expect(find.byType(SignageWebView), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
