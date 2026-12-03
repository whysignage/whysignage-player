import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/i18n/app_localizations.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';

const _channel = MethodChannel('com.whysignage.player/qr');
const _identity = DeviceIdentity(
  ed25519SeedB64: 'seed',
  ed25519PublicB64: 'pub',
  x25519PrivateB64: 'xpriv',
  x25519PublicB64: 'xpub',
);

Future<void> _scan(
  WidgetTester tester,
  Future<Object?> Function(MethodCall) scanner, {
  String? clipboard,
}) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, scanner);
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.getData') {
      return clipboard == null ? null : <String, dynamic>{'text': clipboard};
    }
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });
  await tester.pumpWidget(
    MaterialApp(
      home: OnboardingScreen(
        identity: _identity,
        localeCode: 'en',
        onPairSubmit: ({
          required String serverId,
          required String serverUrl,
          required String relayUrl,
          required String enrollmentToken,
        }) async {},
        onPollNow: () {},
        onOpenLinuxPoc: () {},
      ),
    ),
  );
  final button = find.byIcon(Icons.qr_code_scanner);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

bool _hasField(WidgetTester tester, String text) => tester
    .widgetList<TextField>(find.byType(TextField))
    .any((f) => f.controller?.text == text);

void main() {
  final invalid = const AppLocalizations('en').tr('err_invalid_qr');

  testWidgets('a scanned code fills the pairing form', (tester) async {
    await _scan(tester, (call) async {
      expect(call.method, 'scanQr');
      return 'whysignage://pair?server_id=srv-cam&token=tok-1';
    });
    expect(_hasField(tester, 'srv-cam'), isTrue);
    expect(_hasField(tester, 'tok-1'), isTrue);
  });

  testWidgets('closing the scanner ignores the clipboard', (tester) async {
    await _scan(tester, (_) async => null,
        clipboard: 'whysignage://pair?server_id=srv-clip');
    expect(_hasField(tester, 'srv-clip'), isFalse);
    expect(find.text(invalid), findsNothing);
  });

  testWidgets('without a camera the copied link is used', (tester) async {
    await _scan(tester, (_) async => throw PlatformException(code: 'NO_CAMERA'),
        clipboard: 'whysignage://pair?server_id=srv-clip');
    expect(_hasField(tester, 'srv-clip'), isTrue);
  });

  testWidgets('without a native scanner the copied link is used', (tester) async {
    await _scan(tester, (_) async => throw MissingPluginException(),
        clipboard: 'whysignage://pair?server_id=srv-clip');
    expect(_hasField(tester, 'srv-clip'), isTrue);
  });

  testWidgets('a code that is not for pairing shows an error', (tester) async {
    await _scan(tester, (_) async => 'https://example.com');
    expect(find.text(invalid), findsOneWidget);
    expect(_hasField(tester, 'srv-cam'), isFalse);
  });
}
