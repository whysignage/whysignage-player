import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';

import '../../core/cache/offline_cache.dart';
import '../../core/crypto/signage_crypto.dart';
import '../../core/models/manifest.dart';

enum OfflineDemoScenario {
  cafeRetail,
  corporateLobby,
}

class _BundledDemoImage {
  final String id;
  final String filename;
  final String assetPath;

  const _BundledDemoImage({
    required this.id,
    required this.filename,
    required this.assetPath,
  });
}

class PreparedOfflineDemo {
  final Manifest manifest;
  final SignedManifestEnvelope envelope;
  final List<int> pinnedServerPubKey;
  final OfflineCache cache;
  final PrePlaybackGate gate;
  final Directory demoDir;
  final List<AssetSpec> assets;
  final SimpleKeyPair signingKeyPair;

  const PreparedOfflineDemo({
    required this.manifest,
    required this.envelope,
    required this.pinnedServerPubKey,
    required this.cache,
    required this.gate,
    required this.demoDir,
    required this.assets,
    required this.signingKeyPair,
  });

  Future<PreparedOfflineDemo> withScenarioAndOrientation({
    required OfflineDemoScenario scenario,
    required bool isPortrait,
    required String localeCode,
  }) async {
    final nextManifest = OfflineDemoCatalog.buildManifest(
      scenario: scenario,
      isPortrait: isPortrait,
      localeCode: localeCode,
      assets: assets,
    );
    final nextEnvelope = await SignageCrypto.signManifestForTest(
      nextManifest,
      signingKeyPair,
    );
    return PreparedOfflineDemo(
      manifest: nextManifest,
      envelope: nextEnvelope,
      pinnedServerPubKey: pinnedServerPubKey,
      cache: cache,
      gate: gate,
      demoDir: demoDir,
      assets: assets,
      signingKeyPair: signingKeyPair,
    );
  }
}

/// Self-contained zero-network multizone demo catalog loaded from bundled
/// Flutter assets and verified through the real [OfflineCache] and [PrePlaybackGate].
class OfflineDemoCatalog {
  static const List<_BundledDemoImage> _bundledImages = [
    _BundledDemoImage(
      id: 'demo-cafe-espresso',
      filename: 'cafe_espresso.jpg',
      assetPath: 'assets/demo/cafe_espresso.jpg',
    ),
    _BundledDemoImage(
      id: 'demo-cafe-pastry',
      filename: 'cafe_pastry.jpg',
      assetPath: 'assets/demo/cafe_pastry.jpg',
    ),
    _BundledDemoImage(
      id: 'demo-retail-atelier',
      filename: 'retail_atelier.jpg',
      assetPath: 'assets/demo/retail_atelier.jpg',
    ),
    _BundledDemoImage(
      id: 'demo-corporate-lobby',
      filename: 'corporate_lobby.jpg',
      assetPath: 'assets/demo/corporate_lobby.jpg',
    ),
  ];

  static Future<PreparedOfflineDemo> prepare({
    OfflineDemoScenario scenario = OfflineDemoScenario.cafeRetail,
    bool isPortrait = false,
    String localeCode = 'en',
    Directory? cacheDirectory,
  }) async {
    final demoDir = cacheDirectory ??
        Directory.systemTemp.createTempSync('whysignage_offline_demo_');
    final cache = OfflineCache(demoDir);
    await cache.init();

    final assets = <AssetSpec>[];
    for (final img in _bundledImages) {
      final data = await rootBundle.load(img.assetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final sha256 = SignageCrypto.sha256Hex(bytes);
      final sha384 = SignageCrypto.sha384Hex(bytes);
      await cache.storeVerifiedBytes(sha256, bytes);
      assets.add(
        AssetSpec(
          id: img.id,
          filename: img.filename,
          mimeType: 'image/jpeg',
          sizeBytes: bytes.length,
          durationMs: 7000,
          sha256Hash: sha256,
          sha384Hash: sha384,
          hashAlg: 'sha384',
          downloadPath: '/demo/${img.filename}',
        ),
      );
    }

    final keyPair = await Ed25519().newKeyPair();
    final pubKey = await keyPair.extractPublicKey();
    final manifest = buildManifest(
      scenario: scenario,
      isPortrait: isPortrait,
      localeCode: localeCode,
      assets: assets,
    );
    final envelope = await SignageCrypto.signManifestForTest(manifest, keyPair);
    final gate = PrePlaybackGate(cache: cache);

    return PreparedOfflineDemo(
      manifest: manifest,
      envelope: envelope,
      pinnedServerPubKey: pubKey.bytes,
      cache: cache,
      gate: gate,
      demoDir: demoDir,
      assets: assets,
      signingKeyPair: keyPair,
    );
  }

  static Manifest buildManifest({
    required OfflineDemoScenario scenario,
    required bool isPortrait,
    required String localeCode,
    required List<AssetSpec> assets,
  }) {
    final isItalian = localeCode.trim().toLowerCase().startsWith('it');
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final width = isPortrait ? 1080 : 1920;
    final height = isPortrait ? 1920 : 1080;

    final zones = isPortrait
        ? const [
            ZoneSpec(
              id: 'demo-hero',
              name: 'Hero Showcase',
              x: 0.03,
              y: 0.02,
              w: 0.94,
              h: 0.39,
              zIndex: 1,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-hero',
              fit: 'cover',
              hasExplicitFit: true,
              borderRadius: 16,
            ),
            ZoneSpec(
              id: 'demo-clock',
              name: 'Clock',
              x: 0.03,
              y: 0.425,
              w: 0.94,
              h: 0.145,
              zIndex: 2,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-clock',
              borderRadius: 16,
            ),
            ZoneSpec(
              id: 'demo-board',
              name: 'Data Board',
              x: 0.03,
              y: 0.585,
              w: 0.94,
              h: 0.315,
              zIndex: 3,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-board',
              borderRadius: 16,
            ),
            ZoneSpec(
              id: 'demo-ticker',
              name: 'Live Ticker',
              x: 0.03,
              y: 0.915,
              w: 0.94,
              h: 0.068,
              zIndex: 4,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-ticker',
              borderRadius: 10,
            ),
          ]
        : const [
            ZoneSpec(
              id: 'demo-hero',
              name: 'Hero Showcase',
              x: 0.015,
              y: 0.025,
              w: 0.635,
              h: 0.815,
              zIndex: 1,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-hero',
              fit: 'cover',
              hasExplicitFit: true,
              borderRadius: 16,
            ),
            ZoneSpec(
              id: 'demo-clock',
              name: 'Clock',
              x: 0.665,
              y: 0.025,
              w: 0.320,
              h: 0.255,
              zIndex: 2,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-clock',
              borderRadius: 16,
            ),
            ZoneSpec(
              id: 'demo-board',
              name: 'Data Board',
              x: 0.665,
              y: 0.295,
              w: 0.320,
              h: 0.545,
              zIndex: 3,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-board',
              borderRadius: 16,
            ),
            ZoneSpec(
              id: 'demo-ticker',
              name: 'Live Ticker',
              x: 0.015,
              y: 0.858,
              w: 0.970,
              h: 0.118,
              zIndex: 4,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-ticker',
              borderRadius: 12,
            ),
          ];

    if (scenario == OfflineDemoScenario.corporateLobby) {
      return Manifest(
        version: 1,
        manifestId: 'offline-demo-corporate-${isPortrait ? "portrait" : "landscape"}',
        workspaceId: 'offline-demo',
        deviceId: 'offline-demo-device',
        issuedAtUtc: nowIso,
        locale: localeCode,
        deviceConfig: const DeviceConfigSpec(
          displayFit: 'fill',
          letterboxColor: '#0A0C10',
        ),
        fallback: const FallbackSpec(
          mode: 'built_in_brand',
          label: 'Nexus HQ',
          subtitle: 'WhySignage Offline Showcase',
          primaryColor: '#38BDF8',
        ),
        template: TemplateSpec(
          id: 'tpl-demo-corporate',
          name: 'Corporate Lobby',
          width: width,
          height: height,
          zones: zones,
        ),
        playlists: [
          const PlaylistSpec(
            id: 'pl-hero',
            name: 'Lobby Showcase',
            syncEnabled: false,
            epochAnchorMs: 0,
            defaultTransition: 'fade',
            items: [
              PlaylistItemSpec(
                id: 'hero-corp-1',
                mediaId: 'demo-corporate-lobby',
                type: 'image',
                durationMs: 8000,
                order: 0,
                transition: 'fade',
              ),
              PlaylistItemSpec(
                id: 'hero-corp-2',
                mediaId: 'demo-retail-atelier',
                type: 'image',
                durationMs: 8000,
                order: 1,
                transition: 'slide',
                transitionDirection: 'left',
                transitionOverride: true,
              ),
            ],
          ),
          PlaylistSpec(
            id: 'pl-clock',
            name: 'Lobby Clock',
            syncEnabled: false,
            epochAnchorMs: 0,
            items: [
              PlaylistItemSpec(
                id: 'clock-corp-1',
                type: 'clock',
                durationMs: 60000,
                infinite: true,
                order: 0,
                clockConfig: ClockConfigSpec(
                  mode: isPortrait ? 'digital' : 'analog',
                  style: 'minimal',
                  format24h: true,
                  showSeconds: true,
                  showDate: true,
                  timezone: 'local',
                  bgColor: '#0F172A',
                  textColor: '#F8FAFC',
                  accentColor: '#38BDF8',
                  title: isItalian ? 'Nexus HQ • Reception' : 'Nexus HQ • Lobby',
                ),
              ),
            ],
          ),
          PlaylistSpec(
            id: 'pl-board',
            name: 'Conference Schedule',
            syncEnabled: false,
            epochAnchorMs: 0,
            defaultTransition: 'fade',
            items: [
              PlaylistItemSpec(
                id: 'board-corp-1',
                type: 'databound',
                durationMs: 10000,
                order: 0,
                dataSourceId: 'ds-corp-rooms',
                widgetLayout: 'table',
                widgetTitle: isItalian ? 'Sale Riunioni Oggi' : 'Today’s Meeting Rooms',
              ),
              PlaylistItemSpec(
                id: 'board-corp-2',
                type: 'databound',
                durationMs: 10000,
                order: 1,
                dataSourceId: 'ds-corp-info',
                widgetLayout: 'cards',
                widgetTitle: isItalian ? 'Servizi Ospiti' : 'Visitor Services',
                transition: 'fade',
                transitionOverride: true,
              ),
            ],
          ),
          const PlaylistSpec(
            id: 'pl-ticker',
            name: 'Lobby Announcements',
            syncEnabled: false,
            epochAnchorMs: 0,
            items: [
              PlaylistItemSpec(
                id: 'ticker-corp-1',
                type: 'databound',
                durationMs: 60000,
                infinite: true,
                order: 0,
                dataSourceId: 'ds-corp-ticker',
                widgetLayout: 'ticker',
                widgetTitle: 'NEXUS HQ',
              ),
            ],
          ),
        ],
        dataSources: [
          DataSourceSnapshotSpec(
            id: 'ds-corp-rooms',
            name: 'Rooms',
            kind: 'demo',
            syncedAt: nowIso,
            cachedRows: isItalian
                ? const [
                    {'Sala': 'A-204', 'Evento': 'Product Design Review', 'Ora': '10:30', 'Stato': 'In Corso'},
                    {'Sala': 'Boardroom', 'Evento': 'Q4 Retail Roadmap', 'Ora': '14:00', 'Stato': 'Confermata'},
                    {'Sala': 'Studio B', 'Evento': 'Partner Onboarding', 'Ora': '15:30', 'Stato': 'Disponibile'},
                    {'Sala': 'Auditorium', 'Evento': 'Architecture Keynote', 'Ora': '17:00', 'Stato': 'Preparazione'},
                  ]
                : const [
                    {'Room': 'A-204', 'Session': 'Product Design Review', 'Time': '10:30', 'Status': 'Live'},
                    {'Room': 'Boardroom', 'Session': 'Q4 Retail Roadmap', 'Time': '14:00', 'Status': 'Confirmed'},
                    {'Room': 'Studio B', 'Session': 'Partner Onboarding', 'Time': '15:30', 'Status': 'Open'},
                    {'Room': 'Auditorium', 'Session': 'Architecture Keynote', 'Time': '17:00', 'Status': 'Setup'},
                  ],
          ),
          DataSourceSnapshotSpec(
            id: 'ds-corp-info',
            name: 'Services',
            kind: 'demo',
            syncedAt: nowIso,
            cachedRows: isItalian
                ? const [
                    {'Servizio': 'Wi-Fi Ospiti', 'Dettaglio': 'Nexus-Guest', 'Piano': 'Reception Piano 1'},
                    {'Servizio': 'Navetta Stazione', 'Dettaglio': 'Ogni 15 min', 'Piano': 'Ingresso Nord'},
                    {'Servizio': 'Caffè Lounge', 'Dettaglio': '08:00 – 18:30', 'Piano': 'Mezzanino Sud'},
                    {'Servizio': 'Sicurezza Badge', 'Dettaglio': 'Check-in QR', 'Piano': 'Desk Principale'},
                  ]
                : const [
                    {'Service': 'Guest Wi-Fi', 'Detail': 'Nexus-Guest', 'Location': 'Floor 1 Reception'},
                    {'Service': 'Station Shuttle', 'Detail': 'Every 15 min', 'Location': 'North Entrance'},
                    {'Service': 'Coffee Lounge', 'Detail': '08:00 – 18:30', 'Location': 'South Mezzanine'},
                    {'Service': 'Visitor Badge', 'Detail': 'Instant QR Check-in', 'Location': 'Main Desk'},
                  ],
          ),
          DataSourceSnapshotSpec(
            id: 'ds-corp-ticker',
            name: 'Ticker',
            kind: 'demo',
            syncedAt: nowIso,
            cachedRows: isItalian
                ? const [
                    {'msg': 'Benvenuti in Nexus HQ'},
                    {'msg': 'Riproduzione multizona offline-first attiva 24/7'},
                    {'msg': 'Keynote in Auditorium alle 17:00 — Piano 2'},
                    {'msg': 'WhySignage Player • Zero-Trust PQC Verified'},
                  ]
                : const [
                    {'msg': 'Welcome to Nexus HQ'},
                    {'msg': '24/7 Offline-First Multizone Playback Active'},
                    {'msg': 'Architecture Keynote at 17:00 — Auditorium Floor 2'},
                    {'msg': 'WhySignage Player • Zero-Trust PQC Verified'},
                  ],
          ),
        ],
        assets: assets,
      );
    }

    // Default scenario: Café & Artisan Retail
    return Manifest(
      version: 1,
      manifestId: 'offline-demo-cafe-${isPortrait ? "portrait" : "landscape"}',
      workspaceId: 'offline-demo',
      deviceId: 'offline-demo-device',
      issuedAtUtc: nowIso,
      locale: localeCode,
      deviceConfig: const DeviceConfigSpec(
        displayFit: 'fill',
        letterboxColor: '#0A0C10',
      ),
      fallback: const FallbackSpec(
        mode: 'built_in_brand',
        label: 'Atelier Solare',
        subtitle: 'WhySignage Offline Showcase',
        primaryColor: '#F59E0B',
      ),
      template: TemplateSpec(
        id: 'tpl-demo-cafe',
        name: 'Café & Artisan Retail',
        width: width,
        height: height,
        zones: zones,
      ),
      playlists: [
        const PlaylistSpec(
          id: 'pl-hero',
          name: 'Atelier Gallery',
          syncEnabled: false,
          epochAnchorMs: 0,
          defaultTransition: 'fade',
          items: [
            PlaylistItemSpec(
              id: 'hero-cafe-1',
              mediaId: 'demo-cafe-espresso',
              type: 'image',
              durationMs: 7000,
              order: 0,
              transition: 'fade',
            ),
            PlaylistItemSpec(
              id: 'hero-cafe-2',
              mediaId: 'demo-cafe-pastry',
              type: 'image',
              durationMs: 7000,
              order: 1,
              transition: 'slide',
              transitionDirection: 'left',
              transitionOverride: true,
            ),
            PlaylistItemSpec(
              id: 'hero-cafe-3',
              mediaId: 'demo-retail-atelier',
              type: 'image',
              durationMs: 7000,
              order: 2,
              transition: 'zoom',
              transitionOverride: true,
            ),
          ],
        ),
        PlaylistSpec(
          id: 'pl-clock',
          name: 'Atelier Clock',
          syncEnabled: false,
          epochAnchorMs: 0,
          items: [
            PlaylistItemSpec(
              id: 'clock-cafe-1',
              type: 'clock',
              durationMs: 60000,
              infinite: true,
              order: 0,
              clockConfig: ClockConfigSpec(
                mode: isPortrait ? 'digital' : 'hybrid',
                style: 'classic',
                format24h: true,
                showSeconds: true,
                showDate: true,
                timezone: 'local',
                bgColor: '#111622',
                textColor: '#F8FAFC',
                accentColor: '#F59E0B',
                title: isItalian ? 'Atelier Solare • Milano' : 'Atelier Solare • Café',
              ),
            ),
          ],
        ),
        PlaylistSpec(
          id: 'pl-board',
          name: 'Daily Menu',
          syncEnabled: false,
          epochAnchorMs: 0,
          defaultTransition: 'fade',
          items: [
            PlaylistItemSpec(
              id: 'board-cafe-1',
              type: 'databound',
              durationMs: 10000,
              order: 0,
              dataSourceId: 'ds-cafe-menu',
              widgetLayout: 'menu',
              widgetTitle: isItalian ? 'Selezione del Giorno' : 'Today’s Artisanal Menu',
            ),
            PlaylistItemSpec(
              id: 'board-cafe-2',
              type: 'databound',
              durationMs: 10000,
              order: 1,
              dataSourceId: 'ds-cafe-cards',
              widgetLayout: 'cards',
              widgetTitle: isItalian ? 'Momenti in Boutique' : 'Boutique Highlights',
              transition: 'fade',
              transitionOverride: true,
            ),
          ],
        ),
        const PlaylistSpec(
          id: 'pl-ticker',
          name: 'Store Ticker',
          syncEnabled: false,
          epochAnchorMs: 0,
          items: [
            PlaylistItemSpec(
              id: 'ticker-cafe-1',
              type: 'databound',
              durationMs: 60000,
              infinite: true,
              order: 0,
              dataSourceId: 'ds-cafe-ticker',
              widgetLayout: 'ticker',
              widgetTitle: 'ATELIER',
            ),
          ],
        ),
      ],
      dataSources: [
        DataSourceSnapshotSpec(
          id: 'ds-cafe-menu',
          name: 'Menu',
          kind: 'demo',
          syncedAt: nowIso,
          cachedRows: isItalian
              ? const [
                  {'Prodotto': 'Espresso Monorigine', 'Dettagli': 'Tostatura artigianale 100% Arabica', 'Prezzo': '€ 1,80'},
                  {'Prodotto': 'Cappuccino d’Avena', 'Dettagli': 'Crema vellutata & cacao crudo', 'Prezzo': '€ 3,20'},
                  {'Prodotto': 'Cornetto al Burro', 'Dettagli': 'Sfogliatura francese a lievitazione 48h', 'Prezzo': '€ 2,50'},
                  {'Prodotto': 'Focaccia Rosmarino', 'Dettagli': 'Lievito madre & olio extravergine', 'Prezzo': '€ 4,50'},
                  {'Prodotto': 'Crostata Arancia Rossa', 'Dettagli': 'Agrumi di Sicilia & frolla integrale', 'Prezzo': '€ 4,80'},
                  {'Prodotto': 'Box Degustazione', 'Dettagli': '2 Specialty Espresso + 2 Pasticcini', 'Prezzo': '€ 11,50'},
                ]
              : const [
                  {'Item': 'Single-Origin Espresso', 'Notes': '100% Arabica slow roast', 'Price': '€ 1.80'},
                  {'Item': 'Oat Flat White', 'Notes': 'Silky microfoam & raw cocoa', 'Price': '€ 3.20'},
                  {'Item': 'Artisan Butter Croissant', 'Notes': '48h sourdough laminated pastry', 'Price': '€ 2.50'},
                  {'Item': 'Rosemary Sourdough Focaccia', 'Notes': 'Extra-virgin olive oil & sea salt', 'Price': '€ 4.50'},
                  {'Item': 'Blood Orange Tart', 'Notes': 'Sicilian citrus & stone-ground crust', 'Price': '€ 4.80'},
                  {'Item': 'Tasting Pairing Box', 'Notes': '2 Specialty Espressos + 2 Pastries', 'Price': '€ 11.50'},
                ],
        ),
        DataSourceSnapshotSpec(
          id: 'ds-cafe-cards',
          name: 'Highlights',
          kind: 'demo',
          syncedAt: nowIso,
          cachedRows: isItalian
              ? const [
                  {'Titolo': 'Sfornata delle 11:00', 'Dettaglio': 'Focaccia calda', 'Nota': 'Ogni ora al banco'},
                  {'Titolo': 'Orario Continuato', 'Dettaglio': '07:30 – 20:00', 'Nota': 'Lun – Dom'},
                  {'Titolo': 'Nuova Collezione Lino', 'Dettaglio': 'Ceramiche & Tessili', 'Nota': 'Area Atelier'},
                  {'Titolo': 'Wi-Fi Clienti', 'Dettaglio': 'Atelier-Guest', 'Nota': 'Accesso libero'},
                ]
              : const [
                  {'Title': 'Fresh From the Oven', 'Detail': 'Warm Focaccia', 'Note': 'Every hour at counter'},
                  {'Title': 'Opening Hours', 'Detail': '07:30 – 20:00', 'Note': 'Mon – Sun'},
                  {'Title': 'Linen & Stoneware Edit', 'Detail': 'Home Objects', 'Note': 'Gallery Wing'},
                  {'Title': 'Guest Wi-Fi', 'Detail': 'Atelier-Guest', 'Note': 'Complimentary access'},
                ],
        ),
        DataSourceSnapshotSpec(
          id: 'ds-cafe-ticker',
          name: 'Ticker',
          kind: 'demo',
          syncedAt: nowIso,
          cachedRows: isItalian
              ? const [
                  {'msg': 'Atelier Solare Milano • Benvenuti'},
                  {'msg': 'Nuova sfornata di focaccia al rosmarino ogni ora'},
                  {'msg': 'Sconto 15% sulla collezione ceramiche e tessili fino alle 19:00'},
                  {'msg': 'WhySignage Player • Demo Multizona Offline Attiva'},
                ]
              : const [
                  {'msg': 'Atelier Solare • Artisanal Bakery & Design Studio'},
                  {'msg': 'Warm rosemary focaccia fresh out of the oven every hour'},
                  {'msg': '15% off seasonal linen & stoneware homeware until 19:00'},
                  {'msg': 'WhySignage Player • Offline Multizone Demo Running'},
                ],
        ),
      ],
      assets: assets,
    );
  }
}
