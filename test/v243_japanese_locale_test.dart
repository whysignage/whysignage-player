import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/i18n/app_localizations.dart';

void main() {
  test('Japanese (ja / ja-JP) localization is supported and translated', () {
    expect(AppLocalizations.supportedLocales, contains('ja'));
    expect(AppLocalizations.normalize('ja'), 'ja');
    expect(AppLocalizations.normalize('ja-JP'), 'ja');
    expect(AppLocalizations.normalize('ja_JP'), 'ja');
    expect(AppLocalizations.normalize('en-US'), 'en');

    const ja = AppLocalizations('ja-JP');
    expect(ja.isRtl, isFalse);
    expect(ja.textDirection, TextDirection.ltr);

    final jpPattern = RegExp(r'[\u3040-\u30ff\u4e00-\u9faf]');
    for (final key in [
      'connect',
      'quarantine_title',
      'waiting_content',
      'kiosk_unlock_title',
      'try_offline_demo',
    ]) {
      expect(
        jpPattern.hasMatch(ja.tr(key)),
        isTrue,
        reason: 'Key $key must contain genuine Japanese text',
      );
    }
  });
}
