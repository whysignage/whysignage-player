import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/edge_ai/edge_plugin_sdk.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';

class _FakeVoiceRecorder implements VoiceAudioRecorder {
  bool _recording = false;

  @override
  bool get isRecording => _recording;

  @override
  Future<void> start() async {
    _recording = true;
  }

  @override
  Future<Uint8List> stop() async {
    _recording = false;
    return Uint8List.fromList(utf8.encode('RIFF_FAKE_WAV'));
  }

  @override
  Future<void> dispose() async {
    _recording = false;
  }
}

class _StubVoiceHttpClient extends http.BaseClient {
  int sendCalls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    sendCalls++;
    final path = request.url.path;
    if (path.endsWith('/transcribe')) {
      final body = utf8.encode(jsonEncode({'text': "Dov'è il reparto farmacia?"}));
      return http.StreamedResponse(
        Stream<List<int>>.fromIterable(<List<int>>[body]),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }
    if (path.endsWith('/api/generate')) {
      final payload = jsonEncode({
        'response':
            '{"answer":"Al piano 1, corsia B.","intent":"wayfinder:bldg-hq:farmacia"}',
      });
      final body = utf8.encode(payload);
      return http.StreamedResponse(
        Stream<List<int>>.fromIterable(<List<int>>[body]),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }
    return http.StreamedResponse(
      Stream<List<int>>.fromIterable(<List<int>>[utf8.encode('not found')]),
      404,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('isLocalOnlyEndpoint permits loopback/RFC1918 and blocks cloud egress', () {
    expect(isLocalOnlyEndpoint(Uri.parse('http://127.0.0.1:8088/transcribe')), isTrue);
    expect(isLocalOnlyEndpoint(Uri.parse('http://localhost:11434/api/generate')), isTrue);
    expect(isLocalOnlyEndpoint(Uri.parse('http://[::1]:8088/transcribe')), isTrue);
    expect(isLocalOnlyEndpoint(Uri.parse('http://192.168.1.50:11434')), isTrue);
    expect(isLocalOnlyEndpoint(Uri.parse('http://10.0.0.5:8080')), isTrue);
    expect(isLocalOnlyEndpoint(Uri.parse('http://172.16.1.2:8080')), isTrue);

    expect(isLocalOnlyEndpoint(Uri.parse('https://api.openai.com/v1/audio')), isFalse);
    expect(isLocalOnlyEndpoint(Uri.parse('https://8.8.8.8/api')), isFalse);
    expect(isLocalOnlyEndpoint(Uri.parse('file:///etc/passwd')), isFalse);
    expect(isLocalOnlyEndpoint(null), isFalse);
  });

  test('LocalVoiceKioskClient executes local Whisper + Ollama QA & allowlisted intent',
      () async {
    final ctrl = InteractiveController(defaultLocale: 'it');
    addTearDown(ctrl.dispose);
    final httpStub = _StubVoiceHttpClient();
    final client = LocalVoiceKioskClient(
      recorder: _FakeVoiceRecorder(),
      httpClient: httpStub,
      intentRouter: LocalVoiceIntentRouter(ctrl),
    );
    addTearDown(client.dispose);

    // 1. Denied intent when allowedActions lacks wayfinder.open -> answer preserved
    final denied = await client.processVoiceAudio(
      audioBytes: Uint8List.fromList([1, 2, 3, 4]),
      whisperEndpoint: Uri.parse('http://127.0.0.1:8088/transcribe'),
      ollamaEndpoint: Uri.parse('http://localhost:11434'),
      allowedActions: const ['locale.set'],
    );
    expect(denied.transcript, "Dov'è il reparto farmacia?");
    expect(denied.answer, 'Al piano 1, corsia B.');
    expect(denied.intent, 'wayfinder:bldg-hq:farmacia');
    expect(denied.intentExecuted, isFalse);
    expect(ctrl.activeWayfinderBuildingId, isNull);

    // 2. Allowed intent routes into InteractiveController
    final allowed = await client.processVoiceAudio(
      audioBytes: Uint8List.fromList([1, 2, 3, 4]),
      whisperEndpoint: Uri.parse('http://192.168.1.20:8088/transcribe'),
      ollamaEndpoint: Uri.parse('http://192.168.1.21:11434'),
      allowedActions: const ['wayfinder.open', 'locale.set'],
    );
    expect(allowed.answer, 'Al piano 1, corsia B.');
    expect(allowed.intentExecuted, isTrue);
    expect(ctrl.activeWayfinderBuildingId, 'bldg-hq');
    expect(ctrl.activeWayfinderDestId, 'farmacia');

    // 3. Remote endpoints fail without making HTTP requests
    final prevCalls = httpStub.sendCalls;
    await expectLater(
      client.processVoiceAudio(
        audioBytes: Uint8List.fromList([1, 2, 3]),
        whisperEndpoint: Uri.parse('https://api.openai.com/v1/audio/transcriptions'),
        ollamaEndpoint: Uri.parse('http://127.0.0.1:11434'),
      ),
      throwsStateError,
    );
    await expectLater(
      client.processTextQuestion(
        question: 'Ciao',
        ollamaEndpoint: Uri.parse('https://api.openai.com/v1/chat'),
      ),
      throwsStateError,
    );
    expect(httpStub.sendCalls, prevCalls);
  });

  test('SignageWebView enforces deny-by-default mic and camera permissions', () {
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {WebViewPermissionResourceType.microphone},
        const [],
      ),
      isFalse,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {WebViewPermissionResourceType.microphone},
        const ['locale.set'],
      ),
      isFalse,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {WebViewPermissionResourceType.microphone},
        const ['ai.voice.local'],
      ),
      isTrue,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {WebViewPermissionResourceType.microphone},
        const ['ai'],
      ),
      isTrue,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {WebViewPermissionResourceType.microphone},
        const ['ai.*'],
      ),
      isTrue,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {WebViewPermissionResourceType.microphone},
        const ['*'],
      ),
      isTrue,
    );

    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {WebViewPermissionResourceType.camera},
        const ['ai.voice.local'],
      ),
      isFalse,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {WebViewPermissionResourceType.camera},
        const ['ai.vision.anonymous'],
      ),
      isTrue,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {WebViewPermissionResourceType.camera},
        const ['ai'],
      ),
      isTrue,
    );

    // Combined cam+mic requires both permissions (or umbrella ai/ai.*/*)
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {
          WebViewPermissionResourceType.camera,
          WebViewPermissionResourceType.microphone,
        },
        const ['ai.voice.local'],
      ),
      isFalse,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed(
        {
          WebViewPermissionResourceType.camera,
          WebViewPermissionResourceType.microphone,
        },
        const ['ai.voice.local', 'ai.vision.anonymous'],
      ),
      isTrue,
    );
  });

  test('InteractiveController accepts both loc and lang params and SDK exposes voice APIs', () {
    final ctrl = InteractiveController(defaultLocale: 'en');
    addTearDown(ctrl.dispose);

    expect(
      ctrl.handleDeeplink(
        Uri.parse('whysignage://locale/set?loc=ja'),
        sourceZoneId: 'z1',
        allowedActions: const ['locale.set'],
      ),
      isTrue,
    );
    expect(ctrl.activeLocale, 'ja');

    expect(
      ctrl.handleDeeplink(
        Uri.parse('whysignage://locale/set?lang=it'),
        sourceZoneId: 'z1',
        allowedActions: const ['locale.set'],
      ),
      isTrue,
    );
    expect(ctrl.activeLocale, 'it');

    for (final fn in const [
      'init',
      'emitVoiceIntent',
      'reportAnonymousAudience',
      'voiceRecordStart',
      'voiceRecordStop',
      'voiceAsk',
    ]) {
      expect(kWhySignageSdkJs, contains(fn));
    }
  });

  test('DeviceMediaPermissionBridge & MethodChannelVoiceAudioRecorder invoke Android MethodChannel',
      () async {
    const channel = MethodChannel('whysignage/window_control');
    final recordedCalls = <MethodCall>[];
    var grantResult = true;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      recordedCalls.add(call);
      switch (call.method) {
        case 'requestMediaPermissions':
          return <String, Object>{
            'granted': grantResult,
            'camera': grantResult,
            'microphone': grantResult,
          };
        case 'startVoiceRecording':
          return true;
        case 'stopVoiceRecording':
          return Uint8List.fromList(utf8.encode('RIFF_ANDROID_WAV'));
        default:
          return null;
      }
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final bridge = DeviceMediaPermissionBridge(channel, true);
    expect(await bridge.ensurePermissions(camera: true, microphone: true), isTrue);
    expect(recordedCalls.last.method, 'requestMediaPermissions');
    expect(
      (recordedCalls.last.arguments as Map)['permissions'],
      const ['camera', 'microphone'],
    );

    grantResult = false;
    expect(await bridge.ensurePermissions(microphone: true), isFalse);

    final androidRecorder =
        createPlatformVoiceAudioRecorder(channel: channel, isAndroidOverride: true);
    expect(androidRecorder, isA<MethodChannelVoiceAudioRecorder>());
    expect(androidRecorder.isRecording, isFalse);
    await androidRecorder.start();
    expect(androidRecorder.isRecording, isTrue);
    final wav = await androidRecorder.stop();
    expect(androidRecorder.isRecording, isFalse);
    expect(utf8.decode(wav), 'RIFF_ANDROID_WAV');
  });

  test('SignageWebView.handleWebViewPermissionRequest enforces allowlist before OS prompt',
      () async {
    var osPromptCalls = 0;
    var nextOsGrant = true;
    SignageWebView.osPermissionRequesterOverride = ({
      bool camera = false,
      bool microphone = false,
    }) async {
      osPromptCalls++;
      return nextOsGrant;
    };
    addTearDown(() {
      SignageWebView.osPermissionRequesterOverride = null;
    });

    var grantedCount = 0;
    var deniedCount = 0;

    // 1. Disallowed by zone allowlist -> deny without invoking OS prompt
    final blocked = await SignageWebView.handleWebViewPermissionRequest(
      types: {WebViewPermissionResourceType.microphone},
      allowedActions: const ['locale.set'],
      grant: () async => grantedCount++,
      deny: () async => deniedCount++,
    );
    expect(blocked, isFalse);
    expect(osPromptCalls, 0);
    expect(grantedCount, 0);
    expect(deniedCount, 1);

    // 2. Allowed by zone allowlist + OS grants -> grant called
    nextOsGrant = true;
    final allowedOk = await SignageWebView.handleWebViewPermissionRequest(
      types: {WebViewPermissionResourceType.microphone},
      allowedActions: const ['ai.voice.local'],
      grant: () async => grantedCount++,
      deny: () async => deniedCount++,
    );
    expect(allowedOk, isTrue);
    expect(osPromptCalls, 1);
    expect(grantedCount, 1);

    // 3. Allowed by zone allowlist + OS denies -> deny called
    nextOsGrant = false;
    final osDenied = await SignageWebView.handleWebViewPermissionRequest(
      types: {WebViewPermissionResourceType.camera},
      allowedActions: const ['ai.vision.anonymous'],
      grant: () async => grantedCount++,
      deny: () async => deniedCount++,
    );
    expect(osDenied, isFalse);
    expect(osPromptCalls, 2);
    expect(deniedCount, 2);
  });

  test('SignageWebView.resolveEffectiveAllowedActions grants AI plugin defaults without overriding explicit zone restrictions', () {
    // 1. Default zone (empty allowedActions) running official ai-voice-kiosk (remote or local offline bundle)
    final voiceRemote = SignageWebView.resolveEffectiveAllowedActions(
      zoneAllowedActions: const [],
      itemRawUrl: '/api/v1/device/plugins/com.whysignage.ai-voice-kiosk/assets/widget/index.html',
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed({WebViewPermissionResourceType.microphone}, voiceRemote),
      isTrue,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed({WebViewPermissionResourceType.camera}, voiceRemote),
      isFalse,
    );

    final voiceLocalBundle = SignageWebView.resolveEffectiveAllowedActions(
      zoneAllowedActions: const [],
      activeUrl: 'http://127.0.0.1:41234/bundle/plugin:com.whysignage.ai-voice-kiosk/widget/index.html',
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed({WebViewPermissionResourceType.microphone}, voiceLocalBundle),
      isTrue,
    );

    // 2. Default zone running official ai-audience-counter -> camera allowed, mic denied
    final audience = SignageWebView.resolveEffectiveAllowedActions(
      zoneAllowedActions: const [],
      itemRawUrl: '/api/v1/device/plugins/com.whysignage.ai-audience-counter/assets/widget/index.html',
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed({WebViewPermissionResourceType.camera}, audience),
      isTrue,
    );
    expect(
      SignageWebView.isWebViewPermissionAllowed({WebViewPermissionResourceType.microphone}, audience),
      isFalse,
    );

    // 3. Explicit zone restriction overrides AI plugin default
    final locked = SignageWebView.resolveEffectiveAllowedActions(
      zoneAllowedActions: const ['locale.set'],
      itemRawUrl: '/api/v1/device/plugins/com.whysignage.ai-voice-kiosk/assets/widget/index.html',
    );
    expect(locked, const ['locale.set']);
    expect(
      SignageWebView.isWebViewPermissionAllowed({WebViewPermissionResourceType.microphone}, locked),
      isFalse,
    );

    // 4. Non-AI plugins and external URLs keep zero-trust deny-by-default
    final clock = SignageWebView.resolveEffectiveAllowedActions(
      zoneAllowedActions: const [],
      itemRawUrl: '/api/v1/device/plugins/com.whysignage.clock/assets/widget/clock.html',
    );
    expect(clock, isEmpty);
    final ext = SignageWebView.resolveEffectiveAllowedActions(
      zoneAllowedActions: const [],
      activeUrl: 'https://untrusted.example.com/widget.html',
    );
    expect(ext, isEmpty);
  });
}
