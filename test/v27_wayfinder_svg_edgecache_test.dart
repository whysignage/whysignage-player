import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/server_connector.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  test('WayfinderFloor svg_data round-trip & decodeFloorSvgXml', () {
    const svgXml = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 40"><rect width="60" height="40"/></svg>';
    final dataUri = 'data:image/svg+xml;base64,${base64Encode(utf8.encode(svgXml))}';
    final floor = WayfinderFloor.fromJson({
      'id': 'f0',
      'level': 0,
      'label': 'Piano Terra',
      'svg_data': dataUri,
      'width_m': 60,
      'height_m': 40,
    });
    expect(floor.svgData, dataUri);
    expect(floor.toJson()['svg_data'], dataUri);
    expect(decodeFloorSvgXml(floor.svgData), contains('<rect width="60" height="40"/>'));
    expect(decodeFloorSvgXml(svgXml), svgXml);
    expect(decodeFloorSvgXml('not-an-svg'), isNull);
  });

  testWidgets('WayfinderView renders offline SVG floor planimetry under graph nodes', (tester) async {
    const svgXml = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 40"><rect width="60" height="40" fill="#1e293b"/></svg>';
    const bldg = WayfinderBuilding(
      id: 'b-svg',
      name: 'SVG Campus',
      floors: [
        WayfinderFloor(id: 'f0', level: 0, label: 'Piano Terra', svgData: svgXml, widthM: 60, heightM: 40),
      ],
      nodes: [
        WayfinderNode(id: 'kiosk', floorId: 'f0', x: 8, y: 20, kind: 'kiosk', accessible: true, label: 'Kiosk'),
        WayfinderNode(id: 'poi-n', floorId: 'f0', x: 45, y: 20, kind: 'poi', accessible: true, label: 'Desk'),
      ],
      edges: [
        WayfinderEdge(id: 'e1', fromNodeId: 'kiosk', toNodeId: 'poi-n', distanceM: 37, accessible: true, bidirectional: true),
      ],
      pois: [
        WayfinderPoi(id: 'poi-1', nodeId: 'poi-n', floorId: 'f0', name: 'Info Desk', category: 'info'),
      ],
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 1100,
          height: 700,
          child: WayfinderView(building: bldg, kioskNodeId: 'kiosk'),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(SvgPicture), findsOneWidget);
  });

  test('DeviceConfigSpec edge_cache_url prefers LAN Edge Cache then falls back transparently to primary server', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final cfg = DeviceConfigSpec.fromJson({
        'rotation_degrees': 0,
        'master_volume': 90,
        'bandwidth_kbps': 0,
        'edge_cache_url': 'http://127.0.0.1:8095',
      });
      expect(cfg.edgeCacheUrl, 'http://127.0.0.1:8095');
      expect(cfg.toJson()['edge_cache_url'], 'http://127.0.0.1:8095');

      final blobBytes = utf8.encode('edge-cached-signage-payload-v27');
      final digest = sha256.convert(blobBytes).toString();
      final asset = AssetSpec(
        id: 'asset-1',
        filename: 'promo.txt',
        mimeType: 'text/plain',
        sizeBytes: blobBytes.length,
        durationMs: 5000,
        sha256Hash: digest,
        downloadPath: '/api/v1/device/blobs/$digest',
      );

      var edgeHits = 0;
      var edgeFailMode = false;
      var primaryHits = 0;

      final edgeSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      edgeSrv.listen((req) async {
        edgeHits++;
        if (edgeFailMode) {
          req.response.statusCode = HttpStatus.serviceUnavailable;
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.add(blobBytes);
        await req.response.close();
      });

      final primarySrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      primarySrv.listen((req) async {
        primaryHits++;
        req.response.statusCode = HttpStatus.ok;
        req.response.add(blobBytes);
        await req.response.close();
      });

      final tmp = await Directory.systemTemp.createTemp('ws_edge_test_');
      final baseId = await SignageCrypto.generateIdentity();
      final identity = baseId.copyWith(
        deviceId: 'dev-edge-1',
        serverUrl: 'http://127.0.0.1:${primarySrv.port}',
        pairingState: PairingState.approved,
      );
      final conn = ServerConnector(identity: identity);
      try {
        final cache1 = OfflineCache(Directory('${tmp.path}/c1'));
        await conn.downloadAssetToCache(
          asset,
          cache1,
          edgeCacheUrl: 'http://127.0.0.1:${edgeSrv.port}',
        );
        expect(edgeHits, 1);
        expect(primaryHits, 0);
        expect(await cache1.hasVerifiedBlob(digest), isTrue);

        // Edge cache failure falls back seamlessly to primary server
        edgeFailMode = true;
        final cache2 = OfflineCache(Directory('${tmp.path}/c2'));
        await conn.downloadAssetToCache(
          asset,
          cache2,
          edgeCacheUrl: 'http://127.0.0.1:${edgeSrv.port}',
        );
        expect(edgeHits, 2);
        expect(primaryHits, 1);
        expect(await cache2.hasVerifiedBlob(digest), isTrue);
      } finally {
        await conn.close();
        await edgeSrv.close(force: true);
        await primarySrv.close(force: true);
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      }
    }, _RealHttpOverrides());
  });
}
