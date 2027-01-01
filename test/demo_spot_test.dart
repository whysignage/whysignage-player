import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/i18n/app_localizations.dart';
import 'package:whysignage_player/features/demo/spot_cache.dart';
import 'package:whysignage_player/features/demo/spot_screen.dart';

class _MissingClip extends SpotCache {
  int downloads = 0;
  bool cancelled = false;
  @override
  Future<File?> cached() async => null;
  @override
  Future<File> download() async {
    downloads++;
    throw const SocketException('offline');
  }

  @override
  void cancel() {
    cancelled = true;
    super.cancel();
  }
}

void main() {
  test('Only the fixed versioned HTTPS resource is used', () {
    expect(SpotCache.source.scheme, 'https');
    expect(SpotCache.source.host, 'whysignage.com');
    expect(
      SpotCache.source.path,
      endsWith('${SpotCache.digest.substring(0, 12)}.mp4'),
    );
    expect(SpotCache.source.hasQuery, false);
  });
  test(
    'Reject bad length, bad content, cancellation and corrupt cache',
    () async {
      final dir = await Directory.systemTemp.createTemp('why-demo-');
      final c = SpotCache(directory: dir);
      try {
        expect(await c.cached(), isNull);
        for (final length in [2, SpotCache.size, SpotCache.size + 1]) {
          await expectLater(
            c.save(Stream.value(Uint8List(length))),
            throwsFormatException,
          );
        }
        expect(dir.listSync(), isEmpty);
        final file = File(
          '${dir.path}/whysignage-demo/${SpotCache.digest}.mp4',
        );
        await file.create(recursive: true);
        await file.writeAsBytes(Uint8List(SpotCache.size));
        expect(await c.cached(), isNull);
        c.cancel();
        await expectLater(c.download(), throwsStateError);
      } finally {
        c.cancel();
        await dir.delete(recursive: true);
      }
    },
  );
  testWidgets('No download until consent. Failure and back return to demo', (
    tester,
  ) async {
    final cache = _MissingClip();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => Navigator.push(
              ctx,
              MaterialPageRoute<void>(
                builder: (_) => SpotScreen(
                  l10n: const AppLocalizations('it'),
                  cache: cache,
                ),
              ),
            ),
            child: const Text('Demo'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Demo'));
    await tester.pumpAndSettle();
    expect(cache.downloads, 0);
    expect(find.textContaining('whysignage.com'), findsOneWidget);
    await tester.tap(find.text('3.13 MB'));
    await tester.pumpAndSettle();
    expect(cache.downloads, 1);
    expect(find.textContaining('Video non disponibile'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Demo'), findsOneWidget);
    expect(cache.cancelled, isTrue);
  });
}
