import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// File I/O runs on the real event loop, but its continuations can be queued
/// on the widget test clock. Let both advance after the widgets unmount.
Future<void> drainWidgetFileWrites(WidgetTester tester) async {
  if (!Platform.isWindows) return;
  for (var i = 0; i < 24; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

/// Serialized cache index writes may still hold handles after scene switches.
/// Pump while Windows reports sharing violations. Never suppress cleanup errors.
Future<void> removeDemoDirectory(
  WidgetTester tester,
  Directory directory,
) async {
  await drainWidgetFileWrites(tester);
  for (var attempt = 0; ; attempt++) {
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
      return;
    } on FileSystemException catch (error) {
      if (!Platform.isWindows ||
          error.osError?.errorCode != 32 ||
          attempt >= 10) {
        rethrow;
      }
      await drainWidgetFileWrites(tester);
    }
  }
}
