# Changelog — WhySignage Player

## v1.2.0 (2026-11-26)
- Invio periodico telemetria hardware autenticata Ed25519 su `POST /api/v1/device/telemetry` (`uptime_sec`, `ntp_offset_ms`, `app_version`, `template_id`).
- Parsing e applicazione dinamica della configurazione remota dal manifest firmato (`DeviceConfigSpec`: `rotationDegrees`, `masterVolume`, `bandwidthKbps`).
- Firma release Android configurabile via `KEYSTORE_PATH`/`KEYSTORE_PASSWORD`/`KEY_ALIAS`/`KEY_PASSWORD` e script di packaging nativo `.deb` ([build-deb.sh](packaging/deb/build-deb.sh)) e `.dmg` ([build-dmg.sh](packaging/macos/build-dmg.sh)).

## v1.1.0 (2026-11-26)
- Client WebSocket persistente `/api/v1/ws/device` (`DeviceWsClient`) con autenticazione Ed25519, heartbeat e reconnect backoff per push immediato di `manifest_update`, `screenshot_request`, `command` e `device_revoked`.
- Dual-player video pre-buffering (clip `k+1`) e micro-correzione dinamica velocità playback (`0.995x–1.005x`) su drift > 40 ms in `ZonePlayer`.
- Avanzamento automatico temporizzato delle pagine PDF (`PdfViewerController`) in modalità non interattiva.
- Reset automatico cache/localStorage WebView al timeout di inattività (`sessionResetVersion`).
- Supporto rotazione schermo (`rotationDegrees` `0/90/180/270°`) in `WhySignageApp`.

## v1.0.0 (2026-11-26)
### Release Stabile v1.0.0 (Fasi 1–4)
- **Fase 1:** Onboarding Zero-Trust con Ed25519 + X25519 + codice SAS, Tunnel Relay E2E, cache offline CAS + Pre-Playback Integrity Gate, sync deterministico SNTP/Epoch (Req. 15), multizona Linux/macOS/Windows/Android/iOS.
- **Fase 2:** Interattività `whysignage://` con allowlist & timeout inattività, Proof-of-Play offline-first, Touch Analytics, Live Screenshot remoto, i18n RTL (`it`/`en`/`ar`), OTA client bridge e packaging Store/Flatpak/AppImage.
- **Fase 3:** Wayfinder multi-piano A\* (`accessibleOnly` PMR/ascensori), QR Matrix Handoff verso PWA mobile, listener scanner HID barcode/RFID (`LocalTriggerListener`), supporto `edgeCacheUrl` con fallback automatico.
- **Fase 4:** Local AI Edge Plugin SDK GDPR-safe (`GdprPrivacyFilter`, `EdgePluginRegistry`, `LocalVoiceIntentRouter`), renderer Videowall con bezel compensation (`VideowallTileView` + `TileViewport`).
- **Integrazione `v1.0.0`:** Cablaggio completo in `WhySignageApp` (`lib/app.dart`) di `WayfinderView` overlay su deeplink, tastiera HID globale, coda telemetria Edge AI e wrapper opzionale `VideowallTileView`.
