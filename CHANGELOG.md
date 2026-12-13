# Changelog — WhySignage Player

## v2.32.2

- Require authenticated direct TLS for remote control. Desktop shell is disabled
  unless a local operator explicitly sets `WHYSIGNAGE_ENABLE_REMOTE_SHELL=1`.
- Verify the signed manifest is addressed to the paired device, and constrain
  offline replay to the last accepted manifest. Existing players reconnect once
  to refresh their signed offline cache after upgrading.
- Migrate device signing material from ordinary preferences to a device-local
  vault. Android uses Keystore, Apple platforms use Keychain, Windows uses user
  DPAPI, and Linux appliances use a user-only local identity directory.
- Isolate local web content and restrict the signed device proxy to scoped view
  capabilities. Portable WebViews no longer grant camera or microphone requests
  whose origin cannot be verified. Set a local `WHYSIGNAGE_EDGE_SENSOR_TOKEN`
  (at least 32 characters) for sensor ingestion and pass it as a bearer token.
- Enforce size limits for local archives and HTTP bridge traffic, bind the
  network bridge to validated DNS addresses, and require an OTA binary digest.

## v2.32.1 (2026-12-11)
### Packaging Nativo PQC v2 su Tutte le Piattaforme, Verifica OTA Ibrida & Hardening Loader FFI
- **Packaging libreria nativa `whysignage_pqc_ffi` (`scripts/build_pqc_android.sh`, `scripts/build_pqc_apple.sh`, `android/app/build.gradle.kts`, `linux/CMakeLists.txt`, `windows/CMakeLists.txt`, `native/whysignage_pqc_ffi/{macos,ios}/`, `macos/Podfile`, `ios/Podfile`):** cross-compilazione e inclusione reale della libreria Rust `Ed25519 + ML-DSA-65` (FIPS 204) in tutti i pacchetti distribuiti: Android APK/AAB (`jniLibs/{arm64-v8a,armeabi-v7a,x86_64}`), Linux (`bundle/lib/libwhysignage_pqc_ffi.so`), Windows (`whysignage_pqc_ffi.dll`), macOS & iOS (static framework CocoaPods con simboli C-ABI preservati per `DynamicLibrary.process()`).
- **Controlli CI/Release obbligatori (`.github/workflows/ci.yml`, `.github/workflows/release.yml`):** verifica automatica della presenza della libreria/simboli PQC dentro ogni artefatto finale (`unzip -l` su APK, `nm -gU` su macOS/iOS, `bundle/lib` su Linux, `Release/` su Windows) e fallimento dei test se `PqcFfiBindings.isAvailable` è falso.
- **Hardening loader FFI in produzione (`lib/core/crypto/pqc_ffi.dart`):** disabilitati la risalita della directory corrente (`native/.../target/...`) e l'override `WHYSIGNAGE_PQC_FFI_PATH` nelle build release (`dart.vm.product`); esposta telemetria `pqc_ffi_available` nel pairing.
- **Verifica OTA ibrida PQC v2 (`lib/core/crypto/signage_crypto.dart`, `staged_ota_manager.dart`, `supervisor_bridge.dart`, `app.dart`):** `verifySignedOtaEnvelope` verifica `envelope_v2` (`Ed25519 AND ML-DSA-65` su `whysignage-ota-v2`), supporta `key_rotation_cert`, rifiuta il downgrade a `ed25519-v1` quando la chiave ML-DSA-65 del server è pinnata e inoltra i pin PQC al Supervisor su `/local/v1/ota/apply`.

## v2.30.0 (2026-12-07)
- **Hybrid Post-Quantum Cryptography v2 (`native/whysignage_pqc_ffi`, `lib/`):** Libreria nativa Rust FFI (`fips204` ML-DSA-65 + `ed25519-dalek`) per verifica doppia `SignedEnvelopeV2`, Pairing QR v2 compatto (`whysignage://pair/v2`), anti-downgrade `min_crypto_profile` e verifica integrità asset dual-hash SHA-256 / SHA-384.
- **In-Store Radio & Radio Granellìk Smart Feed:** Motore audio ambientale dedicato con supporto canali Radio Granellìk (`main-free` e canali Pro), Smart Feed Track-by-Track sincronizzato, policy spot-break (`ducking`, `pause`, `icy_boundary_timeshift`) ed eventi bridge `audio.track_changed`.
- **Android TV / Fire TV & Offline Demo Mode:** Supporto navigazione D-Pad leanback per Android TV e Amazon Fire TV, invio `DeviceCapabilitiesEnvelope` a Core e modalità **Offline Demo** interattiva senza server.
- **Brand Identity & Camera QR Pairing:** Nuovi loghi/icone WhySignage (PR #6), scanner QR fotocamera su Android (ZXing) e iOS/macOS (AVFoundation) e buffering dei deeplink `whysignage://pair` all’avvio.

## v2.28.0 (2026-11-30)
- **Zero-Trust WebView Bridge Hardening & Live Telemetry:** Strict deny-by-default allowlist for `ai`/`sensors`/`kv`/`storage`/`http`/`network`/`videowall`, DNS+IPv4/IPv6 SSRF blocking on `http.fetch`/`network.http`, persistent zone-scoped KV store, and live wiring for `ai.getTelemetry`, `sensors.getState`, and `videowall.syncStatus`.
- **WebRTC WHEP & Signed Local Proxy:** Built-in `/__whysignage_whep.html` low-latency WHEP receiver + direct `/api/v1/device/*` signed loopback proxy route in `LocalHtml5BundleServer` (`kWhySignageSdkJs` v2.28.0).
- **Runtime Reliability & 5-OS Native Parity:** `ApplianceInitLoader` NTP/rotation/pubkey pinning, `EdgePluginRegistry` `sensor_kind` preservation, `DisplayOutputSpec` rotation even without base `deviceConfig`, Windows-safe `_safeRenameFile`, Relay chunked bandwidth throttling, 14-locale ARB & UI parity, and native Android/iOS/macOS/Linux/Windows upgrades (HEVC probe, lock task, CoreLocation, `--output=` monitor placement, ref-counted `ShowCursor`).

## v1.6.0 (2026-11-26)
- **OTA Client End-to-End (`ServerConnector`, `SupervisorBridge`, `app.dart`):** Fetch manifest firmato `/api/v1/device/ota/latest` con query OS/arch e firma path pulita, download binario SHA-256 e applicazione atomica A/B su `POST /local/v1/ota/apply` su comando WS `check_ota` / `ota_update`.
- **Reconfigurazione Dinamica Kiosk (`InteractiveController.reconfigure`):** Aggiornamento automatico a runtime di `defaultLocale` e `inactivityTimeoutSec` dalle zone del manifest scaricato.
- **Hardware Trigger Watcher Integrato (`app.dart`):** Collegamento di `HardwareTriggerWatcher` (GPIO sysfs) su `WhySignageApp(gpioPaths: ...)` verso `/api/v1/triggers/hid` + sync manifest immediato.

## v1.5.0 (2026-11-26)
- **Politiche Bandwidth & Power Schedule Automatici (`Manifest`, `SupervisorBridge`, `app.dart`):** Ricezione `bandwidth_policy` e `power_schedule` dal manifest firmato con sincronizzazione automatica verso il Supervisor (`PUT /api/cache/policy`, `PUT /api/power/schedule`) e supporto comandi WS `display_on` / `display_off` (`POST /api/power/state`).
- **Auto-Quarantena, Alert Tamper & Auto-Guarigione (`ZonePlayer`, `app.dart`):** Su `TamperDetectedException`, invio alert critico via WS + HTTP (`/api/v1/device/tamper-alert`), ri-download pulito in background e skip immediato al contenuto valido successivo in playlist.
- **Template Override Deeplink Live (`MultizoneStage`):** Supporto completo per `whysignage://template/load` con ripristino automatico al timeout di inattività.
- **Wayfinder UI Multilingua & RTL (`WayfinderView`):** Selettore lingua interattivo `IT` / `EN` / `AR` con switch `TextDirection.rtl`, traduzioni POI dinamiche e propagazione `&locale=` nel QR code handoff.
- **Packaging Windows `.msi`:** Aggiunto installer WiX v4 ([whysignage-player.wxs](packaging/windows/whysignage-player.wxs), [build-msi.ps1](packaging/windows/build-msi.ps1)).

## v1.4.0 (2026-11-26)
- **Template-Switching Dayparting:** Supporto per `Manifest.extraTemplates` e `Manifest.templateSchedules` con risoluzione deterministica in `PlaybackPriorityEngine.resolveActiveTemplate` e applicazione live in `MultizoneStage`.
- **Audio-Only Zone & Transizioni Visive:** Riproduzione tracce `audio` dedicate in `ZonePlayer`, risoluzione bundle HTML5 offline `.ZIP` (`/api/v1/device/html5/{id}/index.html`) e transizioni `AnimatedSwitcher` (`fade`, `slide`, `none`) su `PlaylistItemSpec.transition`.
- **Trigger Hardware GPIO & Seriale:** Aggiunto `HardwareTriggerWatcher` Store-Safe per sysfs GPIO Linux e stream seriali PLC/sensori.
- **Onboarding QR & Telemetria Supervisor Completa:** Parsing URI `whysignage://pair` / `whysignage://enroll` in `OnboardingScreen.parseOnboardingUri`, lettura telemetria reale OS (`soc_temp_c`, `memory_free_mb`, `disk_free_mb`) + sync NTP server remoto via `SupervisorBridge` e `DeviceConfigSpec.resolution`/`ntpServer`.

## v1.3.0 (2026-11-26)
- **Anteprima Periodica Configurabile:** Scheduler automatico con frequenza remota dal manifest (`DeviceConfigSpec.screenshotIntervalSec`, default 300s, disabilitabile con `0`) verso `POST /api/v1/device/screenshot`.
- **Streaming Schermo Real-Time On-Demand:** Gestione comandi WebSocket `live_stream_start` / `live_stream_stop` con cattura frame a 1–5 FPS e invio su WebSocket (`live_frame`) con fallback HTTP `POST /api/v1/device/live-frame` e timeout automatico.
- **Playlist Dayparting Parity & WebView Bridge:** Supporto `ItemScheduleRule` (`start_date`, `end_date`, `days_of_week`, `start_hhmm`, `end_hhmm`) in `PlaybackPriorityEngine`, canale JS `WhySignageBridge` con allowlist in `SignageWebView` e applicazione `masterVolume` in `ZonePlayer`.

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
