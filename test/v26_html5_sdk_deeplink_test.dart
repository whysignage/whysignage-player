import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

/// Builds a real binary ZIP archive supporting Store (0) and Deflate (8) entries.
Uint8List buildTestZip(Map<String, List<int>> entries, {bool compressDeflate = true}) {
  final files = <Map<String, dynamic>>[];
  final out = BytesBuilder();

  for (final e in entries.entries) {
    final nameBytes = utf8.encode(e.key);
    final raw = Uint8List.fromList(e.value);
    final method = compressDeflate ? 8 : 0;
    final payload = compressDeflate
        ? Uint8List.fromList(ZLibCodec(raw: true).encode(raw))
        : raw;

    final localOffset = out.length;
    final lfh = ByteData(30);
    lfh.setUint32(0, 0x04034b50, Endian.little);
    lfh.setUint16(4, 20, Endian.little);
    lfh.setUint16(8, method, Endian.little);
    lfh.setUint32(18, payload.length, Endian.little);
    lfh.setUint32(22, raw.length, Endian.little);
    lfh.setUint16(26, nameBytes.length, Endian.little);
    out.add(lfh.buffer.asUint8List());
    out.add(nameBytes);
    out.add(payload);

    files.add({
      'name': nameBytes,
      'method': method,
      'compLen': payload.length,
      'uncompLen': raw.length,
      'offset': localOffset,
    });
  }

  final cdStart = out.length;
  for (final f in files) {
    final nameBytes = f['name'] as List<int>;
    final cd = ByteData(46);
    cd.setUint32(0, 0x02014b50, Endian.little);
    cd.setUint16(4, 20, Endian.little);
    cd.setUint16(6, 20, Endian.little);
    cd.setUint16(10, f['method'] as int, Endian.little);
    cd.setUint32(20, f['compLen'] as int, Endian.little);
    cd.setUint32(24, f['uncompLen'] as int, Endian.little);
    cd.setUint16(28, nameBytes.length, Endian.little);
    cd.setUint32(42, f['offset'] as int, Endian.little);
    out.add(cd.buffer.asUint8List());
    out.add(nameBytes);
  }
  final cdSize = out.length - cdStart;

  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(8, files.length, Endian.little);
  eocd.setUint16(10, files.length, Endian.little);
  eocd.setUint32(12, cdSize, Endian.little);
  eocd.setUint32(16, cdStart, Endian.little);
  out.add(eocd.buffer.asUint8List());
  return out.toBytes();
}

/// Restores real dart:io HttpClient inside widget-binding test files for localhost loopback checks.
class _RealHttpOverrides extends HttpOverrides {}

void main() {
  test('extractZipArchive unpacks Store + Deflate and rejects zip-slip traversal', () async {
    final tmp = await Directory.systemTemp.createTemp('ws_zip_test_');
    addTearDown(() => tmp.delete(recursive: true));

    final deflatedZip = buildTestZip({
      'index.html': utf8.encode('<html><head><title>App</title></head><body>Hi</body></html>'),
      'assets/app.js': utf8.encode('console.log(window.WhySignage.version);'),
    }, compressDeflate: true);

    final outDir = Directory(p.join(tmp.path, 'out'));
    await extractZipArchive(deflatedZip, outDir);
    expect(await File(p.join(outDir.path, 'index.html')).exists(), isTrue);
    expect(
      await File(p.join(outDir.path, 'assets', 'app.js')).readAsString(),
      contains('WhySignage'),
    );

    final badZip = buildTestZip({'../../evil.txt': utf8.encode('bad')}, compressDeflate: false);
    await expectLater(
      extractZipArchive(badZip, Directory(p.join(tmp.path, 'bad'))),
      throwsA(isA<FormatException>()),
    );
  });

  test('LocalHtml5BundleServer serves unpacked bundle offline and injects whysignage-sdk.js', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final tmp = await Directory.systemTemp.createTemp('ws_srv_test_');
      final srv = LocalHtml5BundleServer();
      try {
        final zipFile = File(p.join(tmp.path, 'bundle.zip'));
        await zipFile.writeAsBytes(buildTestZip({
          'index.html': utf8.encode('<!doctype html><html><head></head><body>Demo</body></html>'),
          'app.js': utf8.encode('window.WhySignage.switchPlaylist("pl-9");'),
        }, compressDeflate: true));

        final entryUrl = await srv.prepareBundleUrl(zipFile, 'abc123def456', extractRoot: tmp);
        expect(entryUrl, startsWith('http://127.0.0.1:'));
        expect(entryUrl, endsWith('/html5/abc123def456/index.html'));

        final htmlResp = await http.get(Uri.parse(entryUrl));
        expect(htmlResp.statusCode, 200);
        expect(htmlResp.headers['content-type'], contains('text/html'));
        expect(htmlResp.body, contains('<script src="/__whysignage_sdk.js"></script>'));

        final jsUri = Uri.parse(entryUrl).replace(path: '/__whysignage_sdk.js');
        final sdkResp = await http.get(jsUri);
        expect(sdkResp.statusCode, 200);
        expect(sdkResp.body, contains('switchPlaylist'));
        expect(sdkResp.body, contains('openWayfinder'));

        final nestedJs = await http.get(Uri.parse(entryUrl).replace(path: '/html5/abc123def456/app.js'));
        expect(nestedJs.statusCode, 200);
        expect(nestedJs.headers['content-type'], contains('javascript'));
      } finally {
        await srv.stop();
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      }
    }, _RealHttpOverrides());
  });

  test('SignageWebView resolves relative paths and InteractiveController supports timeout + wayfinder dest', () async {
    final resolved = SignageWebView.resolveTargetUri(
      '/api/v1/device/html5/m-1/index.html',
      baseUrl: 'http://127.0.0.1:8090/',
    );
    expect(resolved.toString(), 'http://127.0.0.1:8090/api/v1/device/html5/m-1/index.html');
    expect(SignageWebView.sdkScript, contains('window.WhySignage'));

    final ctrl = InteractiveController(defaultLocale: 'it', inactivityTimeoutSec: 30);
    addTearDown(ctrl.dispose);

    expect(
      ctrl.handleDeeplink(
        Uri.parse('whysignage://template/load?id=kiosk_menu&timeout=120'),
        sourceZoneId: 'main',
        allowedActions: ['template.load'],
      ),
      isTrue,
    );
    expect(ctrl.activeTemplateOverrideId, 'kiosk_menu');
    expect(ctrl.effectiveInactivityTimeoutSec, 120);

    expect(
      ctrl.handleDeeplink(
        Uri.parse('whysignage://wayfinder/open?id=hq&dest=poi-auditorium'),
        sourceZoneId: 'main',
        allowedActions: ['wayfinder.open'],
      ),
      isTrue,
    );
    expect(ctrl.activeWayfinderBuildingId, 'hq');
    expect(ctrl.activeWayfinderDestId, 'poi-auditorium');

    await ctrl.resetSession();
    expect(ctrl.activeWayfinderDestId, isNull);
    expect(ctrl.effectiveInactivityTimeoutSec, 30);
  });

  testWidgets('WayfinderView pre-selects initialDestinationId POI and computes route', (tester) async {
    const bldg = WayfinderBuilding(
      id: 'b-1',
      name: 'Campus Test',
      defaultLocale: 'it',
      floors: [
        WayfinderFloor(id: 'f0', level: 0, label: 'Piano Terra', widthM: 50, heightM: 30),
      ],
      nodes: [
        WayfinderNode(id: 'kiosk', floorId: 'f0', x: 5, y: 15, kind: 'kiosk', accessible: true, label: 'Kiosk'),
        WayfinderNode(id: 'n-cafe', floorId: 'f0', x: 20, y: 15, kind: 'poi', accessible: true, label: 'Bar'),
        WayfinderNode(id: 'n-aud', floorId: 'f0', x: 40, y: 15, kind: 'poi', accessible: true, label: 'Auditorium'),
      ],
      edges: [
        WayfinderEdge(id: 'e1', fromNodeId: 'kiosk', toNodeId: 'n-cafe', distanceM: 15, accessible: true, bidirectional: true),
        WayfinderEdge(id: 'e2', fromNodeId: 'n-cafe', toNodeId: 'n-aud', distanceM: 20, accessible: true, bidirectional: true),
      ],
      pois: [
        WayfinderPoi(id: 'poi-cafe', nodeId: 'n-cafe', floorId: 'f0', name: 'Cafeteria', category: 'food'),
        WayfinderPoi(id: 'poi-aud', nodeId: 'n-aud', floorId: 'f0', name: 'Auditorium Magna', category: 'meeting'),
      ],
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 1100,
          height: 700,
          child: WayfinderView(
            building: bldg,
            kioskNodeId: 'kiosk',
            initialDestinationId: 'poi-aud',
          ),
        ),
      ),
    );
    await tester.pump();
    // Distance kiosk -> cafe (15) -> aud (20) = 35.0m (whereas poi-cafe alone would be 15.0m)
    expect(find.textContaining('35.0m'), findsOneWidget);
  });
}
