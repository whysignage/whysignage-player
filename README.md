# WhySignage Player (`whysignage-player`) — v2.28.0

Client Player multipiattaforma Store-First (**AGPLv3**) per **WhySignage — Open-Source Multi-Zone Digital Signage**.

- **Package ID Store:** `com.whysignage.player` (Apple App Store iOS/macOS, Microsoft Store Windows, Google Play Android)
- **Flatpak ID (Linux Desktop):** `com.whysignage.Player`
- **Schema URI Deeplink:** `whysignage://`

## Funzionalità v1.0.0 (Fasi 1–4)
- **Onboarding Zero-Config & Zero-Trust Pairing:** `Server ID` via Tunnel Relay E2E (`X25519` + `ChaCha20-Poly1305`) o connessione diretta HTTP/HTTPS, chiave Ed25519 pinnata e `edgeCacheUrl` LAN opzionale.
- **Offline-First & Pre-Playback Gate:** cache CAS SHA-256 con quarantena automatica e alert `TAMPER_DETECTED`.
- **Motore Multizona & Videowall:** video `media_kit`/`libmpv`, immagini/SVG, PDF `pdfrx`, WebView sandboxate con allowlist `whysignage://`, sync NTP/Epoch e ritaglio **Videowall Bezel Compensation** (`VideowallTileView`).
- **Wayfinder & QR PWA Handoff:** navigazione A\* multi-piano client-side con modalità accessibile PMR e generatore QR per trasferire il percorso sullo smartphone.
- **Trigger Locali HID & AI Edge SDK GDPR-Safe:** `LocalTriggerListener` per lettori barcode/RFID e `EdgePluginRegistry` / `LocalVoiceIntentRouter` senza raccolta di dati biometrici.

## Sviluppo & Verifica Locale
```bash
flutter pub get
flutter analyze
flutter test
# Avvia il PoC multizona Linux:
flutter run -d linux --dart-define=POC_LINUX=true
```
