import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('playlist_switch handler reconciles manifest without overriding zone main', () {
    final appSrc = File('lib/app.dart').readAsStringSync();
    final match = RegExp(
      r"case 'playlist_switch':([\s\S]*?)break;",
    ).firstMatch(appSrc);
    expect(match, isNotNull);
    final caseBody = match!.group(1)!;
    expect(caseBody, contains('_syncManifestAndAssets()'));
    expect(caseBody, contains("emitGlobalEvent('playlist_switch', payload)"));
    expect(caseBody, isNot(contains('handleDeeplink')));
    expect(caseBody, isNot(contains("['zone']")));
  });
}
