# WhySignage Player (`whysignage-player`)

Client Player multipiattaforma Store-First (**AGPLv3**) per **WhySignage — Open-Source Multi-Zone Digital Signage**.

- **Package ID Store:** `com.whysignage.player` (Apple App Store iOS/macOS, Microsoft Store Windows, Google Play Android)
- **Flatpak ID (Linux Desktop):** `com.whysignage.Player`
- **Schema URI Deeplink:** `whysignage://`

## Funzionalità Fase 1
- **Onboarding Zero-Config & Zero-Trust Pairing:** connessione tramite `Server ID` (via Tunnel Relay E2E X25519+ChaCha20-Poly1305) o URL diretto, generazione locale Ed25519+X25519, codice di conferma fisico `XXXX-XXXX`, fingerprint SAS e pinning della chiave pubblica del server.
- **Offline-First & Pre-Playback Integrity Gate:** cache CAS SHA-256 (`blobs/<prefix>/<hash>`); verifica della firma Ed25519 del manifest e dell'hash SHA-256 prima di ogni riproduzione, con quarantena automatica e invio `TAMPER_DETECTED` in caso di manomissione.
- **Motore Multizona:** coordinate normalizzate/pixel, z-index, audio ON/OFF e volume indipendenti per zona, video hardware-accelerated (`media_kit` / `libmpv`), immagini/SVG, PDF (`pdfrx`) e WebView con allowlist `whysignage://`.
- **Sincronizzazione Deterministica (Req. 15):** client SNTP v4 integrato (soglia drift 50 ms) + calcolo deterministico di elemento e seek offset basato su Epoch UTC senza traffico P2P.
- **PoC Linux Desktop:** schermata dedicata (`LinuxMultizonePocScreen`) con 2 zone video simultanee e overlay WebView/ticker z-ordered.

## Sviluppo Locale

```bash
flutter pub get
flutter analyze
flutter test
# Avvia il PoC multizona Linux:
flutter run -d linux --dart-define=POC_LINUX=true
```
