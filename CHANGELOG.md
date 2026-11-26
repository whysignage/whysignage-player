# Changelog — WhySignage Player

## v1.0.0 (2026-11-26)
### Release Stabile v1.0.0 (Fasi 1–4)
- **Fase 1:** Onboarding Zero-Trust con Ed25519 + X25519 + codice SAS, Tunnel Relay E2E, cache offline CAS + Pre-Playback Integrity Gate, sync deterministico SNTP/Epoch (Req. 15), multizona Linux/macOS/Windows/Android/iOS.
- **Fase 2:** Interattività `whysignage://` con allowlist & timeout inattività, Proof-of-Play offline-first, Touch Analytics, Live Screenshot remoto, i18n RTL (`it`/`en`/`ar`), OTA client bridge e packaging Store/Flatpak/AppImage.
- **Fase 3:** Wayfinder multi-piano A\* (`accessibleOnly` PMR/ascensori), QR Matrix Handoff verso PWA mobile, listener scanner HID barcode/RFID (`LocalTriggerListener`), supporto `edgeCacheUrl` con fallback automatico.
- **Fase 4:** Local AI Edge Plugin SDK GDPR-safe (`GdprPrivacyFilter`, `EdgePluginRegistry`, `LocalVoiceIntentRouter`), renderer Videowall con bezel compensation (`VideowallTileView` + `TileViewport`).
- **Integrazione `v1.0.0`:** Cablaggio completo in `WhySignageApp` (`lib/app.dart`) di `WayfinderView` overlay su deeplink, tastiera HID globale, coda telemetria Edge AI e wrapper opzionale `VideowallTileView`.
